@testset "round" begin
    df = DataFrame((; x = [1.234, -1.234, 2.5, -2.5]))

    r = select(df, alias(Base.round(col("x"), 1), "r1"))
    @test r[:r1] ≈ [1.2, -1.2, 2.5, -2.5]

    r0 = select(df, alias(Base.round(col("x")), "r0"))
    @test r0[:r0] ≈ [1.0, -1.0, 2.0, -2.0] # :half_to_even (banker's rounding)

    df_ties = DataFrame((; x = [2.5, -2.5]))
    r_away = select(df_ties, alias(Base.round(col("x"); mode = :half_away_from_zero), "r"))
    @test r_away[:r] ≈ [3.0, -3.0]

    @test_throws ErrorException Base.round(col("x"); mode = :bogus)
end

@testset "clip_min / clip_max: single-sided clip, missing passes through" begin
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

@testset "log / sqrt / sign" begin
    df = DataFrame((; x = [1.0, 4.0, 9.0]))

    r = select(
        df, alias(Base.log(lit(2.0), col("x")), "log2"),
        alias(Base.sqrt(col("x")), "sqrt"),
        alias(Polars.sign(col("x") .- 4.0), "sign")
    )
    @test r[:log2] ≈ log2.([1.0, 4.0, 9.0])
    @test r[:sqrt] ≈ [1.0, 2.0, 3.0]
    @test isequal(collect(select(DataFrame((; x = [-8.0, 0.0, missing])), cbrt(col("x")))[:x]), [-2.0, 0.0, missing])
    @test r[:sign] == [-1.0, 0.0, 1.0]
end

@testset "is_between (py-polars test_is_between / test_is_between_data_types)" begin
    # upstream fixture is fruits_cars_df()'s A column, [1, 2, 3, 4, 5]
    df = fruits_cars_df()

    r = select(df, alias(is_between(col("A"), 2, 4), "b"))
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

    r_str = select(df_types, alias(is_between(col("str"), lit("aaa"), lit("s")), "b"))
    @test r_str[:b] == [false, false, true]

    r_dt = select(df_types, alias(is_between(col("dt"), Date(2020, 1, 15), Date(2020, 3, 1)), "b"))
    @test r_dt[:b] == [false, true, false]
end

@testset "arctan2/dot (py-polars sql/test_trigonometric.py::test_arctan2, series/test_series.py::test_dot)" begin
    # quadrant fixture straight from upstream's own arctan2 test (sql/test_trigonometric.py):
    # y/x = ±√2/2 in every sign combination, covering all four quadrants -- expected values are
    # the SQL test's ATAN2D degrees fixture converted to radians ([45,-45,135,-135]°)
    sq = sqrt(2) / 2
    df_quad = DataFrame((; y = [sq, -sq, sq, -sq], x = [sq, sq, -sq, -sq]))
    r_quad = select(df_quad, alias(arctan2(col("y"), col("x")), "a"))
    @test r_quad[:a] ≈ [π / 4, -π / 4, 3π / 4, -3π / 4]

    # dot product: sum of elementwise product
    df = DataFrame((; x = [1.0, 2.0, 3.0, 4.0]))
    r_dot = select(df, alias(dot(col("x"), col("x")), "d"))
    @test only(r_dot[:d]) == 30.0
end

@testset "entropy (py-polars series.py docstring)" begin
    df = DataFrame((; y = [1, 1, 2, 2]))
    r = select(df, alias(entropy(col("y")), "e"))
    @test only(r[:e]) ≈ 1.3296613488547582

    # curried form (keyword-only, for |> pipelines)
    r2 = select(df, alias(col("y") |> entropy(), "e"))
    @test only(r2[:e]) ≈ 1.3296613488547582

    # base=2 gives a different value than the natural-log default
    r_base2 = select(df, alias(entropy(col("y"); base = 2), "e"))
    @test only(r_base2[:e]) != only(r[:e])

    # normalize = false takes `-sum(x * log(x))` over the values as they are
    @test only(select(df, entropy(col("y"); normalize = false))[:y]) ≈ -4 * log(2)
end

