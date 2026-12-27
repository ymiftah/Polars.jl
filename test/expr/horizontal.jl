@testset "horizontal reductions" begin
    df = DataFrame((; a = [1, 2, missing], b = [4, missing, 6], c = [7, 8, 9]))

    r_all = select(df, alias(all_horizontal(col("a") .> 0, col("c") .> 0), "r"))
    @test isequal(r_all[:r], [true, true, missing])

    r_any = select(df, alias(any_horizontal(col("a") .> 1, col("c") .> 8), "r"))
    @test r_any[:r] == [false, true, true]

    r_min = select(df, alias(min_horizontal(col("a"), col("b"), col("c")), "r"))
    @test r_min[:r] == [1, 2, 6]

    r_max = select(df, alias(max_horizontal(col("a"), col("b"), col("c")), "r"))
    @test r_max[:r] == [7, 8, 9]

    r_sum_ignore = select(df, alias(sum_horizontal(col("a"), col("b"), col("c")), "r"))
    @test r_sum_ignore[:r] == [12, 10, 15]

    r_sum_strict = select(
        df, alias(sum_horizontal(col("a"), col("b"), col("c"); ignore_nulls = false), "r")
    )
    @test r_sum_strict[:r][1] == 12
    @test ismissing(r_sum_strict[:r][2])
    @test ismissing(r_sum_strict[:r][3])

    r_mean = select(df, alias(mean_horizontal(col("a"), col("b"), col("c")), "r"))
    @test r_mean[:r] ≈ [4.0, 5.0, 7.5]
end

# py-polars: functions/as_datatype/test_concat_str.py::test_concat_str_ignore_nulls
@testset "concat_str" begin
    df = DataFrame((; a = ["x", "y", missing], b = [1, 2, 3], c = [1.5, missing, 3.5]))

    # default separator="" and ignore_nulls=false: a null in the row poisons the whole result
    r_default = select(df, alias(concat_str(col("a"), col("b")), "r"))
    @test isequal(collect(r_default[:r]), ["x1", "y2", missing])

    # a non-empty separator, and non-string dtypes cast to string first
    r_sep = select(df, alias(concat_str(col("a"), col("b"), col("c"); separator = "-"), "r"))
    @test r_sep[:r][1] == "x-1-1.5"
    @test ismissing(r_sep[:r][2]) # c is missing here
    @test ismissing(r_sep[:r][3]) # a is missing here

    # ignore_nulls=true: nulls are skipped rather than poisoning the row
    r_ignore = select(df, alias(concat_str(col("a"), col("b"), col("c"); ignore_nulls = true), "r"))
    @test r_ignore[:r][1] == "x11.5"
    @test r_ignore[:r][2] == "y2" # c is missing here, skipped rather than poisoning the row
    @test r_ignore[:r][3] == "33.5" # a is missing here, skipped rather than poisoning the row

    # a unicode separator exercises the `ncodeunits`-not-`length` string-marshalling convention
    r_unicode = select(df, alias(concat_str(col("a"), col("b"); separator = "→", ignore_nulls = true), "r"))
    @test r_unicode[:r][1] == "x→1"

    # LazyFrame form agrees
    r_lazy = collect(select(lazy(df), alias(concat_str(col("a"), col("b")), "r")))
    @test isequal(collect(r_lazy[:r]), collect(r_default[:r]))

    # single-expr and zero-expr calls are valid (upstream has no non-emptiness check on this one,
    # unlike concat_list below)
    r_single = select(df, alias(concat_str(col("b")), "r"))
    @test r_single[:r] == ["1", "2", "3"]
end

