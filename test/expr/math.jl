@testset "round / clip" begin
    df = DataFrame((; x = [1.234, -1.234, 2.5, -2.5]))

    r = select(df, alias(Base.round(col("x"), 1), "r1"))
    @test r[:r1] ≈ [1.2, -1.2, 2.5, -2.5]

    r0 = select(df, alias(Base.round(col("x")), "r0"))
    @test r0[:r0] ≈ [1.0, -1.0, 2.0, -2.0] # :half_to_even (banker's rounding)

    df_ties = DataFrame((; x = [2.5, -2.5]))
    r_away = select(df_ties, alias(Base.round(col("x"); mode = :half_away_from_zero), "r"))
    @test r_away[:r] ≈ [3.0, -3.0]

    @test_throws ErrorException Base.round(col("x"); mode = :bogus)

    df2 = DataFrame((; x = [1.0, 5.0, 10.0]))
    r_clip = select(df2, alias(clip(col("x"), lit(2.0), lit(8.0)), "c"))
    @test r_clip[:c] == [2.0, 5.0, 8.0]

    # round on an integer column is a no-op (py-polars test_round_int)
    df_int = DataFrame((; x = [1, 2, 3]))
    r_int = select(df_int, alias(Base.round(col("x")), "r"))
    @test r_int[:r] == [1, 2, 3]

    # clip: a null bound (per-row, not a scalar) passes that side through unclamped -- upstream
    # test_clip_int's exact fixture, including its own missing/mixed-bound rows
    df_clip_null = DataFrame(
        (;
            a = [1, 2, 3, 4, 5, missing],
            mn = [0, -1, 4, missing, 4, -10],
            mx = [2, 1, 8, 5, missing, 10],
        )
    )
    r_clip_null = select(df_clip_null, alias(clip(col("a"), col("mn"), col("mx")), "clip"))
    @test isequal(collect(r_clip_null[:clip]), [1, 1, 4, 4, 5, missing])
end

@testset "clip_min / clip_max: single-sided clip, missing passes through (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = Union{Missing, Int}[1, 5, 10, missing]))

    r_min = select(df, alias(clip_min(col("a"), 3), "n"))
    @test isequal(collect(r_min[:n]), [3, 5, 10, missing])

    r_max = select(df, alias(clip_max(col("a"), 3), "n"))
    @test isequal(collect(r_max[:n]), [1, 3, 3, missing])

    # curried forms for |> pipelines
    r_min_curried = select(df, alias(col("a") |> clip_min(3), "n"))
    @test isequal(collect(r_min_curried[:n]), collect(r_min[:n]))
    r_max_curried = select(df, alias(col("a") |> clip_max(3), "n"))
    @test isequal(collect(r_max_curried[:n]), collect(r_max[:n]))
end

@testset "log / exp / sqrt / sign / %" begin
    df = DataFrame((; x = [1.0, 4.0, 9.0]))

    r = select(
        df, alias(Base.log(lit(2.0), col("x")), "log2"),
        alias(Polars.exp(col("x")), "exp"),
        alias(Base.sqrt(col("x")), "sqrt"),
        alias(Polars.sign(col("x") .- 4.0), "sign")
    )
    @test r[:log2] ≈ log2.([1.0, 4.0, 9.0])
    @test r[:exp] ≈ exp.([1.0, 4.0, 9.0])
    @test r[:sqrt] ≈ [1.0, 2.0, 3.0]
    @test r[:sign] == [-1.0, 0.0, 1.0]

    df2 = DataFrame((; x = [7, 8, 9, 10]))
    r2 = select(df2, alias(col("x") % lit(3), "m"))
    @test r2[:m] == [1, 2, 0, 1]
end

