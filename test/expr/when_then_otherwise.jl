@testset "when / then / otherwise" begin
    df = DataFrame((; x = [1, 2, 3, 4]))

    r = select(df, alias(when(col("x") .> 2, lit("hi"), lit("lo")), "f"))
    @test r[:f] == ["lo", "lo", "hi", "hi"]

    # then/otherwise accept raw scalars, promoted via convert(Expr, ...)
    r2 = select(df, alias(when(col("x") .> 2, "hi", "lo"), "f"))
    @test r2[:f] == r[:f]

    r3 = select(df, alias(when(col("x") .> 2, 100, 0), "f"))
    @test r3[:f] == [0, 0, 100, 100]

    # a null in the condition selects the otherwise branch (matches upstream polars semantics)
    df_null = DataFrame((; x = [1, 2, missing, 4]))
    r4 = select(df_null, alias(when(col("x") .> 2, 100, 0), "f"))
    @test r4[:f] == [0, 0, 0, 100]
end

@testset "chained multi-condition when (via nesting)" begin
    # when(cond, then, otherwise) is a strict 3-arg function; multiple conditions can still be
    # emulated by nesting when() calls in the otherwise position (this predates and still works
    # alongside the native chained `when(pairs...; otherwise)` form tested below).
    df = DataFrame((; x = [1, 2, 3, 4, 5]))

    r = select(
        df, alias(
            when(
                col("x") == 1, "one",
                when(col("x") == 2, "two", when(col("x") == 3, "three", "other"))
            ), "label"
        )
    )
    @test r[:label] == ["one", "two", "three", "other", "other"]
end

@testset "native chained when(pairs...; otherwise)" begin
    # the direct equivalent of py-polars' when(c1).then(v1).when(c2).then(v2)....otherwise(...)
    df = DataFrame((; x = [1, 2, 3, 4, 5]))

    r = select(
        df, alias(
            when(col("x") == 1 => "one", col("x") == 2 => "two", col("x") == 3 => "three"; otherwise = "other"),
            "label"
        )
    )
    @test r[:label] == ["one", "two", "three", "other", "other"]

    # agrees with the nested form above
    r_nested = select(
        df, alias(
            when(
                col("x") == 1, "one",
                when(col("x") == 2, "two", when(col("x") == 3, "three", "other"))
            ), "label"
        )
    )
    @test r[:label] == r_nested[:label]

    # zero pairs degenerates to `otherwise` unchanged (a sibling column keeps this from being a
    # bare unbroadcast literal select -- see the "lit" testset in literals_cast.jl)
    r_empty = select(df, col("x"), alias(when(; otherwise = "always"), "label"))
    @test r_empty[:label] == fill("always", 5)

    # a single pair matches the 3-arg when(cond, then, otherwise) form
    r_single = select(df, alias(when(col("x") == 1 => "one"; otherwise = "other"), "label"))
    r_single3 = select(df, alias(when(col("x") == 1, "one", "other"), "label"))
    @test r_single[:label] == r_single3[:label]

    # then-values and otherwise accept raw scalars, and cond can carry a null (selects otherwise)
    df_null = DataFrame((; x = [1, 2, missing, 4]))
    r_null = select(df_null, alias(when(col("x") == 1 => 100, col("x") == 2 => 200; otherwise = 0), "v"))
    @test r_null[:v] == [100, 200, 0, 0]
end

@testset "explicit missing as otherwise" begin
    # otherwise is a required positional arg (no default) -- passing missing explicitly hits
    # the Missing convert overload and produces a proper null column
    df = DataFrame((; x = [1, 2, 3, 4, 5]))

    r = select(df, alias(when(col("x") .> 2, 100, missing), "f"))
    @test isequal(collect(r[:f]), [missing, missing, 100, 100, 100])
    @test eltype(r[:f]) == Union{Missing, Int64}
end

# A `when` without `.otherwise` is `missing` as the third argument or as `otherwise`, and py-polars'
# `when(a).then(x).when(b)...` is `when(a => x, b => y; otherwise)`.

