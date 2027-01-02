use super::ranges::read_week_mask;
use polars_defs::time::date_diff::DateDiffUnit;
use polars_plan::dsl::functions::date_diff;

use super::*;

expr_fn!(polars_expr_dt_month_start(a: Expr) => a.dt().month_start());
expr_fn!(polars_expr_dt_month_end(a: Expr) => a.dt().month_end());
expr_fn!(polars_expr_dt_days_in_month(a: Expr) => a.dt().days_in_month());
expr_fn!(polars_expr_dt_year(a: Expr) => a.dt().year());
expr_fn!(polars_expr_dt_month(a: Expr) => a.dt().month());
expr_fn!(polars_expr_dt_day(a: Expr) => a.dt().day());
expr_fn!(polars_expr_dt_hour(a: Expr) => a.dt().hour());
expr_fn!(polars_expr_dt_minute(a: Expr) => a.dt().minute());
expr_fn!(polars_expr_dt_second(a: Expr) => a.dt().second());
expr_fn!(polars_expr_dt_weekday(a: Expr) => a.dt().weekday());
expr_fn!(polars_expr_dt_ordinal_day(a: Expr) => a.dt().ordinal_day());
expr_fn!(polars_expr_dt_week(a: Expr) => a.dt().week());
expr_fn!(polars_expr_dt_quarter(a: Expr) => a.dt().quarter());
expr_fn!(polars_expr_dt_millisecond(a: Expr) => a.dt().millisecond());
expr_fn!(polars_expr_dt_microsecond(a: Expr) => a.dt().microsecond());
expr_fn!(polars_expr_dt_nanosecond(a: Expr) => a.dt().nanosecond());
// Both ungated in polars-plan (no `#[cfg]`) -- unlike the `total_*` family below, no
// `dtype-duration` feature is needed for these two.
expr_fn!(polars_expr_dt_date(a: Expr) => a.dt().date());
expr_fn!(polars_expr_dt_time(a: Expr) => a.dt().time());
expr_fn!(polars_expr_dt_iso_year(a: Expr) => a.dt().iso_year());
expr_fn!(polars_expr_dt_is_leap_year(a: Expr) => a.dt().is_leap_year());
expr_fn!(polars_expr_dt_century(a: Expr) => a.dt().century());
expr_fn!(polars_expr_dt_millennium(a: Expr) => a.dt().millennium());
// Gated `#[cfg(feature = "timezones")]` in polars-plan, not by anything of ours -- `timezones` is
// already active (`c-polars/Cargo.toml`), same as `convert_time_zone`/`replace_time_zone` below.
expr_fn!(polars_expr_dt_base_utc_offset(a: Expr) => a.dt().base_utc_offset());
expr_fn!(polars_expr_dt_dst_offset(a: Expr) => a.dt().dst_offset());

expr_fn!(polars_expr_dt_truncate(a: Expr, b: Expr) => a.dt().truncate(b));
expr_fn!(polars_expr_dt_round(a: Expr, b: Expr) => a.dt().round(b));
expr_fn!(polars_expr_dt_offset_by(a: Expr, b: Expr) => a.dt().offset_by(b));

c_enum! {
    pub enum polars_non_existent_t => NonExistent, fn to_non_existent {
        PolarsNonExistentRaise => Raise,
        PolarsNonExistentNull => Null,
    }
}

try_expr_fn!(
    /// `convert_time_zone`: re-labels the same instant into a different (mandatory) time zone,
    /// e.g. UTC -> "America/New_York". Fails if `tz` is not a valid IANA time zone name.
    polars_expr_dt_convert_time_zone(expr: Expr, tz: *const u8, tz_len: usize) => {
        let tz = read_str(tz, tz_len)?;
        let time_zone = TimeZone::opt_try_new(Some(tz))?.ok_or("invalid time zone")?;
        expr.dt().convert_time_zone(time_zone)
    }
);

try_expr_fn!(
    /// `replace_time_zone`: attaches/strips/re-attaches a time zone label to the *same* local
    /// wall-clock values (unlike `convert_time_zone`, which preserves the instant).
    /// A null `tz` means "strip the time zone back to naive" (`time_zone = None`).
    polars_expr_dt_replace_time_zone(
        expr: Expr,
        tz: *const u8,
        tz_len: usize,
        ambiguous: Expr,
        non_existent: polars_non_existent_t,
    ) => {
        let time_zone = read_time_zone(tz, tz_len)?;
        expr.dt()
            .replace_time_zone(time_zone, ambiguous, non_existent.to_non_existent())
    }
);

try_expr_fn!(
    /// Fallible since `polars_time_unit_t` mirrors a Julia-side `@cenum` and must reject an
    /// out-of-range value rather than let `to_time_unit` panic across the FFI boundary.
    polars_expr_dt_timestamp(expr: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        expr.dt().timestamp(unit)
    }
);