@testset "sqrt / log / abs domain edges and wrong-dtype (py-polars test_sqrt_neg_inf, test_log_exp, test_abs_non_numeric)" begin
    # sqrt of negative -> NaN, sqrt(0) -> 0, sqrt(Inf) -> Inf -- upstream's exact fixture
    df_sqrt = DataFrame((; val = [-Inf, -9.0, 0.0, 9.0, Inf]))
    r_sqrt = select(df_sqrt, alias(Base.sqrt(col("val")), "sqrt"))
    out_sqrt = collect(r_sqrt[:sqrt])
    @test isnan(out_sqrt[1]) && isnan(out_sqrt[2])
    @test out_sqrt[3] == 0.0 && out_sqrt[4] == 3.0 && isinf(out_sqrt[5]) && out_sqrt[5] > 0

    # log domain edges: log(0) -> -Inf, log(negative) -> NaN (base e via lit(exp(1.0)); note the
    # base comes first, matching Base.log(b, x) -- see CLAUDE.md's `@wrap_simple_ops` note)
    df_log = DataFrame((; x = [0.0, -1.0, exp(1.0)]))
    r_log = select(df_log, alias(Base.log(lit(exp(1.0)), col("x")), "ln"))
    out_log = collect(r_log[:ln])
    @test isinf(out_log[1]) && out_log[1] < 0
    @test isnan(out_log[2])
    @test out_log[3] ≈ 1.0

    # abs: missing propagates, non-numeric (String) raises a clean PolarsError rather than
    # aborting the process (Step 5 -- process-abort check, see CLAUDE.md)
    df_abs = DataFrame((; a = [-1, 0, 1, missing]))
    r_abs = select(df_abs, alias(abs(col("a")), "a"))
    @test isequal(collect(r_abs[:a]), [1, 0, 1, missing])

    df_abs_str = DataFrame((; a = ["p", "q", "r"]))
    @test_throws PolarsError select(df_abs_str, alias(abs(col("a")), "a"))
end

@testset "is_between (py-polars test_is_between / test_is_between_data_types)" begin
    # upstream fixture is fruits_cars_df()'s A column, [1, 2, 3, 4, 5]
    df = fruits_cars_df()

    r = select(df, alias(is_between(col("A"), 2, 4), "b"))
    @test r[:b] == [false, true, true, true, false]

    r = select(df, alias(is_between(col("A"), 2, 4; closed = :both), "b"))
    @test r[:b] == [false, true, true, true, false]

    r = select(df, alias(is_between(col("A"), 2, 4; closed = :none), "b"))
    @test r[:b] == [false, false, true, false, false]

    r = select(df, alias(is_between(col("A"), 2, 4; closed = :left), "b"))
    @test r[:b] == [false, true, true, false, false]

    r = select(df, alias(is_between(col("A"), 2, 4; closed = :right), "b"))
    @test r[:b] == [false, false, true, true, false]

    @test_throws ErrorException is_between(col("A"), 2, 4; closed = :bogus)

    # non-numeric bounds: strings and dates must not be silently numeric-only
    df_types = DataFrame(
        (;
            flt = [1.4, 1.2, 2.5],
            str = ["xyz", "str", "abc"],
            dt = [Date(2020, 1, 1), Date(2020, 2, 2), Date(2020, 3, 3)],
        )
    )
    r_flt = select(df_types, alias(is_between(col("flt"), 1, 2.3), "b"))
    @test r_flt[:b] == [true, true, false]

    r_str = select(df_types, alias(is_between(col("str"), "aaa", "s"), "b"))
    @test r_str[:b] == [false, false, true]

    r_dt = select(df_types, alias(is_between(col("dt"), Date(2020, 1, 15), Date(2020, 3, 1)), "b"))
    @test r_dt[:b] == [false, true, false]
end

