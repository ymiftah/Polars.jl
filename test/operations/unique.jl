@testset "unique operations on DataFrame" begin
    df = DataFrame(
        (;
            a = [1, 1, 2, 2, 3],
            b = ["x", "x", "y", "y", "z"],
            val = [10, 20, 30, 40, 50],
        )
    )

    # unique on single column with keep=:first (row order among groups is not guaranteed
    # without `maintain_order=true` -- sort before comparing; see its own testset below)
    r_first = sort(unique(df, ["a"]; keep = :first), col("a"))
    @test size(r_first) == (3, 3)
    @test r_first[:a] == [1, 2, 3]
    @test r_first[:val] == [10, 30, 50]  # first occurrence of each a value

    # unique on single column with keep=:last (row order among groups is not guaranteed
    # without `maintain_order=true` -- sort before comparing; see its own testset below)
    r_last = sort(unique(df, ["a"]; keep = :last), col("a"))
    @test size(r_last) == (3, 3)
    @test r_last[:a] == [1, 2, 3]
    @test r_last[:val] == [20, 40, 50]  # last occurrence of each a value

    # unique on multi-column subset
    r_multi = sort(unique(df, ["a", "b"]; keep = :first), col("a"))
    @test size(r_multi) == (3, 3)  # (1,x), (2,y), (3,z)
    @test r_multi[:a] == [1, 2, 3]
    @test r_multi[:b] == ["x", "y", "z"]
end

@testset "unique: maintain_order preserves original row order" begin
    df = DataFrame((; g = ["b", "a", "b", "a", "c"], val = [1, 2, 3, 4, 5]))

    # without maintain_order, order among kept rows isn't guaranteed
    r_unordered = unique(df, ["g"]; keep = :first)
    @test Set(collect(r_unordered[:g])) == Set(["a", "b", "c"])

    # with maintain_order, kept rows appear in the same relative order as their first occurrence
    r_ordered = unique(df, ["g"]; keep = :first, maintain_order = true)
    @test collect(r_ordered[:g]) == ["b", "a", "c"]
    @test collect(r_ordered[:val]) == [1, 2, 5]

    # LazyFrame entry point agrees
    r_lazy = collect(Base.unique(lazy(df), ["g"]; keep = :first, maintain_order = true))
    @test collect(r_lazy[:g]) == ["b", "a", "c"]

    # Expr.unique: maintain_order preserves first-occurrence order too
    s_unordered = select(df, Base.unique(col("g")) |> alias("u"))
    @test Set(collect(s_unordered[:u])) == Set(["a", "b", "c"])

    s_ordered = select(df, Base.unique(col("g"); maintain_order = true) |> alias("u"))
    @test collect(s_ordered[:u]) == ["b", "a", "c"]
end

@testset "n_unique" begin
    df = DataFrame(
        (;
            x = [1, 1, 2, 2, 3],
            y = ["a", "a", "b", "b", "c"],
        )
    )

    # n_unique in expression form (via group_by)
    result = group_by(lazy(df), "y") |>
        x -> agg(x, n_unique(col("x")) |> alias("n_unique_x")) |>
        collect

    by_y = Dict(zip(result[:y], result[:n_unique_x]))
    @test by_y["a"] == 1  # group "a" has only value 1
    @test by_y["b"] == 1  # group "b" has only value 2
    @test by_y["c"] == 1  # group "c" has only value 3

    df_vals = DataFrame((; vals = [1, 1, 2, 2, 3, missing, missing]))
    n_uniq = select(lazy(df_vals), n_unique(col("vals")) |> alias("nuniq")) |> collect
    @test n_uniq[:nuniq][1] == 4  # distinct values: 1, 2, 3, missing
end

@testset "is_unique / is_duplicated" begin
    df = DataFrame(
        (;
            a = [1, 1, 2, 3, 3],
            b = ["x", "x", "y", "z", "z"],
        )
    )

    # is_unique on column 'a'
    r_unique = select(df, is_unique(col("a")) |> alias("is_unique_a"))
    @test r_unique[:is_unique_a] == [false, false, true, false, false]

    # is_duplicated on column 'a'
    r_dup = select(df, is_duplicated(col("a")) |> alias("is_dup_a"))
    @test r_dup[:is_dup_a] == [true, true, false, true, true]

    # is_unique on multi-column subset: is_unique takes a single Expr, so combine columns
    # via as_struct first (matches (a,b) pair uniqueness)
    r_unique_multi = select(df, is_unique(as_struct(col("a"), col("b"))) |> alias("is_unique_pair"))
    @test r_unique_multi[:is_unique_pair] == [false, false, true, false, false]
