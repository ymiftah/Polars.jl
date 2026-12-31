module Dt
    using ..Polars: @wrap_simple_ops, @wrap_expr_method, @curry, API, Expr, ExprLike, OptionName, _column_or_value, _duration_string, _holidays, _week_mask,
        _WEEK_MASK, cast, floor_div
    using Dates: Date, Period, CompoundPeriod

    @wrap_simple_ops begin
        gen_impl_expr_dt!(polars_expr_dt_year, DateLikeNameSpace::year, "Extracts the year component of each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_month, DateLikeNameSpace::month, "Extracts the month component (1-12) of each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_day, DateLikeNameSpace::day, "Extracts the day-of-month component (1-31) of each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_hour, DateLikeNameSpace::hour, "Extracts the hour component (0-23) of each Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_minute, DateLikeNameSpace::minute, "Extracts the minute component (0-59) of each Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_weekday, DateLikeNameSpace::weekday, "Day of the week for each Date/Datetime value in `expr`: `1` (Monday) through `7` (Sunday), ISO 8601 numbering.")
        gen_impl_expr_dt!(polars_expr_dt_ordinal_day, DateLikeNameSpace::ordinal_day, "Day of the year (1-366) for each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_week, DateLikeNameSpace::week, "ISO week number (1-53) for each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_quarter, DateLikeNameSpace::quarter, "Quarter of the year (1-4) for each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_millisecond, DateLikeNameSpace::millisecond, "Extracts the millisecond component (0-999, the sub-second part) of each Datetime/Time value in `expr`. See [`total_milliseconds`](@ref) for the Duration-typed equivalent.")
        gen_impl_expr_dt!(polars_expr_dt_microsecond, DateLikeNameSpace::microsecond, "Extracts the microsecond component (0-999999, the sub-second part) of each Datetime/Time value in `expr`. See [`total_microseconds`](@ref) for the Duration-typed equivalent.")
        gen_impl_expr_dt!(polars_expr_dt_nanosecond, DateLikeNameSpace::nanosecond, "Extracts the nanosecond component (0-999999999, the sub-second part) of each Datetime/Time value in `expr`. See [`total_nanoseconds`](@ref) for the Duration-typed equivalent.")
        gen_impl_expr_dt!(polars_expr_dt_date, DateLikeNameSpace::date, "Extracts the `Date` component of each Datetime value in `expr` (drops the time-of-day).")
        gen_impl_expr_dt!(polars_expr_dt_time, DateLikeNameSpace::time, "Extracts the `Dates.Time` component of each Datetime value in `expr` (drops the date).")
        gen_impl_expr_dt!(polars_expr_dt_datetime, DateLikeNameSpace::datetime, "Returns the local (wall-clock) `DateTime` value of each value in `expr`, stripping any time zone label without changing the wall-clock value -- identical to `expr |> Dt.replace_time_zone(nothing)`, which is the preferred spelling.")
        gen_impl_expr_dt!(polars_expr_dt_iso_year, DateLikeNameSpace::iso_year, "ISO 8601 year of each Date/Datetime value in `expr` -- may differ from the calendar year for dates near a year boundary.")
        gen_impl_expr_dt!(polars_expr_dt_is_leap_year, DateLikeNameSpace::is_leap_year, "Whether the calendar year of each Date/Datetime value in `expr` is a leap year.")
        gen_impl_expr_dt!(polars_expr_dt_century, DateLikeNameSpace::century, "Century (e.g. `21` for years 2001-2100) of each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_millennium, DateLikeNameSpace::millennium, "Millennium (e.g. `3` for years 2001-3000) of each Date/Datetime value in `expr`.")
        gen_impl_expr_dt!(polars_expr_dt_month_start, DateLikeNameSpace::month_start, "Roll backward to the first day of the month. The time of day stays as it is.")
        gen_impl_expr_dt!(polars_expr_dt_month_end, DateLikeNameSpace::month_end, "Roll forward to the last day of the month. The time of day stays as it is.")
        gen_impl_expr_dt!(polars_expr_dt_days_in_month, DateLikeNameSpace::days_in_month, "Number of days in the month of each Date/Datetime value in `expr`: 28 to 31.")
        gen_impl_expr_dt!(polars_expr_dt_base_utc_offset, DateLikeNameSpace::base_utc_offset, "The base (non-DST) UTC offset of each Datetime value in `expr`, as a `Dates.Millisecond`-valued Duration. Requires a time-zone-aware Datetime; see [`replace_time_zone`](@ref).")
        gen_impl_expr_dt!(polars_expr_dt_dst_offset, DateLikeNameSpace::dst_offset, "The additional daylight-saving-time UTC offset of each Datetime value in `expr` (zero outside DST), as a `Dates.Millisecond`-valued Duration. Requires a time-zone-aware Datetime; see [`replace_time_zone`](@ref).")

        gen_impl_expr_binary_dt!(polars_expr_dt_truncate, DateLikeNameSpace::truncate, "Truncates each Date/Datetime value of `a` down to the start of the enclosing interval named by `b`, a duration string or a `Dates.Period` (e.g. `\"1h\"` or `Hour(1)` zeroes out minutes/seconds)."; curried = true)
        gen_impl_expr_binary_dt!(polars_expr_dt_round, DateLikeNameSpace::round, "Rounds each Date/Datetime value of `a` to the nearest interval named by `b`, a duration string or a `Dates.Period`, rather than always truncating down like [`truncate`](@ref)."; curried = true)
        gen_impl_expr_binary_dt!(polars_expr_dt_offset_by, DateLikeNameSpace::offset_by, "Shifts each Date/Datetime value of `a` by `b`, a (possibly signed) duration string or a `Dates.Period` (e.g. `\"+1d\"`, `\"-2h\"`, `Month(1)`)."; curried = true)
    end

    for f in (:truncate, :round, :offset_by)
        @eval $f(a::ExprLike, b::Union{Period, CompoundPeriod}) = $f(a, _duration_string(b))
    end

    """
        strftime(expr::Polars.Expr, format::String)::Polars.Expr

    Formats a Date/Datetime/Duration/Time expression using a `chrono`-style format string
    (e.g. `"%Y-%m-%d"`).
    """
    @wrap_expr_method strftime(expr::Expr, format::AbstractString) polars_expr_dt_strftime curried = true

    export strftime

    """
        to_string(expr::Polars.Expr, format::String="iso")::Polars.Expr

    Formats a Date/Datetime/Duration/Time expression using a `chrono`-style format string
    (e.g. `"%Y-%m-%d"`), or by default as in ISO 8601. The same as [`strftime`](@ref), which has no default.
    """
    to_string(expr::ExprLike, format::AbstractString = "iso") = strftime(expr, format)
    @curry to_string(format::AbstractString = "iso")

    export to_string

    """
        timestamp(expr::Polars.Expr; time_unit::Symbol=:us)::Polars.Expr

    Number of `time_unit`s (one of `:ns`, `:us` (default), `:ms`) since the Unix epoch
    (1970-01-01) for each Date/Datetime value in `expr`.
    """
    @wrap_expr_method timestamp(expr::Expr; time_unit::OptionName = :us) polars_expr_dt_timestamp curried = true
    timestamp(expr::ExprLike, time_unit::OptionName) = timestamp(expr; time_unit)
    timestamp(time_unit::OptionName) = timestamp(; time_unit)

    export timestamp

    """
        cast_time_unit(expr::Polars.Expr; time_unit::Symbol)::Polars.Expr

    Changes the underlying `time_unit` (one of `:ns`, `:us`, `:ms`) of `expr` and **rescales the
    data** accordingly (e.g. casting `:ms` to `:ns` multiplies each value by `1_000_000`). Compare
    [`with_time_unit`](@ref), which relabels without rescaling.
    """
    @wrap_expr_method cast_time_unit(expr::Expr; time_unit::OptionName) polars_expr_dt_cast_time_unit curried = true
    cast_time_unit(expr::ExprLike, time_unit::OptionName) = cast_time_unit(expr; time_unit)
    cast_time_unit(time_unit::OptionName) = cast_time_unit(; time_unit)

    export cast_time_unit

    """
        with_time_unit(expr::Polars.Expr; time_unit::Symbol)::Polars.Expr

    Relabels the underlying `time_unit` (one of `:ns`, `:us`, `:ms`) of `expr` **without touching the
    data** -- e.g. reinterpreting values already at `:ms` as if they were `:ns`, changing what they
    mean rather than converting them. Compare [`cast_time_unit`](@ref), which rescales.
    """
    @wrap_expr_method with_time_unit(expr::Expr; time_unit::OptionName) polars_expr_dt_with_time_unit curried = true
    with_time_unit(expr::ExprLike, time_unit::OptionName) = with_time_unit(expr; time_unit)
    with_time_unit(time_unit::OptionName) = with_time_unit(; time_unit)

    export with_time_unit

    """
        combine(expr::Polars.Expr, time; time_unit::Symbol=:us)::Polars.Expr

    Combines a Date/Datetime `expr` with a Time `time`, producing a new Datetime at the given
    `time_unit` (one of `:ns`, `:us` (default), `:ms`). `time` is a `Dates.Time`, or an expression or the name of
    a column with one for each row.
    """
    combine(expr::ExprLike, time; time_unit::OptionName = :us) =
        Expr(API.polars_expr_dt_combine(expr, _column_or_value(time), time_unit))
    @curry combine(time; time_unit::OptionName = :us)

    export combine

    """
        epoch(expr::Polars.Expr, time_unit::Symbol=:us)::Polars.Expr

    Number of `time_unit`s since the Unix epoch (1970-01-01) for each Date/Datetime value in
    `expr`. `time_unit` is one of `:ns`, `:us` (default), `:ms`, `:s`, or `:d` (whole days).

    For `:ns`/`:us`/`:ms` this is exactly [`timestamp`](@ref); `:s` and `:d` are derived from the
    millisecond timestamp by (floored) integer division, matching whole seconds/days since the
    epoch.
    """
    function epoch(expr::ExprLike, time_unit::OptionName = :us)
        time_unit = Symbol(time_unit)
        if time_unit in (:ns, :us, :ms)
            return timestamp(expr; time_unit)
        elseif time_unit == :s
            return floor_div(timestamp(expr; time_unit = :ms), convert(Expr, 1_000))
        elseif time_unit == :d
            days = floor_div(timestamp(expr; time_unit = :ms), convert(Expr, 1_000 * 3600 * 24))
            return cast(days, Int32)
        else
            error("unknown time_unit $time_unit, expected one of (:ns, :us, :ms, :s, :d)")
        end
    end
    @curry epoch(time_unit::OptionName)

    export epoch

    @wrap_expr_method total_days(expr::Expr; fractional::Bool = false) polars_expr_dt_total_days "Total number of whole days represented by each Duration value in `expr` (truncated toward zero). Pass `fractional=true` for the exact value as a `Float64` instead." curried = true
    export total_days

    @wrap_expr_method total_hours(expr::Expr; fractional::Bool = false) polars_expr_dt_total_hours "Total number of whole hours represented by each Duration value in `expr` (truncated toward zero). Pass `fractional=true` for the exact value as a `Float64` instead." curried = true
    export total_hours

    @wrap_expr_method total_minutes(expr::Expr; fractional::Bool = false) polars_expr_dt_total_minutes "Total number of whole minutes represented by each Duration value in `expr` (truncated toward zero). Pass `fractional=true` for the exact value as a `Float64` instead." curried = true
    export total_minutes

    """
        second(expr::Polars.Expr; fractional::Bool=false)::Polars.Expr

    Extract seconds from underlying Datetime representation: the second number from 0 to 59, or, if `fractional`,
    one with the milliseconds and smaller parts as well, as a `Float64`.
    """
    function second(expr::ExprLike; fractional::Bool = false)
        seconds = Expr(API.polars_expr_dt_second(expr))
        return fractional ? cast(seconds, Float64) + nanosecond(expr) / 1.0e9 : seconds
    end
    @curry second(; fractional::Bool = false)
    export second

    @wrap_expr_method total_seconds(expr::Expr; fractional::Bool = false) polars_expr_dt_total_seconds "Total number of whole seconds represented by each Duration value in `expr` (truncated toward zero). Pass `fractional=true` for the exact value as a `Float64` instead." curried = true
    export total_seconds

    @wrap_expr_method total_milliseconds(expr::Expr; fractional::Bool = false) polars_expr_dt_total_milliseconds "Total number of whole milliseconds represented by each Duration value in `expr` (truncated toward zero). Pass `fractional=true` for the exact value as a `Float64` instead." curried = true
    export total_milliseconds

    @wrap_expr_method total_microseconds(expr::Expr; fractional::Bool = false) polars_expr_dt_total_microseconds "Total number of whole microseconds represented by each Duration value in `expr` (truncated toward zero). Pass `fractional=true` for the exact value as a `Float64` instead." curried = true
    export total_microseconds

    @wrap_expr_method total_nanoseconds(expr::Expr; fractional::Bool = false) polars_expr_dt_total_nanoseconds "Total number of whole nanoseconds represented by each Duration value in `expr` (truncated toward zero). Pass `fractional=true` for the exact value as a `Float64` instead." curried = true
    export total_nanoseconds

    """
        convert_time_zone(expr::Polars.Expr, tz::String)::Polars.Expr

    Re-labels a Datetime expression's instant into a different IANA time zone `tz` (e.g.
    `"America/New_York"`) -- the underlying instant is unchanged, only the display/interpretation
    changes. Compare [`replace_time_zone`](@ref), which does the opposite (preserves the
    wall-clock value, changes the instant).

    !!! note
        Reading the *result* back into Julia (e.g. via `df[:col]`) needs `TimeZones.jl` loaded
        (`using TimeZones`) -- a naive read otherwise errors with an explanatory message.
    """
    @wrap_expr_method convert_time_zone(expr::Expr, tz::AbstractString) polars_expr_dt_convert_time_zone curried = true

    export convert_time_zone

    """
        replace_time_zone(expr::Polars.Expr, tz::Union{Nothing,String} = nothing;
                           ambiguous::Union{String,Polars.Expr} = "raise",
                           non_existent::OptionName = :raise)::Polars.Expr

    Attaches, strips (`tz = nothing`), or re-attaches a time zone label to the expression's
    *local wall-clock* values -- unlike [`convert_time_zone`](@ref), which preserves the instant
    and only changes the label.

    `ambiguous` controls how a local time that occurs twice (e.g. a DST fall-back) is resolved:
    one of `"raise"`, `"earliest"`, `"latest"`, `"null"`, or a column of these. `non_existent` controls
    how a local time that never occurs (e.g. a DST spring-forward gap) is resolved: `:raise` or `:null`.
    """
    @wrap_expr_method replace_time_zone(
        expr::Expr, tz::Union{Nothing, AbstractString} = nothing;
        ambiguous::Expr = "raise", non_existent::OptionName = :raise
    ) polars_expr_dt_replace_time_zone curried = true

    export replace_time_zone

    @wrap_expr_method replace(
        expr::Expr;
        year::ColumnOrValue = missing, month::ColumnOrValue = missing, day::ColumnOrValue = missing,
        hour::ColumnOrValue = missing, minute::ColumnOrValue = missing, second::ColumnOrValue = missing,
        microsecond::ColumnOrValue = missing,
        ambiguous::Expr = "raise"
    ) polars_expr_dt_replace "Replaces the given date/time components of each value in `expr` with new ones. Each of `year`/`month`/`day`/`hour`/`minute`/`second`/`microsecond` may be a number, an expression or the name of a column; the default `missing` keeps that component's existing value unchanged. `ambiguous` controls how a resulting local time that occurs twice (e.g. a DST fall-back) is resolved, same values as [`replace_time_zone`](@ref)'s `ambiguous`." curried = true
    export replace

    """
        add_business_days(expr::Polars.Expr, n; week_mask=(true, true, true, true, true, false, false),
                          holidays=Date[], roll::Symbol=:raise)::Polars.Expr

    Add a given number of business days to each Date/Datetime value of `expr`. `n` is a number, or an
    expression with one for each row, and can be negative.

    - `week_mask`: which days of the week are business days, from Monday to Sunday.
    - `holidays`: a vector of `Date`s that are no business days, or an expression with a list of them for
      each row.
    - `roll`: what to do with a value that isn't a business day itself: `:raise` an error, or go
      `:forward` to the next or `:backward` to the previous business day before adding.
    """
    function add_business_days(
            expr::ExprLike, n; week_mask = _WEEK_MASK, holidays = Date[], roll::OptionName = :raise
        )
        return Expr(API.polars_expr_dt_add_business_days(expr, _column_or_value(n), _week_mask(week_mask), _holidays(holidays), roll))
    end
    @curry add_business_days(n; week_mask = _WEEK_MASK, holidays = Date[], roll::OptionName = :raise)

    """
        is_business_day(expr::Polars.Expr; week_mask=(true, true, true, true, true, false, false),
                        holidays=Date[])::Polars.Expr

    Determine whether days are business days. `week_mask` and `holidays` are those of
    [`add_business_days`](@ref).
    """
    is_business_day(expr::ExprLike; week_mask = _WEEK_MASK, holidays = Date[]) =
        Expr(API.polars_expr_dt_is_business_day(expr, _week_mask(week_mask), _holidays(holidays)))
    @curry is_business_day(; week_mask = _WEEK_MASK, holidays = Date[])

    export add_business_days, is_business_day
end # module Dt

export Dt
