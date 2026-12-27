using CategoricalArrays

# A Categorical column is read as `String`, so the dtype is asserted through the selector.
_cat_names(df) = names(select(df, Selectors.categorical()))
_cat_frame(cats...; rest...) = with_columns(
    DataFrame((; rest...)), [cast_categorical(col(String(c))) for c in cats]...
)
_cat_col(df, name) = collect(df[name])
_cat_eval(df, expr) = collect(select(df, alias(expr, "r"))["r"])

# Enum columns can only be made by `Polars.cut`, whose labels are the categories in order: the
# integer `i` (from 0) becomes `labels[i + 1]`.
_enum_expr(name, labels) =
    alias(Polars.cut(col(name), collect(0.5:1.0:(length(labels) - 1.5)); labels), name)
_enum_frame(codes, labels; name = "s") =
    select(DataFrame(NamedTuple{(Symbol(name),)}((codes,))), _enum_expr(name, labels))

_CAT_OPS = (
    le = (a, b) -> a <= b, lt = (a, b) -> Base.lt(a, b), ge = (a, b) -> a >= b,
    gt = (a, b) -> a > b, eq = (a, b) -> a == b, ne = (a, b) -> a != b,
)

@testset "Categorical joins" begin
    # py-polars: datatypes/test_categorical.py::test_categorical_full_outer_join
    df1 = _cat_frame(:key2; key1 = [42], key2 = ["bar"], val1 = [1])
    df2 = _cat_frame(:key2; key1 = [42], key2 = ["bar"], val2 = [2])
    out = outerjoin(lazy(df1), lazy(df2), [col("key1"), col("key2")]) |> collect
    @test names(out) == ["key1", "key2", "val1", "key1_right", "key2_right", "val2"]
    @test [_cat_col(out, n) for n in names(out)] == [[42], ["bar"], [1], [42], ["bar"], [2]]
    @test _cat_names(out) == ["key2", "key2_right"]

    dfa = _cat_frame(:key; key = ["foo", "bar"], val1 = [3, 1])
    dfb = _cat_frame(:key; key = ["bar", "baz"], val2 = [6, 8])
    df = outerjoin(dfa, dfb, "key"; maintain_order = :right_left)
    @test isequal(_cat_col(df, "key"), ["bar", missing, "foo"])
    @test isequal(_cat_col(df, "key_right"), ["bar", "baz", missing])
    @test _cat_names(df) == ["key", "key_right"]

    # py-polars: datatypes/test_categorical.py::test_categorical_asof_join_by_arg
    df1 = _cat_frame(:cat; cat = ["a", "foo", "bar", "foo", "bar"], time = Int32[-10, 0, 10, 20, 30])
    df2 = _cat_frame(
        :cat; cat = ["bar", "bar", "bar", "bar", "foo", "foo", "foo", "foo"],
        time = Int32[-5, 5, 15, 25, -5, 5, 15, 25], x = Int32[1, 2, 3, 4, 1, 2, 3, 4],
    )
    as_string(df) = with_columns(df, cast(col("cat"), String))
    out1 = join_asof(df1, df2, "time", "time"; by = "cat", check_sortedness = false)
    out2 = join_asof(
        as_string(df1), as_string(df2), "time", "time"; by = "cat", check_sortedness = false
    )
    out2 = with_columns(out2, cast_categorical(col("cat")))
    @test names(out1) == names(out2) == ["cat", "time", "x"]
    for n in names(out1)
        @test isequal(_cat_col(out1, n), _cat_col(out2, n))
    end
    @test isequal(_cat_col(out1, "x"), [missing, 1, 2, 3, 4])
    @test _cat_names(out1) == _cat_names(out2) == ["cat"]

    # py-polars: datatypes/test_categorical.py::test_perfect_group_by_19950
    # (upstream joins Enum columns)
    left = _cat_frame(:x; x = ["a"])
    right = _cat_frame(:x, :y; x = ["a"], y = ["b"])
    out = agg(group_by(innerjoin(left, right, "x"), col("y")), Base.first(col("x")))
    @test (_cat_col(out, "y"), _cat_col(out, "x")) == (["b"], ["a"])
end

@testset "Categorical from CSV" begin
    path = joinpath(mktempdir(), "a.csv")
    write(path, "col1,col2,col3,col4,col5,col6\n'foo',2,3,4,5,6\n'bar',8,9,10,11,12")
    # The type of a categorical value, as `eltype(categorical(["a"]))` gives it.
    T = eltype(categorical(["a"]))
    # py-polars: datatypes/test_categorical.py::test_read_csv_categorical
    df = read_csv(path; schema_overrides = Dict("col1" => T))
    @test _cat_col(df, "col1") == ["'foo'", "'bar'"]
    @test _cat_names(df) == ["col1"]

    # py-polars: operations/namespaces/test_categorical.py::test_cat_order_flag_csv_read_23823
    write(path, "colx,coly\nabc,123\n#not_a_row\nxyz,456")
    lf = scan_csv(path; comment_prefix = "#", schema_overrides = Dict("colx" => T))
    out = collect(sort(lf, "colx"))
    @test (_cat_col(out, "colx"), _cat_col(out, "coly")) == (["abc", "xyz"], [123, 456])
    @test _cat_names(out) == ["colx"]
