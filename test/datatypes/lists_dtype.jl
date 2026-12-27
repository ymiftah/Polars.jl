dvals(df, e) = collect(select(df, alias(e, "r"))["r"])
# Categorical reads back as String, so the dtype is checked through the selector
is_categorical_list(df, name) = size(select(explode(df, name), Selectors.categorical()), 2) > 0

# py-polars: datatypes/test_list.py::test_dtype, ::test_empty_list_construction
# py-polars: datatypes/test_list.py::test_null_list_construction_and_materialization
# py-polars: datatypes/test_list.py::test_list_series_construction_with_dtype_11849_11878
# py-polars: datatypes/test_list.py::test_list_of_series_with_nulls, ::test_decimal
@testset "List column construction and dtypes" begin
    df = DataFrame(
        (;
            i = [Int8[1, 2, 3]], li = [[Int8[1, 2, 3]]], u = [[typemax(UInt64)]], tm = [[Dates.Time(10, 30, 45)]],
            dt = [[Date(2022, 12, 31)]], dtm = [[DateTime(2022, 12, 31, 1, 2, 3)]],
        )
    )
    types = map(T -> Vector{Union{Missing, T}}, (Int8, Vector{Union{Missing, Int8}}, UInt64, Dates.Time, Date, DateTime))
    @test Tables.schema(df).types == types
    for (name, value) in (
            ("i", [1, 2, 3]), ("li", [[1, 2, 3]]), ("u", [typemax(UInt64)]), ("tm", [Dates.Time(10, 30, 45)]),
            ("dt", [Date(2022, 12, 31)]), ("dtm", [DateTime(2022, 12, 31, 1, 2, 3)]),
        )
        @test isequal(collect(df[name]), [value])
    end
    a = DataFrame((; a = [[1, 2, 3], [2, 5], [6, 7, 8, 9]]))
    @test Tables.schema(a).types == (Vector{Union{Missing, Int64}},)

    @test isequal(collect(DataFrame((; a = [Int[]]))["a"]), [Int[]])
    r = DataFrame([(array = Int[], not_array = 1234)])
    @test isequal(collect(r["array"]), [Int[]])
    @test collect(r["not_array"]) == [1234]
    r = DataFrame((; col = Vector{Missing}[]))
    @test size(r) == (0, 1)
    @test Tables.schema(r).types == (Vector{Missing},)

    r = DataFrame((; s = Union{Missing, Vector{Missing}}[missing, Missing[]]))
    @test nonmissingtype(only(Tables.schema(r).types)) == Vector{Missing}
    @test isequal(collect(r["s"]), [missing, Missing[]])

    @test isequal(collect(DataFrame((; a = [[1.0, 2.0], [3.3, 4.9]]))["a"]), [[1.0, 2.0], [3.3, 4.9]])
    s = DataFrame((; a = [[1.0, 2.0], [3.0, 4.0]], b = [[1.0, 2.0], [3.0, 4.9]]))
    @test dvals(s, col("a") == col("b")) == [true, false]
    g = DataFrame((; groups = [[(x = "A", y = missing)], [(x = "B", y = "C"), (x = "D", y = "E")]]))
    @test isequal(collect(g["groups"]), [[(x = "A", y = missing)], [(x = "B", y = "C"), (x = "D", y = "E")]])

    series = DataFrame((; x = [1, 2, 3]))["x"]
    @test isequal(collect(DataFrame((; a = [series, missing]))["a"]), [[1, 2, 3], missing])

    strings = [["1.23", "4.56"], ["7.89", "10.11"]]
    dec = select(DataFrame((; a = strings)), Lists.apply(col("a"), cast_decimal(element(), 38, 2)))
    @test size(select(explode(dec, "a"), Selectors.decimal())) == (4, 1)
    @test isequal(dvals(dec, Lists.apply(col("a"), cast(element(), String))), strings)
end

