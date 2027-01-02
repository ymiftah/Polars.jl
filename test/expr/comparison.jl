# normal < NaN, NaN == NaN, missing propagates
function reference_compare(a, b)
    (ismissing(a) || ismissing(b)) && return fill(missing, 6)
    an, bn = a isa AbstractFloat && isnan(a), b isa AbstractFloat && isnan(b)
    c = an && bn ? 0 : an || (!bn && a > b) ? 1 : bn || a < b ? -1 : 0
    return [c == 0, c != 0, c < 0, c <= 0, c > 0, c >= 0]
end

# every pair of `values`, column against column, against a broadcast column and against a literal
function total_ordering_failures(
        values, L, R, dummy; castl = identity, castr = identity, literal = true,
    )
    failures = Any[]
    ops(l, r) = [alias(f(l, r), "o$i") for (i, f) in enumerate((==, !=, <, <=, >, >=))]
    first_row(r) = [collect(r["o$i"])[1] for i in 1:6]
    for a in values, b in values
        # the second row keeps polars from broadcasting or shortcutting an all-null column
        df = DataFrame((; l = Union{Missing, L}[a, dummy], r = Union{Missing, R}[b, dummy]))
        df = select(df, alias(castl(col("l")), "l"), alias(castr(col("r")), "r"))
        expected = reference_compare(a, b)
        rights = Any[col("r"), Polars.first(col("r"))]
        literal && push!(rights, ismissing(b) ? lit(missing) : lit(convert(R, b)))
        for right in rights
            got = first_row(select(df, ops(col("l"), right)...))
            isequal(got, expected) || push!(failures, (a, b, got, expected))
        end
    end
    return failures
end

# py-polars: operations/test_comparison.py::test_total_ordering_float_series, ::test_total_ordering_bool_series,
# ::test_total_ordering_string_series, ::test_total_ordering_cat_series, ::test_total_ordering_binary_series
@testset "total ordering of floats, bools, strings, categoricals and binary" begin
    floats = [0.0, -0.0, -1.0, 1.0, -NaN, NaN, -Inf, Inf, missing]
    @test isempty(total_ordering_failures(floats, Float32, Float32, 0.0f0))
    @test isempty(total_ordering_failures(floats, Float64, Float32, 0.0))
    @test isempty(total_ordering_failures([missing, false, true], Bool, Bool, false))

    strings = [
        "", "foo", "bar", "fooo", "f" * "o"^11, "f" * "o"^12, "f" * "o"^61 * "m", "f" * "o"^62,
        "f" * "o"^61 * "p", missing,
    ]
    @test isempty(total_ordering_failures(strings, String, String, ""))
    @test isempty(total_ordering_failures(strings, String, String, ""; castl = cast_categorical, castr = cast_categorical, literal = false))
    @test isempty(total_ordering_failures(strings, String, String, ""; castr = cast_categorical, literal = false))
    @test isempty(total_ordering_failures(strings, String, String, ""; castl = cast_categorical))

    bytes = Union{Missing, Vector{UInt8}}[ismissing(s) ? s : Vector{UInt8}(s) for s in strings]
    @test isempty(total_ordering_failures(bytes, Vector{UInt8}, Vector{UInt8}, UInt8[]; literal = false))
end

# py-polars: operations/test_comparison.py::test_comparison_order_null_broadcasting, ::test_comparison_nulls_single,
# ::test_comparison_series_expr, ::test_comparison_expr_series
@testset "comparisons with missing and between literal vectors and columns" begin
    exprs = [
        col("v") < col("null"), col("null") < col("v"), col("v") <= col("null"), col("null") <= col("v"),
        col("v") > col("null"), col("null") > col("v"), col("v") >= col("null"), col("null") >= col("v"),
    ]
    exprs = [alias(e, "c$i") for (i, e) in enumerate(exprs)]
    for df in (DataFrame((; v = [42], null = Union{Missing, Int}[missing])), DataFrame((; v = [42, 42], null = Union{Missing, Int}[missing, missing])))
        r = select(df, exprs...)
        @test all(n -> isequal(collect(r[n]), fill(missing, size(df, 1))), names(r))
    end

    n = DataFrame((; a = Union{Missing, Bool}[missing], a2 = Union{Missing, Int}[missing], b = [true]))
    r = select(n, alias(col("a") == col("a2"), "eq"), alias(col("a") != col("a2"), "ne"), alias(col("a") == col("b"), "eqb"))
    @test all(c -> isequal(collect(r[c]), [missing]), names(r))

    va, vb = [1, 2, 3, 4, 5], [2, 3, 3, 3, 3]
    df = DataFrame((; a = va, b = vb))
    for (l, r) in ((lit(va), col("b")), (col("a"), lit(vb)))
        @test collect(select(df, alias(l == r, "o"))["o"]) == [false, false, true, false, false]
        @test collect(select(df, alias(l < r, "o"))["o"]) == [true, true, false, false, false]
    end
