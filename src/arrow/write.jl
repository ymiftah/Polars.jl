# Julia -> polars. Arrow.jl builds the Arrow buffers and owns the C Data Interface export (its
# release callbacks, and keeping the buffers reachable until polars releases them); this file only
# settles which Arrow type a column gets where Arrow.jl's own choice doesn't suit polars.

"""
The Arrow type every `DateTime` is sent as. Arrow.jl would pick milliseconds, but polars compares
two Datetimes at the *coarser* of their units, so a millisecond column silently truncates whatever
it is compared with, and it cannot be joined at all with another unit. Microseconds is what polars
itself, and every `time_unit` keyword in this package, defaults to.
"""
const WireDateTime = Durations.Timestamp{Dates.Microsecond}

"""
    _wiretype(T::Type)::Type

The element type a column of `T` is handed to Arrow.jl as: `T` itself, unless one of these occurs in
it at some depth.

- An abstract type, so that `T` doesn't settle it: `Any`.
- `DateTime`: `WireDateTime`.
- A `Tuple`: a `NamedTuple` with fields `"1"`, `"2"`, ..., because Arrow.jl maps one to a fixed-size
  list or to an extension type, and this package can read back neither.
- `Day` (the difference of two `Date`s), `Week`, `Hour` or `Minute`, for which Arrow has no unit: `Second`.
- An irrational number such as `pi`: `Float64`.

`outer` holds the struct types `T` was reached through. A type that contains itself has no Arrow
equivalent, so the walk stops there and leaves it to Arrow.jl to say so.
"""
_wiretype(::Type{Union{}}, outer::Tuple = ()) = Union{}
_wiretype(::Type{Missing}, outer::Tuple = ()) = Missing
function _wiretype(::Type{T}, outer::Tuple = ()) where {T}
    Missing <: T && T !== Any && return Union{Missing, _wiretype(nonmissingtype(T), outer)}
    T === DateTime && return WireDateTime
    T <: Union{Week, Day, Hour, Minute} && return Second
    T <: AbstractIrrational && return Float64
    isconcretetype(T) || return Any
    if T <: AbstractVector
        W = _wiretype(eltype(T), outer)
        return W === Any ? Any : W === eltype(T) ? T : Vector{W}
    elseif T <: AbstractDict
        W = _wiretype(valtype(T), outer)
        return W === Any ? Any : W === valtype(T) ? T : Vector{@NamedTuple{key::keytype(T), value::W}}
    elseif T <: Tuple || T <: NamedTuple || _is_plain_struct(T)
        T in outer && return T
        types = map(F -> _wiretype(F, (outer..., T)), fieldtypes(T))
        any(==(Any), types) && return Any
        T <: Tuple || types !== fieldtypes(T) || return T
        return NamedTuple{map(Symbol, fieldnames(T)), Tuple{types...}}
    end
    return T
end

"""Whether Arrow.jl writes a `T` as a struct of its fields, i.e. nothing has given it an Arrow
mapping of its own (as `ZonedDateTime` and `UUID`, both structs too, have)."""
_is_plain_struct(::Type{T}) where {T} =
    isstructtype(T) && !(T <: Dates.AbstractTime) &&
    ArrowTypes.ArrowType(T) === T && ArrowTypes.arrowname(T) === Symbol() &&
    ArrowTypes.ArrowKind(T) isa ArrowTypes.StructKind

"""
    _wirevalue(::Type{W}, x)::W

Converts one value to `W`, the `_wiretype` of a type `x` belongs to.
"""
_wirevalue(::Type{W}, x::W) where {W} = x
_wirevalue(::Type{W}, x) where {W} = _wirenonmissing(nonmissingtype(W), x)
_wirenonmissing(::Type{WireDateTime}, x::DateTime) = WireDateTime(x)
_wirenonmissing(::Type{Second}, x::Period) = Second(x)
_wirenonmissing(::Type{Float64}, x::AbstractIrrational) = Float64(x)
_wirenonmissing(::Type{Vector{W}}, x::AbstractVector) where {W} = W[_wirevalue(W, e) for e in x]
_wirenonmissing(::Type{Vector{W}}, x::AbstractDict) where {W} =
    W[W((k, _wirevalue(fieldtype(W, 2), v))) for (k, v) in x]
_wirenonmissing(::Type{W}, x) where {W <: NamedTuple} =
    W(ntuple(i -> _wirevalue(fieldtype(W, i), getfield(x, i)), Val(fieldcount(W))))