# py-polars: datatypes/test_list.py::test_categorical, ::test_categorical_list
# py-polars: datatypes/test_list.py::test_inner_type_categorical_on_rechunk, ::test_nested_logical
# py-polars: datatypes/test_list.py::test_list_recursive_categorical_cast, ::test_list_null_list_categorical_cast
# py-polars: datatypes/test_list.py::test_null_list_categorical_16405
# py-polars: datatypes/test_list.py::test_logical_type_struct_agg_list, ::test_logical_parallel_list_collect
@testset "Lists of Categorical" begin
    df = DataFrame(
        (; a = fill(1, 8), b = [8, 2, 3, 6, 3, 6, 2, 2], c = ["a", "b", "c", "a", "b", "c", "a", "b"])
    )
    groups = agg(
        group_by(with_columns(lazy(df), cast_categorical(col("c"))), ["a", "b"]),
        alias(count(col("c")), "n"), alias(col("c"), "c_values"),
    )
    out = collect(filter(groups, col("n") >= 2))
    @test size(out) == (3, 4)
    @test is_categorical_list(out, "c_values")

    values = [["a", "b"], ["c"], ["a", "d", "d"]]
    s = select(DataFrame((; a = values)), Lists.apply(col("a"), cast_categorical(element())))
    @test is_categorical_list(s, "a")
    @test isequal(collect(s["a"]), values)
    @test dvals(s, flatten(col("a"); empty_as_null = false)) == ["a", "b", "c", "a", "d", "d"]

    one = select(DataFrame((; cats = ["foo", "bar"])), implode(cast_categorical(col("cats"))))
    two = concat([one, one])
    @test isequal(collect(two["cats"]), [["foo", "bar"], ["foo", "bar"]])
    @test is_categorical_list(two, "cats")

    nested = select(DataFrame((; col = ["a", "b"])), implode(implode(cast_categorical(col("col")))))
    @test isequal(collect(nested["col"]), [[["a", "b"]]])

    deep = [[[["x"], ["y"]]], [[["x"]]]]
    r = select(
        DataFrame((; a = deep)),
        Lists.apply(col("a"), Lists.apply(element(), Lists.apply(element(), cast_categorical(element())))),
    )
    @test isequal(collect(r["a"]), deep)
    @test size(select(explode(explode(explode(r, "a"), "a"), "a"), Selectors.categorical())) == (3, 1)

    empty = select(DataFrame((; a = [Missing[]])), Lists.apply(col("a"), cast_categorical(element())))
    @test isequal(collect(empty["a"]), [String[]])
    @test is_categorical_list(empty, "a")

    df = DataFrame((; match = Union{Missing, Vector{String}}[missing], what = ["foo"]))
    df = with_columns(df, cast_categorical(col("what")), Lists.apply(col("match"), cast_categorical(element())))
    r = select(df, alias(Lists.set_intersection(col("match"), concat_list([col("what")])), "result"))
    @test isequal(collect(r["result"]), [missing])
    @test is_categorical_list(r, "result")

    cats = with_columns(DataFrame((; cats = ["Value1", "Value2", "Value1"])), cast_categorical(col("cats")))
    r = collect(agg(group_by(lazy(cats), lit(Int32(1))), as_struct([col("cats")])))
    @test Tables.schema(r).types[1] == Int32
    @test isequal(collect(r["cats"]), [[(cats = "Value1",), (cats = "Value2",), (cats = "Value1",)]])
    field = select(explode(r, "cats"), alias(Structs.field_by_name(col("cats"), "cats"), "c"))
    @test size(select(field, Selectors.categorical())) == (3, 1)

    df = DataFrame((; Group = fill("GroupA", 3), Values = ["Value1", "Value2", "Value1"]))
    q = agg(
        group_by(with_columns(lazy(df), cast_categorical(col("Values"))), "Group"),
        value_counts(col("Values"); sort = true),
    )
    r = unnest(explode(collect(q), "Values"), "Values")
    @test collect(r["Group"]) == ["GroupA", "GroupA"]
    @test collect(r["Values"]) == ["Value1", "Value2"]
    @test collect(r["count"]) == [2, 1]
    @test eltype(collect(r["count"])) == UInt32
    @test size(select(r, Selectors.categorical())) == (2, 1)
end

