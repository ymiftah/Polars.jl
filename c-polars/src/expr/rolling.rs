use polars_compute::rolling::RollingRankMethod;
use polars_plan::dsl::functions::{rolling_corr, rolling_cov};
use polars_plan::dsl::{new_column_udf, BaseColumnUdf};
use polars_plan::prelude::FunctionOptions;

use super::*;
use crate::Failed;

/// Builds the shared fixed-window options for `rolling_mean`/`rolling_sum`/`rolling_min`/
/// `rolling_max`. `rolling_var`/`rolling_std` build their own (see below) to additionally set
/// `fn_params` for `ddof`.
fn read_rolling_options(
    window_size: usize,
    min_periods: usize,
    center: bool,
) -> RollingOptionsFixedWindow {
    RollingOptionsFixedWindow {
        window_size,
        min_samples: min_periods,
        weights: None,
        center,
        fn_params: None,
    }
}

macro_rules! gen_rolling {
    ($n:ident, $f:ident) => {
        expr_fn!($n(expr: Expr, window_size: usize, min_periods: usize, center: bool) => {
            expr.$f(read_rolling_options(window_size, min_periods, center))
        });
    };
}

gen_rolling!(polars_expr_rolling_mean, rolling_mean);
gen_rolling!(polars_expr_rolling_sum, rolling_sum);
gen_rolling!(polars_expr_rolling_min, rolling_min);
gen_rolling!(polars_expr_rolling_max, rolling_max);

macro_rules! gen_rolling_var {
    ($n:ident, $f:ident) => {
        expr_fn!($n(
            expr: Expr,
            window_size: usize,
            min_periods: usize,
            center: bool,
            ddof: u8,
        ) => {
            let mut options = read_rolling_options(window_size, min_periods, center);
            options.fn_params = Some(RollingFnParams::Var(RollingVarParams { ddof }));
            expr.$f(options)
        });
    };
}

gen_rolling_var!(polars_expr_rolling_var, rolling_var);
gen_rolling_var!(polars_expr_rolling_std, rolling_std);

gen_rolling!(polars_expr_rolling_median, rolling_median);

expr_fn!(polars_expr_rolling_quantile(
    expr: Expr,
    window_size: usize,
    min_periods: usize,
    center: bool,
    quantile: f64,
    method: polars_quantile_method_t,
) => {
    let options = read_rolling_options(window_size, min_periods, center);
    expr.rolling_quantile(method.to_quantile_method(), quantile, options)
});

/// The functions that take weights.
#[repr(C)]
#[allow(dead_code)] // the values are made in Julia
pub enum polars_rolling_function_t {
    PolarsRollingFunctionMean,
    PolarsRollingFunctionSum,
    PolarsRollingFunctionMin,
    PolarsRollingFunctionMax,
    PolarsRollingFunctionMedian,
    PolarsRollingFunctionQuantile,
    PolarsRollingFunctionStd,
    PolarsRollingFunctionVar,
}

expr_fn!(
    /// `polars_expr_rolling_mean` and the like, where the values of a window are multiplied by its `window_size` weights.
    /// `ddof` is for the standard deviation and the variance, `quantile` and `method` are for the quantile.
    polars_expr_rolling_weighted(
        expr: Expr,
        function: polars_rolling_function_t,
        window_size: usize,
        weights: *const f64,
        min_periods: usize,
        center: bool,
        ddof: u8,
        quantile: f64,
        method: polars_quantile_method_t,
    ) => {
        use polars_rolling_function_t::*;
        let mut options = read_rolling_options(window_size, min_periods, center);
        options.weights = Some(read_f64_array(weights, window_size));
        match function {
            PolarsRollingFunctionMean => expr.rolling_mean(options),
            PolarsRollingFunctionSum => expr.rolling_sum(options),
            PolarsRollingFunctionMin => expr.rolling_min(options),
            PolarsRollingFunctionMax => expr.rolling_max(options),
            PolarsRollingFunctionMedian => expr.rolling_median(options),
            PolarsRollingFunctionQuantile => {
                expr.rolling_quantile(method.to_quantile_method(), quantile, options)
            }
            PolarsRollingFunctionStd => {
                options.fn_params = Some(RollingFnParams::Var(RollingVarParams { ddof }));
                expr.rolling_std(options)
            }
            PolarsRollingFunctionVar => {
                options.fn_params = Some(RollingFnParams::Var(RollingVarParams { ddof }));
                expr.rolling_var(options)
            }
        }
    }
);

