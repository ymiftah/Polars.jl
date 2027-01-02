//! What the macros that define entry points promise, on functions of their own. Everything that is made
//! with them relies on this.

use polars::prelude::*;
use polars_plan::dsl::functions::{max_horizontal, sum_horizontal};

use crate::expr::{
    datetime::*, functions::*, list::*, operators::*, rolling::*, selectors::*, string::*, *,
};
use crate::lazyframe::polars_lazy_frame_destroy;
use crate::types::{make_lazy_frame, polars_expr_t, polars_lazy_frame_t};
use crate::{polars_error_destroy, polars_error_t};

use super::error_message;

expr_fn!(macro_test_no_args() => lit(1i64));

expr_fn!(
    /// A doc comment is allowed, and so is a comma at the end of the arguments and of the call.
    macro_test_mixed(a: Expr, n: i64, b: Expr, flag: *const bool,) => {
        if flag.is_null() { a + lit(n) } else { b }
    },
);

try_expr_fn!(macro_test_fallible(a: Expr, mode: u8) => {
    match mode {
        0 => a.alias("ok"),
        1 => return Err("refused".into()),
        2 => Err(polars_err!(InvalidOperation: "from polars"))?,
        _ => panic!("boom in the body"),
    }
});

lazy_frame_fn!(macro_test_in_place_alone(df) => df.reverse());

lazy_frame_fn!(macro_test_in_place(df, n: IdxSize, by: Expr) => df.limit(n).select([by]));

// The C signatures, checked by the compiler: arguments in the order written, a handle for each
// `Expr`, and `out` last.
const _: unsafe extern "C" fn() -> *const polars_expr_t = macro_test_no_args;
const _: unsafe extern "C" fn(
    *const polars_expr_t,
    i64,
    *const polars_expr_t,
    *const bool,
) -> *const polars_expr_t = macro_test_mixed;
const _: unsafe extern "C" fn(
    *const polars_expr_t,
    u8,
    *mut *const polars_expr_t,
) -> *const polars_error_t = macro_test_fallible;
const _: unsafe extern "C" fn(*mut polars_lazy_frame_t) = macro_test_in_place_alone;
const _: unsafe extern "C" fn(*mut polars_lazy_frame_t, IdxSize, *const polars_expr_t) =
    macro_test_in_place;

unsafe fn take(handle: *const polars_expr_t) -> Expr {
    let expr = (*handle).inner.clone();
    polars_expr_destroy(handle);
    expr
}

#[test]
fn arguments_arrive_in_order_and_handles_are_only_borrowed() {
    unsafe {
        let (a, b) = (make_expr(col("a")), make_expr(col("b")));
        assert_eq!(take(macro_test_no_args()), lit(1i64));
        assert_eq!(
            take(macro_test_mixed(a, 7, b, std::ptr::null())),
            col("a") + lit(7i64)
        );
        assert_eq!(take(macro_test_mixed(a, 7, b, &true)), col("b"));
        // the handles are as they were, and still the caller's
        assert_eq!(take(a), col("a"));
        assert_eq!(take(b), col("b"));
    }
}

#[test]
fn a_fallible_one_writes_out_only_on_success() {
    unsafe {
        let a = make_expr(col("a"));
        let mut out: *const polars_expr_t = std::ptr::null();
        assert!(macro_test_fallible(a, 0, &mut out).is_null());
        assert_eq!(take(out), col("a").alias("ok"));

        for (mode, message) in [(1, "refused"), (2, "from polars"), (3, "boom in the body")] {
            let mut out: *const polars_expr_t = std::ptr::null();
            let err = macro_test_fallible(a, mode, &mut out);
            assert!(!err.is_null(), "mode {mode}");
            assert!(error_message(err).contains(message), "mode {mode}");
            assert!(
                out.is_null(),
                "mode {mode} wrote a handle next to its error"
            );
            polars_error_destroy(err);
        }
        assert_eq!(take(a), col("a"));
    }
}

#[test]
fn a_lazy_frame_is_changed_in_place() {
    unsafe {
        let df = df!("a" => [1, 2, 3], "b" => [4, 5, 6]).unwrap();
        let handle = make_lazy_frame(df.lazy());
        let by = make_expr(col("b"));

        macro_test_in_place(handle, 2, by);
        let two = (*handle).inner.clone().collect().unwrap();
        assert!(two.equals(&df!("b" => [4, 5]).unwrap()));

        macro_test_in_place_alone(handle);
        let turned = (*handle).inner.clone().collect().unwrap();
        assert!(turned.equals(&df!("b" => [5, 4]).unwrap()));

        assert_eq!(take(by), col("b"));
        polars_lazy_frame_destroy(handle);
    }
}