# py-polars: datatypes/test_list.py::test_cast_inner, ::test_non_nested_cast_to_list
# py-polars: datatypes/test_list.py::test_list_recursive_time_unit_cast, ::test_list_inner_cast_physical_11513
# py-polars: datatypes/test_list.py::test_struct_with_nulls_as_list
@testset "Casting a list's values, and wrapping scalars in lists" begin
    a = DataFrame((; a = [[1, 2]]))
    out = dvals(a, Lists.apply(col("a"), cast(element(), Bool)))
    @test eltype(out) == Vector{Union{Missing, Bool}}
    @test isequal(out, [[true, true]])
    empty = DataFrame((; a = [Missing[], Missing[]]))
    out = dvals(empty, Lists.apply(col("a"), cast(element(), Int64)))
    @test eltype(out) == Vector{Union{Missing, Int64}}
    @test isequal(out, [Int[], Int[]])

    # no cast to List: `concat_list` of one column wraps each value, but gives `[missing]` for a null
    for data in (
            [missing, 1, 2], [missing, 1.0, 2.0], [missing, "x", "y"], [missing, true, false],
        )
        out = dvals(DataFrame((; a = data)), when(is_not_null(col("a")), concat_list([col("a")]), lit(missing)))
        @test isequal(out, [missing, [data[2]], [data[3]]])
        @test nonmissingtype(eltype(out)) == Vector{Union{Missing, nonmissingtype(eltype(data))}}
    end

    values = [[DateTime(2000, 1, 1)]]
    q = select(lazy(DataFrame((; a = values))), Lists.apply(col("a"), cast_datetime(element(); time_unit = :ns)))
    @test isequal(collect(collect(q)["a"]), values)
    diff = select(q, Lists.diff(col("a")))
    @test collect_schema(diff).types == (Union{Missing, Vector{Union{Missing, Nanosecond}}},)

    T = @NamedTuple{field::@NamedTuple{subfield::Vector{@NamedTuple{subsubfield::Date}}}}
    df = DataFrame((; date = ["foo"], s = [T[]]))
    r = select(df, gather(col("s"), 0))
    @test size(r) == (1, 1)
    @test isempty(only(collect(r["s"])))

    df = DataFrame((; x = [(a = 1, b = 2)], y = [(c = 3, d = missing)]))
    @test isequal(
        dvals(df, concat_list([col("x"), col("y")])),
        [[(a = 1, b = 2, c = missing, d = missing), (a = missing, b = missing, c = 3, d = missing)]],
    )
end

# py-polars: datatypes/test_list.py::test_list_empty_group_by_result_3521, ::test_list_fill_null
# py-polars: datatypes/test_list.py::test_list_fill_select_null, ::test_list_fill_list
# py-polars: datatypes/test_list.py::test_fill_null_empty_list, ::test_list_diagonal_concat
@testset "Lists: empty groups, filling with when/fill_null, diagonal concat" begin
    left = DataFrame((; group_by_column = [1], join_column = Union{Missing, Int}[missing]))
    right = DataFrame((; join_column = [1], n_unique_column = [1]))
    q = agg(group_by(lazy(leftjoin(left, right, "join_column")), "group_by_column"), drop_nulls(col("n_unique_column")))
    r = collect(q)
    @test collect(r["group_by_column"]) == [1]
    @test isequal(collect(r["n_unique_column"]), [Int[]])

    blank(name) = Lists.lengths(col(name)) == 0
    c = DataFrame((; C = [["a", "b", "c"], String[], String[], ["d", "e"]]))
    @test isequal(dvals(c, when(blank("C"), missing, col("C"))), [["a", "b", "c"], missing, missing, ["d", "e"]])
    a = DataFrame((; a = Union{Missing, Vector{Int}}[missing, Int[]]))
    @test isequal(dvals(a, when(blank("a"), missing, col("a"))), [missing, missing])
    a = DataFrame((; a = [[1, 2, 3], Int[]]))
    @test isequal(dvals(a, when(blank("a"), implode(lit([5])), col("a"))), [[1, 2, 3], [5]])

    s = DataFrame((; a = Union{Missing, Vector{String}}[["a"], missing]))
    @test isequal(dvals(s, fill_null(col("a"), implode(lit(String[])))), [["a"], String[]])

    r = concat([DataFrame((; a = [1, 2])), DataFrame((; b = [[1]]))]; how = :diagonal)
    @test isequal(collect(r["a"]), [1, 2, missing])
    @test isequal(collect(r["b"]), [missing, missing, [1]])
end

