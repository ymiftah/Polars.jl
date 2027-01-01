use polars_plan::dsl::functions::{
    business_day_count, date_range, date_ranges, datetime_range, datetime_ranges, duration,
    int_range, int_ranges, linear_space, linear_spaces, time_range, time_ranges, DatetimeArgs,
    DurationArgs,
};

use super::*;

try_expr_fn!(
    /// Component-wise `Datetime` constructor (`pl.datetime`). `ambiguous` controls how a DST
    /// fall-back local time resolves; passed through as a string-literal expression, matching
    /// upstream's own `DatetimeArgs::ambiguous: Expr` field.
    polars_expr_datetime(
        year: Expr,
        month: Expr,
        day: Expr,
        hour: Expr,
        minute: Expr,
        second: Expr,
        microsecond: Expr,
        time_unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
        ambiguous: *const u8,
        ambiguous_len: usize,
    ) => {
        let time_unit = time_unit.to_time_unit()?;
        let time_zone = read_time_zone(tz, tz_len)?;
        let ambiguous = read_str(ambiguous, ambiguous_len)?;
        let args = DatetimeArgs {
            year,
            month,
            day,
            hour,
            minute,
            second,
            microsecond,
            time_unit,
            time_zone,
            ambiguous: ambiguous.to_string().lit(),
        };
        datetime(args)
    }
);

try_expr_fn!(
    /// As `polars_expr_datetime`, with an expression for `ambiguous`.
    polars_expr_datetime_with_ambiguous(
        year: Expr,
        month: Expr,
        day: Expr,
        hour: Expr,
        minute: Expr,
        second: Expr,
        microsecond: Expr,
        time_unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
        ambiguous: Expr,
    ) => {
        let time_unit = time_unit.to_time_unit()?;
        let time_zone = read_time_zone(tz, tz_len)?;
        let args = DatetimeArgs {
            year,
            month,
            day,
            hour,
            minute,
            second,
            microsecond,
            time_unit,
            time_zone,
            ambiguous,
        };
        datetime(args)
    }
);

try_expr_fn!(
    /// Component-wise `Duration` constructor (`pl.duration`).
    polars_expr_duration(
        weeks: Expr,
        days: Expr,
        hours: Expr,
        minutes: Expr,
        seconds: Expr,
        milliseconds: Expr,
        microseconds: Expr,
        nanoseconds: Expr,
        time_unit: polars_time_unit_t,
    ) => {
        let time_unit = time_unit.to_time_unit()?;
        let args = DurationArgs {
            weeks,
            days,
            hours,
            minutes,
            seconds,
            milliseconds,
            microseconds,
            nanoseconds,
            time_unit,
        };
        duration(args)
    }
);

try_expr_fn!(
    /// Generates a sequence of integers from `start` to `end` (exclusive), spaced `step` apart, typed
    /// `dtype`. `pl.int_range`.
    polars_expr_int_range(start: Expr, end: Expr, step: i64, dtype: polars_value_type_t) => {
        let dtype = dtype.to_dtype()?;
        int_range(start, end, step, dtype)
    }
);

try_expr_fn!(
    /// Generates a `Date` column from `start` to `end`, spaced `interval` apart (a duration-literal
    /// string, e.g. `"1d"`). `closed_window` controls which end(s) of the range are inclusive.
    /// `pl.date_range`, scoped to the `start`/`end`/`interval` argument combination (no
    /// `num_samples`).
    polars_expr_date_range(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed_window: polars_closed_window_t,
    ) => {
        let interval = read_duration(interval, interval_len)?;
        date_range(
            Some(start),
            Some(end),
            Some(interval),
            None,
            closed_window.to_closed_window(),
        )?
    }
);

try_expr_fn!(
    /// Generates a `Datetime` column from `start` to `end`, spaced `interval` apart, at resolution
    /// `time_unit` and (optionally) time zone `tz`/`tz_len` (empty = naive). `pl.datetime_range`,
    /// scoped the same way as [`polars_expr_date_range`].
    polars_expr_datetime_range(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed_window: polars_closed_window_t,
        time_unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
    ) => {
        let interval = read_duration(interval, interval_len)?;
        let unit = time_unit.to_time_unit()?;
        let time_zone = read_time_zone(tz, tz_len)?;
        datetime_range(
            Some(start),
            Some(end),
            Some(interval),
            None,
            closed_window.to_closed_window(),
            Some(unit),
            time_zone,
        )?
    }
);