# `simplify_expression` can't be turned off here, so these are compared with the values.
# py-polars: functions/as_datatype/test_concat_str.py::test_concat_str_wildcard_expansion
# py-polars: functions/as_datatype/test_concat_str.py::test_concat_str_with_non_utf8_col
# py-polars: functions/as_datatype/test_concat_str.py::test_empty_df_concat_str_11701
# py-polars: functions/as_datatype/test_concat_str.py::test_simplify_str_addition_concat_str
@testset "concat_str: wildcards, other dtypes, empty frames, string addition" begin
    df = DataFrame((; a = ["x", "Y", "z"], b = ["S", "o", "S"]))
    @test collect(select(df, Strings.lowercase(concat_str(col("*"))))[1]) == ["xs", "yo", "zs"]

    lf = lazy(DataFrame((; a = [0], b = ["x"])))
    r = collect(select(lf, fill_null(concat_str("a", "b"; separator = "-"), col("a"))))
    @test Tables.columnnames(r) == (:a,)
    @test eltype(r[:a]) == String
    @test collect(r[:a]) == ["0-x"]

    r = select(DataFrame((; a = Missing[])), concat_str(cast(col("a"), String), lit("x")))
    @test size(r) == (0, 1)
    @test eltype(r[:a]) == String

    d = DataFrame((; a = ["a", missing, "c"], b = [missing, 2, 3], c = ["x", "y", "z"]))
    for (ignore_nulls, expected) in ((true, ["a-x", "2-y", "c-3-z"]), (false, [missing, missing, "c-3-z"]))
        r = select(d, concat_str("a", "b", "c"; separator = "-", ignore_nulls))
        @test isequal(collect(r[:a]), expected)
    end

    null = cast(lit(missing), String)
    for ignore_nulls in (true, false)
        bc = concat_str(lit("b"), lit("c"); ignore_nulls)
        nulls = concat_str(lit(missing); ignore_nulls)
        for (e, expected) in (
                ("a" + bc, "abc"), (bc + "a", "bca"), (null + bc, missing), (bc + null, missing),
                (null + "a", missing), ("a" + null, missing),
                (nulls + concat_str(lit("b"); ignore_nulls), ignore_nulls ? "b" : missing),
            )
            r = collect(select(lazy(DataFrame(NamedTuple())), e))
            @test isequal(collect(r[1]), [expected])
        end
    end
end

@testset "concat_list" begin
    df = DataFrame((; a = [1, 2, missing], b = [4, 5, 6]))

    r = select(df, alias(concat_list(col("a"), col("b")), "r"))
    @test isequal(collect(r[:r]), [[1, 4], [2, 5], [missing, 6]])

    # concatenating a List-typed expression with a scalar column flattens one level, not nested
    r_three = select(df, alias(concat_list(col("a"), col("b"), col("b") * 10), "r"))
    @test isequal(collect(r_three[:r]), [[1, 4, 40], [2, 5, 50], [missing, 6, 60]])

    # LazyFrame form agrees
    r_lazy = collect(select(lazy(df), alias(concat_list(col("a"), col("b")), "r")))
    @test isequal(collect(r_lazy[:r]), collect(r[:r]))

    # empty input errors cleanly rather than panicking (upstream's own `polars_ensure!`)
    @test_throws PolarsError concat_list()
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

# py-polars: functions/test_horizontal.py::test_shape_mismatch_19336
@testset "horizontal reductions: mismatched-length inputs raise cleanly (py-polars test_shape_mismatch_19336)" begin
    for f in (min_horizontal, max_horizontal, sum_horizontal, mean_horizontal)
        @test_throws PolarsError select(
            DataFrame(NamedTuple()), f(lit(Series(:_, [1, 2, 3])), lit(Series(:_, [1, 2])))
        )
    end
end