# py-polars: datatypes/test_list.py::test_group_by_list_column, ::test_group_by_multiple_keys_contains_list_column
# py-polars: datatypes/test_list.py::test_fast_explode_on_list_struct_6208
# py-polars: datatypes/test_list.py::test_flat_aggregation_to_list_conversion_6918
# py-polars: datatypes/test_list.py::test_list_amortized_iter_clear_settings_10126
# py-polars: datatypes/test_list.py::test_as_list_logical_type
# py-polars: datatypes/test_list.py::test_list_implode_concat_agg_schema_23974
@testset "Lists as group_by keys and aggregation results" begin
    cats = with_columns(lazy(DataFrame((; a = ["a", "b", "a"]))), cast_categorical(col("a")))
    lists = agg(group_by(cats, "a"; maintain_order = true), alias(col("a"), "a_list"))
    r = collect(agg(group_by(lists, "a_list"; maintain_order = true), Base.first(col("a"))))
    @test isequal(collect(r["a_list"]), [["a", "a"], ["b"]])
    @test collect(r["a"]) == ["a", "b"]

    df = DataFrame((; a = ["x", "x", "y", "y"], b = [[1, 2], [1, 2], [3, 4, 5], [6]], c = [3, 2, 1, 0]))
    r = collect(agg(group_by(lazy(df), ["a", "b"]; maintain_order = true), col("c")))
    @test collect(r["a"]) == ["x", "y", "y"]
    @test isequal(collect(r["b"]), [[1, 2], [3, 4, 5], [6]])
    @test isequal(collect(r["c"]), [[3, 2], [1], [0]])

    P = @NamedTuple{ref::Int, tag::String, ratio::Float64}
    p = DataFrame(
        (;
            label = ["l", "l"], tag = ["t", "t"], ref = [1, 1],
            parents = Union{Missing, Vector{P}}[[(ref = 1, tag = "t", ratio = 62.3)], missing],
        )
    )
    r = explode(p, "parents")
    @test collect(r["label"]) == ["l", "l"]
    @test collect(r["tag"]) == ["t", "t"]
    @test collect(r["ref"]) == [1, 1]
    @test isequal(collect(r["parents"]), [(ref = 1, tag = "t", ratio = 62.3), missing])

    df = DataFrame((; a = [1, 2, 2], b = [[0, 1], [2, 3], [4, 5]]))
    q = agg(
        group_by(lazy(df), "a"; maintain_order = true),
        concat_list([implode(mean(Lists.get(col("b"), i))) for i in 0:1]),
    )
    r = collect(q)
    @test collect(r["a"]) == [1, 2]
    @test isequal(collect(r["b"]), [[0.0, 1.0], [3.0, 4.0]])
    @test map(nonmissingtype, collect_schema(q).types) == map(nonmissingtype, Tables.schema(r).types)

    df = DataFrame((; a = [[1], [1], [2]], b = [[1, 2], [1, 3], [4]]))
    grouped = agg(
        group_by(lazy(explode(df, "a"; empty_as_null = false)), "a"),
        alias(flatten(col("b"); keep_nulls = false, empty_as_null = false), "b"),
    )
    r = sort(collect(with_columns(grouped, Lists.unique(col("b")))), "a")
    @test collect(r["a"]) == [1, 2]
    @test isequal(sort.(collect(r["b"])), [[1, 2, 3], [4]])

    d = select(DataFrame((; x = [1])), alias(lit(Date(2000, 1, 1)), "timestamp"), alias(lit(0), "value"))
    r = collect(agg(group_by(lazy(d), lit(true)), gather(col("timestamp"), arg_max(col("value")))))
    @test collect(r["literal"]) == [true]
    @test isequal(collect(r["timestamp"]), [[Date(2000, 1, 1)]])

    df = lazy(DataFrame((; g = [10, 10, 20], a = [1, 2, 3])))
    for maintain_order in (false, true)
        ends = [implode(Base.first(col("a"))), implode(Base.last(col("a")))]
        q = agg(group_by(df, "g"; maintain_order), alias(concat_list(ends), "a"))
        r = collect(q)
        @test map(nonmissingtype, collect_schema(q).types) == map(nonmissingtype, Tables.schema(r).types)
        maintain_order || (r = sort(r, "g"))
        @test collect(r["g"]) == [10, 20]
        @test isequal(collect(r["a"]), [[1, 2], [3, 3]])
    end
end

