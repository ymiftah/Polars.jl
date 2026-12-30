# py-polars: functions/as_datatype/test_concat_str.py::test_concat_str_ignore_nulls
@testset "concat_str" begin
    df = DataFrame((; a = ["x", "y", missing], b = [1, 2, 3], c = [1.5, missing, 3.5]))

    # default separator="" and ignore_nulls=false: a null in the row poisons the whole result
    r_default = select(df, alias(concat_str(col("a"), col("b")), "r"))
    @test isequal(collect(r_default[:r]), ["x1", "y2", missing])

    # a non-empty separator, and non-string dtypes cast to string first
    r_sep = select(df, alias(concat_str(col("a"), col("b"), col("c"); separator = "-"), "r"))
    @test r_sep[:r][1] == "x-1-1.5"

    # ignore_nulls=true: nulls are skipped rather than poisoning the row
    r_ignore = select(df, alias(concat_str(col("a"), col("b"), col("c"); ignore_nulls = true), "r"))
    @test r_ignore[:r] == ["x11.5", "y2", "33.5"]

    # a unicode separator exercises the `ncodeunits`-not-`length` string-marshalling convention
    r_unicode = select(df, alias(concat_str(col("a"), col("b"); separator = "→", ignore_nulls = true), "r"))
    @test r_unicode[:r][1] == "x→1"
end

@testset "as_struct" begin
    df = DataFrame((; a = [1, 2], b = ["x", "y"]))

    r = select(df, alias(as_struct(col("a"), col("b")), "s"))
    fa = select(r, Structs.field_by_name(col("s"), "a"))
    fb = select(r, Structs.field_by_name(col("s"), "b"))
    @test fa[:a] == [1, 2]
    @test fb[:b] == ["x", "y"]

    @test_throws PolarsError as_struct()
end

# A bare number isn't an argument of `format` (see its docstring): py-polars' `1` is `lit(1)` here.
# py-polars: functions/as_datatype/test_format.py::test_format
# py-polars: operations/test_format.py::test_format_fail_on_unequal
@testset "format" begin
    df = DataFrame((; a = ["a", "b", "c"], b = [1, 2, 3]))
    r = select(df, alias(format("foo_{}_bar_{}", col("a"), "b"), "fmt"))
    @test collect(r[:fmt]) == ["foo_a_bar_1", "foo_b_bar_2", "foo_c_bar_3"]
    # a non-ASCII template exercises the `ncodeunits`-not-`length` string-marshalling convention
    @test collect(select(df, alias(format("héllo {}", col("b")), "f"))[:f]) == ["héllo 1", "héllo 2", "héllo 3"]

    @test_throws PolarsError select(DataFrame(NamedTuple()), format("abc", lit("x")))
end

# py-polars: operations/test_format.py::test_format_arg_passing
@testset "format: bad placeholders and arguments" begin
    df = DataFrame((; x = [1, 2]))
    @test_throws PolarsError select(df, format("{} {}", lit(1)))
    @test select(df, format("{}", 1))[1] == ["1"] && select(df, format("{}-{}", 1.5, "x"))[1] == ["1.5-1", "1.5-2"]
end

# py-polars: functions/as_datatype/test_concat_arr.py::test_concat_arr
@testset "concat_arr" begin
    df = DataFrame((; age = [1, 2]))
    lf = select(lazy(df), alias(concat_arr(col("age"), col("age")), "arr"))
    @test occursin("arr.concat", explain(lf))
    @test collect_schema(lf).types == (Union{Missing, Vector{Union{Missing, Int64}}},)
    @test collect(collect(lf)[:arr]) == [[1, 1], [2, 2]]
    @test_throws PolarsError concat_arr()
end