# A bare number isn't an argument of `format` (see its docstring): py-polars' `1` is `lit(1)` here.
# py-polars: functions/as_datatype/test_format.py::test_format
# py-polars: operations/test_format.py::test_format_expr, ::test_format_fail_on_unequal
# py-polars: operations/test_format.py::test_format_with_nulls_25347
@testset "format" begin
    df = DataFrame((; a = ["a", "b", "c"], b = [1, 2, 3]))
    r = select(df, alias(format("foo_{}_bar_{}", col("a"), "b"), "fmt"))
    @test collect(r[:fmt]) == ["foo_a_bar_1", "foo_b_bar_2", "foo_c_bar_3"]
    # a non-ASCII template exercises the `ncodeunits`-not-`length` string-marshalling convention
    @test collect(select(df, alias(format("héllo {}", col("b")), "f"))[:f]) == ["héllo 1", "héllo 2", "héllo 3"]
    r = collect(select(lazy(df), alias(format("{}-{}", col("a"), col("b")), "f")))
    @test collect(r[:f]) == ["a-1", "b-2", "c-3"]

    df = DataFrame((; a = [1, 2, 3], b = ["a", "b", missing]))
    xyz, a, b = lit("xyz"), col("a"), col("b")
    out = select(
        df, alias(format("{} abc", xyz), "y"), alias(format("{} abc", a), "z"),
        alias(format("{} abc {}", a, xyz), "w"), alias(format("{} abc {}", xyz, a), "a"),
        alias(format("abc {} {}", xyz, a), "b"), alias(format("abc {} {}", xyz, b), "c"),
        alias(format("abc {} {}", a, b), "d"), alias(format("{} abc {}", a, b), "e"),
        alias(format("{} {} abc", a, b), "f"), alias(format("{}{}", a, b), "g"),
        alias(format("{}", a), "h"), alias(format("{}", b), "i"),
    )
    for (name, expected) in (
            :y => fill("xyz abc", 3), :z => ["1 abc", "2 abc", "3 abc"],
            :w => ["1 abc xyz", "2 abc xyz", "3 abc xyz"],
            :a => ["xyz abc 1", "xyz abc 2", "xyz abc 3"],
            :b => ["abc xyz 1", "abc xyz 2", "abc xyz 3"],
            :c => ["abc xyz a", "abc xyz b", missing], :d => ["abc 1 a", "abc 2 b", missing],
            :e => ["1 abc a", "2 abc b", missing], :f => ["1 a abc", "2 b abc", missing],
            :g => ["1a", "2b", missing], :h => ["1", "2", "3"], :i => ["a", "b", missing],
        )
        @test isequal(collect(out[name]), expected)
    end

    empty = DataFrame(NamedTuple())
    x, y, z = lit("x"), lit("y"), lit("z")
    for args in (("abc", x), ("abc {}",), ("abc {} {}", x, y, z), ("abc {}", x, y))
        @test_throws PolarsError select(empty, format(args...))
    end

    r = select(DataFrame((; a = [missing, "a"])), alias(format("prefix: {}", col("a")), "a"))
    @test isequal(collect(r[:a]), [missing, "prefix: a"])
    df = DataFrame((; a = [missing, "y", "z"], b = ["a", "b", missing]))
    r = select(df, alias(format("prefix: {} {}", col("a"), col("b")), "a"))
    @test isequal(collect(r[:a]), [missing, "prefix: y b", missing])
end

# py-polars: operations/test_format.py::test_format_arg_passing
@testset "format: positional and named placeholders" begin
    df = DataFrame((; x = [1, 2], y = [3, 4]))
    one, two, three = lit(1), lit(2), lit(3)
    for args in (
            ("{} {0}", one), ("{0} {}", one), ("test{", one), ("test}", one), ("{2}", one),
            ("{0a}", one), ("{} {}", one), ("{} {}", one, two, three), ("{x} {y}", one), ("{abc}",),
        )
        @test_throws PolarsError select(df, format(args...))
    end
    @test_throws MethodError format("{}", 1)
    for (e, name, expected) in (
            (format("{0} {0} {0}", one, two), :literal, ["1 1 1"]),
            (format("{0}", one, two), :literal, ["1"]),
            (format("{y} {1}", one, two), :y, ["3 2", "4 2"]),
            (format("{1} {y}", one, two), :literal, ["2 3", "2 4"]),
            (format("{x} {}", lit("test")), :x, ["1 test", "2 test"]),
            (format("{y} {y}"), :y, ["3 3", "4 4"]),
        )
        r = select(df, e)
        @test Tables.columnnames(r) == (name,)
        @test collect(r[name]) == expected
    end
end

# There are no `date_ranges`, so the dates are given.
# py-polars: operations/test_format.py::test_format_group_by_23858
# py-polars: operations/test_format.py::test_format_on_multiple_chunks_25159
# py-polars: operations/test_format.py::test_format_on_multiple_chunks_concat_25159
@testset "format: in aggregations and on several chunks" begin
    lf = agg(group_by(lazy(DataFrame((; x = [0], y = [0]))), "x"), [alias(format("'{}'", col("y")), "quoted_ys")])
    r = collect(with_columns(lf, Lists.join(col("quoted_ys"), ", ")))
    @test collect(r[:x]) == [0]
    @test collect(r[:quoted_ys]) == ["'0'"]

    days = [Date(2025, 1, 1), Date(2025, 1, 2), Date(2025, 1, 3)]
    df = DataFrame((; group = repeat(["A", "B"], inner = 3), date = repeat(days, 2)))
    label = alias(format("{}", Dt.strftime(max(col("date")), "%Y-%m-%d")), "label")
    r = sort(collect(agg(group_by(lazy(df), "group", "date"), [label])), "group", "date")
    @test size(r) == (6, 3)
    @test collect(r[:label]) == repeat(["2025-01-01", "2025-01-02", "2025-01-03"], 2)

    df = concat([DataFrame((; a = ["123"])), DataFrame((; a = ["456"]))])
    @test collect(select(df, format("{}", col("a")))[:a]) == ["123", "456"]