@testset "arctan2/dot (py-polars sql/test_trigonometric.py::test_arctan2, expr/test_exprs.py::test_dot_in_group_by, series/test_series.py::test_dot)" begin
    # quadrant fixture straight from upstream's own arctan2 test (sql/test_trigonometric.py):
    # y/x = ±√2/2 in every sign combination, covering all four quadrants -- expected values are
    # the SQL test's ATAN2D degrees fixture converted to radians ([45,-45,135,-135]°)
    sq = sqrt(2) / 2
    df_quad = DataFrame((; y = [sq, -sq, sq, -sq], x = [sq, sq, -sq, -sq]))
    r_quad = select(df_quad, alias(arctan2(col("y"), col("x")), "a"))
    @test r_quad[:a] ≈ [π / 4, -π / 4, 3π / 4, -3π / 4]

    df = DataFrame((; x = [1.0, 2.0, 3.0, 4.0]))

    # arctan2(y, x) -- note the y-then-x argument order (matches upstream and C's atan2)
    r = select(df, alias(arctan2(col("x"), lit(1.0)), "a"))
    @test r[:a] ≈ atan.(df[:x], 1.0)

    # dot product: sum of elementwise product
    r_dot = select(df, alias(dot(col("x"), col("x")), "d"))
    @test only(r_dot[:d]) == 30.0

    # grouped dot, upstream's exact fixture (expr/test_exprs.py::test_dot_in_group_by): group "a"
    # is rows 1:3 of x=[1,1,1,1,1,1] against y=[1,2,3,4,5,6] -> 1+2+3=6; group "b" -> 4+5+6=15
    df_grp = DataFrame(
        (;
            group = ["a", "a", "a", "b", "b", "b"],
            gx = [1, 1, 1, 1, 1, 1],
            gy = [1, 2, 3, 4, 5, 6],
        )
    )
    r_grp = collect(agg(group_by(lazy(df_grp), "group"; maintain_order = true), alias(dot(col("gx"), col("gy")), "dot")))
    @test collect(r_grp[:group]) == ["a", "b"]
    @test collect(r_grp[:dot]) == [6, 15]

    # null propagation: dot's sum ignores the null pairwise product, matching Expr::sum
    dfm = DataFrame((; x = Union{Float64, Missing}[1.0, missing]))
    r_dot_null = select(dfm, alias(dot(col("x"), col("x")), "d"))
    @test only(r_dot_null[:d]) == 1.0

    # arctan2 null propagation
    dfm2 = DataFrame((; x = Union{Float64, Missing}[1.0, missing]))
    r_null = select(dfm2, alias(arctan2(col("x"), lit(1.0)), "a"))
    @test isequal(collect(r_null[:a]), [atan(1.0, 1.0), missing])

    # dtype coercion, not a raise: arctan2 non-strictly casts a non-float operand to Float64 --
    # confirmed against upstream Rust (`crates/polars-expr/src/dispatch/trigonometry.rs`:
    # `arctan2_on_columns` falls through to `y.cast(&DataType::Float64)?` for any non-float
    # dtype). A parseable numeric string coerces; an unparseable one becomes `missing`, it does
    # NOT raise -- unlike the unary trig functions (`sin`, `cosh`, ...), which upstream's own
    # test_trigonometric_invalid_input asserts DO raise on a String column.
    df_str = DataFrame((; a = ["1.0", "2.0", "abc"]))
    r_str = select(df_str, alias(arctan2(col("a"), col("a")), "a"))
    @test isequal(collect(r_str[:a]), [atan(1.0, 1.0), atan(2.0, 2.0), missing])

    # wrong-dtype raises cleanly for dot (Step 5 -- process-abort check)
    df_dot_str = DataFrame((; a = ["p", "q", "r"]))
    @test_throws PolarsError select(df_dot_str, alias(dot(col("a"), col("a")), "d"))
end

@testset "entropy (py-polars series.py docstring, expr/test_exprs.py::test_entropy)" begin
    df = DataFrame((; y = [1, 1, 2, 2]))
    r = select(df, alias(entropy(col("y")), "e"))
    @test only(r[:e]) ≈ 1.3296613488547582

    # curried form (keyword-only, for |> pipelines)
    r2 = select(df, alias(col("y") |> entropy(), "e"))
    @test only(r2[:e]) ≈ 1.3296613488547582

    # base=2 gives a different value than the natural-log default
    r_base2 = select(df, alias(entropy(col("y"); base = 2), "e"))
    @test only(r_base2[:e]) != only(r[:e])

    # grouped entropy, upstream's exact fixture (expr/test_exprs.py::test_entropy),
    # normalize=True (our default): three groups over id=[1,2,1,4,5,4,6,7]
    df_grp = DataFrame(
        (;
            group = ["A", "A", "A", "B", "B", "B", "B", "C"],
            id = [1, 2, 1, 4, 5, 4, 6, 7],
        )
    )
    r_grp = collect(agg(group_by(lazy(df_grp), "group"; maintain_order = true), alias(entropy(col("id"); normalize = true), "id")))
    @test collect(r_grp[:group]) == ["A", "B", "C"]
    @test collect(r_grp[:id]) ≈ [1.0397207708399179, 1.371381017771811, 0.0]

    # base/normalize default check (py-polars series.py: `def entropy(self, base=math.e, *,
    # normalize=True)`) -- Series.entropy() docstring's own example fixture
    df_doc = DataFrame((; a = [0.99, 0.005, 0.005]))
    r_doc = select(df_doc, alias(entropy(col("a"); normalize = true), "e"))
    @test only(r_doc[:e]) ≈ 0.06293300616044681

    # wrong-dtype raises cleanly rather than aborting (Step 5)
    df_str = DataFrame((; a = ["p", "q", "r"]))
    @test_throws PolarsError select(df_str, alias(entropy(col("a")), "e"))
end

