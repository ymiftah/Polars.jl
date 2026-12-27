# `Lists.apply` is py-polars' `list.eval`, `Lists.agg` is `list.agg`.

le_vals(df, expr) = collect(select(df, alias(expr, "r"))["r"])
le_nomissing(T) = T === Missing ? Missing : le_strip(nonmissingtype(T))
le_strip(T) = T
le_strip(::Type{Vector{T}}) where {T} = Vector{le_nomissing(T)}
le_strip(::Type{NamedTuple{N, T}}) where {N, T} = NamedTuple{N, Tuple{map(le_nomissing, fieldtypes(T))...}}
# the planned schema against the collected one, `Missing` aside (it depends on the values)
function le_schema_matches(lf)
    planned, got = collect_schema(lf), Tables.schema(collect(lf))
    return collect(planned.names) == collect(got.names) &&
        map(le_nomissing, collect(planned.types)) == map(le_nomissing, collect(got.types))
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_dtype_inference
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_type_coercion, ::test_list_eval_all_null
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_gather_every_13410
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_when_then_23089
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_selectors_23187
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_in_filter_23300
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_matching_slice_lengths
# py-polars: operations/namespaces/list/test_eval.py::test_unique_in_list_agg
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_returns_scalar_groups_update_26850
@testset "Lists.apply: output types, nulls and lengths" begin
    grades = DataFrame(
        (; arithmetic = [10, 5, 6, 8], biology = [4, 6, 2, 7], geography = [8, 4, 9, 7])
    )
    rank_pct = rank(element(); method = :average, descending = true) / cast(Polars.count(element()), UInt16)
    all_grades = with_columns(grades, alias(concat_list(col("arithmetic"), col("biology"), col("geography")), "all"))
    @test le_vals(all_grades, Lists.first(Lists.apply(col("all"), rank_pct))) ==
        [0.3333333333333333, 0.6666666666666666, 0.6666666666666666, 0.3333333333333333]

    one_null = DataFrame((; a = [[1, missing]]))
    @test le_vals(one_null, Lists.apply(col("a"), Base.last(fill_null(element(), 3)))) == [[3]]

    all_null = DataFrame((; a = Union{Missing, Vector{String}}[missing, missing, missing]))
    @test isequal(le_vals(all_null, Lists.apply(col("a"), element())), [missing, missing, missing])

    @test le_vals(DataFrame((; a = [[1, 2, 3], [4, 5, 6]])), Lists.apply(col("a"), gather_every(element(), 2))) ==
        [[1, 3], [4, 6]]

    @test isequal(
        le_vals(DataFrame((; a = [[1, 2]])), Lists.apply(col("a"), when(int_range(0, len()) > 0, 42, missing))),
        [[missing, 42]],
    )

    structs = select(DataFrame((; id = ["foo"])), alias(implode(as_struct(col("id"))), "x"))
    @test le_vals(structs, Lists.apply(col("x"), Structs.field_by_index(element(), 0))) == [["foo"]]

    rs = DataFrame((; a = [[(r = "n",)], [(r = "ab",)]]))
    hit = Lists.apply(col("a"), Structs.field_by_name(element(), "r") == "n")
    @test size(filter(rs, Lists.any(hit)), 1) == 1

    pairs = DataFrame((; a = [[1, 2], [3, 4]]))
    product = Base.sum(slice(element(), 0, 1) * slice(element(), 1, 1))
    @test le_vals(pairs, Lists.apply(col("a"), product)) == [[2], [12]]

    firsts = DataFrame((; a = [[1, 2, 3]]))
    @test le_vals(firsts, Lists.agg(col("a"), unique(Base.first(element())))) == [[1]]
    @test le_vals(firsts, Lists.agg(col("a"), drop_nulls(Base.first(element())))) == [[1]]

    @test isequal(
        le_vals(DataFrame((; a = [[1, 2], Int[], [3]])), Lists.apply(col("a"), Base.first(element()))),
        [[1], [missing], [3]],
    )
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_categorical
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_cast_categorical
# py-polars: operations/namespaces/list/test_eval.py::test_empty_eval_dtype_5546
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_err_raise_15653
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_type_cast_11188
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_list_output_18510
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_categorical_min_max_25906
@testset "Lists.apply: categorical, struct and string dtypes" begin
    # categoricals read back as strings, so the dtype is checked in polars' own rendering
    cats = select(DataFrame((; test = [["a", missing]])), Lists.apply(col("test"), cast_categorical(element())))
    kept = select(cats, Lists.apply(col("test"), filter(element(), is_not_null(element()))))
    @test collect(kept["test"]) == [["a"]]
    @test occursin("list[cat]", Polars.native_repr(kept))

    strings = [["a", missing], ["c"], String[], ["a", "b", "c"]]
    cast_cats = select(DataFrame((; test = strings)), Lists.apply(col("test"), cast_categorical(element())))
    @test isequal(collect(cast_cats["test"]), strings)
    @test occursin("list[cat]", Polars.native_repr(cast_cats))

    ds = select(DataFrame((; name = [1, 2])), alias(implode(as_struct(col("name"))), "a"))
    keep = Lists.apply(col("a"), filter(element(), Structs.field_by_name(element(), "name") == 1))
    out = with_columns(head(ds, 0), alias(keep, "filtered"))
    types = Tables.schema(out).types
    @test size(out) == (0, 2) && types[1] == types[2]
    @test count("list[struct[1]]", Polars.native_repr(out)) == 2

    nulls = DataFrame((; foo = [Missing[]]))
    @test_throws PolarsError select(nulls, Lists.apply(col("foo"), Structs.field_by_name(element(), "baz")))

    typed = DataFrame((; a = Union{Missing, Vector{Int}}[missing]))
    lf = select(lazy(typed), alias(Lists.apply(col("a"), cast(element(), String)), "a_str"))
    @test collect_schema(lf).names == (:a_str,)
    @test nonmissingtype(only(collect_schema(lf).types)) == Vector{Union{Missing, String}}

    for data in ([["0"], ["1"]], [["0", "1"], ["2", "3"]], [["0", "1"]], [["0"]])
        df = DataFrame((; a = data))
        @test le_vals(df, Lists.apply(col("a"), lit(""))) == [fill("", length(row)) for row in data]
        formatted = select(df, Lists.apply(col("a"), format("test: {}", element())))
        @test collect(formatted["a"]) == [["test: " * s for s in row] for row in data]
        @test nonmissingtype(eltype(formatted["a"])) == Vector{Union{Missing, String}}
    end

    s = select(
        DataFrame((; a = [["c", "a", "b"], ["z", missing, "m"], [missing, missing]])),
        Lists.apply(col("a"), cast_categorical(element())),
    )
    for (agg_expr, expected, dt) in (
            (min(element()), ["a", "m", missing], "cat"),
            (max(element()), ["c", "z", missing], "cat"),
            (arg_min(element()), [1, 2, missing], "u32"),
            (arg_max(element()), [0, 0, missing], "u32"),
        )
        r = select(s, Lists.agg(col("a"), agg_expr))
        @test isequal(collect(r["a"]), expected)
        @test occursin(Regex("--- +│\\n│ $dt +│"), Polars.native_repr(r))
    end
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_in_group_by_schema
@testset "Lists.apply: planned schema in select, group_by and over" begin
    frames = (
        DataFrame((; a = [[1, 2, 3], [6, 4, 5], [7, 9, 8]], id = [1, 1, 2])),
        DataFrame((; a = [[(b = 5, c = missing), (b = 6, c = missing)], [(b = missing, c = 7)]], id = [1, 2])),
        DataFrame((; a = [Missing[]], id = [1])),
        DataFrame((; a = [[(;)]], id = [1])),
    )
    exprs = (
        lit(""), element(), is_not_null(element()), Base.first(element()), Base.sum(element()),
        min(element()), rank(element(); method = :average), get(element(), 0), gather(element(), [0]),
    )
    for (i, df) in enumerate(frames), (j, expr) in enumerate(exprs)
        # upstream's skips: index 0 of the empty list, and the sum of structs
        (i == 3 && j >= 8) && continue
        (i in (2, 4) && j == 5) && continue
        x = alias(Lists.apply(col("a"), expr), "x")
        @test le_schema_matches(select(lazy(df), x))
        @test le_schema_matches(agg(group_by(lazy(df), "id"), x))
        @test le_schema_matches(select(lazy(df), alias(over(Lists.apply(col("a"), expr), col("id")), "x")))
    end
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_in_group_by_value
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_struct_in_group_by_23846
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_groupby_sample_25796
@testset "Lists.apply: values in select, group_by and over" begin
    df = DataFrame((; a = [[1, 2, 3], [6, 4, 5], [7, 9, 8]], id = [1, 1, 2]))
    firsts = Lists.apply(col("a"), Base.first(element()))
    @test le_vals(df, firsts) == [[1], [6], [7]]
    grouped = sort(collect(agg(group_by(lazy(df), "id"), alias(firsts, "x"))), "id")
    @test collect(grouped["x"]) == [[[1], [6]], [[7]]]
    @test le_vals(df, over(firsts, col("id"))) == [[1], [6], [7]]

    s = DataFrame((; a = [[(b = 5,), (b = 5,)], [(b = 5,)]], id = [1, 2]))
    fields = Lists.apply(col("a"), Structs.field_by_name(element(), "b"))
    @test le_vals(s, fields) == [[5, 5], [5]]
    @test le_schema_matches(select(lazy(s), fields))
    by_id = agg(group_by(lazy(s), "id"), alias(fields, "x"))
    @test collect(sort(collect(by_id), "id")["x"]) == [[[5, 5]], [[5]]]
    @test le_schema_matches(by_id)
    @test le_vals(s, over(fields, col("id"))) == [[5, 5], [5]]
    @test le_schema_matches(select(lazy(s), over(fields, col("id"))))

    g = DataFrame((; g = [10, 10], x = [[1, 1], [1, 1]]))
    sampled = collect(agg(group_by(lazy(g), "g"), Lists.apply(sample_n(col("x"), 2), element())))
    @test collect(sampled["g"]) == [10]
    @test collect(sampled["x"]) == [[[1, 1], [1, 1]]]
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_agg_sum, ::test_list_agg_parametric
# py-polars: operations/namespaces/list/test_eval.py::test_list_agg_nulls_panic_26237
@testset "Lists.agg: sums and reducing against list-shaped expressions" begin
    for total in (Base.sum(element()), Base.sum(unique(element())), Base.sum(fill_null(element(), 1)))
        for (data, expected) in (
                (Vector{Int}[], Int[]),
                ([[0, 1, 2], [1, 3, 5]], [3, 9]),
                ([Int[], Int[]], [0, 0]),
                (Union{Missing, Vector{Int}}[missing, [1, 3, 5]], [missing, 9]),
            )
            @test isequal(le_vals(DataFrame((; a = data)), Lists.agg(col("a"), total)), expected)
        end
        masked = DataFrame((; a = [[1, 2, 3], [3], [1, 3, 5]], m = [true, false, true]))
        @test isequal(le_vals(masked, Lists.agg(when(col("m"), col("a"), missing), total)), [6, missing, 9])
    end

    inputs = (
        Vector{Int}[],
        [Int[]],
        [Int[], [0]],
        Union{Missing, Vector{Int}}[Int[], [0], missing],
        Union{Missing, Vector{Int}}[missing, [0], missing],
        [[1, 2, 3], [4, 5]],
    )
    # expression, and what it gives for one list
    cases = (
        (null_count(element()), l -> 0),
        (null_count(rank(element(); method = :average)), l -> 0),
        (rank(element(); method = :average), l -> Float64.(eachindex(l))),
        (element() + lit(1), l -> l .+ 1),
        (filter(element(), element() != 0), l -> filter(!=(0), l)),
        (drop_nulls(element()), identity),
        (n_unique(element()), length),
    )
    for data in inputs, (expr, f) in cases
        expected = [ismissing(l) ? missing : f(l) for l in data]
        @test isequal(le_vals(DataFrame((; a = data)), Lists.agg(col("a"), expr)), expected)
    end

    nulls = DataFrame((; a = Union{Missing, Vector{Int}}[[1], missing, Int[], missing, Int[]]))
    out = with_columns(
        nulls,
        alias(Lists.agg(col("a"), Base.first(element())), "first"),
        alias(Lists.agg(col("a"), Base.sum(element())), "sum"),
    )
    @test isequal(collect(out["a"]), collect(nulls["a"]))
    @test isequal(collect(out["first"]), [1, missing, missing, missing, missing])
    @test isequal(collect(out["sum"]), [1, missing, 0, missing, 0])
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_parametric_element
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_parametric_rank
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_parametric_first_scalar
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_parametric_first_slice
@testset "Lists.apply: element, rank, first and slices, also under over" begin
    function check(data, expr, expected)
        df = DataFrame((; a = data))
        @test isequal(le_vals(df, Lists.apply(col("a"), expr)), expected)
        @test isequal(le_vals(df, over(Lists.apply(col("a"), expr), lit(42))), expected)
        return
    end
    for data in (
            [[1, 2, 3], [4], [5]], [[1, 2, 3], missing, [5]], [[1, 2, 3], [missing], [5]],
            [[1, 2, 3], Int[], [5]], [[missing, missing, 3], [4], [5]],
        )
        check(data, element(), data)
        check(data, 2 * element() - element(), data)
    end

    # lists, their first value and their first one-element slice
    for (data, firsts, heads) in (
            ([[1, 2, 3], [1], [1]], [[1], [1], [1]], [[1], [1], [1]]),
            ([[1, 2, 3], missing, [1]], [[1], missing, [1]], [[1], missing, [1]]),
            ([[1, 2, 3], [missing], [1]], [[1], [missing], [1]], [[1], [missing], [1]]),
            ([[1, 2, 3], Int[], [1]], [[1], [missing], [1]], [[1], Int[], [1]]),
            ([[missing, missing, 1], [1], [1]], [[missing], [1], [1]], [[missing], [1], [1]]),
        )
        ranks = [ismissing(l) ? missing : Union{Missing, Float64}[ismissing(x) ? missing : 0.0 + x for x in l] for l in data]
        # [missing, missing, 1] ranks the only value first
        check(data, rank(element(); method = :average), ranks)
        for expr in (Base.first(element()), get(element(), 0; null_on_oob = true), Base.last(reverse(element())))
            check(data, expr, firsts)
        end
        for expr in (head(element(), 1), slice(reverse(element()), -1, 1))
            check(data, expr, heads)
        end
    end