end

@testset "concat_arr: builds an Array-dtype plan; materializing it is not yet supported (py-polars functions/as_datatype/test_concat_arr.py)" begin
    df = DataFrame((; age = [1, 2]))
    lf = select(lazy(df), alias(concat_arr(col("age"), col("age")), "arr"))

    # building the plan and running `explain` on it both succeed
    @test occursin("arr.concat", explain(lf))

    # collect() itself succeeds -- the failure is in reading the Array column afterward
    d = collect(lf)

    # the schema has no Julia type for the Array column, and indexing into it fails -- so upstream's own
    # `test_concat_arr`/`test_concat_arr_broadcast`/`test_concat_arr_logical_types_20917` value
    # assertions cannot be ported: there is no way from this package's public API to read the
    # resulting Array-typed values back out. Only plan-construction/collect-success is checked.
    @test collect_schema(lf).types == (Any,)
    @test_throws ErrorException d[:arr]

    @test_throws PolarsError concat_arr()

    # test_concat_arr_broadcast: a scalar (literal) argument broadcasts against the column arg
    lf_bcast1 = select(lazy(df), alias(concat_arr(col("age"), cast(lit(missing), Int64)), "arr"))
    @test occursin("arr.concat", explain(lf_bcast1))
    @test size(collect(lf_bcast1)) == (2, 1)

    lf_bcast2 = select(lazy(df), alias(concat_arr(col("age"), lit(9)), "arr"))
    @test size(collect(lf_bcast2)) == (2, 1)

    # dtype mismatch between concat_arr's inputs raises a PolarsError (upstream: a dtype/shape
    # error inside `concat_arr` itself) rather than aborting
    dfmix = DataFrame((; a = [1, 3, 5]))
    @test_throws PolarsError collect(
        select(lazy(dfmix), alias(concat_arr(col("a"), cast(lit(missing), Float64)), "arr"))
    )

    # null propagation: a missing element in one input column still builds/collects
    dfnull = DataFrame((; a = [1, 3, 5], b = Union{Int, Missing}[2, missing, 6]))
    lf_null = select(lazy(dfnull), alias(concat_arr(col("a"), col("b")), "arr"))
    @test occursin("arr.concat", explain(lf_null))
    @test size(collect(lf_null)) == (3, 1)

    # empty input (0 rows) still builds/collects
    df0 = DataFrame((; a = Int[], b = Int[]))
    lf0 = select(lazy(df0), alias(concat_arr(col("a"), col("b")), "arr"))
    @test size(collect(lf0)) == (0, 1)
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
# py-polars: operations/aggregation/test_horizontal.py::test_empty_all_any_horizontally
# py-polars: operations/aggregation/test_horizontal.py::test_all_any_single_input
# py-polars: operations/aggregation/test_horizontal.py::test_all_any_accept_expr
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
    q = filter(lazy(df), col("var1") == true, col("var3") == false)
    @test collect(collect(q)[:var1]) == [true]
    @test !occursin("horizontal", lowercase(explain(q)))

    # nothing but an empty selection of columns
    df = DataFrame((; x = [1, 2, 3]))
    r = select(df, any_horizontal(is_null(col(String[]))))
    @test Tables.columnnames(r) == (:any_horizontal,)
    @test collect(r[1]) == [false]
    r = select(df, all_horizontal(is_null(col(String[]))))
    @test Tables.columnnames(r) == (:all_horizontal,)
    @test collect(r[1]) == [true]

    df = DataFrame((; a = [0, 1, missing]))
    r = select(df, alias(all_horizontal("a"), "all"), alias(any_horizontal("a"), "any"))
    @test isequal(collect(r[:all]), [false, true, missing])
    @test isequal(collect(r[:any]), [false, true, missing])

    lf = lazy(DataFrame((; a = [1, missing, 2, missing], b = [1, 2, missing, missing])))
    r = collect(
        select(
            lf, alias(any_horizontal(is_null(col("*"))), "null_in_row"),
            alias(all_horizontal(is_null(col("*"))), "all_null_in_row"),
        )
    )
    @test collect(r[:null_in_row]) == [false, true, true, true]
    @test collect(r[:all_null_in_row]) == [false, false, false, true]

    for f in (any_horizontal, all_horizontal)
        @test_throws PolarsError select(DataFrame(NamedTuple()), f())
    end
