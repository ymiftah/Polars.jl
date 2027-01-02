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

"""The dictionary that the values of a Map column are sent as. It has the order of the one it is made from."""
struct WireMap{K, V} <: AbstractDict{K, V}
    entries::Vector{Pair{K, V}}
end
Base.length(map::WireMap) = length(map.entries)
Base.iterate(map::WireMap, state...) = iterate(map.entries, state...)

"""
    _wiretype(T::Type)::Type

The element type a column of `T` is handed to Arrow.jl as: `T` itself, unless one of these occurs in
it at some depth.

- An abstract type, so that `T` doesn't settle it: `Any`.
- `DateTime`: `WireDateTime`.
- A `Tuple`: a `NamedTuple` with fields `"1"`, `"2"`, ..., because Arrow.jl maps one to a fixed-size
  list or to an extension type, and this package can read back neither.
- A length of time, such as `Day` (the difference of two `Date`s) or a `CompoundPeriod`: `Microsecond`, for
  the same reasons as `WireDateTime`, and as in Python. Only a `Nanosecond` stays what it is.
- `Symbol` or `Char`, which Arrow.jl marks as an extension type that polars doesn't know: `String`.
- A value of a Julia enum: `String`, its name. A column of these becomes an `Enum`, see `_wirecolumn`.
- An irrational number such as `pi`: `Float64`.
- A `Decimal`: one of the same scale and the largest precision that polars has. Where polars needs a
  common type of two Decimals, it takes the larger precision, and a value with too many digits for it
  becomes null: `dec"10.5"`, a `Decimal{3, 1}`, plus `dec"1.25"`, a `Decimal{3, 2}`, is null.
- A `DecimalValue`, whose scale isn't part of its type: `Any`.
- A dictionary whose keys are names, or can be, as they don't show in its type: `Any`. It becomes a struct,
  as in Python (see [`_is_record`](@ref)). Any other dictionary becomes a map.
- What polars has no type for, though Arrow.jl would take it: an error that says so.

`outer` holds the struct types `T` was reached through. A type that contains itself has no Arrow
equivalent, so the walk stops there and leaves it to Arrow.jl to say so.
"""
_wiretype(::Type{Union{}}, outer::Tuple = ()) = Union{}
_wiretype(::Type{Missing}, outer::Tuple = ()) = Missing
function _wiretype(::Type{T}, outer::Tuple = ()) where {T}
    Missing <: T && T !== Any && return Union{Missing, _wiretype(nonmissingtype(T), outer)}
    T === DateTime && return WireDateTime
    T <: Union{Dates.FixedPeriod, Dates.CompoundPeriod} && T !== Nanosecond && return Microsecond
    T <: Union{Symbol, Char, Enum} && return String
    T <: AbstractIrrational && return Float64
    T <: Decimal && return _wiredecimal(T)
    T <: DataDecimals.DecimalValue && return Any
    T <: WireMap && return T
    T <: AbstractDict && (!isconcretetype(T) || keytype(T) <: ColId || keytype(T) === Any) && return Any
    T <: Union{Month, Dates.Quarter, Year} &&
        throw(ArgumentError("a `$T` can't be a value of a column, as months and years differ in length. `Dt.offset_by` adds them to dates"))
    T <: AbstractSet && throw(ArgumentError("a `$T` can't be a value of a column: `collect` it for a list"))
    isconcretetype(T) && !(T <: Union{Nothing, Tuple}) && ArrowTypes.arrowname(T) !== Symbol() && throw( # an extension type, unknown to polars
        ArgumentError("a `$T` can't be a value of a column: convert it to a type that polars has first, for example with `string`")
    )
    T <: Union{Expr, Selector, DataFrame, LazyFrame, Function, Type} && T !== Union{} &&
        throw(ArgumentError("a `$T` can't be a value of a column or a literal"))
    isconcretetype(T) || return Any
    if T <: AbstractVector
        W = _wiretype(eltype(T), outer)
        return W === Any ? Any : W === eltype(T) ? T : Vector{W}
    elseif T <: AbstractDict
        K, W = _wiretype(keytype(T), outer), _wiretype(valtype(T), outer)
        (K === Any || W === Any) && return Any
        return K === keytype(T) && W === valtype(T) ? T : WireMap{K, W}
    elseif T <: Tuple || T <: NamedTuple || _is_plain_struct(T)
        T in outer && return T
        types = map(F -> _wiretype(F, (outer..., T)), fieldtypes(T))
        any(==(Any), types) && return Any
        T <: Tuple || types !== fieldtypes(T) || return T
        return NamedTuple{map(Symbol, fieldnames(T)), Tuple{types...}}
    end
    return T