c_enum! {
    /// Not in the order of `UniqueKeepStrategy`, and without one of its values.
    pub enum macro_test_keep_t => UniqueKeepStrategy, fn to_keep {
        MacroTestKeepLast => Last,
        MacroTestKeepFirst => First,
        MacroTestKeepAny => Any,
    }
}

#[test]
fn an_enum_counts_from_zero_and_converts_by_name() {
    use macro_test_keep_t::*;
    assert_eq!(MacroTestKeepLast.to_keep(), UniqueKeepStrategy::Last);
    assert_eq!(MacroTestKeepFirst.to_keep(), UniqueKeepStrategy::First);
    assert_eq!(MacroTestKeepAny.to_keep(), UniqueKeepStrategy::Any);
    assert_eq!(MacroTestKeepLast as i32, 0);
    assert_eq!(MacroTestKeepFirst as i32, 1);
    assert_eq!(MacroTestKeepAny as i32, 2);
    assert_eq!(
        std::mem::size_of::<macro_test_keep_t>(),
        std::mem::size_of::<std::ffi::c_int>()
    );
}

/// One function of each `gen_*` macro of `expr/`: the namespace, and which argument is which.
#[test]
fn the_short_forms_build_what_they_say() {
    unsafe {
        let (a, b) = (make_expr(col("a")), make_expr(col("b")));
        let (x, y) = (|| col("a"), || col("b"));

        // `lit(5i32)` has no type of its own, this has
        let int32 = Scalar::new(DataType::Int32, 5i32.into());
        for (handle, expected) in [
            (polars_expr_literal_i32(5), Expr::Literal(int32.into())),
            (polars_expr_sum(a), x().sum()),
            (polars_expr_sub(a, b), x() - y()),
            (polars_expr_list_max(a), x().list().max()),
            (polars_expr_list_head(a, b), x().list().head(y())),
            (polars_expr_str_len_bytes(a), x().str().len_bytes()),
            (
                polars_expr_str_starts_with(a, b),
                x().str().starts_with(y()),
            ),
            (polars_expr_dt_year(a), x().dt().year()),
            (polars_expr_dt_truncate(a, b), x().dt().truncate(y())),
            (
                polars_expr_dt_total_days(a, true),
                x().dt().total_days(true),
            ),
            (
                polars_expr_dt_total_days(a, false),
                x().dt().total_days(false),
            ),
        ] {
            assert_eq!(take(handle), expected);
        }

        let window = |fn_params| RollingOptionsFixedWindow {
            window_size: 4,
            min_samples: 2,
            center: true,
            fn_params,
            ..Default::default()
        };
        assert_eq!(
            take(polars_expr_rolling_sum(a, 4, 2, true)),
            x().rolling_sum(window(None))
        );
        let var = RollingFnParams::Var(RollingVarParams { ddof: 3 });
        assert_eq!(
            take(polars_expr_rolling_var(a, 4, 2, true, 3)),
            x().rolling_var(window(Some(var)))
        );

        let both = [a, b];
        let mut out: *const polars_expr_t = std::ptr::null();
        assert!(polars_expr_max_horizontal(both.as_ptr(), 2, &mut out).is_null());
        assert_eq!(take(out), max_horizontal([x(), y()]).unwrap());
        for ignore_nulls in [true, false] {
            let err = polars_expr_sum_horizontal(both.as_ptr(), 2, ignore_nulls, &mut out);
            assert!(err.is_null());
            assert_eq!(take(out), sum_horizontal([x(), y()], ignore_nulls).unwrap());
        }

        let selector = |name| by_name([name], true, false);
        let (c, d) = (
            make_expr(Expr::Selector(selector("c"))),
            make_expr(Expr::Selector(selector("d"))),
        );
        assert!(polars_expr_selector_difference(c, d, &mut out).is_null());
        assert_eq!(take(out), Expr::Selector(selector("c") - selector("d")));
        out = std::ptr::null();
        let err = polars_expr_selector_difference(c, b, &mut out);
        assert!(error_message(err).contains("require both operands to be Selectors"));
        assert!(out.is_null());
        polars_error_destroy(err);

        for handle in [a, b, c, d] {
            polars_expr_destroy(handle);
        }
    }
}