end

# py-polars: operations/aggregation/test_horizontal.py::test_max_min_multiple_columns
# py-polars: operations/aggregation/test_horizontal.py::test_max_min_nulls_consistency
# py-polars: operations/aggregation/test_horizontal.py::test_nested_min_max
# py-polars: operations/aggregation/test_horizontal.py::test_max_min_wildcard_columns
# py-polars: operations/aggregation/test_horizontal.py::test_min_horizontal_single_input
# py-polars: operations/aggregation/test_horizontal.py::test_min_horizontal_multi_input
# py-polars: operations/aggregation/test_horizontal.py::test_max_horizontal_single_input
# py-polars: operations/aggregation/test_horizontal.py::test_max_horizontal_multi_input
@testset "min_horizontal and max_horizontal" begin
    vals(df, e) = collect(select(df, e)[1])
    fc = fruits_cars_df()
    @test vals(fc, max_horizontal("A", "B")) == [5, 4, 3, 4, 5]
    @test vals(fc, min_horizontal("A", "B")) == [1, 2, 3, 2, 1]
    ints = select(fc, Polars.Selectors.by_dtype(Int64))
    for args in (("*",), (col("*"),))
        @test vals(ints, min_horizontal(args...)) == [1, 2, 3, 2, 1]
        @test vals(ints, max_horizontal(args...)) == [5, 4, 3, 4, 5]
    end
    @test vals(ints, max_horizontal(Polars.Selectors.all(), "A", "*")) == [5, 4, 3, 4, 5]

    df = DataFrame((; a = [missing, 2, 3], b = [4, missing, 6], c = [7, 5, 0]))
    @test vals(df, max_horizontal("a", "b", "c")) == [7, 5, 6]
    @test vals(df, min_horizontal("a", "b", "c")) == [4, 2, 0]

    df = DataFrame((; a = [1], b = [2], c = [3], d = [4]))
    r = with_columns(df, alias(max_horizontal(min_horizontal("a", "b"), min_horizontal("c", "d")), "t"))
    for (name, expected) in (:a => 1, :b => 2, :c => 3, :d => 4, :t => 3)
        @test collect(r[name]) == [expected]
    end

    df = DataFrame((; a = [1, 4], b = [3, 2]))
    for (input, low, high) in (
            (col("^a|b\$"), [1, 2], [3, 4]), (col("a", "b"), [1, 2], [3, 4]), (col("a"), [1, 4], [1, 4]),
            (lit(5), [5], [5]), (lit(5.0), [5.0], [5.0]),
        )
        @test vals(df, min_horizontal(input)) == low
        @test vals(df, max_horizontal(input)) == high
    end
    for (inputs, low, high) in (
            ((["a", "b"],), [1, 2], [3, 4]), (("a", "b"), [1, 2], [3, 4]), (("a", lit(3)), [1, 3], [3, 4]),
        )
        @test vals(df, min_horizontal(inputs...)) == low
        @test vals(df, max_horizontal(inputs...)) == high
    end
    @test_throws MethodError min_horizontal("a", 3)
end