end

"""The type that values of `T`, a type that the user asks for, are sent as. Each dictionary is a map there, whatever its keys."""
_maptype(::Type{T}) where {T} =
    T === Any || T === Missing ? _wiretype(T) :
    Missing <: T ? Union{Missing, _maptype(nonmissingtype(T))} :
    T <: AbstractDict ? WireMap{_maptype(keytype(T)), Union{Missing, _maptype(valtype(T))}} :
    T <: AbstractVector ? Vector{_maptype(eltype(T))} :
    T <: NamedTuple ? NamedTuple{fieldnames(T), Tuple{map(_maptype, fieldtypes(T))...}} : _wiretype(T)
_has_maps(::Type{T}) where {T} =
    T <: AbstractDict || T <: AbstractVector && _has_maps(nonmissingtype(eltype(T))) ||
    T <: NamedTuple && T !== Union{} && isconcretetype(T) && any(F -> _has_maps(nonmissingtype(F)), fieldtypes(T))

const _DECIMAL_DIGITS = 38
_wiredecimal(::Type{<:Decimal{P, S}}) where {P, S} = _wiredecimal(S) # also without the third parameter
_wiredecimal(::Type{<:Decimal}) = Any
_wiredecimal(scale::Integer) = Decimal{_DECIMAL_DIGITS, _decimal_scale(scale), Int128}
_decimal_scale(scale) = 0 <= scale <= _DECIMAL_DIGITS ? Int(scale) :
    throw(ArgumentError("a decimal in polars has 0 to $_DECIMAL_DIGITS digits after the point, not $scale"))

"""Whether Arrow.jl writes a `T` as a struct of its fields, i.e. nothing has given it an Arrow
mapping of its own (as `ZonedDateTime` and `UUID`, both structs too, have)."""
_is_plain_struct(::Type{T}) where {T} =
    isstructtype(T) && !(T <: Dates.AbstractTime) &&
    ArrowTypes.ArrowType(T) === T && ArrowTypes.arrowname(T) === Symbol() &&
    ArrowTypes.ArrowKind(T) isa ArrowTypes.StructKind

"""Whether `x` has values under names, so that it can be a struct in a column, or a row of a table."""
_is_record(x) = false
_is_record(::NamedTuple) = true
_is_record(x::AbstractDict) = keytype(x) <: ColId || (keytype(x) === Any && isempty(x)) || (!isempty(x) && all(key -> key isa ColId, keys(x)))

"""The names in `record`, a dictionary or a `NamedTuple`. Those of a `Dict`, which has no order, are sorted, as
DataFrames.jl does it: its own order changes with its size and the version of Julia."""
_names_of(record) = keys(record)
_names_of(record::Dict) = sort!(collect(keys(record)); by = String)

"""The value of `record` under `name`, or `missing`. `text` is `name` as a `String`, which takes a while to make."""
_field(record::NamedTuple, name::Symbol, text = nothing) = get(record, name, missing)
function _field(record::AbstractDict, name::Symbol, text::String = String(name))
    keytype(record) === String && return get(record, text, missing)
    keytype(record) === Symbol && return get(record, name, missing)
    return get(() -> get(record, name, missing), record, text)
end