# py-polars: datatypes/test_list.py::test_list_count_matches, ::test_list_sum_and_dtypes
# py-polars: datatypes/test_list.py::test_list_mean, ::test_list_mean_fast_path_empty
# py-polars: datatypes/test_list.py::test_list_all, ::test_list_any
# py-polars: datatypes/test_list.py::test_list_min_max, ::test_list_min_max2, ::test_list_min_max_13978
# py-polars: datatypes/test_list.py::test_list_str_sum_exception_12935, ::test_list_list_sum_exception_12935
@testset "List reductions by inner dtype" begin
    listcol = DataFrame((; listcol = [Int[], [1], [1, 2, 3, 2], [1, 2, 1], [4, 4]]))
    @test dvals(listcol, Lists.count_matches(col("listcol"), 2)) == [0, 0, 2, 1, 0]

    base = DataFrame(
        (;
            a = [[1], [1, 2, 3], [1, 2, 3, 4], [1, 2, 3, 4, 5]],
            b = Vector{Union{Missing, Int}}[[missing], [1, 2, missing], [1, 2, 3, missing], [1, 2, 3, 4, missing]],
        )
    )
    cast_values(name, T) = Lists.apply(col(name), cast(element(), T))
    for (T, S) in (
            (Int8, Int64), (Int16, Int64), (Int32, Int32), (Int64, Int64), (UInt8, Int64), (UInt16, Int64),
            (UInt32, UInt32), (UInt64, UInt64), (Float32, Float32), (Float64, Float64),
        )
        df = select(base, cast_values("a", T), cast_values("b", T))
        for (name, per_row, total) in (("a", [1, 6, 10, 15], 32), ("b", [0, 3, 6, 10], 19))
            out = dvals(df, Lists.sum(col(name)))
            @test eltype(out) == S && out == per_row
            flat = dvals(explode(df, name), Polars.sum(col(name)))
            @test eltype(flat) == S && flat == [total]
        end

        ends = select(
            df, alias(Lists.min(col("a")), "min"), alias(Lists.first(col("a")), "first"),
            alias(Lists.max(col("a")), "max"), alias(Lists.last(col("a")), "last"),
        )
        @test eltype(collect(ends["min"])) == T && eltype(collect(ends["max"])) == T
        @test collect(ends["min"]) == collect(ends["first"]) == [1, 1, 1, 1]
        @test collect(ends["max"]) == collect(ends["last"]) == [1, 3, 4, 5]
    end
    nulls = DataFrame((; a = [[1], [1, 2, 3], [1, 2, 3, 4], [1, 2, 3, 4, 5], missing]))
    @test isequal(dvals(nulls, Lists.sum(col("a"))), [1, 6, 10, 15, missing])
    for (a, expected) in (
            ([[true], [true, true], [true, false, true], [true, true, true, missing]], [1, 2, 2, 3]),
            ([[false], [false, false], [false, false, false]], [0, 0, 0]),
            ([[true], [true, true], [true, true, true]], [1, 2, 3]),
        )
        @test dvals(DataFrame((; a)), Lists.sum(col("a"))) == expected
    end

    @test dvals(DataFrame((; a = [[1], [1, 2, 3], [1, 2, 3, 4], [1, 2, 3, 4, 5]])), Lists.mean(col("a"))) ==
        [1.0, 2.0, 2.5, 3.0]
    @test isequal(
        dvals(DataFrame((; a = [[1], [1, 2, 3], [1, 2, 3, 4], missing])), Lists.mean(col("a"))), [1.0, 2.0, 2.5, missing],
    )
    @test isequal(dvals(DataFrame((; a = [Int[], [1, 2, 3]])), Lists.mean(col("a"))), [missing, 2.0])

    bools = DataFrame(
        (; a = Vector{Union{Missing, Bool}}[[true], [false], [true, true], [true, false], [false, false], [missing], []])
    )
    @test dvals(bools, Lists.all(col("a"))) == [true, false, true, false, false, true, true]
    @test dvals(bools, Lists.any(col("a"))) == [true, false, true, true, false, false, false]

    m = DataFrame((; a = [[1], [1, 5, -1, 3], [1, 2, 3, 4], [1, 2, 3, 4, 5], missing]))
    @test isequal(dvals(m, Lists.min(col("a"))), [1, -1, 1, 1, missing])
    @test isequal(dvals(m, Lists.max(col("a"))), [1, 5, 4, 5, missing])

    df = DataFrame(
        (; a = [Int[], [1, 2, 3]], b = [[1, 2], missing], c = [Union{Missing, Int}[], [missing, 1, 2]])
    )
    for (name, lo, hi) in (("a", [missing, 1], [missing, 3]), ("b", [1, missing], [2, missing]), ("c", [missing, 1], [missing, 2]))
        @test isequal(dvals(df, Lists.min(col(name))), lo)
        @test isequal(dvals(df, Lists.max(col(name))), hi)
    end

    @test_throws PolarsError select(DataFrame((; a = ["foo", "bar"])), Polars.sum(col("a")))
    @test_throws PolarsError select(DataFrame((; a = [[1], [2]])), Polars.sum(col("a")))
end

