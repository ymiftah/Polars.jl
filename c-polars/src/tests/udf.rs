//! Julia functions (`udf.rs`). A Rust `extern "C"` function stands in for Julia here.

use super::*;
use crate::udf::*;

#[test]
fn error_new_round_trips_through_the_accessor() {
    unsafe {
        for (msg, want) in [
            ("d\u{e9}sol\u{e9}".as_bytes(), "d\u{e9}sol\u{e9}"),
            (b"\xff", "\u{fffd}"),
        ] {
            let err = polars_error_new(msg.as_ptr(), msg.len());
            assert_eq!(error_message(err), want);
            polars_error_destroy(err);
        }
        let empty = polars_error_new(std::ptr::null(), 0);
        assert_eq!(error_message(empty), "");
        polars_error_destroy(empty);
    }
}

/// Counts its calls in the `AtomicUsize` passed as `user`.
unsafe extern "C" fn count_release(user: *const c_void) {
    (*user.cast::<AtomicUsize>()).fetch_add(1, Ordering::SeqCst);
}

/// Returns its first input unchanged.
unsafe extern "C" fn identity_udf(
    _user: *const c_void,
    inputs: *const *mut polars_series_t,
    n: usize,
    out: *mut *mut polars_series_t,
) -> *const polars_error_t {
    let inputs = std::slice::from_raw_parts(inputs, n);
    *out = inputs[0];
    inputs[1..].iter().for_each(|&s| Opaque::destroy(s));
    std::ptr::null()
}

#[test]
fn map_columns_releases_the_function_once_when_it_fails() {
    let released = AtomicUsize::new(0);
    let mut out = std::ptr::null();
    unsafe {
        let err = polars_expr_map_columns(
            std::ptr::null(),
            0,
            Some(identity_udf),
            Some(count_release),
            (&raw const released).cast(),
            std::ptr::null(),
            false,
            false,
            false,
            &mut out,
        );
        assert!(!err.is_null());
        polars_error_destroy(err);
    }
    assert_eq!(released.load(Ordering::SeqCst), 1);
}

#[test]
fn map_columns_without_a_callback_fails_when_the_query_runs() {
    let mut out = std::ptr::null();
    let input = polars_expr_t { inner: col("x") };
    let int = polars_series_t {
        inner: Series::new_empty("".into(), &DataType::Int64),
    };
    let expr = unsafe {
        let err = polars_expr_map_columns(
            [std::ptr::from_ref(&input)].as_ptr(),
            1,
            None,
            None,
            std::ptr::null(),
            &int,
            false,
            false,
            false,
            &mut out,
        );
        assert!(err.is_null());
        Box::from_raw(out.cast_mut()).inner
    };
    for engine in ENGINES {
        let err = try_select(expr.clone(), engine).unwrap_err();
        assert!(err.contains("being precompiled"), "{err}");
    }
}

/// A Rust function to call through the C ABI, as Julia's would be.
pub(super) struct TestUdf {
    #[allow(clippy::type_complexity)]
    f: Box<dyn Fn(&[Series]) -> Result<Option<Series>, String> + Send + Sync>,
    calls: AtomicUsize,
    pub(super) released: AtomicUsize,
}

impl TestUdf {
    /// Leaked, since a failing test may drop the expression last.
    pub(super) fn new(
        f: impl Fn(&[Series]) -> Result<Option<Series>, String> + Send + Sync + 'static,
    ) -> &'static Self {
        Box::leak(Box::new(Self {
            f: Box::new(f),
            calls: AtomicUsize::new(0),
            released: AtomicUsize::new(0),
        }))
    }

    /// A function that always returns the same thing.
    fn returning(s: Series) -> &'static Self {
        Self::new(move |_| Ok(Some(s.clone())))
    }

    unsafe extern "C" fn call(
        user: *const c_void,
        inputs: *const *mut polars_series_t,
        n: usize,
        out: *mut *mut polars_series_t,
    ) -> *const polars_error_t {
        let udf = &*user.cast::<Self>();
        udf.calls.fetch_add(1, Ordering::SeqCst);
        let inputs: Vec<_> = std::slice::from_raw_parts(inputs, n)
            .iter()
            .map(|&s| Box::from_raw(s).inner)
            .collect();
        match (udf.f)(&inputs) {
            Ok(Some(s)) => *out = make_series(s),
            Ok(None) => {}
            Err(msg) => return polars_error_new(msg.as_ptr(), msg.len()),
        }
        std::ptr::null()
    }

    unsafe extern "C" fn release(user: *const c_void) {
        (*user.cast::<Self>())
            .released
            .fetch_add(1, Ordering::SeqCst);
    }

    /// The function called on the columns `inputs`.
    pub(super) fn on(
        &'static self,
        inputs: &[&str],
        return_type: Option<DataType>,
        elementwise: bool,
        returns_scalar: bool,
    ) -> Expr {
        let inputs: Vec<_> = inputs
            .iter()
            .map(|&name| polars_expr_t { inner: col(name) })
            .collect();
        let inputs: Vec<_> = inputs.iter().map(std::ptr::from_ref).collect();
        let return_type = return_type.map(|dtype| polars_series_t {
            inner: Series::new_empty("".into(), &dtype),
        });
        let mut out = std::ptr::null();
        unsafe {
            let err = polars_expr_map_columns(
                inputs.as_ptr(),
                inputs.len(),
                Some(Self::call),
                Some(Self::release),
                std::ptr::from_ref(self).cast(),
                return_type.as_ref().map_or(std::ptr::null(), |s| s),
                elementwise,
                returns_scalar,
                false,
                &mut out,
            );
            assert!(err.is_null(), "{}", error_message(err));
            Box::from_raw(out.cast_mut()).inner
        }
    }
}