end

# py-polars: operations/test_comparison.py::test_struct_equality_18870, ::test_struct_nested_equality
@testset "equality of structs" begin
    S = NamedTuple{(:a,), Tuple{Int}}
    s = DataFrame((; s = Union{Missing, S}[(a = 1,), missing]))
    r = select(s, alias(col("s") == col("s"), "eq"), alias(col("s") != col("s"), "ne"))
    @test isequal(collect(r["eq"]), [true, missing]) && isequal(collect(r["ne"]), [false, missing])

    T = NamedTuple{(:foo, :bar), Tuple{Union{Missing, Int}, String}}
    v = (foo = 0, bar = "1")
    nested = DataFrame((; a = Union{Missing, T}[v, (foo = missing, bar = "1"), missing], b = T[v, v, v]))
    r = select(nested, alias(col("a") == col("b"), "eq"), alias(col("a") != col("b"), "ne"))
    @test isequal(collect(r["eq"]), [true, false, missing]) && isequal(collect(r["ne"]), [false, true, missing])
end

# py-polars: operations/test_comparison.py::test_cat_compare_with_bool, ::test_date_duration_comparison_error_25517
@testset "comparisons between unrelated dtypes raise" begin
    df = select(DataFrame((; a = ["a", "b"])), cast_categorical(col("a")))
    @test_throws PolarsError filter(df, col("a") == true)

    t = select(
        DataFrame((; d = [Date(2024, 1, 1)], n = [1])), col("d"), alias(cast_duration(col("n")), "dur"),
    )
    for e in (col("d") == col("dur"), col("d") < col("dur"), col("dur") > col("d"))
        @test_throws PolarsError select(t, e)
    end
end

# py-polars: operations/test_comparison.py::test_comparison_literal_behavior_matches_nonliteral_behavior
@testset "a literal outside the column's range compares like a column of it" begin
    bounds = BigInt[
        -(big(1) << 127), -(big(1) << 63), -(big(1) << 31), -(big(1) << 15), -(big(1) << 7), 0, (1 << 7) - 1,
        (1 << 8) - 1, (1 << 15) - 1, (1 << 16) - 1, (big(1) << 31) - 1, (big(1) << 32) - 1, (big(1) << 63) - 1,
        (big(1) << 64) - 1, (big(1) << 127) - 1, (big(1) << 128) - 1,
    ]
    column(T) = Union{Missing, T}[[typemin(T) <= v <= typemax(T) ? T(v) : missing for v in bounds]; missing]
    function compare(lf, l, r)
        es = [alias(f(l, r), n) for (n, f) in ("ne" => !=, "lt" => <, "le" => <=, "eq" => ==, "ge" => >=, "gt" => >)]
        rs = [alias(f(r, l), "r$n") for (n, f) in ("ne" => !=, "lt" => <, "le" => <=, "eq" => ==, "ge" => >=, "gt" => >)]
        return collect(select(lf, es..., rs...))
    end
    failures, cases = Any[], 0
    typepairs = ((Int8, Int64), (Int64, Int8), (Int64, UInt64), (UInt64, Int64), (UInt8, Int8), (Int32, UInt32))
    for (L, R) in typepairs
        lf = lazy(DataFrame((; l = column(L), r = column(R))))
        lmin, lmax, rmin, rmax = big.((typemin(L), typemax(L), typemin(R), typemax(R)))
        literals = Any[]
        rmax > lmax && append!(literals, [(R, lmax + 1, "l"), (R, missing, "l")])
        lmax > rmax && append!(literals, [(L, rmax + 1, "r"), (L, missing, "r")])
        rmin < lmin && append!(literals, [(R, lmin - 1, "l"), (R, missing, "l")])
        lmin < rmin && append!(literals, [(L, rmin - 1, "r"), (L, missing, "r")])
        for (D, v, column_name) in literals
            value = ismissing(v) ? cast(lit(missing), D) : lit(D(v); dtype = D)
            a = compare(lf, col(column_name), value)
            b = compare(with_columns(lf, alias(value, "value")), col(column_name), col("value"))
            cases += 1
            all(n -> isequal(collect(a[n]), collect(b[n])), names(a)) || push!(failures, (L, R, v))
        end
    end
    @test cases == 24 && isempty(failures)