"""
    _wirecolumn(v::AbstractVector)::AbstractVector

`v` as it is handed to Arrow.jl: `v` itself (so that a plain numeric `Vector` still crosses without
a copy) unless its values need the conversion `_wiretype` describes, it is pooled, or it borrows
memory that Julia does not own.
"""
function _wirecolumn(v::AbstractVector)
    # Reading a `Series` element by element is far slower than materializing it in one go.
    v isa Series && (v = collect(v))
    # Arrow.jl dictionary-encodes a pooled column, which polars reads as a Categorical. Pooling is
    # a storage detail (CSV.jl decides it from how often values repeat), so it must not pick the
    # dtype: only a column that is categorical by type stays encoded.
    if DataAPI.refpool(v) !== nothing
        _keeps_categories(v) && return v
        v = [DataAPI.unwrap(x) for x in v]
    end
    T = eltype(v)
    W = _wiretype(T)
    # No single type to convert to: go value by value, and leave it to Arrow.jl to find a common type
    # for the result (or to report that there is none).
    W === Any && return [_wireany(x) for x in v]
    W === T || return W[_wirevalue(W, x) for x in v]
    return isbitstype(T) && _borrows_memory(v) ? copy(v) : v
end

"""
    _borrows_memory(v::AbstractVector)::Bool

Whether `v` is an `Array` (or a view, a reshape, ... of one) over memory Julia's GC does not own, as
made by `unsafe_wrap(Array, ptr, n)` or `Mmap`. Whoever made it commonly frees that memory in a finalizer on
the `Array`. Arrow.jl keeps the backing `Memory` of an `Array` it shares alive but not the `Array`
itself, so the finalizer would run, and free the data, while polars still reads it.

There is no public query for this. A non-empty `Memory` whose data is not inline stores the object
that owns the data right after its two fields, and null when nothing does.
"""
_borrows_memory(v::AbstractArray) = parent(v) !== v && _borrows_memory(parent(v))
function _borrows_memory(v::Array)
    isempty(v) && return false
    mem = v.ref.mem
    GC.@preserve mem begin
        header = pointer_from_objref(mem)
        data = Ptr{Cvoid}(Base.unsafe_convert(Ptr{eltype(v)}, mem))
        owner = header + 2 * sizeof(Ptr{Cvoid})
        header <= data <= owner && return false # inline
        return unsafe_load(Ptr{Ptr{Cvoid}}(owner)) == C_NULL
    end
end

"""Converts a value whose column has no single `_wiretype`, by the types of what it contains."""
function _wireany(x::T) where {T}
    W = _wiretype(T)
    W === Any || return _wirevalue(W, x)
    x isa AbstractVector && return _wirecolumn(x)
    x isa AbstractDict && return [(; key, value = _wireany(value)) for (key, value) in x]
    # Only a composite of abstractly typed fields is left.
    return NamedTuple{map(Symbol, fieldnames(T))}(ntuple(i -> _wireany(getfield(x, i)), fieldcount(T)))
end

"""Extension hook: whether a pooled column should become a polars Categorical."""
_keeps_categories(::AbstractVector) = false

"""The columns of a table, each through `_wirecolumn`. Untyped on purpose: a `NamedTuple` of them
would compile the whole export anew for every distinct set of column names and types. A `Series` is
kept as it is, see `DataFrame(table)`."""
struct WireTable <: Tables.AbstractColumns
    names::Vector{Symbol}
    columns::Vector{AbstractVector}
end
Tables.columnnames(t::WireTable) = getfield(t, :names)
Tables.getcolumn(t::WireTable, i::Int) = getfield(t, :columns)[i]
Tables.getcolumn(t::WireTable, name::Symbol) =
    getfield(t, :columns)[findfirst(==(name), getfield(t, :names))::Int]

function WireTable(table)
    # Through the `AbstractColumns` interface rather than by iterating the columns object, which
    # only happens to work for a `NamedTuple`.
    columns = Tables.columns(table)
    names = collect(Symbol, Tables.columnnames(columns))
    return WireTable(
        names, AbstractVector[
            column isa Series ? column : _wirecolumn(column)
                for column in (Tables.getcolumn(columns, n) for n in names)
        ]
    )
end
WireTable(table::WireTable) = table

"""
    _export_table!(schema::Ptr{CArrowSchema}, array::Ptr{CArrowArray}, table)

Fills the two C Data Interface structs from any Tables.jl table. The caller owns both and must
release each exactly once.
"""
function _export_table!(schema::Ptr{CArrowSchema}, array::Ptr{CArrowArray}, table)
    # `largelists` declares 64-bit offsets. With 32-bit ones Arrow.jl refuses a string column of
    # more than 2 GiB, or a list column of more than 2^31 elements.
    Arrow.export_c_data!(
        Ptr{Arrow.CArrowSchema}(schema), Ptr{Arrow.CArrowArray}(array), WireTable(table);
        largelists = true
    )
    return nothing
end