end

@testset "Categorical is_in, sorting and ordering" begin
    # py-polars: datatypes/test_categorical.py::test_categorical_is_in_list
    df = _cat_frame(:b; a = [1, 2, 3, 1, 2], b = ["a", "b", "c", "d", "e"])
    out = filter(df, is_in(col("b"), ["a", "b", "c"]))
    @test (_cat_col(out, "a"), _cat_col(out, "b")) == ([1, 2, 3], ["a", "b", "c"])

    # py-polars: datatypes/test_categorical.py::test_large_cat_cast
    df = select(
        DataFrame((; cats = collect(0:1499))), cast_categorical(cast(col("cats"), String))
    )
    @test _cat_col(filter(df, is_in(col("cats"), ["1", "2"])), "cats") == ["1", "2"]

    # py-polars: datatypes/test_categorical.py::test_unset_sorted_on_append
    part(vals) = sort(_cat_frame(:key; key = ["a", "b", "a", "b"], val = vals), "key")
    df = concat([part([1, 2, 3, 4]), part([5, 6, 7, 8])])
    out = agg(group_by(df, col("key"); maintain_order = true), alias(Polars.len(), "len"))
    @test _cat_col(out, "len") == [4, 4]

    # py-polars: datatypes/test_categorical.py::test_categorical_sort_single
    df = _cat_frame(:cat; cat = ["foo", "bar", "baz"])
    @test _cat_col(sort(df, "cat"), "cat") == ["bar", "baz", "foo"]

    # py-polars: datatypes/test_categorical.py::test_categorical_sort_multiple
    df = _cat_frame(:x; n = [0, 0, 0], x = ["baz", "bar", "foo"])
    out = sort(with_columns(df, cast_categorical(col("x"))), ["n", "x"])
    @test _cat_col(out, "x") == ["bar", "baz", "foo"]

    # py-polars: datatypes/test_categorical.py::test_sort_categorical_retain_none
    df = _cat_frame(:e; e = ["foo", missing, "bar", "ham", missing])
    out = with_columns(df, sort(col("e")))
    @test _cat_eval(out, null_count(col("e"))) == _cat_eval(df, null_count(col("e"))) == [2]
    @test isequal(_cat_col(out, "e"), [missing, missing, "bar", "foo", "ham"])

    # py-polars: datatypes/test_categorical.py::test_cat_append_lexical_sorted_flag
    df = _cat_frame(:y; x = [0, 1, 1], y = ["B", "B", "A"])
    out = concat([sort(p, "y") for p in partition_by(df, "x")])
    @test _cat_col(out, "y") == ["B", "A", "B"]
    @test _cat_col(sort(out, "y"), "y") == ["A", "B", "B"]
    s = concat([_cat_frame(:a; a = [v]) for v in ["z", "k", "a"]])
    @test _cat_col(sort(s, "a"), "a") == ["a", "k", "z"]

    # py-polars: operations/namespaces/test_categorical.py::test_categorical_lexical_sort
    df = _cat_frame(:cats; cats = ["z", "z", "k", "a", "b"], vals = [3, 1, 2, 2, 3])
    for (by, cats, vals) in [
            (["cats"], ["a", "b", "k", "z", "z"], [2, 3, 2, 3, 1]),
            (["cats", "vals"], ["a", "b", "k", "z", "z"], [2, 3, 2, 1, 3]),
            (["vals", "cats"], ["z", "a", "k", "b", "z"], [1, 2, 2, 3, 3]),
        ]
        out = sort(df, by; stable = true)
        @test (_cat_col(out, "cats"), _cat_col(out, "vals")) == (cats, vals)
        @test _cat_names(out) == ["cats"]
    end
    s = _cat_frame(:s; s = ["a", "c", "a", "b", "a"])
    @test _cat_eval(s, sort(col("s"))) == ["a", "a", "a", "b", "c"]

    # py-polars: operations/namespaces/test_categorical.py::test_categorical_lexical_ordering_after_concat
    ldf1 = lazy(_cat_frame(:key2; key1 = [8, 5], key2 = ["fox", "baz"]))
    ldf2 = lazy(_cat_frame(:key2; key1 = [6, 8, 6], key2 = ["fox", "foo", "bar"]))
    df = collect(select(concat([ldf1, ldf2]), col("key2")))
    @test _cat_col(sort(df, "key2"), "key2") == ["bar", "baz", "foo", "fox", "fox"]

    # py-polars: operations/namespaces/test_categorical.py::test_sort_categoricals_6014_lexical
    df = _cat_frame(:key; key = ["bbb", "aaa", "ccc"])
    @test _cat_col(sort(df, "key"), "key") == ["aaa", "bbb", "ccc"]
end

