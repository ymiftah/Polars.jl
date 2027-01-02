use super::*;

expr_fn!(polars_expr_str_to_uppercase(a: Expr) => a.str().to_uppercase());
expr_fn!(polars_expr_str_to_lowercase(a: Expr) => a.str().to_lowercase());
expr_fn!(polars_expr_str_to_titlecase(a: Expr) => a.str().to_titlecase());
expr_fn!(polars_expr_str_len_bytes(a: Expr) => a.str().len_bytes());
expr_fn!(polars_expr_str_reverse(a: Expr) => a.str().reverse());
expr_fn!(polars_expr_str_len_chars(a: Expr) => a.str().len_chars());
expr_fn!(polars_expr_str_escape_regex(a: Expr) => a.str().escape_regex());

expr_fn!(polars_expr_str_starts_with(a: Expr, b: Expr) => a.str().starts_with(b));
expr_fn!(polars_expr_str_ends_with(a: Expr, b: Expr) => a.str().ends_with(b));
expr_fn!(polars_expr_str_contains_literal(a: Expr, b: Expr) => a.str().contains_literal(b));

expr_fn!(polars_expr_str_strip_chars(a: Expr, b: Expr) => a.str().strip_chars(b));
expr_fn!(polars_expr_str_strip_prefix(a: Expr, b: Expr) => a.str().strip_prefix(b));
expr_fn!(polars_expr_str_strip_suffix(a: Expr, b: Expr) => a.str().strip_suffix(b));
expr_fn!(polars_expr_str_split(a: Expr, b: Expr) => a.str().split(b));
expr_fn!(polars_expr_str_split_inclusive(a: Expr, b: Expr) => a.str().split_inclusive(b));
expr_fn!(polars_expr_str_extract_all(a: Expr, b: Expr) => a.str().extract_all(b));
expr_fn!(polars_expr_str_zfill(a: Expr, b: Expr) => a.str().zfill(b));
expr_fn!(polars_expr_str_head(a: Expr, b: Expr) => a.str().head(b));
expr_fn!(polars_expr_str_tail(a: Expr, b: Expr) => a.str().tail(b));
expr_fn!(polars_expr_str_strip_chars_start(a: Expr, b: Expr) => a.str().strip_chars_start(b));
expr_fn!(polars_expr_str_strip_chars_end(a: Expr, b: Expr) => a.str().strip_chars_end(b));

expr_fn!(polars_expr_str_replace_n(a: Expr, pat: Expr, value: Expr, literal: bool, n: i64) => {
    a.str().replace_n(pat, value, literal, n)
});

expr_fn!(
    /// Struct-typed split: exactly `n` fields, the remainder (if any) folded into the last one.
    /// Distinct from `polars_expr_str_split` above, which produces a variable-length `List<String>`.
    polars_expr_str_splitn(a: Expr, by: Expr, n: usize) => a.str().splitn(by, n)
);

expr_fn!(polars_expr_str_split_regex(a: Expr, pat: Expr, strict: bool, inclusive: bool) => {
    if inclusive {
        a.str().split_regex_inclusive(pat, strict)
    } else {
        a.str().split_regex(pat, strict)
    }
});

expr_fn!(polars_expr_str_split_exact_inclusive(a: Expr, by: Expr, n: usize) => {
    a.str().split_exact_inclusive(by, n)
});

expr_fn!(polars_expr_str_split_exact(a: Expr, by: Expr, n: usize) => a.str().split_exact(by, n));

try_expr_fn!(
    /// Aggregating join-with-separator across *all* rows into a single value (upstream `str.join`,
    /// the replacement for the deprecated `str.concat`) -- distinct from `Lists.join` above, which
    /// joins each row's own list independently. `delimiter` is a plain string (not an `Expr`) because
    /// the aggregation itself has no per-row context to evaluate a column expression against.
    polars_expr_str_join(
        a: Expr,
        delimiter: *const u8,
        delimiter_len: usize,
        ignore_nulls: bool,
    ) => {
        let delimiter = read_str(delimiter, delimiter_len)?;
        a.str().join(delimiter, ignore_nulls)
    }
);