# py-polars: datatypes/test_list.py::test_list_std, ::test_list_median, ::test_list_agg_temporal
@testset "Lists.std / median / temporal reductions" begin
    d = DataFrame(
        (;
            int = [[1, 2, 3, 4, 5]], float = [[1.0, 2.0, 3.0, 4.0, 5.0]],
            duration = [Microsecond.(1000:1000:5000)],
        )
    )
    for (reduce, value, duration) in (
            (Lists.std, 1.5811388300841898, Microsecond(1581)), (Lists.median, 3.0, Microsecond(3000)),
        )
        r = select(d, reduce(col("*")))
        @test Tables.schema(r).types == (Float64, Float64, Microsecond)
        @test collect(r["int"]) ≈ [value]
        @test collect(r["float"]) ≈ [value]
        @test collect(r["duration"]) == [duration]
    end

    lf = lazy(DataFrame((; a = [[1, 3]])))
    for cst in (
            e -> cast(e, Date), cast_datetime, e -> cast_datetime(e; time_unit = :ms),
            e -> cast_datetime(e; time_unit = :ns, time_zone = "Asia/Kathmandu"), e -> cast(e, Dates.Time),
            e -> cast(e, Millisecond), e -> cast(e, Microsecond), e -> cast(e, Nanosecond),
        )
        typed = select(lf, Lists.apply(col("a"), cst(element())))
        flat = flatten(col("a"); empty_as_null = false)
        for (name, f) in (("min", Polars.min), ("max", Polars.max), ("mean", Polars.mean), ("median", Polars.median))
            got = select(typed, getproperty(Lists, Symbol(name))(col("a")))
            want = select(typed, f(flat))
            @test collect_schema(got) == collect_schema(want)
            # compared as integers, which keeps the nanoseconds and needs no time zone type
            @test isequal(dvals(collect(got), to_physical(col("a"))), dvals(collect(want), to_physical(col("a"))))
        end
    end
end

# py-polars: datatypes/test_list.py::test_list_gather_null_struct_14927, ::test_take_list_15719
# py-polars: datatypes/test_list.py::test_list_get_literal_broadcast_21463, ::test_list_new_from_index_logical
# py-polars: datatypes/test_list.py::test_sort, ::test_fill_null_empty_list
@testset "Lists: get on null lists and literals, repeated rows, sorting" begin
    s = DataFrame((; a = [[(field_0 = 1.0,)], missing], index = [0, 1]))
    r = with_columns(
        filter(s, col("index") > 0),
        alias(Structs.field_by_name(Lists.get(col("a"), 0; null_on_oob = true), "field_0"), "field_0"),
    )
    @test isequal(collect(r["index"]), [1])
    @test isequal(collect(r["a"]), [missing])
    @test isequal(collect(r["field_0"]), [missing])
    @test nonmissingtype(Tables.schema(r).types[3]) == Float64

    L = Union{Missing, Vector{Vector{Int}}}
    d = DataFrame((; a = L[missing, missing], b = L[missing, [[1, 2]]]))
    for (name, expected) in (("a", [missing, missing]), ("b", [missing, [1, 2]]))
        for e in (flatten(col(name)), Lists.get(col(name), 0; null_on_oob = true))
            out = dvals(d, e)
            @test isequal(out, expected)
            @test nonmissingtype(eltype(out)) == Vector{Union{Missing, Int64}}
        end
    end

    d = DataFrame((; a = [1, 2, 3]))
    x = with_columns(d, alias(implode(lit([1, 2, 3, 4])), "x"))
    @test dvals(x, Lists.get(col("x"), col("a"))) == [2, 3, 4]
    for literal in (implode(lit([1, 2, 3, 4])), lit([[1, 2, 3, 4]]))
        @test dvals(d, Lists.get(literal, col("a"))) == [2, 3, 4]
    end

    # py-polars' `new_from_index` is a `gather` of one row
    st = select(DataFrame((; a = [Date(2001, 1, 1)])), implode(as_struct([col("a")])))
    out = dvals(st, gather(col("a"), [0]))
    @test isequal(out, [[(a = Date(2001, 1, 1),)]])
    empty = DataFrame((; b = [NamedTuple{(:c,), Tuple{Bool}}[]]))
    r = select(empty, gather(col("b"), [0, 0]))
    @test Tables.schema(r) == Tables.schema(empty)
    @test length.(collect(r["b"])) == [0, 0]

    for (input, expected) in (
            (Vector{Int}[], Vector{Int}[]), ([[1]], [[1]]), ([[1], Int[]], [Int[], [1]]),
            ([[2, 1]], [[2, 1]]), ([[2, 1], [1, 2]], [[1, 2], [2, 1]]),
        )
        @test isequal(collect(sort(DataFrame((; l = input)), "l")["l"]), expected)
    end
end