"""The names in any of `records`, in the order in which they appear. Those that are `missing` have none."""
function _field_names(records)
    names, seen, previous = Symbol[], Set{Symbol}(), nothing
    for record in records
        # Nearly always the same as in the record before.
        (record === missing || _has_same_names(record, previous)) && continue
        previous = record
        for key in _names_of(record)
            name = Symbol(key)
            name in seen || (push!(seen, name); push!(names, name))
        end
    end
    return names
end

_has_same_names(record, previous) = false
_has_same_names(::T, ::T) where {T <: NamedTuple} = true
_has_same_names(record::T, previous::T) where {T <: AbstractDict} =
    length(record) == length(previous) && all(key -> haskey(previous, key), keys(record))

"""
    _wirevalue(::Type{W}, x)::W

Converts one value to `W`, the `_wiretype` of a type `x` belongs to.
"""
_wirevalue(::Type{W}, x::W) where {W} = x
_wirevalue(::Type{W}, x) where {W} = _wirenonmissing(nonmissingtype(W), x)
_wirenonmissing(::Type{WireDateTime}, x::DateTime) = WireDateTime(x)
_wirenonmissing(::Type{WireDateTime}, x::Date) = WireDateTime(DateTime(x))
_wirenonmissing(::Type{P}, x::Period) where {P <: Period} = P(x)
_wirenonmissing(::Type{P}, x::Dates.CompoundPeriod) where {P <: Period} =
    convert(P, _total(x, "can't be a value of a column, as months and years differ in length"))
_wirenonmissing(::Type{String}, x::Union{Symbol, Char, Enum}) = string(x)
_wirenonmissing(::Type{W}, x::Number) where {W <: Number} = convert(W, x)
_wirenonmissing(::Type{String}, x::AbstractString) = String(x)
_wirenonmissing(::Type{String}, x::Real) = replace(string(x), r"\.0$" => "") # see `_wiretypeof_records`
_wirenonmissing(::Type{Vector{W}}, x::AbstractVector) where {W} = W[_wirevalue(W, e) for e in x]
_wirenonmissing(::Type{WireMap{K, V}}, x::AbstractDict) where {K, V} =
    WireMap{K, V}(Pair{K, V}[_wirevalue(K, k) => _wirevalue(V, v) for (k, v) in x])
_wirenonmissing(::Type{W}, x) where {W <: NamedTuple} =
    W(ntuple(i -> _wirevalue(fieldtype(W, i), getfield(x, i)), Val(fieldcount(W))))
_wirenonmissing(::Type{W}, x::Union{NamedTuple, AbstractDict}) where {W <: NamedTuple} =
    W(ntuple(i -> _wirevalue(fieldtype(W, i), _field(x, fieldname(W, i))), Val(fieldcount(W))))

"""
    _wirecolumn(v::AbstractVector)::AbstractVector

`v` as it is handed to Arrow.jl, or a `Series`, if it holds the values of a Julia enum: `v` itself (so that a plain numeric `Vector` still crosses without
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
    T === Union{} && return Missing[]
    nonmissingtype(T) <: Enum && isconcretetype(nonmissingtype(T)) &&
        return _select_column(Series("a", Union{Missing, String}[_wirevalue(Union{Missing, String}, x) for x in v]), cast_enum(nth(0), nonmissingtype(T)))
    W = _wiretype(T)
    if W === Any
        W = _wiretypeof_all(v)
        W === Any && throw(
            ArgumentError(
                "a column needs a single element type, but the values of this one, of type " *
                    "$(join(unique(typeof(x) for x in v if x !== missing), ", ", " and ")), have none in common" *
                    (any(_has_nothing, v) ? ". Use `missing` for a null, as in `replace(v, nothing => missing)`" : "")
            )
        )
        W = _check_wiretype(_nulls_if_empty(W))
        values = W[_wirevalue(W, x) for x in v]
        return _is_wide(W) ? _wide_column(values) : values
    end
    _is_wide(W) && return _wide_column(v)
    _check_wiretype(W)
    W === T || return W[_wirevalue(W, x) for x in v]
    nonmissingtype(T) === Nothing && !isempty(v) && throw(ArgumentError("use `missing` for a null, and not `nothing`"))
    return isbitstype(T) && _borrows_memory(v) ? copy(v) : v
end

_is_wide(::Type{T}) where {T} = nonmissingtype(T) in (Int128, UInt128)

"""A column of 128-bit integers, which Arrow doesn't have, from its upper and lower halves."""
function _wide_column(v::AbstractVector)
    T = nonmissingtype(eltype(v))
    H = T === Int128 ? Int64 : UInt64
    halves = DataFrame(
        (;
            high = Union{Missing, H}[x === missing ? missing : (x >> 64) % H for x in v],
            low = Union{Missing, UInt64}[x === missing ? missing : x % UInt64 for x in v],
        )
    )
    return _select_column(halves, cast(col("high"), T) * lit(T(2)^64) + cast(col("low"), T))