end

# py-polars: operations/test_comparison.py::test_comparison_literal_downcast_flooring_datetime_ns,
# ::test_comparison_literal_downcast_flooring_datetime_us
@testset "comparing ns and us DateTime columns with coarser values" begin
    base = Dates.value(DateTime(2026, 1, 1) - DateTime(1970, 1, 1)) # milliseconds
    for (unit, per_ms, steps) in [(:ns, 1_000_000, [1_000, 1_000_000, 1_000_000_000, 86_400_000_000_000]), (:us, 1_000, [1_000, 1_000_000, 86_400_000_000])]
        t = base * per_ms
        ticks = sort([t - 1; t; t .+ steps .- 1; t .+ steps])
        df = select(DataFrame((; v = ticks)), alias(cast_datetime(col("v"); time_unit = unit), "d"))
        df = with_row_index(
            with_columns(
                df, alias(cast_datetime(lit(base * 1_000); time_unit = :us), "us"),
                alias(cast_datetime(lit(base); time_unit = :ms), "ms"), alias(cast(lit(Date(2026, 1, 1)), Date), "date"),
            )
        )
        r = select(df, alias(col("d") == col("us"), "us"), alias(col("d") == col("ms"), "ms"), alias(col("d") == col("date"), "date"))
        # rows equal to the instant, after truncating to the coarser unit
        rows(k) = findall(collect(r[k]))
        if unit == :ns
            @test rows("us") == [2, 3] && rows("ms") == [2, 3, 4, 5] && rows("date") == [2]
        else
            @test rows("us") == [2]
            @test rows("ms") == [2, 3] && rows("date") == [2]
        end
    end
end

# py-polars: operations/test_comparison.py::test_is_between_coerces_dynamic_float_bounds_28278,
# ::test_is_between_coerces_dynamic_numeric_bounds, ::test_is_between_rejects_datetime_string_28253
@testset "is_between with float, integer and string bounds" begin
    x = 1.0000001192092896 # 1 + eps(Float32)
    lower = 1.00000015
    exprs = (alias(col("x") >= lower, "binary"), alias(is_between(col("x"), lower, 2.0), "between"))
    r = select(DataFrame((; x = [x])), exprs...)
    @test collect(r["binary"]) == [false] && collect(r["between"]) == [false]
    r = select(DataFrame((; x = Float32[x])), exprs...)
    # The literal has no type of its own, so it is compared as a Float32.
    @test collect(r["binary"]) == [true] && collect(r["between"]) == [true]

    f = DataFrame((; x = [0.5, 3.5, 7.5]))
    r = select(f, alias(is_between(col("x"), 3, 7), "integer"), alias(is_between(col("x"), 3, 7.0), "mixed"))
    @test collect(r["integer"]) == [false, true, false] && collect(r["mixed"]) == [false, true, false]

    for T in (Date, DateTime)
        lf = lazy(DataFrame((; value = T[])))
        q = select(lf, is_between(col("value"), lit("2000-01-01"), lit("2000-01-02")))
        @test_throws PolarsError explain(q)
        @test_throws PolarsError collect(q)
    end
end