@testset "Categorical comparisons" begin
    # py-polars: datatypes/test_categorical.py::test_categorical_equality
    df = _cat_frame(
        :s, :t; s = ["a", "b", "c", "c", missing, missing], t = ["a", "b", "c", "a", "b", "c"]
    )
    for (op, expected) in [
                (:eq, [true, true, true, false, missing, missing]),
                (:ne, [false, false, false, true, missing, missing]),
            ], rhs in (col("t"), cast(col("t"), String))
        @test isequal(_cat_eval(df, _CAT_OPS[op](col("s"), rhs)), expected)
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_equality_global_fastpath
    d = cast_categorical(lit("d"))
    for (op, value) in [(:eq, false), (:ne, true)], rhs in (d, cast(d, String))
        @test isequal(
            _cat_eval(df, _CAT_OPS[op](col("s"), rhs)),
            [value, value, value, value, missing, missing]
        )
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_global_ordering
    df = _cat_frame(:s, :t; s = ["z", "b", "c", "c", "a"], t = ["a", "b", "c", "a", "c"])
    for (op, expected) in [
            (:le, [false, true, true, false, true]), (:lt, [false, false, false, false, true]),
            (:ge, [true, true, true, true, false]), (:gt, [true, false, false, true, false]),
        ]
        @test _cat_eval(df, _CAT_OPS[op](col("s"), col("t"))) == expected
        @test _cat_eval(
            df, _CAT_OPS[op](cast_categorical(col("s")), cast_categorical(col("t")))
        ) == expected
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_global_ordering_broadcast_rhs
    df = _cat_frame(:s; s = ["c", "a", "b"])
    a = cast_categorical(lit("a"))
    for (op, expected) in [
                (:le, [false, true, false]), (:lt, [false, false, false]),
                (:ge, [true, true, true]), (:gt, [true, false, true]),
            ], rhs in (a, cast(a, String))
        @test _cat_eval(df, _CAT_OPS[op](col("s"), rhs)) == expected
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_global_ordering_broadcast_lhs
    b = cast_categorical(lit("b"))
    for (op, expected) in [
                (:le, [true, false, true]), (:lt, [true, false, false]),
                (:ge, [false, true, true]), (:gt, [false, true, false]),
            ], rhs in (col("s"), cast(col("s"), String))
        @test _cat_eval(df, _CAT_OPS[op](b, rhs)) == expected
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_ordering
    df = _cat_frame(
        :s, :t; s = ["a", "b", "c", "c", "a", "b"], t = ["a", "b", "c", "a", "c", "b"]
    )
    for (op, expected) in [
            (:le, [true, true, true, false, true, true]),
            (:lt, [false, false, false, false, true, false]),
            (:ge, [true, true, true, true, false, true]),
            (:gt, [false, false, false, true, false, false]),
        ]
        @test _cat_eval(df, _CAT_OPS[op](col("s"), col("t"))) == expected
    end

    df = _cat_frame(
        :s; s = [missing, "a", "b", "c", "b", "a"], t = [missing, "a", "b", "c", "c", "b"]
    )
    # py-polars: datatypes/test_categorical.py::test_compare_categorical
    for (op, expected) in [
            (:le, [missing, true, true, true, true, true]),
            (:lt, [missing, false, false, false, true, true]),
            (:ge, [missing, true, true, true, false, false]),
            (:gt, [missing, false, false, false, false, false]),
        ]
        @test isequal(_cat_eval(df, _CAT_OPS[op](col("s"), col("t"))), expected)
    end

    # py-polars: datatypes/test_categorical.py::test_compare_categorical_single
    for (op, expected) in [
            (:le, [missing, true, true, false, true, true]),
            (:lt, [missing, true, false, false, false, true]),
            (:ge, [missing, false, true, true, true, false]),
            (:gt, [missing, false, false, true, false, false]),
            (:eq, [missing, false, true, false, true, false]),
            (:ne, [missing, true, false, true, false, true]),
        ]
        @test isequal(_cat_eval(df, _CAT_OPS[op](col("s"), "b")), expected)
    end

    # py-polars: datatypes/test_categorical.py::test_compare_categorical_single_non_existent
    for (op, value) in [
                (:le, true), (:lt, true), (:ge, false), (:gt, false), (:eq, false), (:ne, true),
            ], rhs in (lit("d"), cast_categorical(lit("d")))
        @test isequal(_cat_eval(df, _CAT_OPS[op](col("s"), rhs)), [missing; fill(value, 5)])
    end

    # py-polars: datatypes/test_categorical.py::test_compare_categorical_single_none
    for op in _CAT_OPS,
            rhs in (cast_categorical(lit(missing)), cast(lit(missing), String))
        out = _cat_eval(df, op(col("s"), rhs))
        @test length(out) == 6 && all(ismissing, out)
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_cmp_noteq
    df = _cat_frame(
        :a, :b; a = ["c", "a", "b", "c", "b"], b = ["F", "G", "E", "G", "G"]
    )
    @test size(filter(df, col("a") == col("b"))) == (0, 2)

    # py-polars: datatypes/test_categorical.py::test_categorical_prefill
    a = _cat_frame(:a; a = ["a"])
    @test _cat_eval(a, Base.lt(col("a"), "a")) == [false]
    @test _cat_eval(a, unique(col("a"))) == ["a"]
    s = _cat_frame(:s; s = ["1", "2", "3"], m = [true, false, true])
    @test _cat_eval(filter(s, col("m")), n_unique(col("s"))) == [2]
end