@testset "lower_bound/upper_bound (py-polars series/test_series.py::test_upper_lower_bounds)" begin
    # upstream's exact dtype table -- every fixed-width integer type plus the two floats, whose
    # bounds are ±Inf rather than a finite Float32/Float64 max (a natural mismatch to check: the
    # generic `typemin`/`typemax` intuition from the integer cases does NOT extend to floats)
    for (T, lo, hi) in (
            (Int8, -128, 127), (UInt8, 0, 255),
            (Int16, -32768, 32767), (UInt16, 0, 65535),
            (Int32, -2147483648, 2147483647), (UInt32, 0, 4294967295),
            (Int64, -9223372036854775808, 9223372036854775807), (UInt64, 0, 18446744073709551615),
        )
        # upstream's fixture is an EMPTY series (`pl.Series("s", dtype=dtype)`) -- lower_bound/
        # upper_bound are dtype-derived, not data-derived, so this doubles as the empty-input case
        df = DataFrame((; x = T[]))
        r = select(df, alias(lower_bound(col("x")), "lb"), alias(upper_bound(col("x")), "ub"))
        @test only(r[:lb]) == lo
        @test only(r[:ub]) == hi
    end

    for T in (Float32, Float64)
        df = DataFrame((; x = T[]))
        r = select(df, alias(lower_bound(col("x")), "lb"), alias(upper_bound(col("x")), "ub"))
        @test isinf(only(r[:lb])) && only(r[:lb]) < 0
        @test isinf(only(r[:ub])) && only(r[:ub]) > 0
    end

    # non-empty Int64 sanity check (matches the previously live-verified fact for this batch)
    df = DataFrame((; y = [1, 1, 2, 2]))
    r = select(df, alias(lower_bound(col("y")), "lb"), alias(upper_bound(col("y")), "ub"))
    @test only(r[:lb]) == typemin(Int64)
    @test only(r[:ub]) == typemax(Int64)

    # wrong-dtype raises cleanly rather than aborting (Step 5)
    df_str = DataFrame((; a = ["p", "q", "r"]))
    @test_throws PolarsError select(df_str, alias(lower_bound(col("a")), "lb"))
end

@testset "to_physical" begin
    df = DataFrame((; y = [1, 1, 2, 2]))
    r = select(df, alias(to_physical(col("y")), "p"))
    @test r[:p] == [1, 1, 2, 2] # already-physical dtype: unchanged

    df_date = DataFrame((; d = [Date(1970, 1, 2), Date(1970, 1, 1)]))
    r_date = select(df_date, alias(to_physical(col("d")), "p"))
    @test r_date[:p] == Int32[1, 0] # days since epoch

    # casting a categorical results in a UInt32 physical repr (upstream's exact assertion,
    # `s.to_physical().dtype == pl.UInt32`, series/test_series.py::test_to_physical); this
    # package has no `Enum` dtype (upstream's other to_physical case, Enum -> UInt8), so that half
    # of the upstream test doesn't port -- see the parity note's Step 8 divergence entry
    df_cat = DataFrame((; c = ["cat1", "cat2", "cat1"]))
    r_cat = select(df_cat, alias(cast_categorical(col("c")) |> to_physical, "p"))
    codes = collect(r_cat[:p])
    @test codes isa AbstractVector{UInt32}
    # The numbers themselves depend on which other categorical columns are still alive: all of them
    # share one table of categories.
    @test codes[1] == codes[3] != codes[2]
end

# py-polars: operations/test_abs.py::test_abs, ::test_abs_series_duration, ::test_abs_expr, ::test_builtin_abs, ::test_abs_builtin,
# ::test_abs_method, ::test_abs_duration, ::test_abs_overflow_wrapping, ::test_abs_unsigned_int, ::test_abs_series_builtin
@testset "abs: values and dtypes" begin
    for (x, expected) in [([1, -2, 3, -4], [1, 2, 3, 4]), ([1.0, -2.0, 3, -4.0], [1.0, 2.0, 3.0, 4.0])]
        df = DataFrame((; x))
        @test collect(select(df, abs(col("x")))[1]) == expected
        @test collect(select(df, Polars.abs(col("x")))[1]) == expected
        @test collect(select(df, abs(lit(x)))[1]) == expected
    end
    for T in (Float16, Float32, Float64, Int8, Int16, Int32, Int64)
        r = select(DataFrame((; a = Union{Missing, T}[-1, 0, 1, missing])), abs(col("a")))["a"]
        @test isequal(collect(r), [1, 0, 1, missing]) && nonmissingtype(eltype(r)) == T
    end
    d = DataFrame((; a = Union{Missing, Microsecond}[Microsecond(Hour(1)), Microsecond(Hour(-1)), Microsecond(Day(-2)), missing]))
    @test isequal(
        collect(select(d, abs(col("a")))["a"]),
        [Microsecond(Hour(1)), Microsecond(Hour(1)), Microsecond(Day(2)), missing],
    )
    for (T, x) in [(Int8, Int8[-128]), (UInt8, UInt8[1, 2, 3])]
        r = select(DataFrame((; a = x)), abs(col("a")))["a"]
        @test collect(r) == x && eltype(r) == T
    end
