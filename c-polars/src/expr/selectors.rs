use super::*;

// ------------------------------------------------------------------------------------------
// Selectors (py-polars' `polars.selectors` / `cs.*`) -- see
// `plans/definitive_guide_gap_closure.md`'s Phase 2 for the full design writeup. A `Selector` is
// just another `Expr` variant (`Expr::Selector(Selector)`), so these functions reuse the same
// `polars_expr_t` handle/destructor/error conventions as every other `Expr`-producing function
// above -- no new opaque pointer type is introduced. The Julia-side `Polars.Selectors.Selector`
// wrapper stays entirely on the Julia side (`struct Selector; expr::Expr; end`), just carrying
// the `Expr` handle these functions hand back.
// ------------------------------------------------------------------------------------------

expr_fn!(polars_expr_selector_all() => Expr::Selector(Selector::Wildcard));

expr_fn!(
    /// The identity element for selector combinators (`empty() | s == s`, `empty() & s == empty()`).
    polars_expr_selector_empty() => Expr::Selector(Selector::Empty)
);

try_expr_fn!(polars_expr_selector_by_name(
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    strict: bool,
) => {
    let names = read_names(names, lens, n)?;
    Expr::Selector(selector_by_name(names, strict))
});

expr_fn!(
    /// Selects columns by 0-based index; negative indices count back from the end.
    polars_expr_selector_by_index(indices: *const i64, n: usize, strict: bool) => {
        let indices = read_i64_array(indices, n);
        Expr::Selector(Selector::ByIndex {
            indices: indices.into(),
            strict,
        })
    }
);

#[repr(C)]
#[allow(dead_code)]
pub enum polars_selector_match_kind_t {
    PolarsSelectorMatchKindRegex,
    PolarsSelectorMatchKindStartsWith,
    PolarsSelectorMatchKindEndsWith,
    PolarsSelectorMatchKindContains,
}