# polars compares a Date with a Datetime as Datetimes of the unit of the second. In nanoseconds, the dates
# outside of 1678-2262 would become nulls.
@testset "dates far away next to a DateTime" begin
    dates = [Date(2024, 1, 1), Date(9999, 12, 31), Date(1600, 1, 1), missing]
    value = DateTime(2024, 1, 1)
    df = DataFrame((; d = dates, t = [ismissing(d) ? d : DateTime(d) for d in dates]))
    result(e) = collect(select(df, e)[1])
    for column in (col("d"), col("t")), op in (==, !=, <, <=, >, >=)
        @test isequal(result(op(column, value)), [ismissing(d) ? missing : op(DateTime(d), value) for d in dates])
        @test isequal(result(op(lit(value), column)), [ismissing(d) ? missing : op(value, DateTime(d)) for d in dates])
    end
    @test collect(filter(df, col("d") >= value)["d"]) == dates[1:2]
    @test isequal(result(is_between(col("d"), value, DateTime(9999, 12, 31))), [true, true, false, missing])
    @test isequal(result(fill_null(col("t"), value)), [DateTime.(dates[1:3]); value])
    @test isequal(result(when(col("d") > value, col("d"), value)), [value, DateTime(9999, 12, 31), value, value])
    @test isequal(result(col("d") - value), [Microsecond(0); Microsecond.(DateTime.(dates[2:3]) .- value); missing])
end

# py-polars gives the same
@testset "a nanosecond column next to a DateTime" begin
    epoch = Dates.value(Nanosecond(DateTime(2024) - DateTime(1970)))
    df = select(DataFrame((; t = epoch .+ [-1, 0, 1, 999, 1000])), cast_datetime(col("t"); time_unit = :ns))
    result(op) = Int.(collect(select(df, op(col("t"), DateTime(2024)))[1]))
    @test result(==) == [0, 1, 1, 1, 0] && result(<) == [1, 0, 0, 0, 0] && result(<=) == [1, 1, 1, 1, 0]
    @test result(>=) == [0, 1, 1, 1, 1] && result(>) == [0, 0, 0, 0, 1]
end

# py-polars: operations/test_comparison.py::test_missing_equality_on_bools, ::test_struct_equality_18870,
# ::test_total_ordering_float_series, ::test_total_ordering_string_series, ::test_schema_ne_missing_9256
@testset "eq_missing / ne_missing" begin
    result(df, e) = collect(select(df, alias(e, "r"))["r"])
    flags = DataFrame((; a = [true, missing, false]))
    @test result(flags, ne_missing(col("a"), true)) == [false, true, true]
    @test result(flags, col("a") |> ne_missing(false)) == [true, true, false]
    @test result(flags, eq_missing(col("a"), missing)) == [false, true, false]
    @test result(flags, col("a") |> eq_missing(true)) == [true, false, false]
    for values in (
            [0.0, -0.0, -1.0, 1.0, -NaN, NaN, -Inf, Inf, missing], ["", "a", "aa", "é", missing],
            [(a = 1,), missing, (a = 2,), (a = missing,)], [Date(2024), missing], [[1, 2], [1], missing],
        )
        pairs = vec(collect(Iterators.product(values, values)))
        df = DataFrame((; l = first.(pairs), r = last.(pairs)))
        # NaNs are equal for polars, and so are the two zeros.
        same = [isequal(l, r) || (l isa Float64 && r isa Float64 && l == r) for (l, r) in pairs]
        @test result(df, eq_missing(col("l"), col("r"))) == same
        @test result(df, ne_missing(col("l"), col("r"))) == .!same
    end
    df = DataFrame((; a = [0, 1, missing], b = [true, false, true]))
    @test result(df, ne_missing(col("a"), 0) | col("b")) == [true, true, true]
end

@testset "a comparison with the value on the left" begin
    df = DataFrame((; x = [1, 2, missing], s = ["a", "b", "c"]))
    x = col("x")
    for f in (<, <=, >, >=, ==, !=)
        out = select(df, f(2, x))
        @test names(out) == ["x"] # that of the column, as in Python
        @test isequal(collect(out["x"]), [f(2, 1), f(2, 2), missing])
        @test names(select(df, f("b", col("s")))) == ["s"] && collect(select(df, f("b", col("s")))["s"]) == f.("b", ["a", "b", "c"])
        @test isequal(collect(select(df, f(missing, x))["x"]), [missing, missing, missing])
        # of two expressions, it is that of the first
        @test names(select(df, f(lit(2), x))) == ["literal"]
    end
end