const ENGINES: [Engine; 2] = [Engine::InMemory, Engine::Streaming];

pub(super) fn double(inputs: &[Series]) -> Result<Option<Series>, String> {
    Ok(Some(&inputs[0] * 2i64))
}

/// Collects `expr` over `x = 1, 2, 3`, and returns the message if that fails.
fn try_select(expr: Expr, engine: Engine) -> Result<Series, String> {
    let df = df!("x" => [1i64, 2, 3]).unwrap().lazy().select([expr]);
    match df.collect_with_engine(engine) {
        Ok(result) => Ok(result.unwrap_single().columns()[0]
            .as_materialized_series()
            .clone()),
        Err(err) => Err(err.to_string()),
    }
}

#[test]
fn map_columns_runs_on_both_engines() {
    let n = 100_000i64;
    let df = df!("x" => (0..n).collect::<Vec<_>>()).unwrap();
    let expected = Series::new("x".into(), (0..n).map(|x| 2 * x).collect::<Vec<_>>());
    for engine in ENGINES {
        for return_type in [None, Some(DataType::Int64)] {
            for elementwise in [false, true] {
                let expr = TestUdf::new(double).on(&["x"], return_type.clone(), elementwise, false);
                let df = df.clone().lazy().select([expr]);
                let out = df.collect_with_engine(engine).unwrap().unwrap_single();
                let out = out.column("x").unwrap().as_materialized_series();
                assert!(out.equals(&expected), "{engine:?} {elementwise}: {out:?}");
            }
        }
    }
}

#[test]
fn map_columns_passes_several_columns_in_order() {
    let df = df!("a" => [10i64, 20], "b" => [1i64, 2]).unwrap();
    for engine in ENGINES {
        let udf = TestUdf::new(|s| Ok(Some((&s[0] - &s[1]).unwrap())));
        let df = df
            .clone()
            .lazy()
            .select([udf.on(&["a", "b"], None, true, false)]);
        let out = df.collect_with_engine(engine).unwrap().unwrap_single();
        assert_eq!(out, df!("a" => [9i64, 18]).unwrap());
    }
}

#[test]
fn map_columns_passes_the_callbacks_error_on() {
    for engine in ENGINES {
        let failing = || TestUdf::new(|_| Err("héllo from the function".into()));
        let int = Some(DataType::Int64);
        let err = try_select(failing().on(&["x"], int, false, false), engine).unwrap_err();
        assert!(err.contains("héllo from the function"), "{err}");

        // Here it already fails on the made-up data.
        let err = try_select(failing().on(&["x"], None, false, false), engine).unwrap_err();
        assert!(err.contains("héllo from the function"), "{err}");
        assert!(err.contains("pass `return_type`"), "{err}");
    }
}

#[test]
fn map_columns_reports_a_callback_that_returns_nothing() {
    for engine in ENGINES {
        let udf = TestUdf::new(|_| Ok(None));
        let expr = udf.on(&["x"], Some(DataType::Int64), false, false);
        let err = try_select(expr, engine).unwrap_err();
        assert!(err.contains("returned nothing"), "{err}");
    }
}