@testset "mean_horizontal of small integers doesn't overflow" begin
    mean_of(a, b; kw...) = collect(select(DataFrame((; a, b)), mean_horizontal("a", "b"; kw...))[1])
    @test mean_of(UInt8[200, 1], UInt8[100, 2]) == [150, 1.5]
    @test mean_of(Int8[-128], Int8[-1]) == [-64.5]
    @test mean_of([typemax(Int64)], [typemax(Int64)]) == [2.0^63]
    @test mean_of(Float32[0.5], Float32[1]) isa Vector{Float32}
    @test mean_of([true, false], [true, true]) == [1, 0.5]
    @test isequal(mean_of([0xc8, missing], UInt8[100, 2]), [150, 2])
    @test isequal(mean_of([0xc8, missing], UInt8[100, 2]; ignore_nulls = false), [150, missing])
end

# A bare number isn't an argument of these (see the docstring of `_as_expr`): py-polars' `3` is
# `lit(3)` here.

# py-polars: operations/aggregation/test_horizontal.py::test_any_expr
# py-polars: operations/aggregation/test_horizontal.py::test_all_any_horizontally
# py-polars: operations/aggregation/test_horizontal.py::test_empty_inputs_raise
@testset "all_horizontal and any_horizontal" begin
    @test select(fruits_cars_df(), any_horizontal("A", "B"))[1][1] === true

    df = DataFrame(
        (;
            var1 = [false, false, true, false, missing], var2 = [false, false, false, missing, missing],
            var3 = [true, true, false, true, false],
        )
    )
    r = select(df, alias(any_horizontal("var2", "var3"), "any"), alias(all_horizontal("var2", "var3"), "all"))
    @test isequal(collect(r[:any]), [true, true, false, true, missing])
    @test isequal(collect(r[:all]), [false, false, false, missing, false])

    for f in (any_horizontal, all_horizontal)
        @test_throws PolarsError select(DataFrame(NamedTuple()), f())
    end
end

# py-polars: operations/aggregation/test_horizontal.py::test_max_min_multiple_columns
# py-polars: operations/aggregation/test_horizontal.py::test_max_min_nulls_consistency
# py-polars: operations/aggregation/test_horizontal.py::test_min_horizontal_multi_input
# py-polars: operations/aggregation/test_horizontal.py::test_max_horizontal_multi_input
@testset "min_horizontal and max_horizontal" begin
    vals(df, e) = collect(select(df, e)[1])
    fc = fruits_cars_df()
    @test vals(fc, max_horizontal("A", "B")) == [5, 4, 3, 4, 5]
    @test vals(fc, min_horizontal("A", "B")) == [1, 2, 3, 2, 1]

    df = DataFrame((; a = [missing, 2, 3], b = [4, missing, 6], c = [7, 5, 0]))
    @test vals(df, max_horizontal("a", "b", "c")) == [7, 5, 6]
    @test vals(df, min_horizontal("a", "b", "c")) == [4, 2, 0]

    df = DataFrame((; a = [1, 4], b = [3, 2]))
    for (inputs, low, high) in (
            ((["a", "b"],), [1, 2], [3, 4]), (("a", "b"), [1, 2], [3, 4]), (("a", lit(3)), [1, 3], [3, 4]),
            (("a", 3), [1, 3], [3, 4]), ((["a", 3],), [1, 3], [3, 4]),
        )
        @test vals(df, min_horizontal(inputs...)) == low
        @test vals(df, max_horizontal(inputs...)) == high
    end
end

# py-polars: operations/aggregation/test_horizontal.py::test_sum_null_dtype
@testset "sum_horizontal skips nulls" begin
    df = DataFrame((; A = [5, missing, 3, 2, 1], B = [5, 3, missing, 2, 1], C = fill(missing, 5)))
    @test collect(select(df, sum_horizontal("A", "B", "C"))[1]) == [10, 3, 3, 4, 2]
end

# py-polars: operations/aggregation/test_horizontal.py::test_mean_horizontal
@testset "mean_horizontal: mixed dtypes with a null" begin
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [2.0, 4.0, 6.0], c = [3, missing, 9])))
    r = collect(select(lf, alias(mean_horizontal(col("*")), "mean")))
    @test eltype(r[:mean]) == Float64
    @test collect(r[:mean]) == [2.0, 3.0, 6.0]
end

# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_sum_with_null_col_ignore_strategy
# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_mean_with_null_col_ignore_strategy
@testset "horizontal sum and mean next to null columns" begin
    for ignore_nulls in (true, false), T in (Float32, Float64)
        s = Union{Missing, T}[1, 0, 1]
        s2 = Union{Missing, T}[1, 0, missing]
        lf = lazy(DataFrame((; null = fill(missing, 3), s, s2)))

        q = select(lf, sum_horizontal("null", "s", "s2"; ignore_nulls))
        @test collect_schema(q).types == (Union{Missing, T},)
        r = collect(q)
        @test isequal(collect(r[:null]), ignore_nulls ? [2, 0, 1] : fill(missing, 3))

        q = select(lf, mean_horizontal("null", "s", "s2"; ignore_nulls))
        @test collect_schema(q).types == (Union{Missing, T},)
        r = collect(q)
        @test isequal(collect(r[:null]), ignore_nulls ? [1, 0, 1] : fill(missing, 3))
        if T === Float32
            # The values come out as Float64, unlike the schema says: `mean_horizontal` divides every
            # argument by 1, which makes a null column a Float64 one. py-polars gives Float32.
            @test_broken nonmissingtype(eltype(r[:null])) == Float32
        else
            @test nonmissingtype(eltype(r[:null])) == T
        end
    end
end

@testset "reduce and foldl over expressions, for `pl.reduce` and `pl.fold`" begin
    df = DataFrame((; a = [1, 2, missing], b = [10, 20, 30], c = [1.5, 2.5, 3.5]))
    # py-polars: functions/test_functions.py::test_fold_reduce. `pl.reduce(lambda acc, x: acc + x, ...)`
    r = select(df, reduce(+, [col("a"), col("b"), col("c")]), reduce(max_horizontal, col.(["b", "c"])) |> alias("m"))
    @test names(r) == ["a", "m"]
    @test isequal(collect(r[:a]), [12.5, 24.5, missing])
    @test r[:m] == [10.0, 20.0, 30.0]
    # `pl.fold(pl.lit(0), ...)` has the same values, cast to the type of the literal: 12 and 24.
    f = select(df, foldl(+, [col("a"), col("b"), col("c")]; init = lit(0)))
    @test names(f) == ["literal"]
    @test isequal(collect(f[:literal]), [12.5, 24.5, missing])
    @test filter(df, foldl(&, [col("b") > 10, col("c") < 3]; init = lit(true)))[:b] == [20]
end

@testset "cum_sum_horizontal" begin
    df = DataFrame((; x = [1, 3, missing], y = [2.0, NaN, 1.0], z = [5, 5, 1], s = ["p", missing, "q"]))
    sums(exprs...; df = df) = unnest(select(df, cum_sum_horizontal(exprs...)), "cum_sum")
    @test isequal(sums("z", "x"), DataFrame((; z = [5, 5, 1], x = [6, 8, missing])))
    @test sums(["z", "x"]) == sums("z", "x")
    @test isequal(collect(sums("z", "y")["y"]), [7.0, NaN, 2.0])
    @test eltype(sums("z", "y")["z"]) == Float64
    @test names(sums(col("z") * 2, col("x") |> alias("k"), lit(1) |> alias("one"))) == ["z", "k", "one"]
    @test names(select(df, cum_sum_horizontal("x"))) == ["cum_sum"]
    # Not the number of days
    dates = DataFrame((; n = [1], x = [1.5], d = [Date(2024)], t = [Millisecond(5)]))
    for (a, b) in (("n", "d"), ("d", "n"), ("x", "t"), ("t", "x"))
        @test_throws PolarsError select(dates, cum_sum_horizontal(a, b))
    end
    @test size(select(head(df, 0), cum_sum_horizontal("x", "z"))) == (0, 1)

    flags = sums("a", "b"; df = DataFrame((; a = [true, false], b = [true, missing])))
    @test isequal(collect(flags["b"]), [2, missing])
    # A small type isn't widened.
    small = sums("a", "b"; df = DataFrame((; a = UInt8[200], b = UInt8[100])))
    @test small["b"] == UInt8[44]
end