end

# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_ternary
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_after_filter_in_agg_25361
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_after_arange_in_agg_25361
# py-polars: operations/namespaces/list/test_eval.py::test_list_agg_after_filter_in_agg_25361
# py-polars: operations/namespaces/list/test_eval.py::test_list_eval_after_slice, ::test_list_agg_after_slice
@testset "Lists.apply / Lists.agg after filter, when, range and slice" begin
    tx = DataFrame((; a = [[1, 2, 3], [4], [5]]))
    expr = Lists.apply(
        col("a"),
        when(element() % 2 == 0, element() ÷ 2, element() + element() + element() + 1),
    )
    expected = [[4, 1, 10], [2], [16]]
    @test le_vals(tx, expr) == expected
    @test le_vals(tx, over(expr, lit(1))) == expected
    @test le_vals(tx, over(filter(expr, lit(true)), lit(1))) == expected
    @test collect(collect(select(select(lazy(tx), expr), expr))["a"]) == [[2, 4, 5], [1], [8]]

    for a in ([[1, 2, 3], [4, 5], [6]], [[1, 2, 3], missing, [6]])
        df = DataFrame((; a, b = [true, true, true], g = [10, 10, 10]))
        sums = ismissing(a[2]) ? [6, missing, 6] : [6, 9, 6]
        for keys in (col("g"), lit(42)), predicate in (col("b"), lit(true))
            evaluated = Lists.apply(filter(col("a"), predicate), element())
            for maintain_order in (true, false)
                grouped = collect(agg(group_by(lazy(df), keys; maintain_order), evaluated))
                @test isequal(collect(grouped["a"]), [a])
            end
            @test isequal(le_vals(df, over(evaluated, keys)), a)
        end
        total = Lists.agg(col("a"), Base.sum(element()))
        filtered = Lists.agg(filter(col("a"), lit(true)), Base.sum(element()))
        @test isequal(le_vals(df, over(filtered, lit(true))), sums)
        @test isequal(le_vals(df, over(total, lit(true))), sums)
    end

    for a in ([[1, 2, 3], [4, 5], [6]], [[1, 2, 3], missing, [6]], Union{Missing, Vector{Int}}[missing, missing, missing])
        wrapped = concat_list(int_range(0, len()))
        df = DataFrame((; a))
        @test le_vals(df, wrapped) == [[0], [1], [2]]
        @test le_vals(df, over(Lists.apply(wrapped, element()), lit(true))) == [[0], [1], [2]]
    end

    long = DataFrame((; list = [[1], collect(1:9), collect(1:9)]))
    stacked = concat([long, slice(long, 1, 2)])
    @test le_vals(stacked, !Lists.any(Lists.apply(col("list"), is_duplicated(element())))) == fill(true, 5)
    @test le_vals(stacked, !Lists.agg(col("list"), any(is_duplicated(element())))) == fill(true, 5)

    short = DataFrame((; list = [[0], [1]]))
    stacked = concat([short, slice(short, 1, 1)])
    @test le_vals(stacked, Lists.apply(col("list"), Base.first(element()))) == [[0], [1], [1]]
end