end


_values(df, f) = collect(select(df, f(col("a")))[:a])

# py-polars: operations/unique/test_unique.py::test_unique_predicate_pd
@testset "unique is not moved past a later filter" begin
    lf = lazy(DataFrame((; x = ["abc", "abc"], y = ["xxx", "xxx"], z = [true, false])))
    # `unique` takes column names only: the selector subsets are their expansion, the
    # expression subset goes through a helper column
    for subset in (["x", "y"], names(select(collect(lf), exclude("z"))), names(select(collect(lf), "x", "y")))
        r = collect(filter(unique(lf, subset; keep = :last, maintain_order = true), col("z")))
        @test names(r) == ["x", "y", "z"]
        @test size(r, 1) == 0
    end
    keyed = with_columns(lf, alias(Strings.len_bytes(col("y")), "len"))
    r = collect(filter(unique(keyed, ["x", "len"]; keep = :last, maintain_order = true), col("z")))
    @test size(r, 1) == 0

    r = collect(filter(unique(lf, ["x", "y"]; keep = :any, maintain_order = true), col("z")))
    @test (collect(r[:x]), collect(r[:y]), collect(r[:z])) == (["abc"], ["xxx"], [true])

    # the plan's result equals filtering the materialized unique frame
    for maintain_order in (true, false), keep in (:first, :last, :any, :none)
        q = unique(lf, ["x"]; keep, maintain_order)
        optimized = collect(filter(filter(q, col("x") == "abc"), col("z")))
        materialized = filter(filter(collect(q), col("x") == "abc"), col("z"))
        @test size(optimized) == size(materialized)
        @test collect(optimized[:z]) == collect(materialized[:z])
    end
end

# py-polars: operations/unique/test_unique.py::test_predicate_pushdown_unique
@testset "a filter moves below unique only if it is row-wise" begin
    lf = with_columns(lazy(DataFrame((; id = [1, 2, 3]))), date(2024, 1, 1) + duration(days = lit([1, 2, 3])))
    q = unique(lf)
    @test !startswith(explain(filter(q, is_in(col("id"), [1, 2, 3]))), "FILTER")
    @test startswith(explain(filter(q, Polars.sum(col("id")) == col("id"))), "FILTER")
end

# py-polars: operations/unique/test_unique.py::test_unique_on_list_df, ::test_list_unique, ::test_array_unique,
# ::test_unique_list_arr_non_numeric
@testset "unique / arg_unique / n_unique of list and array columns" begin
    r = unique(DataFrame((; a = [1, 2, 3, 4, 4], b = [[1, 1], [2], [3], [4, 4], [4, 4]])); maintain_order = true)
    @test collect(r[:a]) == [1, 2, 3, 4]
    @test collect(r[:b]) == [[1, 1], [2], [3], [4, 4]]

    lists = DataFrame((; a = [[1, 2], [3], [1, 2], [4, 5], [2], [2]]))
    @test _values(lists, x -> Base.unique(x; maintain_order = true)) == [[1, 2], [3], [4, 5], [2]]
    @test _values(lists, arg_unique) == [0, 1, 3, 4]
    @test _values(lists, n_unique) == [4]

    rows = DataFrame((; x = [1, 3, 1, 4, 2, 2], y = [2, 1, 2, 5, 2, 2]))
    arrays = select(rows, alias(concat_arr(col("x"), col("y")), "a"))
    u = select(arrays, Base.unique(col("a"); maintain_order = true))
    @test collect(explode(u, "a")[:a]) == [1, 2, 3, 1, 4, 5, 2, 2]
    @test _values(arrays, arg_unique) == [0, 1, 3, 4]
    @test _values(arrays, n_unique) == [4]

    for maintain_order in (false, true)
        expected = [["A"], ["B"]]
        u = _values(DataFrame((; a = [["A"], ["B"], ["A"]])), x -> Base.unique(x; maintain_order))
        @test (maintain_order ? u : sort(u)) == expected
        arr = select(DataFrame((; a = ["A", "B", "A"])), alias(concat_arr(col("a")), "a"))
        u = collect(explode(select(arr, Base.unique(col("a"); maintain_order)), "a")[:a])
        @test (maintain_order ? u : sort(u)) == ["A", "B"]
    end