try_expr_fn!(
    /// Changes the underlying `TimeUnit` and rescales the data accordingly (e.g. `:ms` -> `:ns`
    /// multiplies by 1e6). Compare [`polars_expr_dt_with_time_unit`], which relabels without rescaling.
    /// Fallible for the same reason as [`polars_expr_dt_timestamp`] above.
    polars_expr_dt_cast_time_unit(expr: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        expr.dt().cast_time_unit(unit)
    }
);

try_expr_fn!(
    /// Combines a Date/Datetime `expr` with a Time `time`, producing a new Datetime at the given
    /// `TimeUnit`. Fallible for the same reason as [`polars_expr_dt_timestamp`] above.
    polars_expr_dt_combine(expr: Expr, time: Expr, unit: polars_time_unit_t) => {
        let unit = unit.to_time_unit()?;
        expr.dt().combine(time, unit)
    }
);

expr_fn!(
    /// Replaces the named date/time components of a Date/Datetime `expr` with the values from the
    /// given expressions (each may be a full column expression, not just a scalar). `ambiguous`
    /// controls how a resulting local time that occurs twice (e.g. a DST fall-back) is resolved --
    /// same string values as `polars_expr_dt_replace_time_zone`'s `ambiguous` parameter. Infallible:
    /// unlike `combine`/`cast_time_unit`/`with_time_unit` above, every argument here is already an
    /// `Expr`, with no C-enum conversion that could reject an out-of-range value.
    polars_expr_dt_replace(
        expr: Expr,
        year: Expr,
        month: Expr,
        day: Expr,
        hour: Expr,
        minute: Expr,
        second: Expr,
        microsecond: Expr,
        ambiguous: Expr,
    ) => {
        expr.dt().replace(
            year,
            month,
            day,
            hour,
            minute,
            second,
            microsecond,
            ambiguous,
        )
    }
);

try_expr_fn!(polars_expr_dt_strftime(expr: Expr, format: *const u8, len: usize) => {
    let format = read_str(format, len)?;
    expr.dt().strftime(format)
});

expr_fn!(polars_expr_dt_total_days(a: Expr, fractional: bool) => a.dt().total_days(fractional));
expr_fn!(polars_expr_dt_total_hours(a: Expr, fractional: bool) => a.dt().total_hours(fractional));
expr_fn!(polars_expr_dt_total_minutes(a: Expr, fractional: bool) => a.dt().total_minutes(fractional));
expr_fn!(polars_expr_dt_total_seconds(a: Expr, fractional: bool) => a.dt().total_seconds(fractional));
expr_fn!(polars_expr_dt_total_milliseconds(a: Expr, fractional: bool) => a.dt().total_milliseconds(fractional));
expr_fn!(polars_expr_dt_total_microseconds(a: Expr, fractional: bool) => a.dt().total_microseconds(fractional));
expr_fn!(polars_expr_dt_total_nanoseconds(a: Expr, fractional: bool) => a.dt().total_nanoseconds(fractional));

c_enum! {
    pub enum polars_roll_t => Roll, fn to_roll {
        PolarsRollForward => Forward,
        PolarsRollBackward => Backward,
        PolarsRollRaise => Raise,
    }
}

try_expr_fn!(polars_expr_dt_add_business_days(
    expr: Expr,
    n: Expr,
    week_mask: *const bool,
    holidays: Expr,
    roll: polars_roll_t,
) => {
    expr.dt().add_business_days(n, read_week_mask(week_mask), holidays, roll.to_roll())
});

try_expr_fn!(polars_expr_dt_is_business_day(
    expr: Expr,
    week_mask: *const bool,
    holidays: Expr,
) => {
    expr.dt().is_business_day(read_week_mask(week_mask), holidays)
});

c_enum! {
    pub enum polars_date_diff_unit_t => DateDiffUnit, fn to_date_diff_unit {
        PolarsDateDiffUnitYear => Year,
        PolarsDateDiffUnitQuarter => Quarter,
        PolarsDateDiffUnitMonth => Month,
        PolarsDateDiffUnitWeek => Week,
        PolarsDateDiffUnitDay => Day,
        PolarsDateDiffUnitHour => Hour,
        PolarsDateDiffUnitMinute => Minute,
        PolarsDateDiffUnitSecond => Second,
        PolarsDateDiffUnitMillisecond => Millisecond,
        PolarsDateDiffUnitMicrosecond => Microsecond,
        PolarsDateDiffUnitNanosecond => Nanosecond,
    }
}

expr_fn!(polars_expr_date_diff(start: Expr, end: Expr, unit: polars_date_diff_unit_t) => {
    date_diff(start, end, unit.to_date_diff_unit())
});
