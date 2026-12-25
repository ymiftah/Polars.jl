"""
    Polars.Value{T}

Internal type holding a single value of type `T` read out of a series, or out of a struct field.

The Rust-side handle owns its data (`polars_value_t` runs `AnyValue::into_static`), so a `Value`
does not point into its source's buffers and the two can be finalized in either order. `parent` is
kept anyway: it costs one reference, and it keeps the source reachable for as long as anything
derived from it is, which is what a reader of this type would expect.
"""
mutable struct Value{T}
    ptr::Ptr{polars_value_t}
    parent::Union{Series, Value}

    Value{T}(ptr, parent) where {T} =
        _own_handle!(polars_value_destroy, new{T}(ptr, parent))
end

Base.unsafe_convert(::Type{Ptr{polars_value_t}}, value::Value) = _handle_ptr(value)
Base.deepcopy_internal(value::Value, ::IdDict) = value # see handles.jl

"""
    _value_getter(::Type{T})

Compile-time dispatch table from a physical dtype `T` to its `polars_value_get_*` ccall
wrapper -- the `Value` counterpart to `_series_getter` in `series.jl` (see its docstring for why
this replaces a runtime `Symbol`-and-`getproperty` lookup).
"""
_value_getter(::Type{Bool}) = API.polars_value_get_bool
_value_getter(::Type{Int8}) = API.polars_value_get_i8
_value_getter(::Type{Int16}) = API.polars_value_get_i16
_value_getter(::Type{Int32}) = API.polars_value_get_i32
_value_getter(::Type{Int64}) = API.polars_value_get_i64
_value_getter(::Type{UInt8}) = API.polars_value_get_u8
_value_getter(::Type{UInt16}) = API.polars_value_get_u16
_value_getter(::Type{UInt32}) = API.polars_value_get_u32
_value_getter(::Type{UInt64}) = API.polars_value_get_u64
_value_getter(::Type{Float32}) = API.polars_value_get_f32
_value_getter(::Type{Float64}) = API.polars_value_get_f64

"""
    load_value(v::Value{T})::T

Materializes the polars value as a Julia value of type `T`.

!!! note
    This is an internal API.
"""
function load_value(value::Value{T}) where {T <: PhysicalDType}
    polars_value_type(value) == PolarsValueTypeNull && return missing

    f = _value_getter(T)
    out = Ref{T}()
    err = f(value, out)
    polars_error(err)

    return out[]
end

load_value(::Value{Missing}) = missing # the Null dtype, e.g. of a struct field

function load_value(value::Value{String})
    polars_value_type(value) == PolarsValueTypeNull && return missing

    return String(_written_bytes((user, callback) -> polars_value_string_get(value, user, callback)))
end

function load_value(value::Value{Vector{UInt8}})
    polars_value_type(value) == PolarsValueTypeNull && return missing

    return _written_bytes((user, callback) -> polars_value_binary_get(value, user, callback))
end

"""List elements materialize as a plain `Vector` (see `parse_format`'s `+l`/`+L` arm in
arrow/schema.jl for why -- consistent with Struct elements
materializing as a plain `NamedTuple`, not a `Series`, just below). `polars_value_list_get`
still returns a genuine one-off `polars_series_t` per element (this is the per-row fallback
path -- the bulk `collect` path never reaches here), immediately `collect`ed into the `Vector`
this returns."""
function load_value(value::Value{V}) where {V <: Vector}
    polars_value_type(value) == PolarsValueTypeNull && return missing

    out = Ref{Ptr{polars_series_t}}()

    err = polars_value_list_get(value, out)
    polars_error(err)

    return collect(Series(out[]))
end