try_expr_fn!(
    /// Named-capture-group regex extraction into a `Struct` column (one field per named group).
    /// `pat` is a plain string, not an `Expr` -- upstream compiles the regex at plan time to
    /// determine the output `Struct`'s schema (field names/count), so it cannot vary per row.
    polars_expr_str_extract_groups(a: Expr, pat: *const u8, pat_len: usize) => {
        let pat = read_str(pat, pat_len)?;
        a.str().extract_groups(pat)?
    }
);

expr_fn!(polars_expr_str_contains(a: Expr, pat: Expr, strict: bool) => {
    a.str().contains(pat, strict)
});

expr_fn!(polars_expr_str_slice(a: Expr, offset: Expr, length: Expr) => {
    a.str().slice(offset, length)
});

expr_fn!(
    /// Position (not just presence, unlike `contains`) of the first regex match.
    polars_expr_str_find(a: Expr, pat: Expr, strict: bool) => a.str().find(pat, strict)
);

expr_fn!(polars_expr_str_find_literal(a: Expr, pat: Expr) => a.str().find_literal(pat));

fn read_char(codepoint: u32) -> Result<char, String> {
    char::from_u32(codepoint)
        .ok_or_else(|| format!("{codepoint} is not a valid Unicode scalar value"))
}

try_expr_fn!(
    /// `fill_char` crosses the FFI boundary as a `u32` codepoint (there is no C `char32_t` binding on
    /// the Julia side) and is fallible since not every `u32` is a valid Unicode scalar value.
    polars_expr_str_pad_start(a: Expr, length: Expr, fill_char: u32) => {
        a.str().pad_start(length, read_char(fill_char)?)
    }
);

try_expr_fn!(polars_expr_str_pad_end(a: Expr, length: Expr, fill_char: u32) => {
    a.str().pad_end(length, read_char(fill_char)?)
});

expr_fn!(polars_expr_str_replace(a: Expr, pat: Expr, value: Expr, literal: bool) => {
    a.str().replace(pat, value, literal)
});

expr_fn!(polars_expr_str_replace_all(a: Expr, pat: Expr, value: Expr, literal: bool) => {
    a.str().replace_all(pat, value, literal)
});

expr_fn!(polars_expr_str_extract(a: Expr, pat: Expr, group_index: usize) => {
    a.str().extract(pat, group_index)
});

expr_fn!(polars_expr_str_count_matches(a: Expr, pat: Expr, literal: bool) => {
    a.str().count_matches(pat, literal)
});

fn string_literal(s: &str) -> Expr {
    Expr::Literal(LiteralValue::Scalar(Scalar::new(
        DataType::String,
        AnyValue::StringOwned(PlSmallStr::from_str(s)),
    )))
}

try_expr_fn!(polars_expr_str_to_date(
    expr: Expr,
    format: *const u8,
    format_len: usize,
    strict: bool,
    exact: bool,
) => {
    let format = read_opt_str(format, format_len)?;
    let options = StrptimeOptions {
        format,
        strict,
        exact,
        cache: true,
    };
    expr.str().to_date(options)
});

try_expr_fn!(polars_expr_str_to_datetime(
    expr: Expr,
    format: *const u8,
    format_len: usize,
    time_unit: polars_time_unit_t,
    strict: bool,
    exact: bool,
) => {
    let format = read_opt_str(format, format_len)?;
    let options = StrptimeOptions {
        format,
        strict,
        exact,
        cache: true,
    };
    let time_unit = time_unit.to_time_unit()?;
    expr.str()
        .to_datetime(Some(time_unit), None, options, string_literal("raise"))
});

try_expr_fn!(
    /// As `polars_expr_str_to_datetime`, but into a time zone. `ambiguous` is what to do with a time that
    /// the zone has twice.
    polars_expr_str_to_datetime_in_zone(
        expr: Expr,
        format: *const u8,
        format_len: usize,
        time_unit: polars_time_unit_t,
        tz: *const u8,
        tz_len: usize,
        strict: bool,
        exact: bool,
        ambiguous: Expr,
    ) => {
        let options = StrptimeOptions {
            format: read_opt_str(format, format_len)?,
            strict,
            exact,
            cache: true,
        };
        let time_unit = time_unit.to_time_unit()?;
        let time_zone = read_time_zone(tz, tz_len)?;
        expr.str().to_datetime(Some(time_unit), time_zone, options, ambiguous)
    }
);