/// The options of a window over the values of another column: `rolling_mean_by` and the like.
unsafe fn read_rolling_by_options(
    window_size: *const u8,
    window_size_len: usize,
    min_periods: usize,
    closed: polars_closed_window_t,
    fn_params: Option<RollingFnParams>,
) -> Result<RollingOptionsDynamicWindow, Failed> {
    Ok(RollingOptionsDynamicWindow {
        window_size: read_duration(window_size, window_size_len)?,
        min_samples: min_periods,
        closed_window: closed.to_closed_window(),
        fn_params,
    })
}

macro_rules! gen_rolling_by {
    ($n:ident, $f:ident) => {
        try_expr_fn!($n(
            expr: Expr,
            by: Expr,
            window_size: *const u8,
            window_size_len: usize,
            min_periods: usize,
            closed: polars_closed_window_t,
        ) => {
            let options =
                read_rolling_by_options(window_size, window_size_len, min_periods, closed, None)?;
            expr.$f(by, options)
        });
    };
}

gen_rolling_by!(polars_expr_rolling_mean_by, rolling_mean_by);
gen_rolling_by!(polars_expr_rolling_sum_by, rolling_sum_by);
gen_rolling_by!(polars_expr_rolling_min_by, rolling_min_by);
gen_rolling_by!(polars_expr_rolling_max_by, rolling_max_by);
gen_rolling_by!(polars_expr_rolling_median_by, rolling_median_by);

macro_rules! gen_rolling_var_by {
    ($n:ident, $f:ident) => {
        try_expr_fn!($n(
            expr: Expr,
            by: Expr,
            window_size: *const u8,
            window_size_len: usize,
            min_periods: usize,
            closed: polars_closed_window_t,
            ddof: u8,
        ) => {
            let params = RollingFnParams::Var(RollingVarParams { ddof });
            let options = read_rolling_by_options(
                window_size, window_size_len, min_periods, closed, Some(params),
            )?;
            expr.$f(by, options)
        });
    };
}

gen_rolling_var_by!(polars_expr_rolling_var_by, rolling_var_by);
gen_rolling_var_by!(polars_expr_rolling_std_by, rolling_std_by);

try_expr_fn!(polars_expr_rolling_quantile_by(
    expr: Expr,
    by: Expr,
    window_size: *const u8,
    window_size_len: usize,
    min_periods: usize,
    closed: polars_closed_window_t,
    quantile: f64,
    method: polars_quantile_method_t,
) => {
    let options =
        read_rolling_by_options(window_size, window_size_len, min_periods, closed, None)?;
    expr.rolling_quantile_by(by, method.to_quantile_method(), quantile, options)
});

try_expr_fn!(
    /// `Expr::rolling`: `expr` over the windows `(t + offset, t + offset + period]` of `index_column`.
    polars_expr_rolling(
        expr: Expr,
        index_column: Expr,
        period: *const u8,
        period_len: usize,
        offset: *const u8,
        offset_len: usize,
        closed: polars_closed_window_t,
    ) => {
        let period = read_duration(period, period_len)?;
        let offset = read_duration(offset, offset_len)?;
        expr.rolling(index_column, period, offset, closed.to_closed_window())
    }
);

macro_rules! gen_rolling_cov {
    ($n:ident, $f:path, |$ddof:ident| $value:expr) => {
        expr_fn!($n(a: Expr, b: Expr, window_size: usize, min_periods: usize, $ddof: u8) => {
            let options = RollingCovOptions {
                window_size: row_count(window_size),
                min_samples: row_count(min_periods),
                ddof: $value,
            };
            $f(a, b, options)
        });
    };
}

// A correlation has no use for `ddof` anymore, which polars used to ignore.
gen_rolling_cov!(polars_expr_rolling_corr, rolling_corr, |ddof| {
    let _ = ddof;
    None
});
gen_rolling_cov!(polars_expr_rolling_cov, rolling_cov, |ddof| Some(ddof));