# py-polars: operations/aggregation/test_horizontal.py::test_expanding_sum
# py-polars: operations/aggregation/test_horizontal.py::test_sum_max_min
# py-polars: operations/aggregation/test_horizontal.py::test_str_sum_horizontal
# py-polars: operations/aggregation/test_horizontal.py::test_str_primitive_sum_horizontal
# py-polars: operations/aggregation/test_horizontal.py::test_sum_null_dtype
# py-polars: operations/aggregation/test_horizontal.py::test_sum_single_col
# py-polars: operations/aggregation/test_horizontal.py::test_sum_dtype_12028
# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_expr_use_left_name
# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_broadcasting
@testset "sum_horizontal, names and broadcasting" begin
    vals(df, e) = collect(select(df, e)[1])
    df = DataFrame((; x = [0, 1, 2], y_1 = [1.1, 2.2, 3.3], y_2 = [1.0, 2.5, 3.5]))
    r = with_columns(df, alias(sum_horizontal(col("^y_.*\$")), "y_sum"))
    @test collect(r[:y_sum]) == [2.1, 4.7, 6.8]

    df = DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0]))
    r = select(
        df, alias(sum_horizontal("a", "b"), "sum"), alias(max_horizontal("a", col("b")^2), "max"),
        alias(min_horizontal("a", col("b")^2), "min"),
    )
    for (name, expected) in (:sum => [2.0, 4.0, 6.0], :max => [1.0, 4.0, 9.0], :min => [1.0, 2.0, 3.0])
        @test eltype(r[name]) == Float64
        @test collect(r[name]) == expected
    end

    df = DataFrame((; A = ["a", "b", missing, "c", missing], B = ["f", "g", "h", missing, missing]))
    r = select(df, sum_horizontal("A", "B"))
    @test collect(r[:A]) == ["af", "bg", "h", "c", ""]
    r = collect(select(lazy(DataFrame((; a = ["A"]))), sum_horizontal("a", lit(1))))
    @test collect(r[:a]) == ["A1"]

    df = DataFrame((; A = [5, missing, 3, 2, 1], B = [5, 3, missing, 2, 1], C = fill(missing, 5)))
    @test vals(df, sum_horizontal("A", "B", "C")) == [10, 3, 3, 4, 2]
    @test vals(df, sum_horizontal("C", "B")) == [5, 3, 0, 2, 1]
    @test isequal(vals(df, sum_horizontal("C", "C")), fill(missing, 5))
    @test vals(DataFrame((; A = [5, missing, 3, missing, 1])), sum_horizontal("A")) == [5, 0, 3, 0, 1]

    duration = cast_duration(lit(10_000_000); time_unit = :us)
    r = select(DataFrame(NamedTuple()), alias(sum_horizontal([duration]), "sum_duration"))
    @test eltype(r[:sum_duration]) == Microsecond
    @test collect(r[:sum_duration]) == [Second(10)]

    df = DataFrame((; a = [1, 2], b = [3, 4]))
    for (e, name) in (
            (sum_horizontal("a", "b"), :a), (max_horizontal("*"), :a), (min_horizontal("b", "a"), :b),
            (any_horizontal("b", "a"), :b), (all_horizontal("a", "b"), :a),
        )
        @test Tables.columnnames(select(df, e)) == (name,)
    end

    df = DataFrame((; a = [1, 3], b = [3, 6]))
    @test vals(df, sum_horizontal(lit(1), "a", "b")) == [5, 10]
    @test vals(df, mean_horizontal(lit(1), "a", "b")) ≈ [5 / 3, 10 / 3]
    @test vals(df, max_horizontal(lit(4), "*")) == [4, 6]
    @test vals(df, min_horizontal(lit(2), "b", "a")) == [1, 2]
    @test vals(df, any_horizontal(lit(false), lit([true, false]))) == [true, false]
    @test vals(df, all_horizontal(lit(true), lit([true, false]))) == [true, false]
    @test_throws MethodError sum_horizontal(1, "a", "b")
end

# `lit(0)` is an Int64 (src/expr/expr.jl, comment above `convert(Expr, ::Int64)`), where py-polars'
# untyped `0` takes the type of the column, as `lit(Int8(0))` does here.
# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_untyped_literal_cast_regression_26723
@testset "horizontal reductions with a literal next to small integers" begin
    df = with_columns(
        DataFrame((; a = [1, 2], b = [1, 2])), cast(col("a"), Int8), cast(col("b"), Int16)
    )
    exprs(zero) = [
        alias(sum_horizontal("a", zero), "sum_a"), alias(max_horizontal("a", zero), "max_a"),
        alias(min_horizontal("a", zero), "min_a"), alias(sum_horizontal("b", zero), "sum_b"),
    ]
    columns(r) = [eltype(r[n]) => collect(r[n]) for n in (:sum_a, :max_a, :min_a, :sum_b)]
    values = [[1, 2], [1, 2], [0, 0], [1, 2]]
    for r in (with_columns(df, exprs(lit(Int8(0)))...), collect(with_columns(lazy(df), exprs(lit(Int8(0)))...)))
        @test columns(r) == ([Int8, Int8, Int8, Int16] .=> values)
    end
    @test columns(with_columns(df, exprs(lit(0))...)) == (fill(Int64, 4) .=> values)
    casts = [cast(e, Int8) for e in exprs(lit(0))]
    @test columns(with_columns(df, casts...)) == (fill(Int8, 4) .=> values)
    lf = with_columns(lazy(df), exprs(lit(0))...)
    lf = with_columns(lf, [cast(col(n), Int8) for n in ("sum_a", "max_a", "min_a", "sum_b")]...)
    @test columns(collect(lf)) == (fill(Int8, 4) .=> values)