end

"""
    _check_wiretype(W::Type)::Type

`W`, the type of the values in a column, or an error if there is one in it that Arrow.jl sends as an extension type,
such as a `UUID`: polars would take its bytes for the value. 128-bit integers can only be a column of their own.
"""
_check_wiretype(::Type{W}) where {W} = (_check_values(nonmissingtype(W), ()); W)
function _check_values(::Type{W}, outer::Tuple) where {W}
    isconcretetype(W) && !(W in outer) || return nothing
    if W <: AbstractVector
        _check_value(nonmissingtype(eltype(W)), (outer..., W))
    elseif W <: AbstractDict
        foreach(F -> _check_value(nonmissingtype(F), (outer..., W)), (keytype(W), valtype(W)))
    elseif W <: NamedTuple || _is_plain_struct(W) && !(W <: Decimal)
        foreach(F -> _check_value(nonmissingtype(F), (outer..., W)), fieldtypes(W))
    end
    return nothing
end
function _check_value(::Type{W}, outer::Tuple) where {W}
    W !== Union{} && _is_wide(W) &&
        throw(ArgumentError("a list or a struct can't have `$W` values, only a column of its own: convert them first, for example to `Int64` or `Float64`"))
    return _check_values(W, outer)
end

"""As `_wirecolumn`, but values without a common type become text, as polars writes them, instead of an error."""
function _wirecolumn_of_any(v::AbstractVector)
    _wiretype(eltype(v)) === Any && _wiretypeof_all(v) === Any || return _wirecolumn(v)
    if all(x -> x === missing || x isa AbstractVector, v)
        values = collect(_wirecolumn_of_any(Any[value for x in v if x !== missing for value in x]))
        ends = cumsum(x === missing ? 0 : length(x) for x in v)
        return _wirecolumn([x === missing ? missing : values[(stop - length(x) + 1):stop] for (x, stop) in zip(v, ends)])
    end
    kinds = unique(typeof(x) for x in v if x !== missing)
    length(kinds) > 1 || return _wirecolumn(v)
    if all(x -> x === missing || _is_record(x), v)
        W = _wiretypeof_records(v; in_rows = true)
        W === Any || return _convert_all(W, v)
    end
    parts = map(kinds) do T
        _select_column(Series("a", [x isa T ? x : missing for x in v]), cast(nth(0), String))
    end
    df = DataFrame(["$i" => part for (i, part) in enumerate(parts)])
    return _select_column(df, coalesce(col.(names(df))...)::Expr)
end
_wirecolumn(v::AbstractVector, strict::Bool) = strict ? _wirecolumn(v) : _wirecolumn_of_any(v)