@testset "Categorical literals, nulls and fill_null" begin
    # py-polars: datatypes/test_categorical.py::test_cast_null_to_categorical
    df = with_columns(DataFrame((;)), alias(cast_categorical(lit(missing)), "nullable_enum"))
    @test _cat_names(df) == ["nullable_enum"]

    # py-polars: datatypes/test_categorical.py::test_merge_lit_under_global_cache_4491
    df = _cat_frame(:label; label = ["foo", "bar"], value = [3, 9])
    out = with_columns(
        df, when(col("value") > 5, col("label"), cast_categorical(lit(missing)))
    )
    @test isequal(_cat_col(out, "label"), [missing, "bar"])
    @test _cat_col(out, "value") == [3, 9]
    @test _cat_names(out) == ["label"]

    # py-polars: datatypes/test_categorical.py::test_categorical_fill_null_existing_category
    df = _cat_frame(:col; col = ["a", missing, "a"])
    for value in ("a", lit("a"))
        out = with_columns(df, fill_null(col("col"), value))
        out = with_columns(out, alias(to_physical(col("col")), "code"))
        @test _cat_col(out, "col") == ["a", "a", "a"]
        codes = _cat_col(out, "code")
        @test codes == fill(codes[1], 3)
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_fill_null
    df = _cat_frame(:cat; index = [1, 2, 3], cat = ["a", "b", missing])
    out = collect(select(lazy(df), fill_null(col("cat"), lit("hi"))))
    @test _cat_col(out, "cat") == ["a", "b", "hi"]
    @test _cat_names(out) == ["cat"]

    # py-polars: datatypes/test_categorical.py::test_construct_with_null
    df = DataFrame((; A = categorical([missing, "foo"])))
    @test isequal(_cat_col(df, "A"), [missing, "foo"])
    @test _cat_names(df) == ["A"]
    s = select(
        DataFrame((; a = [missing])),
        alias(as_struct(alias(cast_categorical(col("a")), "struct_A")), "s"),
    )
    @test isequal(_cat_col(s, "s"), [(struct_A = missing,)])
    @test _cat_names(unnest(s, "s")) == ["struct_A"]

    # py-polars: datatypes/test_categorical.py::test_categorical_cast_from_invalid_int
    # The codes are those of the global categories here, so the invalid ones are chosen far out.
    code = only(_cat_eval(_cat_frame(:a; a = ["test"]), to_physical(col("a"))))
    codes = Int64[code, 3_000_000_000, 4_000_000_000, 4_100_000_000]
    out = select(DataFrame((; a = codes)), cast_categorical(col("a")))
    @test isequal(_cat_col(out, "a"), ["test", missing, missing, missing])
    @test _cat_eval(out, null_count(col("a"))) == [3]
    @test _cat_names(out) == ["a"]
end

@testset "Categorical concat, vstack and zip" begin
    # py-polars: datatypes/test_categorical.py::test_categorical_concat
    out = concat([_cat_frame(:x; x = ["A"]), _cat_frame(:x; x = ["B"])])
    @test _cat_names(out) == ["x"]
    @test _cat_col(out, "x") == ["A", "B"]

    # py-polars: datatypes/test_categorical.py::test_categorical_update_lengths
    out = concat([_cat_frame(:s; s = ["", ""]), _cat_frame(:s; s = [missing, "", ""])])
    @test _cat_eval(out, null_count(col("s"))) == [1]
    @test size(out) == (5, 1)

    # py-polars: datatypes/test_categorical.py::test_categorical_zip_append, ::test_categorical_zip_extend
    s1 = _cat_frame(:s; s = ["cat1", "cat2", "cat1"])
    s2 = _cat_frame(:s; s = ["cat2", "cat2", "cat3"])
    for out in (concat([s1, s2]), vstack(s1, s2))
        @test _cat_col(out, "s") == ["cat1", "cat2", "cat1", "cat2", "cat2", "cat3"]
        @test _cat_names(out) == ["s"]
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_zip
    df = _cat_frame(
        :a, :b; a = ["cat1", "cat2", "cat1"], mask = [true, false, false],
        b = ["cat2", "cat2", "cat3"],
    )
    out = select(df, when(col("mask"), col("a"), col("b")))
    @test _cat_col(out, "a") == ["cat1", "cat2", "cat3"]
    @test _cat_names(out) == ["a"]

    # py-polars: datatypes/test_categorical.py::test_categorical_vstack
    out = vstack(_cat_frame(:a; a = ["a", "b", "c"]), _cat_frame(:a; a = ["d", "e", "f"]))
    @test _cat_col(out, "a") == ["a", "b", "c", "d", "e", "f"]
    @test _cat_names(out) == ["a"]
    @test _cat_eval(out, sort(unique(col("a")))) == ["a", "b", "c", "d", "e", "f"]

    # py-polars: datatypes/test_categorical.py::test_cat_preserve_lexical_ordering_on_clear
    out = slice(_cat_frame(:a; a = ["a", "b"]), 0, 0)
    @test size(out) == (0, 1) && _cat_names(out) == ["a"]

    # py-polars: datatypes/test_categorical.py::test_cat_preserve_lexical_ordering_on_concat
    df = _cat_frame(:x; x = ["b", "a", "c"])
    @test _cat_names(concat([df, df])) == ["x"]
end