end

# py-polars: operations/aggregation/test_horizontal.py::test_mean_horizontal
# py-polars: operations/aggregation/test_horizontal.py::test_mean_horizontal_bool
# py-polars: operations/aggregation/test_horizontal.py::test_mean_horizontal_no_columns
# py-polars: operations/aggregation/test_horizontal.py::test_mean_horizontal_no_rows
# py-polars: operations/aggregation/test_horizontal.py::test_mean_horizontal_all_null
# py-polars: operations/aggregation/test_horizontal.py::test_schema_mean_horizontal_single_column
# py-polars: operations/aggregation/test_horizontal.py::test_schema_boolean_sum_horizontal
@testset "mean_horizontal: values and schema" begin
    mean_all(lf) = select(lf, alias(mean_horizontal(col("*")), "mean"))
    lf = lazy(DataFrame((; a = [1, 2, 3], b = [2.0, 4.0, 6.0], c = [3, missing, 9])))
    r = collect(mean_all(lf))
    @test eltype(r[:mean]) == Float64
    @test collect(r[:mean]) == [2.0, 3.0, 6.0]

    df = DataFrame((; a = [true, false, false], b = [missing, true, false], c = [true, false, false]))
    r = select(df, alias(mean_horizontal(col("*")), "mean"))
    @test eltype(r[:mean]) == Float64
    @test collect(r[:mean]) ≈ [1.0, 1 / 3, 0.0]

    @test_throws PolarsError collect(select(lf, mean_horizontal()))

    empty = mean_all(lazy(DataFrame((; a = Int[], b = Int[], c = Int[]))))
    @test collect_schema(empty).types == (Union{Missing, Float64},)
    @test size(collect(empty)) == (0, 1)

    r = collect(mean_all(lazy(DataFrame((; a = [1, missing], b = [2, missing], c = [missing, missing])))))
    @test isequal(collect(r[:mean]), [1.5, missing])

    for T in (Bool, UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Int64, Float32, Float64)
        q = select(lazy(DataFrame((; a = T[1, 0]))), mean_horizontal(col("*")))
        out = T === Float32 ? Float32 : Float64
        @test collect_schema(q).names == (:a,)
        @test collect_schema(q).types == (Union{Missing, out},)
        @test eltype(collect(q)[:a]) == out
    end
    q = select(lazy(DataFrame((; a = [true, false]))), sum_horizontal("a"))
    @test collect_schema(q).types == (Union{Missing, UInt32},)
end