# py-polars: functions/test_when_then.py::test_when_then, ::test_when_then_chained
# py-polars: functions/test_when_then.py::test_when_then_implicit_none
# py-polars: functions/test_when_then.py::test_when_then_empty_list_5547
# py-polars: functions/test_when_then.py::test_nested_when_then_and_wildcard_expansion_6284
# py-polars: functions/test_when_then.py::test_when_predicates_kwargs
@testset "when: missing otherwise, chains, wildcards" begin
    df = DataFrame((; a = [1, 2, 3, 4, 5]))
    r = select(
        df, alias(when(col("a") < 3, lit("x"), lit("y")), "a"),
        alias(when(col("a") < 3, lit("x"), missing), "b"),
    )
    @test collect(r[:a]) == ["x", "x", "y", "y", "y"]
    @test isequal(collect(r[:b]), ["x", "x", missing, missing, missing])
    pairs = (col("a") < 3 => lit("x"), col("a") > 4 => lit("z"))
    r = select(df, alias(when(pairs...; otherwise = lit("y")), "a"), alias(when(pairs...; otherwise = missing), "b"))
    @test collect(r[:a]) == ["x", "x", "y", "y", "z"]
    @test isequal(collect(r[:b]), ["x", "x", missing, missing, "z"])

    team = DataFrame((; team = ["A", "A", "A", "B", "B", "C"], points = [11, 8, 10, 6, 6, 5]))
    e = when(col("points") > 7, lit("Foo"), missing)
    r = select(team, e, alias(e, "bar"))
    for name in (:literal, :bar)
        @test isequal(collect(r[name]), ["Foo", "Foo", "Foo", missing, missing, missing])
    end

    r = select(DataFrame((; a = Missing[])), when(col("a") > 1, implode(lit([1])), missing))
    @test size(r) == (0, 1)
    @test eltype(r[1]) == Vector{Union{Missing, Int64}}

    df = DataFrame((; var"1" = ["a", "b"], var"2" = ["c", "d"]))
    a = any_horizontal(col("*") == "a")
    d = any_horizontal(col("*") == "d")
    nested = with_columns(df, alias(when(a, lit("a"), when(d, lit("d"), missing)), "result"))
    chained = with_columns(df, alias(when(a => lit("a"), d => lit("d"); otherwise = missing), "result"))
    for r in (nested, chained)
        @test collect(r[Symbol("1")]) == ["a", "b"]
        @test collect(r[Symbol("2")]) == ["c", "d"]
        @test collect(r[:result]) == ["a", "d"]
    end

    df = DataFrame((; x = [10, 20, 30, 40], y = [15, -20, missing, 1], z = ["a", "b", "c", "d"]))
    r = select(
        df, alias(when((col("x") == 30) & (col("z") == "c"), true, false), "kw"),
        alias(when((col("x") < 30) & (col("z") == "b"), true, false), "mixed"),
        alias(
            when(
                col("x") > 50 => lit("x>50"), col("y") == 1 => lit("y=1"),
                is_in(col("z"), ["a", "b"]) & (col("y") < 0) => lit("z in (a|b), y<0");
                otherwise = lit("?"),
            ), "misc"
        ),
    )
    @test collect(r[:kw]) == [false, false, true, false]
    @test collect(r[:mixed]) == [false, true, false, false]
    @test collect(r[:misc]) == ["?", "z in (a|b), y<0", "?", "y=1"]
end

