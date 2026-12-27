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
# ::test_comparison_series_expr, ::test_comparison_expr_expr, ::test_comparison_expr_series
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
    expected = (
        [false, false, true, false, false], [true, true, false, true, true], [true, true, false, false, false],
        [true, true, true, false, false], [false, false, false, true, true], [false, false, true, true, true],
    )
    for (l, r) in ((lit(va), col("b")), (col("a"), col("b")), (col("a"), lit(vb)))
        for (op, e) in zip((==, !=, <, <=, >, >=), expected)
            @test collect(select(df, alias(op(l, r), "o"))["o"]) == e
        end
    end
end

# py-polars: operations/test_comparison.py::test_struct_equality_18870, ::test_struct_nested_equality,
# ::test_struct_broadcasting_comparison, ::test_nested_binary_literal_super_type_12227,
# ::test_compare_list_broadcast_empty_first_chunk_20165
@testset "equality of structs, nested literals and lists" begin
    S = NamedTuple{(:a,), Tuple{Int}}
    s = DataFrame((; s = Union{Missing, S}[(a = 1,), missing]))
    r = select(s, alias(col("s") == col("s"), "eq"), alias(col("s") != col("s"), "ne"))
    @test isequal(collect(r["eq"]), [true, missing]) && isequal(collect(r["ne"]), [false, missing])

    T = NamedTuple{(:foo, :bar), Tuple{Union{Missing, Int}, String}}
    v = (foo = 0, bar = "1")
    nested = DataFrame((; a = Union{Missing, T}[v, (foo = missing, bar = "1"), missing], b = T[v, v, v]))
    r = select(nested, alias(col("a") == col("b"), "eq"), alias(col("a") != col("b"), "ne"))
    @test isequal(collect(r["eq"]), [true, false, missing]) && isequal(collect(r["ne"]), [false, true, missing])

    one = DataFrame((; a = [1]))
    x = select(select(one, alias(lit(1), "x")), alias(lit(0) + ((col("x") > 0) * 0.1), "x"))
    @test collect(x["x"]) == [0.1]
    x = select(one, alias((lit(0) + (lit(0) == lit(0)) * lit(0.1)) + lit(0), "x"))
    @test collect(x["x"]) == [0.1]

    b = select(DataFrame((; a = [1, 2, 3])), alias(as_struct(col("a")) == as_struct(Polars.last(col("a"))), "v"))
    @test collect(b["v"]) == [false, false, true]

    lists = DataFrame((; a = [[1], [2]]))
    r = select(lists, alias(col("a") == filter(col("a"), lit([true, false])), "eq"))
    @test collect(r["eq"]) == [true, false]
    two = vstack(filter(lists, lit([true, false])), filter(lists, lit([false, true])))
    r = select(two, alias(col("a") == filter(col("a"), lit([true, false])), "eq"))
    @test collect(r["eq"]) == [true, false]
    arr = select(two, alias(Lists.to_array(col("a"), 1), "a"))
    r = select(arr, alias(col("a") == filter(col("a"), lit([true, false])), "eq"))
    @test collect(r["eq"]) == [true, false]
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
    ints = (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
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
    for L in ints, R in ints
        L == R && continue
        lf = lazy(DataFrame((; l = column(L), r = column(R))))
        lmin, lmax, rmin, rmax = big.((typemin(L), typemax(L), typemin(R), typemax(R)))
        literals = Any[]
        rmax > lmax && append!(literals, [(R, lmax + 1, "l"), (R, missing, "l")])
        lmax > rmax && append!(literals, [(L, rmax + 1, "r"), (L, missing, "r")])
        rmin < lmin && append!(literals, [(R, lmin - 1, "l"), (R, missing, "l")])
        lmin < rmin && append!(literals, [(L, rmin - 1, "r"), (L, missing, "r")])
        for (D, v, column_name) in literals
            value = ismissing(v) ? cast(lit(missing), D) : lit(D(v))
            a = compare(lf, col(column_name), value)
            b = compare(with_columns(lf, alias(value, "value")), col(column_name), col("value"))
            cases += 1
            all(n -> isequal(collect(a[n]), collect(b[n])), names(a)) || push!(failures, (L, R, v))
        end
    end
    @test cases == 200 && isempty(failures)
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

# py-polars: operations/test_comparison.py::test_comparison_literal_downcast_flooring_datetime_ns,
# ::test_comparison_literal_downcast_flooring_datetime_us
@testset "filtering a DateTime column by a coarser literal" begin
    base = Dates.value(DateTime(2026, 1, 1) - DateTime(1970, 1, 1))
    for (unit, per_ms, steps, cases) in [
            (:ns, 1_000_000, [1_000, 1_000_000, 1_000_000_000, 86_400_000_000_000], [(:us, [1, 2]), (:ms, [1, 2, 3, 4])]),
            (:us, 1_000, [1_000, 1_000_000, 86_400_000_000], [(:ms, [1, 2])]),
        ]
        t = base * per_ms
        ticks = sort([t - 1; t; t .+ steps .- 1; t .+ steps])
        df = with_row_index(select(DataFrame((; v = ticks)), alias(cast_datetime(col("v"); time_unit = unit), "d")))
        for (u, equal_rows) in cases
            literal = cast_datetime(lit(base * (u == :us ? 1_000 : 1)); time_unit = u)
            index(e) = collect(filter(df, e)["index"])
            @test index(col("d") == literal) == equal_rows
            @test index(col("d") <= literal) == 0:last(equal_rows)
        end
    end
end

# py-polars: operations/test_comparison.py::test_comparison_literal_downcast_flooring_duration_ns,
# ::test_comparison_literal_downcast_flooring_duration_us
@testset "comparing ns and us Duration columns with coarser values" begin
    zero_of(u) = cast_duration(lit(0); time_unit = u)
    for (unit, steps, coarser, eq_rows, strings) in [
            (
                :ns, [1_000, 1_000_000, 1_000_000_000, 86_400_000_000_000], (:us, :ms), ([1, 2], [1, 2, 3, 4]),
                [
                    "-PT0.000000001S", "PT0S", "PT0.000000999S", "PT0.000001S", "PT0.000999999S", "PT0.001S",
                    "PT0.999999999S", "PT1S", "PT23H59M59.999999999S", "P1D",
                ],
            ),
            (
                :us, [1_000, 1_000_000, 86_400_000_000], (:ms,), ([1, 2],),
                ["-PT0.000001S", "PT0S", "PT0.000999S", "PT0.001S", "PT0.999999S", "PT1S", "PT23H59M59.999999S", "P1D"],
            ),
        ]
        ticks = sort([-1; 0; steps .- 1; steps])
        df = with_row_index(select(DataFrame((; v = ticks)), alias(cast_duration(col("v"); time_unit = unit), "d")))
        @test collect(select(df, Dt.to_string(col("d"), "iso"))["d"]) == strings
        for (u, rows) in zip(coarser, eq_rows)
            # against a column, both are truncated toward zero, so the negative value equals zero too
            c = select(with_columns(df, alias(zero_of(u), "z")), alias(col("d") == col("z"), "eq"))
            @test findall(collect(c["eq"])) == 1:(last(rows) + 1)
            @test collect(filter(df, col("d") == zero_of(u))["index"]) == rows
            @test collect(filter(df, col("d") <= zero_of(u))["index"]) == 0:last(rows)
        end
    end
end

# py-polars: operations/test_comparison.py::test_comparison_literal_downcast_rewrites
@testset "a comparison with a literal of another dtype is simplified in the plan" begin
    lf = lazy(
        select(
            DataFrame((; i16 = Int16[], u16 = UInt16[], dt = DateTime[], str = String[])),
            col("i16"), col("u16"), alias(cast_datetime(col("dt"); time_unit = :ns), "dt"), col("str"),
        )
    )
    plan(e) = explain(select(lf, e))
    @test occursin("null.repeat([col(\"dt\").len()", plan(col("dt") == Date(2999, 1, 1)))
    @test occursin("col(\"i16\") == 10", plan(col("i16") == lit(Int32(10))))
    @test occursin(".is_not_null()).then(false).otherwise(null)", plan(col("i16") < -(1 << 16) - 1))
    # `>=` is `not(<)` here
    ge = plan(col("i16") >= -(1 << 16) - 1)
    @test occursin(".is_not_null()).then(false).otherwise(null)", ge) && occursin(".not()", ge)
    @test occursin("col(\"u16\") <= 10", plan(is_between(col("u16"), -1, 10)))
    @test occursin("col(\"u16\") > 10", plan(is_between(col("u16"), 10, 1 << 16; closed = :right)))
    @test occursin("when(col(\"u16\").is_not_null()).then(false).otherwise(null)", plan(is_between(col("u16"), 1 << 16, 1 << 17)))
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
    # the Float64 literal is typed here, so the column is compared as Float64; upstream gives true
    @test_broken collect(r["binary"]) == [true]
    @test_broken collect(r["between"]) == [true]

    f = DataFrame((; x = [0.5, 3.5, 7.5]))
    r = select(f, alias(is_between(col("x"), 3, 7), "integer"), alias(is_between(col("x"), 3, 7.0), "mixed"))
    @test collect(r["integer"]) == [false, true, false] && collect(r["mixed"]) == [false, true, false]

    for T in (Date, DateTime)
        lf = lazy(DataFrame((; value = T[])))
        q = select(lf, is_between(col("value"), "2000-01-01", "2000-01-02"))
        @test_throws PolarsError explain(q)
        @test_throws PolarsError collect(q)
    end
end