@testset "lower_bound/upper_bound (py-polars series/test_series.py::test_upper_lower_bounds)" begin
    # from upstream's dtype table: integer types have their typemin/typemax, floats have
    # ±Inf rather than a finite maximum
    for (T, lo, hi) in (
            (Int8, -128, 127), (UInt64, 0, 18446744073709551615),
        )
        # upstream's fixture is an EMPTY series (`pl.Series("s", dtype=dtype)`) -- lower_bound/
        # upper_bound are dtype-derived, not data-derived, so this doubles as the empty-input case
        df = DataFrame((; x = T[]))
        r = select(df, alias(lower_bound(col("x")), "lb"), alias(upper_bound(col("x")), "ub"))
        @test only(r[:lb]) == lo
        @test only(r[:ub]) == hi
    end

    df = DataFrame((; x = Float64[]))
    r = select(df, alias(lower_bound(col("x")), "lb"), alias(upper_bound(col("x")), "ub"))
    @test isinf(only(r[:lb])) && only(r[:lb]) < 0
    @test isinf(only(r[:ub])) && only(r[:ub]) > 0
end

@testset "to_physical" begin
    df_date = DataFrame((; d = [Date(1970, 1, 2), Date(1970, 1, 1)]))
    r_date = select(df_date, alias(to_physical(col("d")), "p"))
    @test r_date[:p] == Int32[1, 0] # days since epoch

    # casting a categorical results in a UInt32 physical repr (upstream's exact assertion,
    # `s.to_physical().dtype == pl.UInt32`, series/test_series.py::test_to_physical); the
    # one of an Enum is in datatypes/enums.jl
    df_cat = DataFrame((; c = ["cat1", "cat2", "cat1"]))
    r_cat = select(df_cat, alias(cast_categorical(col("c")) |> to_physical, "p"))
    codes = collect(r_cat[:p])
    @test codes isa AbstractVector{UInt32}
    # The numbers themselves depend on which other categorical columns are still alive: all of them
    # share one table of categories.
    @test codes[1] == codes[3] != codes[2]
end

# py-polars: operations/test_abs.py::test_abs, ::test_abs_expr, ::test_builtin_abs, ::test_abs_builtin,
# ::test_abs_method, ::test_abs_series_builtin
@testset "abs: values and dtypes" begin
    for (x, expected) in [([1, -2, 3, -4], [1, 2, 3, 4]), ([1.0, -2.0, 3, -4.0], [1.0, 2.0, 3.0, 4.0])]
        df = DataFrame((; x))
        @test collect(select(df, abs(col("x")))[1]) == expected
    end
    for T in (Float16, Int8)
        r = select(DataFrame((; a = Union{Missing, T}[-1, 0, 1, missing])), abs(col("a")))["a"]
        @test isequal(collect(r), [1, 0, 1, missing]) && nonmissingtype(eltype(r)) == T
    end
end

# py-polars: operations/test_abs.py::test_abs_non_numeric, ::test_abs_date
@testset "abs of strings and dates" begin
    @test_throws PolarsError select(DataFrame((; a = ["p", "q", "r"])), abs(col("a")))
    dates = DataFrame((; date = [Date(1960, 1, 1), Date(1970, 1, 1), Date(1980, 1, 1)]))
    @test_throws PolarsError select(dates, abs(col("date")))
end

# py-polars: operations/test_clip.py::test_clip_int
@testset "clip by columns holding nulls" begin
    df = DataFrame((; a = [1, 2, 3, 4, 5, missing], min = [0, -1, 4, missing, 4, -10], max = [2, 1, 8, 5, missing, 10]))
    r = collect(
        select(
            lazy(df), alias(clip(col("a"), col("min"), col("max")), "clip"),
            alias(clip_min(col("a"), col("min")), "clip_min"), alias(clip_max(col("a"), col("max")), "clip_max"),
        )
    )
    @test isequal(collect(r["clip"]), [1, 1, 4, 4, 5, missing])
    @test isequal(collect(r["clip_min"]), [1, 2, 4, 4, 5, missing])
    @test isequal(collect(r["clip_max"]), [1, 1, 3, 4, 5, missing])
end