#[test]
fn map_columns_rejects_a_wrong_dtype() {
    let ints = Series::new("".into(), [1i64, 2, 3]);
    let lists = Series::new("".into(), vec![Series::new("".into(), [1i64, 2]); 3]);
    let array = |width| DataType::Array(Box::new(DataType::Int64), width);
    let pairs = lists.cast(&array(2)).unwrap();
    let field = |name: &str| Field::new(name.into(), DataType::Int64);
    let nulls = Series::full_null("b".into(), 3, &DataType::Null);
    // Its second field is all null, so that this looks like something to cast.
    let a = ints.clone().with_name("a".into());
    let structs = StructChunked::from_series("".into(), 3, [&a, &nulls].into_iter());
    let structs = structs.unwrap().into_series();

    for (returned, declared) in [
        (ints.clone(), DataType::Int32),
        (ints.clone(), DataType::Float64),
        (ints, DataType::String),
        (pairs, array(3)),
        (structs, DataType::Struct(vec![field("c"), field("b")])),
    ] {
        for engine in ENGINES {
            let udf = TestUdf::returning(returned.clone());
            let expr = udf.on(&["x"], Some(declared.clone()), false, false);
            let err = try_select(expr, engine).unwrap_err();
            assert!(err.contains("the Julia function returned values of type"));
            assert!(err.contains("pass the right `return_type`"), "{err}");
        }
    }
}

#[test]
fn map_columns_says_so_if_made_up_data_gave_only_nulls() {
    // The made-up data has two rows, and the real data three.
    let udf = || {
        TestUdf::new(|s| {
            let nulls = Series::full_null("".into(), 2, &DataType::Null);
            Ok(Some(if s[0].len() == 2 { nulls } else { s[0].clone() }))
        })
    };
    for engine in ENGINES {
        let err = try_select(udf().on(&["x"], None, false, false), engine).unwrap_err();
        assert!(err.contains("only nulls"), "{err}");
        let int = Some(DataType::Int64);
        assert!(try_select(udf().on(&["x"], int, false, false), engine).is_ok());
    }
}

#[test]
fn map_columns_turns_nulls_into_the_declared_dtype() {
    let int = DataType::Int64;
    let field = Field::new("a".into(), int.clone());
    for declared in [
        int.clone(),
        DataType::String,
        DataType::List(Box::new(int.clone())),
        DataType::Array(Box::new(int), 2),
        DataType::Struct(vec![field]),
        DataType::from_categories(Categories::global()),
    ] {
        for engine in ENGINES {
            let udf = TestUdf::returning(Series::full_null("".into(), 3, &DataType::Null));
            let expr = udf.on(&["x"], Some(declared.clone()), false, false);
            let out = try_select(expr, engine).unwrap();
            assert_eq!(out.dtype(), &declared);
            assert_eq!((out.len(), out.null_count()), (3, 3), "{declared:?}");
        }
    }
}

#[test]
fn map_columns_rejects_a_wrong_length() {
    let int = Some(DataType::Int64);
    for engine in ENGINES {
        let two = TestUdf::returning(Series::new("".into(), [1i64, 2]));
        let err = try_select(two.on(&["x"], int.clone(), true, false), engine).unwrap_err();
        // The streaming engine may split even three rows.
        assert!(
            err.contains("a value for each row, but returned 2"),
            "{err}"
        );

        let two = TestUdf::returning(Series::new("".into(), [1i64, 2]));
        let err = try_select(two.on(&["x"], int.clone(), false, true), engine).unwrap_err();
        assert!(err.contains("a single value"), "{err}");

        // Neither was promised, so any length will do.
        let two = TestUdf::returning(Series::new("".into(), [1i64, 2]));
        let out = try_select(two.on(&["x"], int.clone(), false, false), engine).unwrap();
        assert_eq!(out.len(), 2);
    }

    // The two promises contradict each other.
    let mut out = std::ptr::null();
    let input = polars_expr_t { inner: col("x") };
    let udf = TestUdf::new(double);
    unsafe {
        let err = polars_expr_map_columns(
            [std::ptr::from_ref(&input)].as_ptr(),
            1,
            Some(TestUdf::call),
            Some(TestUdf::release),
            std::ptr::from_ref(udf).cast(),
            std::ptr::null(),
            true,
            true,
            false,
            &mut out,
        );
        assert!(error_message(err).contains("can't both be true"));
        polars_error_destroy(err);
    }
    assert_eq!(udf.released.load(Ordering::SeqCst), 1);
}