try_expr_fn!(
    /// Generates a `Time` column from `start` to `end`, spaced `interval` apart. `pl.time_range`.
    /// Unlike `date_range`/`datetime_range`, upstream's `time_range` takes `start`/`end` directly
    /// (not `Option`) and is infallible once `interval` itself parses.
    polars_expr_time_range(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed_window: polars_closed_window_t,
    ) => {
        let interval = read_duration(interval, interval_len)?;
        time_range(start, end, interval, closed_window.to_closed_window())
    }
);

try_expr_fn!(
    /// A list of the integers from `start` to `end` (exclusive) for each row. `pl.int_ranges`.
    polars_expr_int_ranges(start: Expr, end: Expr, step: Expr, dtype: polars_value_type_t) => {
        int_ranges(start, end, step, dtype.to_dtype()?)
    }
);

/// The 7 days of a week from Monday on, `true` for the business days. Read as `u8`, see `read_bool_mask`.
pub(super) unsafe fn read_week_mask(week_mask: *const bool) -> [bool; 7] {
    let days = std::slice::from_raw_parts(week_mask.cast::<u8>(), 7);
    std::array::from_fn(|day| days[day] != 0)
}

try_expr_fn!(
    /// `week_mask` has 7 values. `holidays` is a list of dates. `pl.business_day_count`.
    polars_expr_business_day_count(
        start: Expr,
        end: Expr,
        week_mask: *const bool,
        holidays: Expr,
    ) => {
        business_day_count(start, end, read_week_mask(week_mask), holidays)
    }
);

expr_fn!(polars_expr_linear_space(
    start: Expr,
    end: Expr,
    num_samples: Expr,
    closed: polars_closed_interval_t,
) => {
    linear_space(start, end, num_samples, closed.to_closed_interval())
});

try_expr_fn!(polars_expr_linear_spaces(
    start: Expr,
    end: Expr,
    num_samples: Expr,
    closed: polars_closed_interval_t,
    as_array: bool,
) => {
    linear_spaces(start, end, num_samples, closed.to_closed_interval(), as_array)?
});

try_expr_fn!(
    /// As `polars_expr_date_range`, with a list of dates for each row.
    polars_expr_date_ranges(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed: polars_closed_window_t,
    ) => {
        let interval = read_duration(interval, interval_len)?;
        date_ranges(Some(start), Some(end), Some(interval), None, closed.to_closed_window())?
    }
);

macro_rules! gen_datetime_range {
    ($(#[$doc:meta])* $n:ident, $f:path) => {
        try_expr_fn!(
            $(#[$doc])*
            $n(
                start: Expr,
                end: Expr,
                interval: *const u8,
                interval_len: usize,
                closed: polars_closed_window_t,
                time_unit: polars_time_unit_t,
                tz: *const u8,
                tz_len: usize,
            ) => {
                let unit = match time_unit {
                    polars_time_unit_t::PolarsTimeUnitInvalid => None,
                    unit => Some(unit.to_time_unit()?),
                };
                $f(
                    Some(start),
                    Some(end),
                    Some(read_duration(interval, interval_len)?),
                    None,
                    closed.to_closed_window(),
                    unit,
                    read_time_zone(tz, tz_len)?,
                )?
            }
        );
    };
}

gen_datetime_range!(
    /// As `polars_expr_datetime_range`, but with `PolarsTimeUnitInvalid`, the unit is that of `start` and `end`.
    polars_expr_datetime_range_in_unit,
    datetime_range
);
gen_datetime_range!(
    /// As `polars_expr_datetime_range_in_unit`, with a list of datetimes for each row.
    polars_expr_datetime_ranges,
    datetime_ranges
);

try_expr_fn!(
    /// A list of times for each row, from `start` to `end`.
    polars_expr_time_ranges(
        start: Expr,
        end: Expr,
        interval: *const u8,
        interval_len: usize,
        closed: polars_closed_window_t,
    ) => {
        let interval = read_duration(interval, interval_len)?;
        time_ranges(start, end, interval, closed.to_closed_window())
    }
);