try_expr_fn!(
    polars_expr_str_to_integer(a: Expr, base: Expr, dtype: polars_value_type_t, strict: bool) => {
        a.str().to_integer(base, Some(dtype.to_dtype()?), strict)
    }
);

try_expr_fn!(
    /// As `polars_expr_str_to_integer`, into the dtype of `dtype`, whose values aren't read: `polars_value_type_t` has no
    /// integers of 128 bits.
    polars_expr_str_to_integer_of(a: Expr, base: Expr, dtype: *const polars_series_t, strict: bool) => {
        a.str().to_integer(base, Some((*dtype).inner.dtype().clone()), strict)
    }
);

try_expr_fn!(
    /// The dtype is that of `dtype`, whose values aren't read.
    polars_expr_str_json_decode(expr: Expr, dtype: *const polars_series_t) => {
        expr.str().json_decode((*dtype).inner.dtype().clone())
    }
);

expr_fn!(polars_expr_str_json_path_match(a: Expr, b: Expr) => a.str().json_path_match(b));

try_expr_fn!(polars_expr_str_contains_any(
    expr: Expr,
    patterns: Expr,
    ascii_case_insensitive: bool,
) => {
    expr.str().contains_any(patterns, ascii_case_insensitive)
});

try_expr_fn!(polars_expr_str_to_time(
    expr: Expr,
    format: *const u8,
    format_len: usize,
    strict: bool,
) => {
    let options = StrptimeOptions {
        format: read_opt_str(format, format_len)?,
        strict,
        exact: true,
        cache: true,
    };
    expr.str().to_time(options)
});

try_expr_fn!(polars_expr_str_replace_many(
    expr: Expr,
    patterns: Expr,
    replace_with: Expr,
    ascii_case_insensitive: bool,
    leftmost: bool,
) => {
    expr.str().replace_many(patterns, replace_with, ascii_case_insensitive, leftmost)
});

try_expr_fn!(polars_expr_str_extract_many(
    expr: Expr,
    patterns: Expr,
    ascii_case_insensitive: bool,
    overlapping: bool,
    leftmost: bool,
) => {
    expr.str().extract_many(patterns, ascii_case_insensitive, overlapping, leftmost)
});

try_expr_fn!(polars_expr_str_find_many(
    expr: Expr,
    patterns: Expr,
    ascii_case_insensitive: bool,
    overlapping: bool,
    leftmost: bool,
) => {
    expr.str().find_many(patterns, ascii_case_insensitive, overlapping, leftmost)
});

#[repr(C)]
#[allow(dead_code)] // the values are made in Julia
pub enum polars_transfer_encoding_t {
    PolarsTransferEncodingHex,
    PolarsTransferEncodingBase64,
}

try_expr_fn!(polars_expr_str_encode(expr: Expr, encoding: polars_transfer_encoding_t) => {
    match encoding {
        polars_transfer_encoding_t::PolarsTransferEncodingHex => expr.str().hex_encode(),
        polars_transfer_encoding_t::PolarsTransferEncodingBase64 => expr.str().base64_encode(),
    }
});

try_expr_fn!(
    /// The result is a Binary column.
    polars_expr_str_decode(expr: Expr, encoding: polars_transfer_encoding_t, strict: bool) => {
        match encoding {
            polars_transfer_encoding_t::PolarsTransferEncodingHex => expr.str().hex_decode(strict),
            polars_transfer_encoding_t::PolarsTransferEncodingBase64 => {
                expr.str().base64_decode(strict)
            }
        }
    }
);

c_enum! {
    pub enum polars_unicode_form_t => UnicodeForm, fn to_unicode_form {
        PolarsUnicodeFormNfc => NFC,
        PolarsUnicodeFormNfkc => NFKC,
        PolarsUnicodeFormNfd => NFD,
        PolarsUnicodeFormNfkd => NFKD,
    }
}

try_expr_fn!(polars_expr_str_normalize(expr: Expr, form: polars_unicode_form_t) => {
    expr.str().normalize(form.to_unicode_form())
});

expr_fn!(polars_expr_str_to_decimal(expr: Expr, scale: usize) => expr.str().to_decimal(scale));

expr_fn!(polars_expr_str_from_code_point(a: Expr) => a.str().from_code_point());
