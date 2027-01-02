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
load_value(value::Value) = polars_value_type(value) == PolarsValueTypeNull ? missing : _load_value(value)
load_value(::Value{Missing}) = missing # the Null dtype, e.g. of a struct field

# `_load_value` is for a value that isn't null. One that is can't be read, whatever its type.
_load_value(value::Value{T}) where {T <: PhysicalDType} = _value_getter(T)(value)

_load_value(value::Value{Float16}) = Float16(polars_value_get_f32(value))
function _load_value(value::Value{T}) where {T <: Union{Int128, UInt128, Decimal}}
    x = polars_value_get_int128(value)
    return reinterpret(T, ((x.high % Int128) << 64) | x.low)
end

_load_value(value::Value{String}) = String(_written_bytes((user, callback) -> polars_value_string_get(value, user, callback)))

_load_value(value::Value{Vector{UInt8}}) = _written_bytes((user, callback) -> polars_value_binary_get(value, user, callback))

"""List and Array elements materialize as a plain `Vector` (see `parse_format`'s `+l`/`+L` arm in
arrow/schema.jl for why -- consistent with Struct elements
materializing as a plain `NamedTuple`, not a `Series`, just below). `polars_value_list_get`
still returns a genuine one-off `polars_series_t` per element (this is the per-row fallback
path -- the bulk `collect` path never reaches here), immediately `collect`ed into the `Vector`
this returns."""
_load_value(value::Value{V}) where {V <: Vector} = collect(Series(polars_value_list_get(value)))

"""The value of a Map is a series of its entries."""
_load_value(value::Value{D}) where {D <: Dict} = D(key => x for (key, x) in collect(Series(polars_value_list_get(value))))

function _load_value(value::Value{NT}) where {NT <: NamedTuple}
    field_values = map(enumerate(fieldtypes(NT))) do (i, T)
        load_value(Value{nomissing(T)}(polars_value_struct_get(value, i - 1), value))
    end

    return NT(field_values)
end

_load_value(value::Value{T}) where {T <: Dates.Period} = _period(value, polars_value_duration_get(value))

"""`n` times the unit of the type of `value`."""
function _period(value::Value, n)
    unit = polars_value_time_unit(value)
    unit == API.PolarsTimeUnitNanosecond && return Dates.Nanosecond(n)
    unit == API.PolarsTimeUnitMicrosecond && return Dates.Microsecond(n)
    unit == API.PolarsTimeUnitMillisecond && return Dates.Millisecond(n)
    error("invalid time unit")
end

"""
The `DateTime` that is `p` after 1970-01-01, rounded down to a whole millisecond. `DateTime + p`
rounds to the nearest one, which can land in the next day, or year.
"""
function _since_epoch(p::P) where {P <: Union{Dates.Nanosecond, Dates.Microsecond, Dates.Millisecond}}
    per_ms = Dates.value(convert(P, Dates.Millisecond(1)))
    return DateTime(Dates.UTM(Dates.UNIXEPOCH + fld(Dates.value(p), per_ms)))
end

_load_value(value::Value{Dates.DateTime}) = _since_epoch(_period(value, polars_value_datetime_get(value)))

_load_value(value::Value{Date}) = Date(1970, 01, 01) + Dates.Day(polars_value_date_get(value))

function _load_value(value::Value{Dates.Time})
    # polars' `Time` is always nanoseconds since midnight (it carries no TimeUnit, unlike
    # Datetime/Duration), and `Dates.Time` is nanosecond-resolution too, so this is exact.
    return Dates.Time(Dates.Nanosecond(polars_value_time_get(value)))
end