end

# py-polars: operations/test_abs.py::test_abs_decimal, ::test_abs_non_numeric, ::test_abs_date
@testset "abs of decimals, strings and dates" begin
    dec = select(DataFrame((; a = ["-1.5", "0.0", "5.0", missing])), cast_decimal(col("a"), 38, 1))
    r = select(dec, abs(col("a")))
    @test occursin("decimal[38,1]", Polars.native_repr(r))
    @test isequal(collect(select(r, cast(col("a"), String))[1]), ["1.5", "0.0", "5.0", missing])

    @test_throws PolarsError select(DataFrame((; a = ["p", "q", "r"])), abs(col("a")))
    dates = DataFrame((; date = [Date(1960, 1, 1), Date(1970, 1, 1), Date(1980, 1, 1)]))
    @test_throws PolarsError select(dates, abs(col("date")))
end

# py-polars: operations/test_clip.py::test_clip_int, ::test_clip_float, ::test_clip_datetime
@testset "clip by columns holding nulls: integers, floats, datetimes" begin
    exprs = (
        alias(clip(col("a"), col("min"), col("max")), "clip"),
        alias(clip_min(col("a"), col("min")), "clip_min"),
        alias(clip_max(col("a"), col("max")), "clip_max"),
    )
    check(data, expected) = begin
        r = collect(select(lazy(DataFrame(data)), exprs...))
        for (name, v) in zip(("clip", "clip_min", "clip_max"), expected)
            @test isequal(collect(r[name]), v)
        end
    end
    check(
        (; a = [1, 2, 3, 4, 5, missing], min = [0, -1, 4, missing, 4, -10], max = [2, 1, 8, 5, missing, 10]),
        ([1, 1, 4, 4, 5, missing], [1, 2, 4, 4, 5, missing], [1, 1, 3, 4, 5, missing]),
    )
    check(
        (;
            a = [1.0, 2.0, 3.0, 4.0, 5.0, missing], min = [0.0, -1.0, 4.0, missing, 4.0, missing],
            max = [2.0, 1.0, 8.0, 5.0, missing, missing],
        ),
        ([1.0, 1.0, 4.0, 4.0, 5.0, missing], [1.0, 2.0, 4.0, 4.0, 5.0, missing], [1.0, 1.0, 3.0, 4.0, 5.0, missing]),
    )
    a = [DateTime(1995, 6, 5, 10, 30), DateTime(1995, 6, 5), DateTime(2023, 10, 20, 18, 30, 6), missing, DateTime(2023, 9, 24), DateTime(2000, 1, 10)]
    lo = [DateTime(1995, 6, 5, 10, 29), DateTime(1996, 6, 5), DateTime(2020, 9, 24), DateTime(2020, 1, 1), missing, DateTime(2000, 1, 1)]
    hi = [DateTime(1995, 7, 21, 10, 30), DateTime(2000, 1, 1), DateTime(2023, 9, 20, 18, 30, 6), DateTime(2000, 1, 1), DateTime(1993, 3, 13), missing]
    check(
        (; a, min = lo, max = hi),
        (
            [a[1], lo[2], hi[3], missing, hi[5], a[6]],
            [a[1], lo[2], a[3], missing, a[5], a[6]],
            [a[1], a[2], hi[3], missing, hi[5], a[6]],
        ),
    )
end

# py-polars: operations/test_clip.py::test_clip_non_numeric_dtype_fails, ::test_clip_bound_invalid_for_original_dtype,
# ::test_clip_unequal_lengths_22018, ::test_clip_string_input
@testset "clip: wrong dtype, wrong length, string bound" begin
    @test_throws PolarsError select(DataFrame((; a = ["a", "b", "c"])), clip(col("a"), lit("b"), lit("z")))
    @test_throws PolarsError select(DataFrame((; a = UInt32[1, 2, 3, 4])), clip(col("a"), -1, 5))

    df = DataFrame((; a = [1, 2, 3]))
    two, three = lit([1, 2]), lit([1, 2, 3])
    for e in (clip_min(col("a"), two), clip_max(col("a"), two), clip(col("a"), two, three), clip(col("a"), three, two))
        @test_throws PolarsError select(df, e)
    end

    s = DataFrame((; a = [0, 1, 2], min = [1, missing, 1]))
    @test collect(select(s, clip_min(col("a"), col("min")))["a"]) == [1, 1, 2]
    # a string bound is a literal, not a column name as in py-polars
    @test_throws PolarsError select(s, clip_min(col("a"), "min"))