end

# py-polars: operations/unique/test_unique.py::test_unique_and_drop_stability, ::test_unique_empty, ::test_unique,
# ::test_unique_null, ::test_unique_categorical, ::test_unique_booleans_22753
@testset "unique of a column: order, empty and missing input" begin
    m = missing
    @test first(_values(DataFrame((; a = [1, m, 1, m])), x -> drop_nulls(Base.unique(x)))) == 1

    for T in (String, Bool, Int32, UInt32)
        r = select(DataFrame((; a = T[])), Base.unique(col("a")))
        @test size(r) == (0, 1)
        @test nonmissingtype(eltype(r[:a])) == T
    end

    lf = lazy(DataFrame((; a = [1, 2, 2], b = [3, 3, 3])))
    r = collect(unique(lf; maintain_order = true))
    @test (collect(r[:a]), collect(r[:b])) == ([1, 2], [3, 3])
    r = collect(unique(lf, "b"; maintain_order = true))
    @test (collect(r[:a]), collect(r[:b])) == ([1], [3])

    df = DataFrame((; a = [1, 2, m, 2]))
    @test isequal(_values(df, x -> Base.unique(x; maintain_order = true)), [1, 2, m])
    @test isequal(sort(_values(df, Base.unique)), [1, 2, m])

    for maintain_order in (true, false)
        f = x -> Base.unique(x; maintain_order)
        @test isempty(_values(DataFrame((; a = Missing[])), f))
        @test isequal(_values(DataFrame((; a = [m])), f), [m])
        @test isequal(_values(DataFrame((; a = [m, m])), f), [m])

        for (input, expected) in
            ((String[], String[]), (["a", "b", "b", "c"], ["a", "b", "c"]), ([m, "a", "b", "b"], [m, "a", "b"]))
            df = DataFrame((; a = Union{Missing, String}[input...]))
            r = select(df, Base.unique(cast_categorical(col("a")); maintain_order))
            @test names(select(r, Selectors.categorical())) == ["a"]
            values = collect(r[:a])
            @test isequal(maintain_order ? values : sort(values), maintain_order ? expected : sort(expected))
        end
    end

    df = DataFrame((; a = vcat([m, m, true], fill(m, 128))))
    @test isequal(_values(df, x -> Base.unique(slice(x, 3, 128))), [m])
    @test isequal(_values(df, x -> Base.unique(head(x, 2))), [m])
end

# py-polars: operations/unique/test_unique.py::test_struct_unique_df, ::test_sorted_unique_dates,
# ::test_unique_with_null, ::test_unique_nan_12950, ::test_unique_lengths_21654, ::test_unique_i128_24231,
# ::test_unique_keep_none_24260, ::test_unique_column_subset_25233
@testset "unique rows across dtypes" begin
    df = DataFrame((; numerical = [1, 2, 1], s = [(x = 1, y = 2), (x = 3, y = 4), (x = 1, y = 2)]))
    r = sort(unique(df), col("numerical"))
    @test collect(r[:numerical]) == [1, 2]
    @test collect(r[:s]) == [(x = 1, y = 2), (x = 3, y = 4)]

    r = unique(sort(DataFrame((; dt = [Date(2015, 6, 24), Date(2015, 6, 23)])), col("dt")))
    @test sort(collect(r[:dt])) == [Date(2015, 6, 23), Date(2015, 6, 24)]

    df = DataFrame((; a = [1, 1, 2, 2, 3, 4], b = ["a", "a", "b", "b", "c", "c"], c = fill(missing, 6)))
    r = unique(df; maintain_order = true)
    @test collect(r[:a]) == [1, 2, 3, 4]
    @test collect(r[:b]) == ["a", "b", "c", "c"]
    @test isequal(collect(r[:c]), fill(missing, 4))

    r = unique(DataFrame((; x = [NaN])))
    @test size(r) == (1, 1) && isnan(only(r[:x]))

    base = DataFrame((; z = [0]))
    @test all(0:37:999) do n
        size(unique(select(base, alias(int_range(0, n), "x"))), 1) == n
    end

    # Int128 values have no Julia constructor path, the CSV reader infers the dtype
    path = joinpath(mktempdir(), "i128.csv")
    write(
        path, """
        a
        -170141183460469231731687303715884105728
        -85070591730234615865843651857942052864
        42535295865117307932921825928971026432
        85070591730234615865843651857942052864
        """
    )
    df = read_csv(path)
    @test only(Tables.schema(df).types) <: Union{Missing, Int128}
    @test sort(collect(unique(df)[:a])) == sort(collect(df[:a]))

    r = collect(unique(lazy(DataFrame((; a = [1, 3, 2], b = [4, 4, 6]))), "b"; keep = :none))
    @test (collect(r[:a]), collect(r[:b])) == ([2], [6])

    time = collect(DateTime(2021, 12, 16):Minute(15):DateTime(2021, 12, 16, 1, 30))
    df = DataFrame((; time, op_type = ["x", "y", "x", "y", "x", "x", "y"], value = [1, 2, 3, 4, 6, 7, 8]))
    r = unique(df, "op_type")
    @test size(r, 1) == 2
    @test only(select(r, n_unique(col("op_type")))[:op_type]) == 2