@testset "Categorical group_by, over, unique and aggregation" begin
    # py-polars: datatypes/test_categorical.py::test_categorical_collect_11408
    df = _cat_frame(
        :cats; groups = ["a", "b", "c"], cats = ["a", "b", "c"], amount = Int8[1, 2, 3]
    )
    out = agg(
        group_by(df, col("groups")),
        Base.first(filter(col("cats"), col("amount") == min(col("amount")))),
    )
    out = sort(out, "groups")
    @test (_cat_col(out, "groups"), _cat_col(out, "cats")) == (["a", "b", "c"], ["a", "b", "c"])
    @test _cat_names(out) == ["cats"]

    # py-polars: datatypes/test_categorical.py::test_shift_over_13041
    df = _cat_frame(
        :cat_col; id = [0, 0, 0, 1, 1, 1], cat_col = ["a", "b", "c", "d", "e", "f"]
    )
    out = with_columns(df, over(shift(col("cat_col"), 2), col("id")))
    @test isequal(_cat_col(out, "cat_col"), [missing, missing, "a", missing, missing, "d"])
    @test _cat_names(out) == ["cat_col"]

    # py-polars: datatypes/test_categorical.py::test_perfect_group_by_19452
    df = DataFrame((; a = collect(0:39), b = collect(0:39)))
    df = with_columns(df, cast_categorical(cast(col("a"), String)))
    out = with_columns(df, alias(over(col("b"), col("a")), "a"))
    @test _cat_col(out, "a") == collect(0:39)

    # py-polars: datatypes/test_categorical.py::test_categorical_unique
    s = _cat_frame(:s; s = ["a", "b", missing])
    @test _cat_eval(s, n_unique(col("s"))) == [3]
    @test isequal(_cat_eval(s, sort(unique(col("s")))), [missing, "a", "b"])

    # py-polars: datatypes/test_categorical.py::test_categorical_unique_20539
    df = _cat_frame(:letter; number = [1, 1, 2, 2, 3], letter = ["a", "b", "b", "c", "c"])
    out = agg(
        group_by(df, col("number")),
        alias(unique(col("letter"); maintain_order = true), "unique"),
        alias(unique(col("letter"); maintain_order = true), "unique_with_order"),
    )
    out = sort(out, "number")
    @test _cat_col(out, "number") == [1, 2, 3]
    for n in ("unique", "unique_with_order")
        @test _cat_col(out, n) == [["a", "b"], ["b", "c"], ["c"]]
    end

    # py-polars: datatypes/test_categorical.py::test_fast_unique_flag_from_arrow
    df = _cat_frame(
        :colB; colB = ["1", "2", "3", "4", "5", "5", "5", "5"],
        m = [true, false, true, true, false, true, true, true],
    )
    @test _cat_eval(filter(df, col("m")), n_unique(col("colB"))) == [4]

    # py-polars: datatypes/test_categorical.py::test_categorical_min_max
    lf = lazy(_cat_frame(:b; b = ["foo", "bar"]))
    for (agg_fn, expected) in [(min, "bar"), (max, "foo")]
        for q in (select(lf, agg_fn(col("b"))), agg_fn(lf))
            out = collect(q)
            @test _cat_col(out, "b") == [expected]
            @test _cat_names(out) == ["b"]
        end
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_in_struct_nulls
    df = _cat_frame(:job; job = ["doctor", "waiter", missing, missing, missing, "doctor"])
    out = _cat_col(select(df, value_counts(col("job"); sort = true)), "job")
    @test isequal(
        out, [(job = missing, count = 3), (job = "doctor", count = 2), (job = "waiter", count = 1)]
    )
end

@testset "Categorical nested in lists and structs" begin
    cat_lists(values) = select(
        DataFrame((; a = values)), alias(Lists.apply(col("a"), cast_categorical(element())), "a")
    )
    # py-polars: datatypes/test_categorical.py::test_categorical_list_get_item
    out = cat_lists([["a"]])
    @test _cat_col(out, "a") == [["a"]]
    @test _cat_names(explode(out, "a")) == ["a"]

    # py-polars: datatypes/test_categorical.py::test_nested_categorical_cast
    out = cat_lists([["x"], ["y"], ["x"]])
    @test _cat_col(out, "a") == [["x"], ["y"], ["x"]]
    @test _cat_names(explode(out, "a")) == ["a"]

    # py-polars: datatypes/test_categorical.py::test_categorical_nested_cast_unchecked
    out = select(cat_lists([["cat"]]), implode(col("a")))
    @test _cat_col(out, "a") == [[["cat"]]]

    # py-polars: datatypes/test_categorical.py::test_list_builder_different_categorical_rev_maps
    s1 = select(_cat_frame(:c; c = ["a", "b"]), implode(col("c")))
    s2 = select(_cat_frame(:c; c = ["c", "d"]), implode(col("c")))
    out = concat([s1, s2])
    @test _cat_col(out, "c") == [["a", "b"], ["c", "d"]]
    @test _cat_names(explode(out, "c")) == ["c"]

    # py-polars: datatypes/test_categorical.py::test_nested_categorical_concat
    out = concat([cat_lists([["a"]]), cat_lists([["b"]])])
    @test _cat_col(out, "a") == [["a"], ["b"]]
    @test _cat_names(explode(out, "a")) == ["a"]
    cat_struct(v) = select(
        DataFrame((; a = [v])), alias(as_struct(cast_categorical(col("a"))), "x")
    )
    out = concat([cat_struct("a"), cat_struct("b")])
    @test _cat_col(out, "x") == [(a = "a",), (a = "b",)]
    @test _cat_names(unnest(out, "x")) == ["a"]

    # py-polars: datatypes/test_categorical.py::test_nested_categorical_aggregation_7848
    df = _cat_frame(
        :letter; group = [1, 1, 2, 2, 2, 3, 3], letter = ["a", "b", "c", "d", "e", "f", "g"]
    )
    out = agg(group_by(df, col("group"); maintain_order = true), col("letter"))
    out = with_columns(out, alias(Lists.lengths(col("letter")), "c_group"))
    out = agg(group_by(out, col("c_group"); maintain_order = true), col("letter"))
    @test _cat_col(out, "c_group") == [2, 3]
    @test _cat_col(out, "letter") == [[["a", "b"], ["f", "g"]], [["c", "d", "e"]]]
    @test _cat_names(explode(explode(out, "letter"), "letter")) == ["letter"]

    # py-polars: datatypes/test_categorical.py::test_struct_categorical_nesting
    df = _cat_frame(:cats; cats = ["Value1", "Value2", "Value1"])
    out = select(df, alias(implode(as_struct(col("cats"))), "cats"))
    @test _cat_col(out, "cats") == [[(cats = "Value1",), (cats = "Value2",), (cats = "Value1",)]]
    @test _cat_names(unnest(explode(out, "cats"), "cats")) == ["cats"]