/// Escapes every regex metacharacter in `s`, mirroring `regex_syntax::is_meta_character`'s table
/// (`\ . + * ? ( ) | [ ] { } ^ $ # & - ~`). `regex-syntax` is only a transitive dependency here
/// (reached via `polars_utils::regex_cache`, which backs `Selector::Matches`' own regex
/// compilation), not a direct one, so this small inline table avoids adding it just for
/// `regex::escape` -- matching CLAUDE.md's "the C ABI layer does the minimum possible" principle.
fn escape_regex_literal(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        if matches!(
            c,
            '\\' | '.'
                | '+'
                | '*'
                | '?'
                | '('
                | ')'
                | '|'
                | '['
                | ']'
                | '{'
                | '}'
                | '^'
                | '$'
                | '#'
                | '&'
                | '-'
                | '~'
        ) {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

try_expr_fn!(
    /// Backs `matches` (verbatim regex) and the regex-sugar `starts_with`/`ends_with`/`contains`
    /// (anchored/escaped literal substrings) -- all four build a `Selector::Matches(pattern)`, differing
    /// only in how `pattern` is derived from the caller's raw string. Anchoring and escaping happen
    /// here, not on the Julia side: Julia has no built-in regex-metacharacter escaper (`escape_string`
    /// escapes string *literals*, not regex syntax), so hand-rolling that table would otherwise have
    /// to happen twice.
    polars_expr_selector_matches(
        kind: polars_selector_match_kind_t,
        pattern: *const u8,
        len: usize,
    ) => {
        let pattern = read_str(pattern, len)?;
        let regex_str = match kind {
            polars_selector_match_kind_t::PolarsSelectorMatchKindRegex => pattern.to_string(),
            polars_selector_match_kind_t::PolarsSelectorMatchKindStartsWith => {
                format!("^{}", escape_regex_literal(pattern))
            }
            polars_selector_match_kind_t::PolarsSelectorMatchKindEndsWith => {
                format!("{}$", escape_regex_literal(pattern))
            }
            polars_selector_match_kind_t::PolarsSelectorMatchKindContains => {
                escape_regex_literal(pattern)
            }
        };
        Expr::Selector(Selector::Matches(PlSmallStr::from_string(regex_str)))
    }
);

/// Zero-argument `DataTypeSelector` leaves. `Datetime`/`Duration`/`List`/`Array` match any
/// unit/timezone rather than a specific one; List/Array do not support inner-selector composition.
#[repr(C)]
#[allow(dead_code)]
pub enum polars_dtype_selector_kind_t {
    PolarsDtypeSelectorKindNumeric,
    PolarsDtypeSelectorKindInteger,
    PolarsDtypeSelectorKindUnsignedInteger,
    PolarsDtypeSelectorKindSignedInteger,
    PolarsDtypeSelectorKindFloat,
    PolarsDtypeSelectorKindEnum,
    PolarsDtypeSelectorKindCategorical,
    PolarsDtypeSelectorKindNested,
    PolarsDtypeSelectorKindStruct,
    PolarsDtypeSelectorKindDecimal,
    PolarsDtypeSelectorKindTemporal,
    PolarsDtypeSelectorKindObject,
    PolarsDtypeSelectorKindDatetime,
    PolarsDtypeSelectorKindDuration,
    PolarsDtypeSelectorKindList,
    PolarsDtypeSelectorKindArray,
}

expr_fn!(polars_expr_selector_dtype_simple(kind: polars_dtype_selector_kind_t) => {
    use polars_dtype_selector_kind_t::*;
    let dts = match kind {
        PolarsDtypeSelectorKindNumeric => DataTypeSelector::Numeric,
        PolarsDtypeSelectorKindInteger => DataTypeSelector::Integer,
        PolarsDtypeSelectorKindUnsignedInteger => DataTypeSelector::UnsignedInteger,
        PolarsDtypeSelectorKindSignedInteger => DataTypeSelector::SignedInteger,
        PolarsDtypeSelectorKindFloat => DataTypeSelector::Float,
        PolarsDtypeSelectorKindEnum => DataTypeSelector::Enum,
        PolarsDtypeSelectorKindCategorical => DataTypeSelector::Categorical,
        PolarsDtypeSelectorKindNested => DataTypeSelector::Nested,
        PolarsDtypeSelectorKindStruct => DataTypeSelector::Struct,
        PolarsDtypeSelectorKindDecimal => DataTypeSelector::Decimal,
        PolarsDtypeSelectorKindTemporal => DataTypeSelector::Temporal,
        PolarsDtypeSelectorKindObject => DataTypeSelector::Object,
        PolarsDtypeSelectorKindDatetime => {
            DataTypeSelector::Datetime(TimeUnitSet::all(), TimeZoneSet::Any)
        }
        PolarsDtypeSelectorKindDuration => DataTypeSelector::Duration(TimeUnitSet::all()),
        PolarsDtypeSelectorKindList => DataTypeSelector::List(None),
        PolarsDtypeSelectorKindArray => DataTypeSelector::Array(None, None),
    };
    Expr::Selector(Selector::ByDType(dts))
});

try_expr_fn!(
    /// `ByDType(AnyOf([...]))` -- backs `string`/`boolean`/`binary`/`date`/`time` (dtypes with no
    /// dedicated `DataTypeSelector` variant, so they must route through `AnyOf` rather than
    /// `dtype_simple` above) and the explicit `by_dtype([...])`. Fallible per-element: `to_dtype`
    /// rejects type codes that need parameters it can't carry (Datetime/Duration/Decimal/List/Struct)
    /// -- see `polars_value_type_t::to_dtype`'s own doc. That is intentional here too: those
    /// parametrized dtypes are reached via `dtype_simple` instead, so hitting this error path from
    /// e.g. `by_dtype([Datetime])` is a real, expected error, not a bug.
    polars_expr_selector_dtype_any_of(value_types: *const polars_value_type_t, n: usize) => {
        let mut dtypes: Vec<DataType> = Vec::with_capacity(n);
        if n > 0 {
            for vt in std::slice::from_raw_parts(value_types, n) {
                dtypes.push(vt.to_dtype()?);
            }
        }
        Expr::Selector(Selector::ByDType(DataTypeSelector::AnyOf(dtypes.into())))
    }
);

try_expr_fn!(
    /// The columns with the dtype of any of these series, whose values aren't read.
    polars_expr_selector_dtypes_of(series: *const *mut polars_series_t, n: usize) => {
        let columns = read_series(series, n);
        let dtypes: Vec<DataType> = columns.iter().map(|column| column.dtype().clone()).collect();
        Expr::Selector(Selector::ByDType(DataTypeSelector::AnyOf(dtypes.into())))
    }
);

fn time_unit_set(ns: bool, us: bool, ms: bool) -> TimeUnitSet {
    let mut units = TimeUnitSet::empty();
    units.set(TimeUnitSet::NANO_SECONDS, ns);
    units.set(TimeUnitSet::MICRO_SECONDS, us);
    units.set(TimeUnitSet::MILLI_SECONDS, ms);
    units
}

expr_fn!(
    /// Duration columns with one of the units.
    polars_expr_selector_duration(ns: bool, us: bool, ms: bool) => {
        let dtypes = DataTypeSelector::Duration(time_unit_set(ns, us, ms));
        Expr::Selector(Selector::ByDType(dtypes))
    }
);

try_expr_fn!(
    /// Datetime columns with one of the units, and with one of the time zones, where `"*"` is any of them.
    /// Those without a time zone are selected if `naive`.
    polars_expr_selector_datetime(
        ns: bool,
        us: bool,
        ms: bool,
        zones: *const *const u8,
        zone_lens: *const usize,
        n_zones: usize,
        naive: bool,
    ) => {
        let zones = read_names(zones, zone_lens, n_zones)?;
        let any = zones.iter().any(|zone| zone == "*");
        let named = zones
            .into_iter()
            .filter(|zone| zone != "*")
            .map(|zone| TimeZone::opt_try_new(Some(zone)))
            .collect::<PolarsResult<Vec<_>>>()?;
        let named: Vec<TimeZone> = named.into_iter().flatten().collect();
        let zones = match (any, naive) {
            (true, true) => TimeZoneSet::Any,
            (true, false) => TimeZoneSet::AnySet,
            (false, true) if named.is_empty() => TimeZoneSet::Unset,
            (false, true) => TimeZoneSet::UnsetOrAnyOf(named.into()),
            (false, false) => TimeZoneSet::AnyOf(named.into()),
        };
        let dtypes = DataTypeSelector::Datetime(time_unit_set(ns, us, ms), zones);
        Expr::Selector(Selector::ByDType(dtypes))
    }
);

try_expr_fn!(
    /// List columns, or Array columns if `is_array`, whose elements have a dtype that `inner` selects, and with
    /// that `width`. Null pointers stand for any.
    polars_expr_selector_nested_of(
        inner: *const polars_expr_t,
        is_array: bool,
        width: *const usize,
    ) => {
        let inner = match inner.as_ref() {
            None => None,
            Some(inner) => {
                let dtypes = expect_selector(inner)?.to_dtype_selector();
                let dtypes = dtypes.ok_or("the elements can only be selected by their data type")?;
                Some(Arc::new(dtypes))
            }
        };
        let dtypes = match is_array {
            true => DataTypeSelector::Array(inner, width.as_ref().copied()),
            false => DataTypeSelector::List(inner),
        };
        Expr::Selector(Selector::ByDType(dtypes))
    }
);

/// Extracts the `Selector` inside an `Expr::Selector(...)`, or a clear error otherwise. Backs the
/// combinators below, which the gap-closure plan deliberately restricts to Selector-Selector
/// operands only: mixing in a bare `Expr` (e.g. `Selectors.numeric() | col("x")`) is rejected
/// rather than silently promoted (a `col("x")` reasonably *could* mean `by_name("x")`, but that
/// promotion is a deliberate follow-up, not an accident -- see the plan). Note this deliberately
/// does *not* use upstream `Expr::try_into_selector`, which treats a bare `Expr::Column` as an
/// implicit single-name selector -- exactly the silent promotion this is meant to reject. The
/// Julia side already raises a `MethodError` before ever reaching here (no `Base.|(::Selector,
/// ::Expr)` method exists), so this is a backstop for anyone calling the C ABI directly.
unsafe fn expect_selector(expr: *const polars_expr_t) -> Result<Selector, String> {
    match &(*expr).inner {
        Expr::Selector(s) => Ok(s.clone()),
        _ => Err(
            "selector combinators require both operands to be Selectors (e.g. from \
             Polars.Selectors), not a plain expression"
                .to_string(),
        ),
    }
}

macro_rules! gen_selector_combinator {
    ($n:ident, $variant:ident) => {
        try_expr_fn!($n(a: *const polars_expr_t, b: *const polars_expr_t) => {
            let (a, b) = (expect_selector(a)?, expect_selector(b)?);
            Expr::Selector(Selector::$variant(Arc::new(a), Arc::new(b)))
        });
    };
}

gen_selector_combinator!(polars_expr_selector_union, Union);
gen_selector_combinator!(polars_expr_selector_difference, Difference);
gen_selector_combinator!(polars_expr_selector_exclusive_or, ExclusiveOr);
gen_selector_combinator!(polars_expr_selector_intersect, Intersect);