"""`W` with `Missing` for `Union{}`, where there are no values to tell the type from: as in Python, a column of nulls."""
_nulls_if_empty(::Type{Union{}}) = Missing
function _nulls_if_empty(::Type{W}) where {W}
    Missing <: W && return Union{Missing, _nulls_if_empty(nonmissingtype(W))}
    W <: Vector && return Vector{_nulls_if_empty(eltype(W))}
    W <: WireMap && return WireMap{_nulls_if_empty(keytype(W)), _nulls_if_empty(valtype(W))}
    W <: NamedTuple && return NamedTuple{fieldnames(W), Tuple{map(_nulls_if_empty, fieldtypes(W))...}}
    return W
end

_has_nothing(x) = x === nothing || (x isa AbstractVector && any(_has_nothing, x))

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

"""
    _wiretypeof(x)::Type

The type to send `x` as where its own type doesn't settle that (`_wiretype` is `Any`), judged by
the values it contains. `Any` if those have no type in common.
"""
_wiretypeof(x::DataDecimals.DecimalValue) = _wiredecimal(DataDecimals.scale(x))
function _wiretypeof(x::T) where {T}
    W = _wiretype(T)
    W === Any || return W
    if x isa AbstractDict && _is_record(x)
        return _wiretypeof_records((x,))
    elseif x isa AbstractVector
        E = _wiretypeof_all(x)
        return E === Any ? Any : Vector{E}
    elseif x isa AbstractDict
        K, V = _wiretypeof_all(keys(x)), _wiretypeof_all(values(x))
        return K === Any || V === Any ? Any : WireMap{K, V}
    end
    # Only a composite of abstractly typed fields is left.
    types = ntuple(i -> _wiretypeof(getfield(x, i)), fieldcount(T))
    any(==(Any), types) && return Any
    return NamedTuple{map(Symbol, fieldnames(T)), Tuple{types...}}
end
_wiretypeof(x, in_rows) = in_rows && _is_record(x) ? _wiretypeof_records((x,); in_rows) : _wiretypeof(x)
function _wiretypeof_all(xs; in_rows::Bool = false)
    # All dictionaries at once: finding a type for each of them takes far longer.
    _first_value(xs) isa AbstractDict && all(x -> x === missing || _is_record(x), xs) && return _wiretypeof_records(xs; in_rows)
    W, previous, seen = Union{}, Union{}, Base.IdSet{Type}()
    for x in xs
        X = _wiretypeof(x, in_rows)
        # Finding the common type takes a while for structs.
        (X === previous || X in seen) && continue
        previous = X
        push!(seen, X)
        W = _commontype(W, X)
        W === Any && break
    end
    # Records with other fields, or with other values in them.
    return W === Any && any(_is_record, xs) && all(x -> x === missing || _is_record(x), xs) ?
        _wiretypeof_records(xs; in_rows) : W
end

_first_value(xs) = (
    for x in xs
        x === missing || return x
    end; missing
)

"""
The struct for all of `records`, with the fields of each of them. `in_rows` is whether they are the rows of a frame, or
inside of one: as in Python, a field with both numbers and text is then one of text. In a column it is an error.
"""
function _wiretypeof_records(records, names = _field_names(records); in_rows::Bool = false)
    types = map(names) do name
        text = String(name)
        values = Any[_field(record, name, text) for record in records if record !== missing]
        T = _wiretypeof_all(values; in_rows)
        in_rows && T === Any && all(x -> x isa Union{Missing, Real, AbstractString, Symbol, Char}, values) ? Union{Missing, String} : T
    end
    any(==(Any), types) && return Any
    W = NamedTuple{Tuple(names), Tuple{types...}}
    return any(ismissing, records) ? Union{Missing, W} : W
end