# py-polars: operations/test_clip.py::test_clip_bound_invalid_for_original_dtype, ::test_clip_string_input
@testset "clip: bound invalid for the dtype, string bound" begin
    @test_throws PolarsError select(DataFrame((; a = UInt32[1, 2, 3, 4])), clip(col("a"), -1, 5))

    s = DataFrame((; a = [0, 1, 2], min = [1, missing, 1]))
    @test collect(select(s, clip_min(col("a"), "min"))["a"]) == [1, 1, 2]
    @test_throws PolarsError select(s, clip_min(col("a"), lit("min")))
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

# py-polars: datatypes/test_float.py::test_nan_in_group_by_agg, ::test_nan_aggregations
@testset "NaN in max, min, nan_max and nan_min" begin
    d = DataFrame((; a = [1.0, NaN, 2.0, 3.0], b = [1, 1, 1, 1]))
    aggs = [
        alias(max(col("a")), "max"), alias(min(col("a")), "min"),
        alias(nan_max(col("a")), "nan_max"), alias(nan_min(col("a")), "nan_min"),
    ]
    for r in (select(d, aggs...), agg(group_by(d, "b"), aggs...))
        @test isequal([only(collect(r[n])) for n in ("max", "min", "nan_max", "nan_min")], [3.0, 1.0, NaN, NaN])
    end
end

@testset "degrees and radians" begin
    vals(x, e) = collect(select(DataFrame((; x)), alias(e, "r"))["r"])
    # py-polars docs: Expr.degrees, Expr.radians
    @test vals([k * Float64(π) for k in -4:4], degrees(col("x"))) ≈ collect(-720.0:180.0:720.0)
    @test vals(collect(-720:180:720), radians(col("x"))) ≈ [k * π for k in -4:4]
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
    vals(e) = values_of(df, e)
    all_of = reduce(and, [x >= z, y >= z, y == y, z <= x, y != x])
    @test vals(all_of) == [true, true, true, false, false]
    any_of = reduce(or, [x == y, x == y, y == z, cast(y, Int64) == z])
    @test vals(any_of) == [false, true, false, true, false]
    @test vals(and(x, z)) == [5, 2, 7, 4, 8]
    @test vals(or(x, z)) == [-9, 6, -1, 4, 8]

    # py-polars docs: Expr.lt
    df = DataFrame((; x = [1.0, 2.0, NaN, 3.0, missing], y = [2.0, 2.0, NaN, 4.0, 1.0]))
    @test isequal(collect(select(df, Base.lt(col("x"), col("y")))[1]), [true, false, false, true, missing])
end

@testset "names that Julia has for functions of polars" begin
    df = DataFrame((; x = [8.0, 1.0, 2.0]))
    values(e) = values_of(df, e)
    @test values(maximum(col("x"))) == [8] && values(minimum(col("x"))) == [1]
    @test values(col("x") |> maximum) == [8]
    @test values(log2(col("x"))) == [3, 0, 1] == values(log(2, col("x")))
end