#[test]
fn map_columns_calls_the_function_once_per_group() {
    let df = df!("g" => [1i64, 2, 1, 3, 2, 1], "x" => [1i64, 2, 3, 4, 5, 6]).unwrap();
    for engine in ENGINES {
        let sum = TestUdf::new(|s| {
            let sum = s[0].sum::<i64>().map_err(|err| err.to_string())?;
            Ok(Some(Series::new("".into(), [sum])))
        });
        let out = df
            .clone()
            .lazy()
            .group_by([col("g")])
            .agg([sum.on(&["x"], Some(DataType::Int64), false, true)])
            .sort(["g"], Default::default())
            .collect_with_engine(engine)
            .unwrap()
            .unwrap_single();
        assert_eq!(out, df!("g" => [1i64, 2, 3], "x" => [10i64, 7, 4]).unwrap());
        assert_eq!(sum.calls.load(Ordering::SeqCst), 3, "{engine:?}");
    }
}

#[test]
fn map_columns_finds_the_dtype_for_each_use_of_an_expression() {
    // `x` has another type in each frame, so one answer must not be used for the next.
    let same = TestUdf::new(|s| Ok(Some(s[0].clone())));
    let expr = same.on(&["x"], None, false, false);
    let frames = [
        df!("x" => [1i64, 2]).unwrap(),
        df!("x" => ["a", "b"]).unwrap(),
        df!("x" => [0.5, 1.5]).unwrap(),
    ];
    let plans: Vec<_> = frames
        .iter()
        .map(|df| df.clone().lazy().select([expr.clone()]))
        .collect();
    // All of them ask for the type before any of them runs.
    for plan in &plans {
        plan.clone().collect_schema().unwrap();
    }
    for (plan, df) in plans.into_iter().zip(&frames) {
        assert_eq!(plan.collect().unwrap(), *df);
    }
    // Once per type on made-up data, and once per query.
    assert_eq!(same.calls.load(Ordering::SeqCst), 6);
}

#[test]
fn map_columns_can_ask_for_the_schema_of_its_own_frame() {
    unsafe fn ask(lf: *mut polars_lazy_frame_t) -> bool {
        let mut schema = std::mem::MaybeUninit::uninit();
        let err = polars_lazy_frame_collect_schema(lf, schema.as_mut_ptr());
        if err.is_null() {
            schema.assume_init_drop();
        }
        err.is_null()
    }

    // As when two Julia tasks do so on the same thread. That would wait forever for a lock.
    static FRAME: AtomicPtr<polars_lazy_frame_t> = AtomicPtr::new(std::ptr::null_mut());
    let (done, wait) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let udf = TestUdf::new(|s| {
            // Only the first time, since that calls the function again.
            let lf = FRAME.swap(std::ptr::null_mut(), Ordering::SeqCst);
            Ok((lf.is_null() || unsafe { ask(lf) }).then(|| s[0].clone()))
        });
        let lf = df!("x" => [1i64, 2, 3]).unwrap().lazy();
        let lf = lf.select([udf.on(&["x"], None, false, false)]);
        let lf = Box::into_raw(Box::new(polars_lazy_frame_t {
            inner: lf,
            sink: None,
        }));
        FRAME.store(lf, Ordering::SeqCst);
        done.send(unsafe { ask(lf) }).unwrap();
        unsafe { polars_lazy_frame_destroy(lf) };
    });
    let answer = wait.recv_timeout(std::time::Duration::from_secs(20));
    assert!(answer.expect("it hangs"));
}

#[test]
fn map_columns_accepts_literals() {
    for engine in ENGINES {
        for elementwise in [false, true] {
            let sum = TestUdf::new(|s| Ok(Some((&s[0] + &s[1]).unwrap())));
            let expr = sum.on(&["x", "n"], None, elementwise, false);
            // The type of `10` isn't settled until later.
            let expr = expr.map_expr(|e| match e {
                Expr::Column(name) if name == "n" => lit(10),
                e => e,
            });
            let out = try_select(expr, engine).unwrap();
            assert_eq!(out, Series::new("x".into(), [11i64, 12, 13]));
        }
    }
}

#[test]
fn map_columns_releases_the_function_once_when_the_last_plan_is_dropped() {
    let udf = TestUdf::new(double);
    let released = || udf.released.load(Ordering::SeqCst);
    let expr = udf.on(&["x"], None, false, false);
    let first = df!("x" => [1i64]).unwrap().lazy().select([expr.clone()]);
    let second = first.clone();
    drop(expr);
    first.collect().unwrap();
    assert_eq!(released(), 0);
    second.collect().unwrap();
    assert_eq!(released(), 1);
}