# py-polars: operations/aggregation/test_horizontal.py::test_sum_correct_supertype
# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_sum_boolean_with_null
# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_sum_with_null_col_ignore_strategy
# py-polars: operations/aggregation/test_horizontal.py::test_horizontal_mean_with_null_col_ignore_strategy
@testset "horizontal sum and mean next to null columns" begin
    null = fill(missing, 2)
    for ignore_nulls in (false, true)
        int = ignore_nulls ? Union{Missing, Int32}[1, 2] : Union{Missing, Int32}[missing, missing]
        float = Union{Missing, Float32}[x for x in int]
        lf = lazy(DataFrame((; null, int, float)))
        for (names, T, expected) in (
                (("null", "int"), Int32, int), (("null", "float"), Float32, float),
                (("null", "int", "float"), Float64, ignore_nulls ? [2, 4] : [missing, missing]),
            )
            q = select(lf, sum_horizontal(names...; ignore_nulls))
            @test collect_schema(q).names == (:null,)
            @test collect_schema(q).types == (Union{Missing, T},)
            r = collect(q)
            @test nonmissingtype(eltype(r[:null])) == T
            @test isequal(collect(r[:null]), expected)
        end
    end

    lf = lazy(DataFrame((; null, bool = [true, false])))
    q = select(lf, alias(sum_horizontal("null", "bool"), "null_first"), alias(sum_horizontal("bool", "null"), "bool_first"))
    @test collect_schema(q).types == (Union{Missing, UInt32}, Union{Missing, UInt32})
    r = collect(q)
    @test collect(r[:null_first]) == [1, 0]
    @test collect(r[:bool_first]) == [1, 0]

    for ignore_nulls in (true, false), T in (Missing, Bool, UInt8, Float32, Float64)
        s = T === Missing ? fill(missing, 3) : Union{Missing, T}[1, 0, 1]
        s2 = T === Missing ? fill(missing, 3) : Union{Missing, T}[1, 0, missing]
        lf = lazy(DataFrame((; null = fill(missing, 3), s, s2)))
        any_value = ignore_nulls && T !== Missing

        q = select(lf, sum_horizontal("null", "s", "s2"; ignore_nulls))
        out = T === Bool ? UInt32 : T
        @test collect_schema(q).types == (T === Missing ? Missing : Union{Missing, out},)
        r = collect(q)
        @test isequal(collect(r[:null]), any_value ? [2, 0, 1] : fill(missing, 3))

        q = select(lf, mean_horizontal("null", "s", "s2"; ignore_nulls))
        out = T === Float32 ? Float32 : Float64
        @test collect_schema(q).types == (Union{Missing, out},)
        r = collect(q)
        @test isequal(collect(r[:null]), any_value ? [1, 0, 1] : fill(missing, 3))
        if T === Float32
            # The values come out as Float64, unlike the schema says: `mean_horizontal` divides every
            # argument by 1, which makes a null column a Float64 one. py-polars gives Float32.
            @test_broken nonmissingtype(eltype(r[:null])) == Float32
        else
            @test nonmissingtype(eltype(r[:null])) == out
        end
    end

    # decimals, which can't be read into Julia
    lf = lazy(DataFrame((; null = fill(missing, 3), s = [1.0, 0.0, 1.0], s2 = [1.0, 0.0, missing])))
    lf = with_columns(lf, cast_decimal(col("s"), 38, 5), cast_decimal(col("s2"), 38, 5))
    for (ignore_nulls, expected) in ((true, ["2.00000", "0.00000", "1.00000"]), (false, fill(missing, 3)))
        r = collect(select(lf, sum_horizontal("null", "s", "s2"; ignore_nulls)))
        @test size(select(r, Polars.Selectors.decimal())) == (3, 1)
        @test isequal(collect(select(r, cast(col("null"), String))[:null]), expected)
    end
end

# py-polars: operations/aggregation/test_horizontal.py::test_expected_horizontal_dtype_errors
# py-polars: operations/aggregation/test_horizontal.py::test_raise_invalid_types_21835
@testset "horizontal reductions of dtypes that don't go together" begin
    df = DataFrame(
        (;
            cola = [1.5, 0.5, 5.0, 0.0, -0.25], colb = [[0, 1], [2], [3, 4], [5], [6]],
            colc = ["aa", "bb", "cc", "dd", "ee"], cold = ["bb", "cc", "dd", "ee", "ff"],
            cole = [1000, 2000, 3000, 4000, 5000],
        )
    )
    df = with_columns(df, cast_decimal(col("cola"), 10, 2))
    for f in (all_horizontal, any_horizontal, max_horizontal, min_horizontal, mean_horizontal, sum_horizontal)
        @test_throws PolarsError select(df, f("cola", "colb", "colc", "cold", "cole"))
    end
    @test_throws PolarsError select(DataFrame((; x = [1, 2], y = ["three", "four"])), min_horizontal("x", "y"))
end

# There is no `fold`; with columns given by name, `foldl` over expressions is the same query.
# py-polars: operations/aggregation/test_folds.py::test_fold_reduce
# py-polars: operations/aggregation/test_folds.py::test_alias_prune_in_fold_15438
@testset "folding expressions with foldl" begin
    df = DataFrame((; a = [1, 2, 3], b = [1.0, 2.0, 3.0]))
    for e in (foldl(+, [col("a"), col("b")]; init = lit(0)), foldl(+, [col("a"), col("b")]))
        @test collect(select(df, alias(e, "foo"))[:foo]) == [2, 4, 6]
    end

    df = DataFrame((; x = [1, 2]))
    conditions = ["first" => alias(col("x") == 1, "first"), "second" => alias(col("x") == 2, "second")]
    e = foldl((acc, (name, c)) -> when(c, lit(name), acc), conditions; init = lit("other"))
    r = select(df, alias(e, "actual_result"))
    @test collect(r[:actual_result]) == ["first", "second"]
end