# py-polars: functions/test_when_then.py::test_type_coercion_when_then_otherwise_2806
# py-polars: functions/test_when_then.py::test_when_then_supertype_15975
# py-polars: functions/test_when_then.py::test_when_then_supertype_15975_comment
@testset "when: supertype of the branches" begin
    df = DataFrame((; names = ["foo", "spam", "spam"], nrs = [1, 2, 3]))
    r = select(df, alias(when(col("names") == "spam", col("nrs") * 2, lit("other")), "new_col"))
    @test collect(r[:new_col]) == ["other", "4", "6"]

    f = DataFrame((; a = Float32[1, 2, 3]))
    r = select(f, when(col("a") > 2.0, col("a"), 0.0f0))
    @test eltype(r[:a]) == Float32
    @test collect(r[:a]) == [0, 0, 3]
    # `0.0` is a Float64 here, where py-polars' untyped float keeps the column a Float32.
    @test_broken eltype(select(f, when(col("a") > 2.0, col("a"), 0.0))[:a]) == Float32

    df = DataFrame((; a = [1, 2, 3]))
    r = with_columns(df, when(lit(true), 1^col("a") + 1.0 * col("a"), missing))
    @test collect(r[:a]) == [1, 2, 3]
    @test collect(r[:literal]) == [2.0, 3.0, 4.0]

    lf = lazy(DataFrame((; foo = [1, 3, 4], bar = [3, 4, 0])))
    lf = with_columns(
        lf, alias(
            when(
                col("foo") == 1 => 1, col("foo") == 2 => 4, col("foo") == 3 => 1.5,
                col("foo") == 4 => 16; otherwise = 0,
            ), "val"
        )
    )
    @test collect(collect(lf)[:val]) == [1.0, 1.5, 16.0]
end

# py-polars: functions/test_when_then.py::test_when_then_edge_cases_3994
# py-polars: functions/test_when_then.py::test_comp_categorical_lit_dtype
# py-polars: functions/test_when_then.py::test_predicate_broadcast
# py-polars: functions/test_when_then.py::test_when_then_in_group_by_aggregated_22922
@testset "when: in aggregations, list and categorical columns" begin
    df = DataFrame((; id = [1, 1], type = [2, 2]))
    empty_or = keep_name(when(Lists.lengths(col("type")) == 0, lit(missing), col("type")))
    r = collect(with_columns(agg(group_by(lazy(df), "id"), [col("type")]), empty_or))
    @test collect(r[:id]) == [1]
    @test collect(r[:type]) == [[2, 2]]
    r = with_columns(collect(agg(group_by(lazy(filter(df, col("id") == 42)), "id"), [col("type")])), empty_or)
    @test size(r) == (0, 2)

    cats = select(
        DataFrame((; column = ["a", "b", "e"], more = Int32[1, 5, 9])),
        cast_categorical(col("column")), col("more"),
    )
    r = with_columns(cats, alias(when(col("column") == "e", lit("d"), col("column")), "column"))
    @test collect(select(r, Polars.Selectors.categorical())[:column]) == ["a", "b", "d"]
    @test eltype(r[:more]) == Int32

    df = DataFrame((; key = ["a", "a", "b", "b", "c", "c"], val = [1, 2, 3, 4, 5, 6]))
    e = alias(when(min(col("val")) >= 3, col("val"), missing), "agg")
    r = collect(agg(group_by(lazy(df), "key"; maintain_order = true), [e]))
    @test collect(r[:key]) == ["a", "b", "c"]
    @test isequal(collect(r[:agg]), [[missing, missing], [3, 4], [5, 6]])

    df = DataFrame((; group = ["x", "y", "x", "y"], value = [1, 2, 3, 4]))
    e = alias(Base.first(when(col("group") == "x", max(col("value")), missing)), "expr")
    r = collect(agg(group_by(lazy(df), "group"; maintain_order = true), [e]))
    @test collect(r[:group]) == ["x", "y"]
    @test isequal(collect(r[:expr]), [3, missing])
end