end

# py-polars: operations/unique/test_unique.py::test_unique_with_bad_subset
@testset "unique with an unknown subset column raises" begin
    empty = DataFrame((; ID = Int[], Name = String[]))
    full = DataFrame((; ID = [1, 2, 1, 2], Name = ["foo", "bar", "baz", "baa"]))
    for df in (empty, full), subset in (["id"], ["age", "place"])
        @test_throws PolarsError unique(df, subset)
    end
end

# py-polars: operations/unique/test_unique.py::test_categorical_unique_19409,
# ::test_categorical_updated_revmap_unique_20233
@testset "unique of categorical columns" begin
    df = select(DataFrame((; x = [string(n % 50) for n in 0:126])), cast_categorical(col("x")))
    r = unique(df)
    @test size(r, 1) == 50
    @test only(null_count(r)[:x]) == 0
    @test Set(collect(r[:x])) == Set(collect(df[:x]))

    c(x) = cast_categorical(lit(x))
    s = select(DataFrame((; z = [0])), alias(when(lit(true), c("C"), lit(missing)), "a"))
    s = select(s, alias(when(lit(true), c("D"), lit(missing)), "a"))
    r = select(s, Base.unique(col("a")))
    @test collect(r[:a]) == ["D"]
    @test names(select(r, Selectors.categorical())) == ["a"]
end

# py-polars: operations/unique/test_unique.py::test_unique_check_order_20480, ::test_unique_keep_last_with_slice_22470,
# ::test_sliced_unique_maintain_order_27841, ::test_unique_on_literal_in_agg
@testset "unique after sort, before slice, and of a literal per group" begin
    df = DataFrame((; key = ["some_key", "some_key"], value = ["second", "first"], number = [2, 1]))
    sorted = sort(lazy(df), [col("key"), col("number")])
    for subset in (["key"], names(select(df, exclude("value", "number"))))
        @test collect(collect(unique(sorted, subset; keep = :first))[:number]) == [1]
    end
    # an expression subset, through a helper column
    extracted = with_columns(sorted, alias(Strings.extract(col("key"), raw"^([a-z]+)_", 1), "k"))
    @test collect(collect(unique(extracted, "k"; keep = :first))[:number]) == [1]

    lf = lazy(DataFrame((; x = [0, 1, 2, 3, 4, 5, 6, 7, 3, 4, 5, 6, 7, 8, 9, 10])))
    @test collect(collect(slice(unique(lf; keep = :last, maintain_order = true), 3, 4))[:x]) == [3, 4, 5, 6]

    lf = lazy(DataFrame((; id = ["a", "b", "c", "d", "e"], value = [0, 1, 2, 3, 4], score = [4, 3, 2, 1, 0])))
    q = unique(sort(lf, "value"; rev = true), ["id", "value", "score"]; maintain_order = true)
    r = collect(select(sort(head(q, 4), "score"; rev = true), "id", "value"))
    @test (collect(r[:id]), collect(r[:value])) == (["b", "c", "d", "e"], [1, 2, 3, 4])

    lf = lazy(DataFrame((; a = [0, 1])))
    for group_order in (false, true), maintain_order in (false, true)
        q = agg(group_by(lf, "a"; maintain_order = group_order), alias(Base.unique(lit(1); maintain_order), "b"))
        r = collect(q)
        group_order || (r = sort(r, col("a")))
        @test collect(r[:a]) == [0, 1]
        @test collect(r[:b]) == [[1], [1]]
    end
end
