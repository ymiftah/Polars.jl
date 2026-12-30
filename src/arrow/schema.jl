# https://arrow.apache.org/docs/format/CDataInterface.html#
# https://arrow.apache.org/docs/format/Columnar.html#format-columnar

using .API:
    ArrowSchema as CArrowSchema,
    ArrowArray as CArrowArray

"""
    _tz_aware_datetime_type(tz::AbstractString)

Extension hook: determines the Julia element type for a timezone-aware `Datetime` column.
Errors by default, since materializing a genuinely timezone-aware value needs
`TimeZones.ZonedDateTime`, which this package does not depend on directly. Loading `TimeZones.jl`
(`using TimeZones`) activates this package's `PolarsTimeZonesExt` extension, which adds the
first-ever method for `_resolve_tz_aware_datetime_type` and makes this function return
`TimeZones.ZonedDateTime` instead of erroring.

!!! note
    This delegates to `_resolve_tz_aware_datetime_type` (declared with zero methods, just below)
    rather than being overridden directly, because Julia forbids an extension from *redefining*
    an existing same-signature method during precompilation ("Method overwriting is not permitted
    during Module precompilation") -- only adding a genuinely new method is allowed there. Leaving
    the extension point as a zero-method stub sidesteps that restriction entirely.
"""
function _tz_aware_datetime_type(tz::AbstractString)
    try
        return _resolve_tz_aware_datetime_type(tz)
    catch e
        if e isa MethodError && e.f === _resolve_tz_aware_datetime_type
            error(
                "column has timezone \"$tz\" -- load TimeZones.jl (`using TimeZones`) to read " *
                    "timezone-aware Datetime columns"
            )
        end
        rethrow()
    end
end

"""Zero-method extension point -- see `_tz_aware_datetime_type`'s docstring."""
function _resolve_tz_aware_datetime_type end

_children(schema::CArrowSchema) = [unsafe_load(unsafe_load(schema.children, i)) for i in 1:schema.n_children]

"""
The type of the values of a Decimal column, whose format is "d:precision,scale": they are stored as the
128-bit integers that a `Decimal` with this storage holds.
"""
function _decimal_type(fmt::String)
    precision, scale = parse.(Int, split(fmt[3:end], ','))
    return Decimal{precision, scale, Int128}
end

"""The name of a field. A string of C ends at a NUL, so libpolars sends a U+10FFFF for one."""
function _name(schema)
    name = unsafe_string(schema.name)
    return '\U10ffff' in name ? replace(name, '\U10ffff' => '\0') : name
end
"""The `Symbol` for the name of a column. Those of Julia can't contain a NUL, so that a U+10FFFF stands for it."""
_symbol(name::String) = Symbol('\0' in name ? replace(name, '\0' => '\U10ffff') : name)

function parse_format(schema)
    # Dictionary-encoded fields (e.g. low-cardinality strings) carry their
    # logical type in the referenced dictionary schema, not in `format`
    # (which only describes the physical index type).
    if schema.dictionary != C_NULL
        return parse_format(unsafe_load(schema.dictionary))
    end

    fmt = unsafe_string(schema.format)

    fmt == "n" && return Missing
    fmt == "b" && return MaybeMissing{Bool}
    fmt == "c" && return MaybeMissing{Int8}
    fmt == "C" && return MaybeMissing{UInt8}
    fmt == "s" && return MaybeMissing{Int16}
    fmt == "S" && return MaybeMissing{UInt16}
    fmt == "i" && return MaybeMissing{Int32}
    fmt == "I" && return MaybeMissing{UInt32}
    fmt == "l" && return MaybeMissing{Int64}
    fmt == "L" && return MaybeMissing{UInt64}
    fmt == "_pli128" && return MaybeMissing{Int128} # these two are polars' own, not Arrow's
    fmt == "_plu128" && return MaybeMissing{UInt128}
    fmt == "e" && return MaybeMissing{Float16}
    fmt == "f" && return MaybeMissing{Float32}
    fmt == "g" && return MaybeMissing{Float64}
    fmt == "U" && return MaybeMissing{String}
    fmt == "u" && return MaybeMissing{String}
    fmt == "vu" && return MaybeMissing{String}
    fmt == "z" && return MaybeMissing{Vector{UInt8}}
    fmt == "Z" && return MaybeMissing{Vector{UInt8}}
    fmt == "vz" && return MaybeMissing{Vector{UInt8}}
    startswith(fmt, "d:") && return MaybeMissing{_decimal_type(fmt)}

    # All three resolutions collapse to the same real `Dates.DateTime` -- there's no
    # resolution-tagged DateTime type in the stdlib, and the actual resolution is re-derived at
    # runtime from the live polars value in `load_value` regardless (see series.jl/value.jl).
    #
    # The Arrow C Data Interface timestamp format is "tsX:tz" -- an empty suffix means naive, a
    # non-empty suffix is an IANA time zone name. A naive suffix maps straight to `DateTime`; a
    # non-empty one routes through `_tz_aware_datetime_type`, which errors by default (see above)
    # and is overridden by the TimeZones.jl package extension to return `ZonedDateTime`.
    for prefix in ("tsn:", "tsu:", "tsm:")
        if startswith(fmt, prefix)
            tz = fmt[(length(prefix) + 1):end]
            T = isempty(tz) ? Dates.DateTime : _tz_aware_datetime_type(tz)
            return MaybeMissing{T}
        end
    end

    fmt == "tdD" && return MaybeMissing{Date}

    # Arrow spells time-of-day as time32 ("tts"/"ttm") or time64 ("ttu"/"ttn"). All four collapse
    # to `Dates.Time`, which is itself nanosecond-resolution; polars only ever produces "ttn"
    # (its `Time` is always nanoseconds since midnight), but accept the narrower encodings too.
    fmt in ("tts", "ttm", "ttu", "ttn") && return MaybeMissing{Dates.Time}

    # Unlike Datetime, the stdlib's Period subtypes are themselves genuinely resolution-specific
    # real types, so these use them directly instead of a custom wrapper.
    fmt == "tDm" && return MaybeMissing{Dates.Millisecond}
    fmt == "tDu" && return MaybeMissing{Dates.Microsecond}
    fmt == "tDn" && return MaybeMissing{Dates.Nanosecond}

    if fmt == "+s" # Struct type
        names_types = map(_children(schema)) do schema
            (
                _symbol(_name(schema)),
                parse_format(schema),
            )
        end
        names = Tuple(first.(names_types))
        types = Tuple{last.(names_types)...}
        return MaybeMissing{NamedTuple{names, types}}
    end

    # List and Array columns materialize as plain nested `Vector`s (not `Series`) -- see `_read_nested`
    # in arrow/read.jl for the bulk reader and its docstring for why this is the right contract
    # (consistent with Struct materializing as a plain `NamedTuple` just above, not a `Series`).
    if fmt in ("+l", "+L") || startswith(fmt, "+w:")
        schema.n_children == 1 || error(
            "malformed Arrow List schema: expected exactly 1 child, got $(schema.n_children)"
        )
        children = unsafe_load(schema.children) |> unsafe_load
        T = parse_format(children)
        return MaybeMissing{Vector{T}}
    end

    error("unknown schema format $fmt")