# py-polars: functions/test_when_then.py::test_single_element_broadcast
@testset "when: arguments of one row are broadcast" begin
    df = with_columns(
        DataFrame((; x = fill(Int32(1), 5))), alias(lit(true), "true"), alias(lit(false), "false"),
        alias(cast(lit(missing), Bool), "null_bool"),
    )
    # (expression, has one row)
    masks = [
        (lit(true), true), (Base.first(col("true")), true), (lit(false), true),
        (Base.first(col("false")), true), (cast(lit(missing), Bool), true),
        (col("null_bool"), false), (col("true"), false), (col("false"), false),
    ]
    branches = [(lit(Int32(1)), true), (Base.first(col("x")), true), (col("x"), false)]
    for maintain_order in (false, true)
        exprs = [
            (alias(when(m, alias(t, "x"), f), "x"), one_m && one_t && one_f ? 1 : 5)
                for (m, one_m) in masks, (t, one_t) in branches, (f, one_f) in branches
        ]
        wrong = count(exprs) do (e, height)
            r = select(df, e)
            g = collect(agg(group_by(lazy(df), alias(lit(true), "key"); maintain_order), [e]))
            g = select(g, "x")
            height > 1 && (g = explode(g, "x"))
            collect(r[:x]) != fill(1, height) || collect(g[:x]) != fill(1, height)
        end
        @test wrong == 0
    end
end

# py-polars: functions/test_when_then.py::test_mismatched_height_should_raise
@testset "when: branches of different lengths raise" begin
    for df in (DataFrame((; x = collect(0:4))), DataFrame((; x = fill(collect(0:4), 5)))), c in (true, false)
        e = when(lit(c), limit(col("x"), 2), col("x"))
        @test_throws PolarsError select(df, e)
        @test_throws PolarsError collect(agg(group_by(lazy(df), alias(lit(true), "key")), [e]))
    end
end

# py-polars: functions/test_when_then.py::test_when_then_output_name_12380
@testset "when: the name is that of `then`" begin
    df = with_columns(
        DataFrame((; x = Int8.(0:4), y = collect(5:9))), alias(lit(true), "true"),
        alias(lit(false), "false"), alias(cast(lit(missing), Bool), "null_bool"),
    )
    truthy = [Base.first(col("true")), col("true"), lit(true)]
    falsy = [
        Base.first(col("false")), col("false"), lit(false), Base.first(col("null_bool")),
        col("null_bool"), cast(lit(missing), Bool),
    ]
    for (masks, expected) in ((truthy, collect(0:4)), (falsy, collect(5:9))), mask in masks,
            maintain_order in (false, true)
        e = when(mask, col("x"), col("y"))
        r = select(df, e)
        @test Tables.columnnames(r) == (:x,)
        @test eltype(r[:x]) == Int64
        @test collect(r[:x]) == expected
        g = collect(agg(group_by(lazy(df), alias(lit(true), "key"); maintain_order), [e]))
        @test collect(explode(select(g, "x"), "x")[:x]) == expected
    end
end

# py-polars: functions/test_when_then.py::test_when_then_nested_non_unit_literal_predicate_agg_broadcast_12242
# py-polars: functions/test_when_then.py::test_when_then_non_unit_literal_predicate_agg_broadcast_12382
# py-polars: functions/test_when_then.py::test_when_then_binary_op_predicate_agg_12526
# py-polars: functions/test_when_then.py::test_when_then_null_broadcast
@testset "when: predicates that are not a column" begin
    df = DataFrame(
        (; array_name = ["A", "A", "A", "B", "B"], array_idx = [5, 0, 3, 7, 2], array_val = [1, 2, 3, 4, 5])
    )
    valid = is_in(int_range(min(col("array_idx")), max(col("array_idx")) + 1), implode(col("array_idx")))
    e = alias(when(valid, gather(col("array_val"), cum_sum(valid) - 1), missing), "array_val")
    r = sort(collect(agg(group_by(lazy(df), "array_name"), [e])), "array_name")
    @test collect(r[:array_name]) == ["A", "B"]
    @test isequal(
        collect(r[:array_val]),
        [[1, missing, missing, 2, missing, 3], [4, missing, missing, missing, missing, 5]],
    )

    df = DataFrame((; id = [1, 1], value = [0, 3]))
    e = when(is_in(int_range(0, 5), implode(col("value"))), lit("yes"), missing)
    r = collect(agg(group_by(lazy(df), "id"), [e]))
    @test collect(r[:id]) == [1]
    @test isequal(collect(r[:literal]), [["yes", missing, missing, "yes", missing]])

    df = DataFrame((; a = [1, 1, 1], b = [1, 2, 5]))
    e = when(
        (shift(col("a"), 1) > 2) & is_not_null(col("b")) => lit("abc"),
        (shift(col("a"), 1) > 1) & is_not_null(col("b")) => lit("def"); otherwise = missing,
    )
    r = collect(agg(group_by(lazy(df), "a"), [alias(Base.first(e), "col")]))
    @test collect(r[:a]) == [1]
    @test isequal(collect(r[:col]), [missing])
    @test eltype(r[:col]) == Union{Missing, String}

    r = select(DataFrame(NamedTuple()), when(lit([true, true]), lit(missing), missing))
    @test size(r) == (2, 1)