end

@testset "Categorical parquet and IPC roundtrips" begin
    dir = mktempdir()
    field(s, f) = alias(cast_categorical(Structs.field_by_name(col(s), f)), f)
    df = select(
        DataFrame(
            (;
                column_1 = [(field_1 = "A", field_2 = "B", field_3 = "C")],
                column_2 = [(field_1 = "D", field_2 = "E")], column_3 = [["F"]],
            )
        ),
        alias(as_struct([field("column_1", "field_$i") for i in 1:3]...), "column_1"),
        alias(as_struct([field("column_2", "field_$i") for i in 1:2]...), "column_2"),
        Lists.apply(col("column_3"), cast_categorical(element())),
    )
    # py-polars: datatypes/test_categorical.py::test_ipc_categorical_roundtrip
    sink_ipc(lazy(df), joinpath(dir, "a.arrow"))
    sink_parquet(lazy(df), joinpath(dir, "a.parquet"))
    for lf in (scan_ipc(joinpath(dir, "a.arrow")), scan_parquet(joinpath(dir, "a.parquet")))
        out = collect(lf)
        @test out == df
        @test _cat_names(unnest(out, "column_1")) == ["field_1", "field_2", "field_3"]
        @test _cat_names(unnest(out, "column_2")) == ["field_1", "field_2"]
        @test _cat_names(explode(out, "column_3")) == ["column_3"]
    end

    # py-polars: datatypes/test_categorical.py::test_categorical_serialization_prunes_unused_categories_24034
    df = _cat_frame(:a; a = fill("A", 100))
    write_ipc(joinpath(dir, "b.arrow"), df)
    write_parquet(joinpath(dir, "b.parquet"), df)
    for out in (
            collect(scan_ipc(joinpath(dir, "b.arrow"))),
            collect(scan_parquet(joinpath(dir, "b.parquet"))),
        )
        @test out == df
        @test _cat_names(out) == ["a"]
    end

    # py-polars: datatypes/test_categories.py::test_cat_parquet_roundtrip
    write_parquet(joinpath(dir, "c.parquet"), _cat_frame(:x; x = ["foo", "bar", "moo"]))
    out = collect(scan_parquet(joinpath(dir, "c.parquet")))
    @test _cat_col(out, "x") == ["foo", "bar", "moo"]
    @test _cat_names(out) == ["x"]

    # py-polars: datatypes/test_categories.py::test_categories_lookup
    vals = ["foo", "bar", missing, "moo", "bar", "moo", "foo", missing]
    df = _cat_frame(:x; x = vals)
    codes = _cat_eval(df, to_physical(col("x")))
    @test isequal(codes, _cat_eval(df, cast(col("x"), UInt32)))
    @test isequal(codes[[2, 4, 7, 3]], [codes[5], codes[6], codes[1], missing])
    @test allunique(codes[[1, 2, 4]])
    @test isequal(_cat_eval(df, cast(col("x"), String)), vals)
end