"""
    _commontype(A::Type, B::Type)::Type

The type that values of the `_wiretype`s `A` and `B` can both be sent as, or `Any` if there is
none: as `promote_type`, but also inside vectors and named tuples, which get the fields of both.
"""
function _commontype(::Type{A}, ::Type{B}) where {A, B}
    (A === B || B === Union{}) && return A
    A === Union{} && return B
    (A === Any || B === Any) && return Any
    if Missing <: A || Missing <: B
        T = _commontype(nonmissingtype(A), nonmissingtype(B))
        return T === Any ? Any : Union{Missing, T}
    end
    if A <: AbstractDict && B <: AbstractDict
        K, V = _commontype(keytype(A), keytype(B)), _commontype(valtype(A), valtype(B))
        return K === Any || V === Any ? Any : WireMap{K, V}
    end
    if A <: AbstractVector && B <: AbstractVector
        T = _commontype(eltype(A), eltype(B))
        return T === Any ? Any : Vector{T}
    elseif A <: NamedTuple && B <: NamedTuple
        names = Tuple(union(fieldnames(A), fieldnames(B)))
        types = map(name -> _commontype(_fieldtype(A, name), _fieldtype(B, name)), names)
        return any(==(Any), types) ? Any : NamedTuple{names, Tuple{types...}}
    end
    A <: AbstractString && B <: AbstractString && return String
    A <: Decimal && B <: Decimal && return _wiredecimal(max(DataDecimals.scale(A), DataDecimals.scale(B)))
    A <: Decimal && B <: Integer && return A
    A <: Integer && B <: Decimal && return B
    # Every package with types of its own adds methods to `promote_type`. With a plain call, each of them, such as
    # InlineStrings.jl with CSV.jl, would have Julia compile most of what makes a frame anew.
    T = invokelatest(promote_type, A, B)
    return isconcretetype(T) ? T : Any
end

_fieldtype(::Type{T}, name::Symbol) where {T} = hasfield(T, name) ? fieldtype(T, name) : Missing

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

"""The types of the columns that `DataFrame` has a type with a map for. Without it, a dictionary with names would become a struct."""
const _MapTypes = Dict{Symbol, Type}
"""`column`, whose dictionaries are sent as maps if `maps` has a type for the column `name`."""
function _with_maps(column, name::Symbol, maps::_MapTypes)
    haskey(maps, name) && column isa AbstractVector && !(column isa Series) || return column
    W = Union{Missing, _maptype(maps[name])}
    return W[_wirevalue(W, x) for x in column]
end

function WireTable(@nospecialize(table); strict::Bool = true, maps::_MapTypes = _MapTypes())
    table isa Base.Generator && (table = collect(table))
    if table isa AbstractVector
        _are_records(table) && return _records_table(table; strict, maps)
        # Tables.jl would take a dictionary for an object with the fields that `Dict` has inside.
        any(row -> row isa AbstractDict, table) && throw(
            ArgumentError("a dictionary can only be a row if its keys are names, strings or symbols. For a column of dictionaries, give it a name, as in `DataFrame((; a = values))`")
        )
    end
    # Tables.jl would take the values of a `NamedTuple` for the rows of the table.
    (table isa NamedTuple || (table isa AbstractDict && (isempty(table) || _is_record(table)))) && return _columns_table(table; strict, maps)
    # Through the `AbstractColumns` interface rather than by iterating the columns object, which
    # only happens to work for a `NamedTuple`.
    columns = Tables.columns(table)
    names = collect(Symbol, Tables.columnnames(columns))
    return WireTable(
        names, AbstractVector[
            column isa Series ? column : _wirecolumn(column, strict)
                for column in (_with_maps(Tables.getcolumn(columns, n), n, maps) for n in names)
        ]
    )
end
WireTable(table::WireTable; options...) = table

"""Whether the rows of a table are records whose fields can differ: dictionaries, or `NamedTuple`s of several types."""
_are_records(rows::AbstractVector) =
    !(rows isa Series) && !isempty(rows) && !(eltype(rows) <: NamedTuple && isconcretetype(eltype(rows))) &&
    all(row -> row === missing || _is_record(row), rows) && any(_is_record, rows)