end

# Arrays and objects can't be made here, so those dtypes are left out. Fixed values stand in for
# py-polars' random ones: every combination of mask and branch value occurs.
# py-polars: functions/test_when_then.py::test_when_then_parametric
@testset "when: every dtype, with any of the three broadcast" begin
    mask = [m for m in (false, true, missing) for _ in 1:9]
    index_true = repeat([1, 2, 3], inner = 3, outer = 3)
    index_false = repeat([1, 2, 3], 9)
    for (a, b) in (
            (false, true), (UInt8(0), UInt8(1)), (UInt16(0), UInt16(1)), (UInt32(0), UInt32(1)),
            (UInt64(0), UInt64(1)), (0.0f0, 1.0f0), (0.0, 1.0), ("0", "12"), (["0"], ["1", "2"]),
            ((foo = Int32(0), bar = "1"), (foo = Int32(1), bar = "2")),
        )
        values = Union{Missing, typeof(a)}[a, b, missing]
        if_true, if_false = values[index_true], values[index_false]
        df = DataFrame((; mask, if_true, if_false))
        for n in (1, 27), broadcast in Iterators.product((false, true), (false, true), (false, true))
            all(broadcast) && continue
            # length 1 repeats a single row, taken from where the three differ
            rows = n == 1 ? (10:10) : (1:27)
            part = DataFrame((; mask = mask[rows], if_true = if_true[rows], if_false = if_false[rows]))
            names = ("mask", "if_true", "if_false")
            m, t, f = (bc ? Base.first(col(name)) : col(name) for (name, bc) in zip(names, broadcast))
            pick(v, bc) = bc ? fill(v[first(rows)], length(rows)) : v[rows]
            expected = [
                coalesce(c, false) ? x : y for (c, x, y) in
                    zip(pick(mask, broadcast[1]), pick(if_true, broadcast[2]), pick(if_false, broadcast[3]))
            ]
            r = select(part, when(m, t, f))
            @test isequal(collect(r[1]), expected)
        end
    end
end