# There is no `cat` namespace: the string functions apply after a cast to String.
@testset "string functions of Categorical and Enum values" begin
    values = ["Café", missing, "Café", "345", "東京"]
    frames = (
        _cat_frame(:a; a = values),
        _enum_frame([0, missing, 0, 1, 2], ["Café", "345", "東京"]; name = "a"),
    )
    s = cast(col("a"), String)
    for df in frames
        for (fn, name, expected) in [
                # py-polars: operations/namespaces/test_categorical.py::test_cat_len_bytes
                (Strings.len_bytes, "len_bytes", [5, missing, 5, 3, 6]),
                # py-polars: operations/namespaces/test_categorical.py::test_cat_len_chars
                (Strings.len_chars, "len_chars", [4, missing, 4, 3, 2]),
            ]
            @test isequal(_cat_eval(df, fn(s)), expected)
            @test isequal(collect(collect(select(lazy(df), fn(s)))["a"]), expected)
            both = with_columns(vstack(df, df), alias(lit(repeat([1, 2]; inner = 5)), "key"))
            out = agg(group_by(both, col("key"); maintain_order = true), alias(fn(s), name))
            out = explode(out, name)
            @test isequal(_cat_col(out, name), [expected; expected])
            @test _cat_col(out, "key") == repeat([1, 2]; inner = 5)
        end
    end

    # py-polars: operations/namespaces/test_categorical.py::test_starts_ends_with
    values = ["hamburger_with_tomatoes", "nuts", "nuts", "lollypop", missing]
    labels = ["hamburger_with_tomatoes", "nuts", "lollypop"]
    for df in (
            _cat_frame(:a; a = values),
            _enum_frame([0, 1, 1, 2, missing], labels; name = "a"),
        )
        @test isequal(
            _cat_eval(df, Strings.ends_with(s, "pop")), [false, false, false, true, missing]
        )
        @test isequal(
            _cat_eval(df, Strings.starts_with(s, "nu")), [false, true, true, false, missing]
        )
        @test isequal(
            _cat_eval(df, Strings.starts_with(s, "ham")), [true, false, false, false, missing]
        )
    end

    # py-polars: operations/namespaces/test_categorical.py::test_cat_slice
    values = ["foobar", "barfoo", "foobar", "x", missing]
    for df in (
            _cat_frame(:a; a = values),
            _enum_frame([0, 1, 0, 2, missing], ["foobar", "barfoo", "x"]; name = "a"),
        )
        @test isequal(
            _cat_eval(df, Strings.slice(s, -3, lit(missing))),
            ["bar", "foo", "bar", "x", missing]
        )
        @test isequal(
            _cat_eval(df, Strings.slice(s, 2, 4)), ["obar", "rfoo", "obar", "", missing]
        )
    end

    # py-polars: operations/namespaces/test_categorical.py::test_cat_to_from_physical
    df = _cat_frame(:a; a = values)
    codes = _cat_eval(df, to_physical(col("a")))
    @test eltype(codes) == Union{Missing, UInt32}
    @test isequal(codes, _cat_eval(df, cast(col("a"), UInt32)))
    @test codes[1] == codes[3] && allunique(codes[[1, 2, 4]]) && ismissing(codes[5])
    df = _enum_frame([1, 0, 1, 2, missing], ["barfoo", "foobar", "x"]; name = "a")
    @test isequal(_cat_col(df, "a"), values)
    codes = _cat_eval(df, to_physical(col("a")))
    @test eltype(codes) == Union{Missing, UInt8}
    @test isequal(codes, [1, 0, 1, 2, missing])
end