end

"""
    Internal API

Returns `(name, T, fmt)`: `T` is the same fully-resolved Julia element type `parse_format` always
computed; `fmt` is the raw top-level Arrow format string (`""` for a dictionary-encoded column --
`read.jl`'s `_dispatch_read` treats this as its "unsupported, fall back" sentinel) -- cheap to
carry alongside `T` since `schema.format` is already being read here, and lets `Series` cache it
at construction time so `read_series` doesn't need to re-fetch and re-parse the schema on every
`collect`.

!!! warning
    The schema should not be used afterwards.
"""
function load_series_schema(schema::CArrowSchema)
    # `finally`, not a release after the parse: `parse_format` throws for a column type this
    # package cannot represent (such as a tz-aware Datetime without TimeZones.jl), and the Rust-allocated schema must be released on that path too.
    try
        fmt = schema.dictionary != C_NULL ? "" : unsafe_string(schema.format)
        return (_name(schema), parse_format(schema), fmt)
    finally
        _release_imported_schema(schema)
    end
end

"""
    _release_imported_schema(schema::CArrowSchema)

Releases a schema Rust exported to us (`polars_*_schema`), by its own release callback. Every
reader of such a schema calls this from a `finally`, so a throw while parsing it cannot leak it.
"""
function _release_imported_schema(schema::CArrowSchema)
    schema_ref = Ref(schema)
    GC.@preserve schema_ref _release_or_throw(schema.release, Base.unsafe_convert(Ptr{CArrowSchema}, schema_ref))
    return nothing
end

"""
The Julia element type of a column, `Any` for one whose values cannot be read into Julia, such as a
Datetime with a time zone without TimeZones.jl: such a column must not get in the way of the others, nor of its own name. Reading it still
throws `parse_format`'s explanation.
"""
function _column_type(schema::CArrowSchema)
    return try
        parse_format(schema)
    catch e
        e isa ErrorException || rethrow()
        Any
    end
end

"""
    load_dataframe_schema(schema::CArrowSchema)::Tuple{Vector{String}, Vector{Type}}

The names and types of the columns. Not a `Tables.Schema`, which has them as type parameters: Julia would
compile whatever takes one anew for every table with other columns.

!!! warning
    The schema should not be used afterwards as it is freed within
    the function
"""
function load_dataframe_schema(schema::CArrowSchema)
    # Real errors rather than `@assert`s: these validate data that just crossed the FFI boundary
    # (the one place a silently-disabled check would turn a malformed schema into a segfault),
    # not an invariant this package establishes itself.
    # Released in `finally` so that every error below (including `parse_format`'s) releases it too.
    try
        fmt = unsafe_string(schema.format)
        fmt == "+s" || error("invalid polars schema: expected a struct format \"+s\", got \"$fmt\"")

        name = unsafe_string(schema.name)
        name == "polars.dataframe" ||
            error("invalid polars schema: expected the name \"polars.dataframe\", got \"$name\"")

        columns = _children(schema)
        return String[_name(c) for c in columns], Type[_column_type(c) for c in columns]
    finally
        _release_imported_schema(schema)
    end
end

"""
    _release_or_throw(release::Ptr{Cvoid}, structptr::Ptr)

Calls the Arrow C Data Interface release callback `release` on `structptr`, or throws if
`release` is already `C_NULL`. Per the spec, consumers SHOULD check for a released structure
before touching it; without this, a structure released twice would invoke a dangling function
pointer -- a segfault, not a catchable Julia error.
"""
function _release_or_throw(release::Ptr{Cvoid}, structptr::Ptr)
    release == C_NULL && error("Arrow C Data Interface structure was already released")
    @ccall $(release)(structptr::Ptr{Cvoid})::Cvoid
    return nothing
end