c_enum! {
    pub enum polars_rolling_rank_method_t => RollingRankMethod, fn to_rolling_rank_method {
        PolarsRollingRankMethodAverage => Average,
        PolarsRollingRankMethodMin => Min,
        PolarsRollingRankMethodMax => Max,
        PolarsRollingRankMethodDense => Dense,
        PolarsRollingRankMethodRandom => Random,
    }
}

try_expr_fn!(
    /// `seed` is only used by the method `random`, and may be null.
    polars_expr_rolling_rank_by(
        expr: Expr,
        by: Expr,
        window_size: *const u8,
        window_size_len: usize,
        min_periods: usize,
        closed: polars_closed_window_t,
        method: polars_rolling_rank_method_t,
        seed: *const u64,
    ) => {
        let params = RollingFnParams::Rank {
            method: method.to_rolling_rank_method(),
            seed: seed.as_ref().copied(),
        };
        let options = read_rolling_by_options(window_size, window_size_len, min_periods, closed, Some(params))?;
        expr.rolling_rank_by(by, options)
    }
);

/// The rolling rank with a window that is larger than most columns. polars 0.55 reserves memory for the whole window,
/// and a failure to do so ends the process, so this takes no more than it needs to cover the column from each row. Tested in
/// `rolling.jl`.
fn rolling_rank_in_large_window(
    expr: Expr,
    options: RollingOptionsFixedWindow,
    is_average: bool,
) -> Expr {
    let dtype = if is_average {
        DataType::Float64
    } else {
        IDX_DTYPE
    };
    let output_type = dtype.clone();
    let function = move |columns: &mut [Column]| {
        let column = std::mem::take(&mut columns[0]);
        let series = column.as_materialized_series();
        let mut options = options.clone();
        options.window_size = options.window_size.min(2 * series.len() + 2);
        if options.min_samples > series.len() {
            options.min_samples = 0;
            // An error if there is no rank for its type.
            let _ = series.clear().rolling_rank(options)?;
            return Ok(Column::full_null(
                series.name().clone(),
                series.len(),
                &dtype,
            ));
        }
        series.rolling_rank(options).map(Column::from)
    };
    let output_type = move |_: &Schema, fields: &[Field]| {
        Ok(Field::new(fields[0].name().clone(), output_type.clone()))
    };
    Expr::AnonymousFunction {
        input: vec![expr],
        function: new_column_udf(BaseColumnUdf::new(function, output_type)),
        options: FunctionOptions::length_preserving(),
        fmt_str: Box::new("rolling_rank".into()),
    }
}

expr_fn!(
    /// `seed` is only used by the method `random`, and may be null.
    polars_expr_rolling_rank(
        expr: Expr,
        window_size: usize,
        min_periods: usize,
        center: bool,
        method: polars_rolling_rank_method_t,
        seed: *const u64,
    ) => {
        let mut options = read_rolling_options(window_size, min_periods, center);
        options.fn_params = Some(RollingFnParams::Rank {
            method: method.to_rolling_rank_method(),
            seed: seed.as_ref().copied(),
        });
        if window_size > 10_000_000 {
            let is_average = matches!(method, polars_rolling_rank_method_t::PolarsRollingRankMethodAverage);
            rolling_rank_in_large_window(expr, options, is_average)
        } else {
            expr.rolling_rank(options)
        }
    }
);

expr_fn!(polars_expr_rolling_skew(
    expr: Expr,
    window_size: usize,
    min_periods: usize,
    center: bool,
    bias: bool,
) => {
    let mut options = read_rolling_options(window_size, min_periods, center);
    options.fn_params = Some(RollingFnParams::Skew { bias });
    expr.rolling_skew(options)
});

expr_fn!(polars_expr_rolling_kurtosis(
    expr: Expr,
    window_size: usize,
    min_periods: usize,
    center: bool,
    fisher: bool,
    bias: bool,
) => {
    let mut options = read_rolling_options(window_size, min_periods, center);
    options.fn_params = Some(RollingFnParams::Kurtosis { fisher, bias });
    expr.rolling_kurtosis(options)
});