function load_value(value::Value{NT}) where {NT <: NamedTuple}
    polars_value_type(value) == PolarsValueTypeNull && return missing

    _, types = NT.parameters
    types = types.parameters

    field_values = map(enumerate(types)) do args
        field_index, T = args
        field_value_out = Ref{Ptr{polars_value_t}}()
        err = polars_value_struct_get(value, field_index - 1, field_value_out)
        polars_error(err)
        field_value = field_value_out[]

        # NOTE: Polars cannot figure the type of a single value whose type is null?
        if polars_value_type(field_value) == PolarsValueTypeUnknown
            # `polars_value_struct_get` hands back a freshly `Box`ed, owned value. Every other
            # path here transfers that ownership to a `Value{T}` (whose finalizer destroys it),
            # but this one returns before any wrapper exists -- so it has to be destroyed by hand,
            # or a null-typed struct field leaks one `polars_value_t` per element read.
            API.polars_value_destroy(field_value)
            # `Unknown` is also what a dtype without a code gets, and that is no reason to drop a value.
            nomissing(T) <: BulkOnlyType && error(
                "cannot read a $(nomissing(T)) field of a struct that also has a Categorical or timezone-aware " *
                    "field -- select the struct's fields as columns of their own instead (`unnest`)"
            )
            return missing
        end

        T = nomissing(T)
        load_value(Value{T}(field_value, value))
    end

    return NT(field_values)
end

function load_value(value::Value{TT}) where {TT <: Dates.Period}
    # Unlike a bare untyped null (`PolarsValueTypeUnknown`, already caught one level up by the
    # NamedTuple loader), a null value in a *schema-typed* slot -- e.g. a struct field declared
    # Duration -- reports its real dtype even while null, so this guard (present on every other
    # `load_value` method) is required here too; without it, `polars_value_duration_get` errors
    # with a confusing "expected a duration value, got Null" instead of returning `missing`.
    polars_value_type(value) == PolarsValueTypeNull && return missing

    v = Ref{Int64}()
    err = polars_value_duration_get(value, v)
    polars_error(err)

    tu = polars_value_time_unit(value)
    if tu == API.PolarsTimeUnitNanosecond
        return Dates.Nanosecond(v[])
    elseif tu == API.PolarsTimeUnitMicrosecond
        return Dates.Microsecond(v[])
    elseif tu == API.PolarsTimeUnitMillisecond
        return Dates.Millisecond(v[])
    end

    error("invalid duration")
end

"""
The `DateTime` that is `p` after 1970-01-01, rounded down to a whole millisecond. `DateTime + p`
rounds to the nearest one, which can land in the next day, or year.
"""
function _since_epoch(p::P) where {P <: Union{Dates.Nanosecond, Dates.Microsecond, Dates.Millisecond}}
    per_ms = Dates.value(convert(P, Dates.Millisecond(1)))
    return DateTime(Dates.UTM(Dates.UNIXEPOCH + fld(Dates.value(p), per_ms)))
end

function load_value(value::Value{Dates.DateTime})
    # See the matching comment on the `Dates.Period` method above.
    polars_value_type(value) == PolarsValueTypeNull && return missing

    v = Ref{Int64}()
    err = polars_value_datetime_get(value, v)
    polars_error(err)

    tu = polars_value_time_unit(value)
    if tu == API.PolarsTimeUnitNanosecond
        return _since_epoch(Dates.Nanosecond(v[]))
    elseif tu == API.PolarsTimeUnitMicrosecond
        return _since_epoch(Dates.Microsecond(v[]))
    elseif tu == API.PolarsTimeUnitMillisecond
        return _since_epoch(Dates.Millisecond(v[]))
    end

    error("invalid datetime")
end

function load_value(value::Value{Date})
    # See the matching comment on the `Dates.Period` method above.
    polars_value_type(value) == PolarsValueTypeNull && return missing

    v = Ref{Int32}()
    err = polars_value_date_get(value, v)
    polars_error(err)
    return Date(1970, 01, 01) + Dates.Day(v[])
end

function load_value(value::Value{Dates.Time})
    # See the matching comment on the `Dates.Period` method above.
    polars_value_type(value) == PolarsValueTypeNull && return missing

    v = Ref{Int64}()
    err = polars_value_time_get(value, v)
    polars_error(err)
    # polars' `Time` is always nanoseconds since midnight (it carries no TimeUnit, unlike
    # Datetime/Duration), and `Dates.Time` is nanosecond-resolution too, so this is exact.
    return Dates.Time(Dates.Nanosecond(v[]))
end