@testset "Enum columns made by cut" begin
    abc = ["a", "b", "c"]
    enum = _enum_frame([missing, 0, 1, 2], abc)

    # py-polars: datatypes/test_enum.py::test_enum_creation
    @test _cat_eval(enum, null_count(col("s"))) == [1]
    @test size(enum) == (4, 1)

    # py-polars: datatypes/test_enum.py::test_equality_of_two_separately_constructed_enums
    again = _enum_frame([missing, 0, 1, 2], abc)
    @test enum == again
    both = hstack(enum, [get_column(_enum_frame([missing, 0, 1, 2], abc; name = "t"), "t")])
    @test isequal(_cat_eval(both, col("s") == col("t")), [missing, true, true, true])

    # py-polars: datatypes/test_enum.py::test_casting_from_an_enum_to_local, ::test_casting_from_an_enum_to_global
    out = select(enum, cast_categorical(col("s")))
    @test isempty(_cat_names(enum))
    @test _cat_names(out) == ["s"]
    @test isequal(_cat_col(out, "s"), [missing, "a", "b", "c"])

    # py-polars: datatypes/test_enum.py::test_append_to_an_enum, ::test_extend_to_an_enum
    other = _enum_frame([2, 0, 1, 2], abc)
    for out in (vstack(enum, other), concat([enum, other]))
        @test isequal(_cat_col(out, "s"), [missing, "a", "b", "c", "c", "a", "b", "c"])
        @test _cat_eval(out, to_physical(col("s")))[2:end] == [0, 1, 2, 2, 0, 1, 2]
    end

    # py-polars: datatypes/test_enum.py::test_append_to_an_enum_with_new_category
    abcd = _enum_frame([3, 0, 1, 2], ["a", "b", "c", "d"])
    @test_throws PolarsError vstack(enum, abcd)
    @test_throws PolarsError concat([enum, abcd])

    nested(codes) = select(
        DataFrame((; s = codes)),
        alias(implode(Polars.cut(col("s"), [0.5, 1.5, 2.5]; labels = ["a", "b", "c", "d"])), "s"),
    )
    # py-polars: datatypes/test_enum.py::test_nested_enum_creation, ::test_nested_enum_concat
    s1 = concat([nested([missing, 0]), nested([1, 2])])
    s2 = concat([nested([2, 3]), nested([0, missing])])
    @test size(s1) == (2, 1)
    for out in (concat([s1, s2]), vstack(s1, s2))
        @test isequal(
            _cat_col(out, "s"), [[missing, "a"], ["b", "c"], ["c", "d"], ["a", missing]]
        )
        codes = _cat_eval(explode(out, "s"), to_physical(col("s")))
        @test isequal(codes, [missing, 0, 1, 2, 2, 3, 0, missing])
    end

    # py-polars: datatypes/test_enum.py::test_nested_enum_agg_sort_18026
    df = DataFrame((; a = [1, 1, 2, 2], b = [1, 0, 0, 1]))
    df = with_columns(df, _enum_expr("b", ["Z", "Y"]))
    df = with_columns(df, alias(as_struct(col("b"), col("a")), "c"))
    out = sort(agg(group_by(df, col("a")), col("c")), "a")
    @test _cat_col(out, "c") ==
        [[(b = "Y", a = 1), (b = "Z", a = 1)], [(b = "Z", a = 2), (b = "Y", a = 2)]]
    codes = _cat_eval(explode(out, "c"), to_physical(Structs.field_by_name(col("c"), "b")))
    @test codes == [1, 0, 0, 1]

    other = _enum_frame([missing, 2, 1, 2], abc; name = "t")
    df = hstack(enum, [get_column(other, "t")])
    # py-polars: datatypes/test_enum.py::test_equality_enum
    for (op, expected) in [
                (:le, [missing, true, true, true]), (:lt, [missing, true, false, false]),
                (:ge, [missing, false, true, true]), (:gt, [missing, false, false, false]),
                (:eq, [missing, false, true, true]), (:ne, [missing, true, false, false]),
            ], rhs in (col("t"), cast(col("t"), String))
        @test isequal(_cat_eval(df, _CAT_OPS[op](col("s"), rhs)), expected)
    end

    # py-polars: datatypes/test_enum.py::test_compare_enum_str_single
    levels = _enum_frame([missing, 2, 1, 0], ["LOW", "MEDIUM", "HIGH"])
    for (op, expected) in [
            (:le, [missing, false, true, true]), (:lt, [missing, false, false, true]),
            (:ge, [missing, true, true, false]), (:gt, [missing, true, false, false]),
            (:eq, [missing, false, true, false]), (:ne, [missing, true, false, true]),
        ]
        @test isequal(_cat_eval(levels, _CAT_OPS[op](col("s"), "MEDIUM")), expected)
    end

    # py-polars: datatypes/test_enum.py::test_compare_enum_str_single_raise, ::test_compare_enum_str_raise
    for op in (:le, :lt, :ge, :gt)
        @test_throws PolarsError select(levels, _CAT_OPS[op](col("s"), "NOTEXIST"))
        for rhs in (lit([missing, "d", "d", "d"]), lit("d"))
            @test_throws PolarsError select(enum, _CAT_OPS[op](col("s"), rhs))
        end
    end

    # py-polars: datatypes/test_enum.py::test_different_enum_comparison_order
    a = _enum_frame([2, 0, 1, 2, 1], abc; name = "a")
    b = _enum_frame([0, 1, 2, 1, 1], ["F", "G", "E"]; name = "b")
    df = hstack(a, [get_column(b, "b")])
    for op in (:gt, :ge, :lt, :le)
        @test_throws PolarsError filter(df, _CAT_OPS[op](col("a"), col("b")))
    end

    # py-polars: datatypes/test_enum.py::test_enum_19269
    # (upstream aggregates the `mode`, which here is every value of each group)
    df = select(
        DataFrame((; test = [0, 2, 1], group = [1, 2, 2])),
        _enum_expr("test", ["X", "Z", "Y"]), col("group"),
    )
    out = agg(group_by(df, col("group"); maintain_order = true), col("test"))
    out = select(out, alias(Lists.max(col("test")), "a"), alias(Lists.min(col("test")), "b"))
    @test (_cat_col(out, "a"), _cat_col(out, "b")) == (["X", "Y"], ["X", "Z"])
    @test _cat_eval(out, to_physical(col("a"))) == [0, 2]
    @test _cat_eval(out, to_physical(col("b"))) == [0, 1]
    @test eltype(_cat_eval(out, to_physical(col("a")))) <: Union{Missing, UInt8}

    # py-polars: datatypes/test_enum.py::test_roundtrip_enum_parquet
    path = joinpath(mktempdir(), "e.parquet")
    write_parquet(path, _enum_frame([0, 1], ["foo", "bar", "ham"]; name = "d"))
    out = collect(select(scan_parquet(path), to_physical(col("d"))))
    @test eltype(_cat_col(out, "d")) <: Union{Missing, UInt8}
    @test _cat_col(out, "d") == [0, 1]
    @test_throws PolarsError select(scan_parquet(path), col("d") > "nope") |> collect

    # py-polars: datatypes/test_enum.py::test_enum_struct_slice_25821
    out = select(
        _enum_frame([0], abc), alias(concat_list([as_struct(alias(col("s"), "y"))]), "x")
    )
    @test _cat_col(select(out, Lists.head(col("x"), 1)), "x") == [[(y = "a",)]]
end