end

# py-polars: operations/test_clip.py::test_clip_decimal
@testset "clip of a decimal column" begin
    bound(x) = cast_decimal(lit(x), 21, 1)
    ser = select(DataFrame((; a = ["1.1", "2.2", "3.3"])), cast_decimal(col("a"), 21, 1))
    for (e, expected) in [
            (clip(col("a"), bound("1.5"), bound("2.5")), ["1.5", "2.2", "2.5"]),
            (clip_min(col("a"), bound("1.5")), ["1.5", "2.2", "3.3"]),
            (clip_max(col("a"), bound("2.5")), ["1.1", "2.2", "2.5"]),
        ]
        r = select(ser, e)
        @test occursin("decimal[21,1]", Polars.native_repr(r))
        @test collect(select(r, cast(col("a"), String))[1]) == expected
    end
end

# py-polars: operations/test_clip.py::test_clip_mixed_scalar_series_bound_with_nulls_27086,
# ::test_clip_mixed_scalar_series_bound_with_nulls_lazy_27086, ::test_clip_bound_nan
@testset "clip mixing scalar and column bounds, with nulls and NaN" begin
    N = Union{Int, Missing}
    s(x) = lit(Vector{N}(x))
    null = cast(lit(missing), Int64)
    for (x, e, expected) in [
            ([0, 5, 8], clip(col("x"), 2, s([missing, 6, 7])), [2, 5, 7]),
            ([8, 5, 8], clip(col("x"), s([missing, 1, 3]), 6), [6, 5, 6]),
            ([missing, 5, 8], clip(col("x"), 2, s([missing, 6, 7])), [missing, 5, 7]),
            ([missing, 5, 8], clip(col("x"), s([missing, 1, 3]), 6), [missing, 5, 6]),
            ([0, 5, 8], clip(col("x"), null, s([3, 4, 9])), [0, 4, 8]),
            ([0, 5, 8], clip(col("x"), s([1, 6, 3]), null), [1, 6, 8]),
            ([0, 5, 8], clip(col("x"), null, null), [0, 5, 8]),
            ([0, 5, 8], clip_min(col("x"), s([missing, 3, 3])), [0, 5, 8]),
            ([0, 5, 8], clip_max(col("x"), s([missing, 4, 4])), [0, 4, 4]),
        ]
        @test isequal(collect(select(DataFrame((; x = Vector{N}(x))), e)[1]), expected)
    end

    lf = lazy(DataFrame((; a = [0, 5, 8], upper = [missing, 6, 7])))
    @test collect(collect(select(lf, clip(col("a"), 2, col("upper"))))["a"]) == [2, 5, 7]
    lf = lazy(DataFrame((; a = [8, 5, 8], lower = [missing, 1, 3])))
    @test collect(collect(select(lf, clip(col("a"), col("lower"), 6)))["a"]) == [6, 5, 6]
    lf = lazy(DataFrame((; a = [missing, 5, 8], upper = [missing, 6, 7])))
    @test isequal(collect(collect(select(lf, clip(col("a"), 2, col("upper"))))["a"]), [missing, 5, 7])

    f = DataFrame((; a = [1.0, 2.0]))
    for e in (clip(col("a"), NaN, NaN), clip_min(col("a"), NaN), clip_max(col("a"), NaN))
        @test collect(select(f, e)["a"]) == [1.0, 2.0]
    end
end

# py-polars: operations/test_bitwise.py::test_bitwise_integral_schema, ::test_bitwise_single_null_value_schema
@testset "schema of & | xor with integers and with missing" begin
    lf = lazy(DataFrame((; a = [1, 2], b = [3, 4])))
    for op in (&, |)
        @test collect_schema(select(lf, op(col("a"), col("b")))).types == (Union{Missing, Int64},)
    end
    df = DataFrame((; a = [true, true]))
    for e in (col("a") & missing, col("a") | missing, xor(col("a"), lit(missing)))
        s = collect_schema(select(lazy(df), e))
        @test s.names == (:a,) && s.types == (Union{Missing, Bool},)
    end
end

