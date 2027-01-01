module PolarsTimeZonesExt

using Polars, TimeZones, Dates
using Polars: Durations

# What columns with a time zone are read as, see src/arrow/schema.jl.
Polars._zoned_type(::Nothing, ::AbstractString) = ZonedDateTime

"""The name of `zone` for polars, which doesn't know zones that are just an offset, such as `tz"UTC+01:00"`.
A column of these is in UTC, as in py-polars."""
function _zone_name(zone)
    name = String(TimeZones.name(zone))
    # Not a plain call: where the type of a column isn't known, Julia would compile with it all that it may do, which
    # includes building the database of TimeZones.jl.
    return invokelatest(istimezone, name, TimeZones.Class(:STANDARD) | TimeZones.Class(:LEGACY)) ? name : "UTC"
end

# Same reason as `Polars.WireDateTime`: Arrow.jl would send milliseconds. The zone is part of the type of a column, but
# not of that of a `ZonedDateTime`. As in Python, a column is in the zone of its first value, and in UTC without one.
const WireZonedDateTime = Durations.ZonedTimestamp{Dates.Microsecond}
_wirezoned(x::ZonedDateTime) = Durations.ZonedTimestamp{Dates.Microsecond, Symbol(_zone_name(timezone(x)))}
Polars._wirenonmissing(::Type{W}, x::ZonedDateTime) where {W <: WireZonedDateTime} =
    W(Polars.WireDateTime(DateTime(x, UTC)), Dates.UTC)

function Polars._wirecolumn(v::AbstractVector{T}) where {T <: Union{Missing, ZonedDateTime}}
    # One read per element, since `v` may be a `Series`.
    values = v isa Vector ? v : collect(v)
    T === Union{} && return Missing[] # a subtype of everything
    T === Missing && return values
    i = findfirst(!ismissing, values)
    W = i === nothing ? Durations.ZonedTimestamp{Dates.Microsecond, :UTC} : _wirezoned(values[i])
    Missing <: T && (W = Union{Missing, W})
    return W[Polars._wirevalue(W, x) for x in values]
end
# In lists and structs.
Polars._wiretype(::Type{ZonedDateTime}, ::Tuple) = Any
Polars._wiretypeof(x::ZonedDateTime) = _wirezoned(x)
Polars._commontype(::Type{A}, ::Type{B}) where {A <: WireZonedDateTime, B <: WireZonedDateTime} = A === Union{} ? B : A

# The instant, as for a `DateTime`, in the zone of `z`.
Base.convert(::Type{Polars.Expr}, z::ZonedDateTime) = Polars.cast_datetime(
    convert(Polars.Expr, Dates.value(Dates.Microsecond(DateTime(z, UTC) - DateTime(1970))));
    time_unit = :us, time_zone = _zone_name(timezone(z)), strict = false
)

# For `map_batches` and `map_elements`. The zone is part of a column's type in polars.
Polars._empty_nullable_series(::Type{ZonedDateTime}, name, option) = throw(
    ArgumentError(
        "`$option = ZonedDateTime` doesn't say which time zone the column has." * (
            option == "return_type" ?
                " Leave `return_type` out, and polars finds it by calling the function on made-up data." : ""
        )
    )
)
function Polars._result_ptr(values::Vector{T}) where {T <: Union{Missing, ZonedDateTime}}
    # Without a value there is no zone, and Arrow.jl would pick UTC. Nulls fit any column.
    all(ismissing, values) && return Polars._result_ptr(Series("result", fill(missing, length(values))))
    return Polars._result_ptr(Series("result", values))
end

function Polars._load_value(value::Polars.Value{ZonedDateTime})
    naive_utc = Polars._since_epoch(Polars._period(value, Polars.polars_value_datetime_get(value)))

    # `polars_value_time_zone` returns a pointer into `value`'s Rust-owned memory; `unsafe_string`
    # is itself an allocating call (a GC point), so the whole borrow must stay inside one
    # `GC.@preserve value` block -- otherwise `value` could be finalized (destroying the Rust-side
    # data the pointer refers to) between the ccall and `unsafe_string` reading through it.
    tz = GC.@preserve value begin
        tz_ptr = Ref{Ptr{UInt8}}()
        tz_len = Polars.polars_value_time_zone(value, tz_ptr)
        tz_len == 0 && error("expected a timezone-aware datetime value, got a naive one")
        unsafe_string(tz_ptr[], tz_len)
    end

    utc = ZonedDateTime(naive_utc, tz"UTC")
    # By default `TimeZone` rejects the names that are links to another zone, such as "US/Eastern" or
    # "Europe/Amsterdam". polars accepts them.
    return astimezone(utc, TimeZone(tz, TimeZones.Class(:ALL)))
end

Polars.PrecompileTools.@compile_workload begin
    Polars._extension_workload()
    collect(DataFrame((; z = [ZonedDateTime(2024, 1, 1, tz"UTC"), missing]))["z"])
end

end # module