# py-polars: series/test_series.py::test_round_sig_figs, ::test_truncate; operations/test_is_close.py
@testset "round_sig_figs, trunc and is_close" begin
    df = DataFrame((; x = [1.234, 0.1234, 1234.0, missing, NaN]))
    @test isequal(collect(select(df, col("x") |> round_sig_figs(2))["x"]), [1.2, 0.12, 1200.0, missing, NaN])
    @test collect(select(DataFrame((; n = [1234, -55])), round_sig_figs(col("n"), 1))["n"]) == [1000, -60]
    @test_throws PolarsError select(df, round_sig_figs(col("x"), 0))
    df = DataFrame((; x = [1.299, -1.299, missing]))
    @test isequal(collect(select(df, trunc(col("x")))["x"]), [1.0, -1.0, missing])
    @test isequal(collect(select(df, trunc(col("x"), 2))["x"]), [1.29, -1.29, missing])

    df = DataFrame((; a = [1.0, 1.0, NaN, missing, Inf, 100.0], b = [1.0 + 1.0e-10, 1.1, NaN, 1.0, Inf, 101.0]))
    run(e) = collect(select(df, r = e)["r"])
    @test isequal(run(is_close(col("a"), col("b"))), [true, false, false, missing, true, false])
    @test isequal(run(is_close(col("a"), col("b"); nans_equal = true)), [true, false, true, missing, true, false])
    @test isequal(run(is_close(col("a"), col("b"); abs_tol = 1.0)), [true, true, false, missing, true, true])
    @test isequal(run(col("a") |> is_close(1.05; rel_tol = 0.05)), [true, true, false, missing, false, false])
    @test_throws PolarsError run(is_close(col("a"), 1; rel_tol = -1.0))
    # a string is the name of a column, as in Python
    @test isequal(run(is_close(col("a"), "b")), run(is_close(col("a"), col("b"))))
    @test isequal(run(col("a") |> is_close("b"; nans_equal = true)), run(is_close(col("a"), col("b"); nans_equal = true)))
    @test_throws PolarsError run(is_close(col("a"), 1; abs_tol = -1.0))
    # as `isapprox` of Julia
    ab = collect(zip([1.0, 1.0, NaN, Inf, 100.0], [1.0 + 1.0e-10, 1.1, NaN, Inf, 101.0]))
    for options in ((;), (; atol = 1), (; rtol = 0.1), (; atol = 0.05, rtol = 0.001), (; nans = true))
        @test collect(skipmissing(run(isapprox(col("a"), col("b"); options...)))) == [isapprox(a, b; options...) for (a, b) in ab]
    end
    @test isequal(run(col("a") ≈ 1), [true, true, false, missing, false, false])
    @test isequal(run(1 ≈ col("a")), run(col("a") ≈ 1))
end

@testset "bits: of each value" begin
    df = DataFrame((; i = [0, 7, missing, -1, 12], u = Union{UInt8, Missing}[0, 255, 1, missing, 128], t = [true, false, missing, true, true]))
    of(f, name) = collect(select(df, f(col(name)))[1])
    for (f, base, i, u, t) in (
            (bitwise_count_ones, count_ones, [0, 3, missing, 64, 2], [0, 8, 1, missing, 1], [1, 0, missing, 1, 1]),
            (bitwise_count_zeros, count_zeros, [64, 61, missing, 0, 62], [8, 0, 7, missing, 7], [0, 1, missing, 0, 0]),
            (bitwise_leading_ones, leading_ones, [0, 0, missing, 64, 0], [0, 8, 0, missing, 1], [1, 0, missing, 1, 1]),
            (bitwise_leading_zeros, leading_zeros, [64, 61, missing, 0, 60], [8, 0, 7, missing, 0], [0, 1, missing, 0, 0]),
            (bitwise_trailing_ones, trailing_ones, [0, 3, missing, 64, 0], [0, 8, 1, missing, 0], [1, 0, missing, 1, 1]),
            (bitwise_trailing_zeros, trailing_zeros, [64, 0, missing, 0, 2], [8, 0, 0, missing, 7], [0, 1, missing, 0, 0]),
        )
        @test isequal(of(f, "i"), i) && isequal(of(f, "u"), u) && isequal(of(f, "t"), t)
        @test isequal(of(base, "u"), u)
        # Julia's function of a single number is the same.
        @test isequal(i, map(x -> ismissing(x) ? x : base(x), [0, 7, missing, -1, 12]))
    end
    @test_throws PolarsError select(DataFrame((; f = [1.0])), bitwise_count_ones(col("f")))
    @test_throws PolarsError select(DataFrame((; s = ["a"])), bitwise_count_ones(col("s")))
end

@testset "bits: over all values" begin
    df = DataFrame((; g = [1, 1, 2, 2, 2], x = [1, 3, missing, 2, 5], t = [true, true, missing, false, true]))
    out = agg(
        group_by(df, "g"; maintain_order = true);
        and = bitwise_and(col("x")), or = bitwise_or(col("x")), xor = bitwise_xor(col("x")), flags = bitwise_xor(col("t")),
    )
    @test out["and"] == [1, 0] && out["or"] == [3, 7] && out["xor"] == [2, 7]
    @test out["flags"] == [false, true]
    @test ismissing(only(select(head(df, 0), bitwise_and(col("x")))[1]))
    @test_throws PolarsError select(DataFrame((; f = [1.0])), bitwise_and(col("f")))