"""The table with these rows, and a column for each field in any of them. Tables.jl would take the columns
from the first row."""
function _records_table(rows; strict::Bool = true, maps::_MapTypes = _MapTypes())
    names = _field_names(rows)
    column(name) = (text = String(name); [_field(row, name, text) for row in Iterators.map(row -> coalesce(row, (;)), rows)])
    if any(name -> haskey(maps, name), names)
        columns = [_with_maps(column(name), name, maps) for name in names]
        return WireTable(names, AbstractVector[_wirecolumn(column, strict) for column in columns])
    end
    W = _wiretypeof_records(rows, names; in_rows = true)
    # With a type for all of them. Without one, `_wirecolumn` says which column doesn't have any.
    W === Any && return WireTable(names, AbstractVector[_wirecolumn(column(name), strict) for name in names])
    W = nonmissingtype(_nulls_if_empty(W))
    return WireTable(
        names, AbstractVector[
            _wirecolumn(_convert_all(Union{Missing, fieldtype(W, i)}, column(name))) for (i, name) in enumerate(names)
        ]
    )
end
_convert_all(::Type{W}, values) where {W} = identity.(W[_wirevalue(W, x) for x in values])

const SingleValue = Union{Missing, Number, AbstractString, Symbol, Char, Enum, Dates.AbstractTime}

"""The table with these columns by name. As in Python, a single value is repeated to the length of the others."""
function _columns_table(columns; strict::Bool = true, maps::_MapTypes = _MapTypes())
    names = Symbol[Symbol(name) for name in _names_of(columns)]
    allunique(names) || throw(ArgumentError("DataFrame: several columns have the same name, in $names"))
    values = Any[_column_or_value_of(name, column) for (name, column) in zip(names, (columns[key] for key in _names_of(columns)))]
    values = Any[_with_maps(column, name, maps) for (name, column) in zip(names, values)]
    i = findfirst(column -> column isa AbstractVector, values)
    height = i === nothing ? 1 : length(values[i])
    return WireTable(
        names, AbstractVector[
            column isa Series ? column : column isa AbstractVector ? _wirecolumn(column, strict) :
                # `Int32` as `lit` has it, and `repeat` of Python.
                _wirecolumn(fill(i !== nothing && column isa Int64 && column in _INT32 ? Int32(column) : column, height))
                for column in values
        ]
    )
end
const _INT32 = Int64(typemin(Int32)):Int64(typemax(Int32))

_column_or_value_of(name, column::AbstractVector) = column
_column_or_value_of(name, column::Union{Tuple, Base.Generator, Base.KeySet, Base.ValueIterator}) = [x for x in column]
_column_or_value_of(name, value::Union{SingleValue, NamedTuple}) = value
_column_or_value_of(name, value::AbstractDict) = _is_record(value) ? value : _not_a_column_of_a_frame(name, value)
_column_or_value_of(name, value) = _not_a_column_of_a_frame(name, value)
_not_a_column_of_a_frame(name, ::Nothing) = throw(ArgumentError("column `$name`: use `missing` for a null, and not `nothing`"))
_not_a_column_of_a_frame(name, value) =
    throw(ArgumentError("column `$name` must be a vector or a single value, not a `$(nameof(typeof(value)))`: `collect` an iterator"))

"""
    _export_table!(schema::Ptr{CArrowSchema}, array::Ptr{CArrowArray}, table)

Fills the two C Data Interface structs from any Tables.jl table. The caller owns both and must
release each exactly once.
"""
function _export_table!(schema::Ptr{CArrowSchema}, array::Ptr{CArrowArray}, table)
    # `largelists` declares 64-bit offsets. With 32-bit ones Arrow.jl refuses a string column of
    # more than 2 GiB, or a list column of more than 2^31 elements.
    # Our tables have no metadata. Without saying so, Arrow.jl asks them, with code for any type of table, which other
    # packages such as JSON.jl invalidate: compiling it anew took a second in each session.
    Arrow.export_c_data!(
        Ptr{Arrow.CArrowSchema}(schema), Ptr{Arrow.CArrowArray}(array), WireTable(table);
        largelists = true, metadata = Pair{String, String}[], colmetadata = Dict{Symbol, Vector{Pair{String, String}}}()
    )
    return nothing
end