# py-polars: functions/test_when_then.py::test_when_then_else_struct_18961
# py-polars: functions/test_when_then.py::test_when_then_chunked_structs_18673
# py-polars: functions/test_when_then.py::test_struct_when_then_broadcasting_combinations_19122
# py-polars: functions/test_when_then.py::test_when_then_chunked_fill_null_22794
# py-polars: functions/test_when_then.py::test_when_then_complex_conditional_22959
@testset "when: struct columns" begin
    s = (foo = 0, bar = "1")
    v1, v2 = [missing, s], [s, s]
    run(left, right, mask, t, f) = collect(select(DataFrame((; left, right, mask)), when(col("mask"), t, f))[:left])
    @test run(v1, v2, [false, true], col("left"), Base.first(col("right"))) == [s, s]
    @test run(v2, v1, [true, false], Base.first(col("left")), col("right")) == [s, s]
    @test isequal(run(v1, v2, [true, false], Base.first(col("left")), Base.first(col("right"))), [missing, s])

    x = DataFrame((; x = [(a = 1,)], b = [false]))
    r = select(concat([x, x]), when(col("b"), Base.first(col("x")), Base.first(col("x"))))
    @test collect(r[:x]) == [(a = 1,), (a = 1,)]

    df = DataFrame((; a = [(x = 1,), (x = 1,)]))
    field = Structs.field_by_name(col("a"), "x")
    one_value = lit([(x = 2,)])
    no_value = lit(Union{Missing, @NamedTuple{x::Int}}[missing])
    column = lit([(x = 2,), (x = 2,)])
    for (lv, rv) in (
            (one_value, one_value), (one_value, col("a")), (one_value, no_value), (one_value, column),
            (no_value, col("a")), (no_value, no_value), (no_value, column), (col("a"), col("a")),
            (col("a"), column), (column, column),
        )
        got = select(df, alias(when(field == 0, lv, rv), "a"))
        want = select(df, alias(when(field == 0, missing, rv), "a"))
        @test isequal(collect(got[:a]), collect(want[:a]))
        got = select(df, alias(when(field != 0, rv, lv), "a"))
        want = select(df, alias(when(field != 0, rv, missing), "a"))
        @test isequal(collect(got[:a]), collect(want[:a]))
    end

    node = [(x = "a", y = "a"), (x = "b", y = "b"), (x = "c", y = "c")]
    df = DataFrame((; node, level = [0, 1, 2]))
    parts = concat([filter(df, col("level") == i) for i in 0:2])
    r = with_columns(parts, forward_fill(when(col("level") == 1, col("node"), missing)))
    @test isequal(collect(r[:node]), [missing, node[2], node[2]])
    @test collect(r[:level]) == [0, 1, 2]

    df = DataFrame((; B = [missing, "T1", "T2"], C = [missing, missing, [1.0]], E = [missing, 2.0, missing]))
    e = when(
        col("B") == "T1" => as_struct(alias(col("C"), "X"), alias(col("C"), "Y")),
        col("B") == "T2" => as_struct(alias(concat_list(implode(lit([3.0])), col("E")), "X"));
        otherwise = missing,
    )
    r = with_columns(df, alias(e, "Result"))
    @test isequal(
        collect(r[:Result]),
        [missing, (X = missing, Y = missing), (X = [3.0, missing], Y = missing)],
    )
end

# py-polars: functions/test_when_then.py::test_list_zip_with_logical_type
# py-polars: functions/test_when_then.py::test_when_then_to_decimal_18375
# py-polars: functions/test_when_then.py::test_when_then_simplification
@testset "when: datetime lists, decimals, constant predicates" begin
    # there are no `datetime_ranges`, so the lists are given
    range(stop) = [DateTime(2023, 1, 1, 1, 1, 1), stop]
    interval_1 = [range(DateTime(2023, 1, 1, 2)), range(DateTime(2023, 1, 1, 3))]
    interval_2 = [range(DateTime(2023, 1, 1, 4)), range(DateTime(2023, 1, 1, 5))]
    df = DataFrame((; interval_1, interval_2, use = [1, 0]))
    r = select(df, alias(when(col("use") == 1, col("interval_2"), col("interval_1")), "interval_new"))
    @test eltype(r[:interval_new]) == Vector{Union{Missing, DateTime}}
    @test collect(r[:interval_new]) == [interval_2[1], interval_1[2]]

    df = DataFrame((; a = ["1.23", "4.56"]))
    dec = cast_decimal(col("a"), 38, 2)
    r = with_columns(df, alias(when(lit(false), missing, dec), "b"), alias(when(lit(true), dec, missing), "c"))
    # decimal columns can't be read into Julia, only selected and cast
    @test Tables.columnnames(select(r, Polars.Selectors.decimal())) == (:b, :c)
    s = select(r, col("a"), cast(col("b"), String), cast(col("c"), String))
    for name in (:a, :b, :c)
        @test collect(s[name]) == ["1.23", "4.56"]
    end

    lf = lazy(DataFrame((; a = [12])))
    @test occursin("[col(\"a\")]", explain(select(lf, when(lit(true), col("a"), col("a") * 2))))
    @test occursin("col(\"a\") * 2", explain(select(lf, when(lit(false), col("a"), col("a") * 2))))
end