end

@testset "reinterpret" begin
    df = DataFrame((; u = Union{Missing, UInt8}[0, 255, missing], i = [1, -1, missing], f = Float32[1, 2, -1]))
    out = select(
        df, reinterpret(col("u"); signed = true), reinterpret(col("i"); signed = false), reinterpret(col("f"), UInt32),
    )
    @test isequal(collect(out["u"]), [Int8(0), Int8(-1), missing]) && eltype(out["u"]) == Union{Int8, Missing}
    @test isequal(collect(out["i"]), [UInt64(1), typemax(UInt64), missing])
    @test out["f"] == reinterpret(UInt32, Float32[1, 2, -1])
    @test isequal(collect(select(df, reinterpret(col("i"), Float64))[1])[1:2], reinterpret(Float64, [1, -1]))
    for same in (reinterpret(Float64, col("i")), reinterpret(col("i"); dtype = Float64))
        @test isequal(collect(select(df, same)[1]), collect(select(df, reinterpret(col("i"), Float64))[1]))
    end
    @test_throws "either `signed` or a type" reinterpret(col("i"))
    @test_throws ArgumentError reinterpret(col("i"); signed = true, dtype = UInt64)
    @test_throws PolarsError select(df, reinterpret(col("f"), UInt64))
    @test_throws PolarsError select(DataFrame((; s = ["a"])), reinterpret(col("s"); signed = true))
end

@testset "cumulative_eval" begin
    of(x, evaluation; options...) = collect(select(DataFrame((; x)), col("x") |> cumulative_eval(evaluation; options...))[1])
    x = [1, 2, 3, missing, 5]
    @test isequal(of(x, first(element()) - last(element())^2), [0, -3, -8, missing, -24])
    @test isequal(of(x, sum(element()); min_samples = 3), [missing, missing, 6, 6, 11])
    @test of([1, 2, 3], len(); min_samples = 0) == [1, 2, 3]
    @test isempty(of(Int[], sum(element())))
    # An evaluation that doesn't depend on the elements is repeated, from the first one with enough samples on.
    for (constant, value) in ((lit(1), 1), (lit(1) + lit(2), 3), (lit("a") |> Strings.uppercase, "A"), (when(lit(true), lit(1.5), lit(2.5)), 1.5))
        @test of(x, constant) == fill(value, 5)
        @test isequal(of(x, constant; min_samples = 2), [missing; fill(value, 4)])
        @test all(ismissing, of(x, constant; min_samples = 9)) && isempty(of(Int[], constant))
    end
    @test all(ismissing, of(x, lit(missing)))
    grouped = DataFrame((; g = [1, 1, 2], x = [1, missing, 3]))
    @test select(grouped, col("x") |> cumulative_eval(lit(1); min_samples = 1) |> over("g"))["x"] == [1, 1, 1]
    @test_throws PolarsError of([1, 2], element())
end

@testset "x_log_y, erf and erfc" begin
    df = DataFrame((; x = [0.0, 1.0, 2.0, NaN, missing], y = [0.0, 2.0, 0.0, 1.0, 1.0], i = [0, 1, 2, -4, missing], s = ["a", "b", "c", "d", "e"]))
    f(expr) = values_of(df, expr)
    @test approx_or_missing(f(col("x") |> x_log_y("y")), [0, log(2), -Inf, NaN, missing])
    @test approx_or_missing(f(x_log_y(col("x"), 2; base = 2)), [0, 1, 2, NaN, missing])
    @test approx_or_missing(f(col("x") |> Polars.erf), [0, 0.8427007929, 0.995322265, NaN, missing]; atol = 1.0e-9)
    @test approx_or_missing(f(col("i") |> Polars.erfc), [1, 0.1572992071, 0.004677734981, 1.999999985, missing]; atol = 1.0e-9)
    @test_throws PolarsError f(col("s") |> Polars.erf)
    @test_throws PolarsError f(col("s") |> x_log_y("y"))
end