# py-polars: datatypes/test_integer.py::test_integer_float_functions, ::test_int_negate_operation,
# ::test_compare_zero_with_uint64_16798
@testset "float predicates on integers, bitwise not, UInt64 compared to zero" begin
    df = DataFrame((; a = [1, 2]))
    r = select(
        df, alias(Polars.is_finite(col("a")), "finite"), alias(Polars.is_infinite(col("a")), "infinite"),
        alias(Polars.is_nan(col("a")), "nan"), alias(!Polars.is_nan(col("a")), "not_nan"),
    )
    @test [collect(r[n]) for n in names(r)] == [[true, true], [false, false], [false, false], [true, true]]

    r = select(DataFrame((; a = [1, 2, 3, 4, 50912341409])), !col("a"))
    @test collect(r["a"]) == [-2, -3, -4, -5, -50912341410]

    u = DataFrame((; a = UInt64[UInt64(1) << 63, 0]))
    @test collect(select(u, col("a") >= 0)["a"]) == [true, true]
    @test collect(select(u, col("a") == 0)["a"]) == [false, true]
end

# py-polars: datatypes/test_float.py::test_nan_in_group_by_agg, ::test_nan_aggregations, ::test_sorted_nan_max_12931
@testset "NaN in max, min, nan_max, nan_min and arg_max" begin
    df = DataFrame((; key = fill("a", 4), value = [18.58, 18.78, NaN, 18.63], bar = fill(0, 4)))
    for (f, expected) in [(max, 18.78), (min, 18.58)]
        @test collect(agg(group_by(df, "bar", "key"), f(col("value")))["value"]) == [expected]
    end

    d = DataFrame((; a = [1.0, NaN, 2.0, 3.0], b = [1, 1, 1, 1]))
    aggs = [
        alias(max(col("a")), "max"), alias(min(col("a")), "min"),
        alias(nan_max(col("a")), "nan_max"), alias(nan_min(col("a")), "nan_min"),
    ]
    for r in (select(d, aggs...), agg(group_by(d, "b"), aggs...))
        @test isequal([only(collect(r[n])) for n in ("max", "min", "nan_max", "nan_min")], [3.0, 1.0, NaN, NaN])
    end

    for desc in (true, false), (x, m, am) in [
                ([1.0, 2.0, NaN], 2.0, 1), ([NaN, NaN, NaN], NaN, desc ? 2 : 0), ([1.0, 2.0, 3.0], 3.0, desc ? 0 : 2),
            ]
        s = sort(DataFrame((; x)), "x"; rev = desc)
        r = select(s, alias(max(col("x")), "max"), alias(arg_max(col("x")), "arg_max"))
        @test isequal(only(collect(r["max"])), m)
        @test only(collect(r["arg_max"])) == am # 0-based, as in py-polars
    end
end

# py-polars: datatypes/test_float.py::test_unique, ::test_group_by_float, ::test_first_last_distinct
@testset "-0.0 equals 0.0 and NaN equals -NaN in unique, group_by and distinct" begin
    for (x, expected) in [
            ([-0.0, -NaN, 0.0, missing, 1.0, NaN], [0.0, NaN, missing, 1.0]),
            ([-0.0, -NaN, 0.0, 1.0, NaN], [0.0, NaN, 1.0]),
        ]
        s = DataFrame((; x))
        u = collect(select(s, unique(col("x")))["x"])
        @test length(u) == length(expected) && all(v -> any(w -> isequal(v, w) || coalesce(v == w, false), u), expected)
        for e in (unique(col("x"); maintain_order = true), gather(col("x"), arg_unique(col("x"))))
            out = collect(select(s, e)["x"])
            # `==` for the zeros, whose sign upstream does not look at either
            @test length(out) == length(expected) && all(isequal(a, b) || coalesce(a == b, false) for (a, b) in zip(out, expected))
        end
        @test only(collect(select(s, n_unique(col("x")))["x"])) == length(expected)
    end

    x = [-0.0, 0.0, -NaN, NaN, 1.0, missing]
    df = with_columns(with_row_index(DataFrame((; x))), alias(lit("a"), "a"))
    groups = [[0, 1], [2, 3], [4], [5]]
    for keys in (["x"], ["x", "a"]), maintain_order in (true, false), dropped in (true, false)
        input = dropped ? drop_nulls(df) : df
        r = agg(group_by(input, keys...; maintain_order), col("index"))
        r = sort(r, Lists.get(col("index"), 0))
        @test collect(r["index"]) == (dropped ? groups[1:3] : groups)
    end

    r = select(DataFrame((; x)), alias(is_first_distinct(col("x")), "f"), alias(is_last_distinct(col("x")), "l"))
    @test collect(r["f"]) == [true, false, true, false, true, true]
    @test collect(r["l"]) == [false, true, false, true, true, true]
end

# py-polars: datatypes/test_float.py::test_joins
@testset "joins match -0.0 with 0.0 and NaN with NaN" begin
    x = [-0.0, 0.0, -NaN, NaN, 1.0, missing]
    df = with_columns(with_row_index(DataFrame((; x))), alias(lit("a"), "a"))
    rhs = with_columns(DataFrame((; x = [0.0, NaN, 3.0])), alias(lit("a"), "a"), alias(lit(true), "rhs"))
    values(r, name) = collect(r[name])
    for on in ("x", ["x", "a"])
        @test isequal(values(sort(leftjoin(df, rhs, on), "index"), "rhs"), [true, true, true, true, missing, missing])
        @test values(sort(innerjoin(df, rhs, on), "index"), "index") == [0, 1, 2, 3]
        @test isequal(
            values(sort(outerjoin(df, rhs, on), "index"; nulls_last = true), "rhs"),
            [true, true, true, true, missing, missing, true],
        )
        s = values(sort(semijoin(df, rhs, on), "index"; nulls_last = true), "x")
        @test length(s) == 4 && s[1:2] == [0.0, 0.0] && all(isnan, s[3:4])
        @test isequal(values(sort(antijoin(df, rhs, on), "index"; nulls_last = true), "x"), [1.0, missing])
    end
    # a NaN never matches in an asof join, as it is further than any tolerance
    r = sort(join_asof(sort(df, "x"), sort(rhs, "x"), "x"; tolerance = 0), "index")
    @test isequal(values(r, "rhs"), [true, true, missing, missing, missing, missing])
end

@testset "degrees, radians and arctan2" begin
    vals(x, e) = collect(select(DataFrame((; x)), alias(e, "r"))["r"])
    # py-polars docs: Expr.degrees, Expr.radians
    @test vals([k * Float64(π) for k in -4:4], degrees(col("x"))) ≈ collect(-720.0:180.0:720.0)
    @test vals(collect(-720:180:720), radians(col("x"))) ≈ [k * π for k in -4:4]
    for f in (degrees, radians)
        @test isempty(vals(Float64[], f(col("x"))))
        @test_throws PolarsError select(DataFrame((; x = ["1"])), f(col("x")))
    end
    @test isempty(vals(Float64[], arctan2(col("x"), col("x"))))
end

@testset "not, and, or, lt" begin
    # py-polars docs: Expr.not_
    df = DataFrame((; valid = [true, false, missing, false, true], int_code = [1, 0, 2, missing, -1]))
    r = select(df, Polars.not(col("valid")), Polars.not(col("int_code")))
    @test isequal(collect(r["valid"]), [false, true, missing, true, false])
    @test isequal(collect(r["int_code"]), [-2, -1, -3, missing, 0])

    # py-polars docs: Expr.and_, Expr.or_
    df = DataFrame((; x = [5, 6, 7, 4, 8], y = [1.5, 2.5, 1.0, 4.0, -5.75], z = [-9, 2, -1, 4, 8]))
    x, y, z = col("x"), col("y"), col("z")
    vals(e) = collect(select(df, alias(e, "r"))["r"])
    all_of = reduce(and, [x >= z, y >= z, y == y, z <= x, y != x])
    @test vals(all_of) == [true, true, true, false, false]
    any_of = reduce(or, [x == y, x == y, y == z, cast(y, Int64) == z])
    @test vals(any_of) == [false, true, false, true, false]
    @test vals(and(x, z)) == [5, 2, 7, 4, 8]
    @test vals(or(x, z)) == [-9, 6, -1, 4, 8]

    # py-polars docs: Expr.lt
    df = DataFrame((; x = [1.0, 2.0, NaN, 3.0, missing], y = [2.0, 2.0, NaN, 4.0, 1.0]))
    @test isequal(collect(select(df, Base.lt(col("x"), col("y")))[1]), [true, false, false, true, missing])

    empty = DataFrame((; x = Bool[]))
    for e in (Polars.not(col("x")), and(col("x"), col("x")), or(col("x"), col("x")), Base.lt(col("x"), col("x")))
        @test isempty(collect(select(empty, e)[1]))
    end
    strings = DataFrame((; x = ["a"]))
    for e in (Polars.not(col("x")), and(col("x"), col("x")), or(col("x"), col("x")))
        @test_throws PolarsError select(strings, e)
    end
end
