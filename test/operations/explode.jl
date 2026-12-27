# `explode` (frames), `flatten` (py-polars' `Expr.explode` / `list.explode`) and `implode`.

ex_cols(df) = [collect(df[n]) for n in names(df)]
# polars' names of the dtypes of the columns
ex_dtypes(df) = [String(strip(s)) for s in split(strip(split(Polars.native_repr(df), "\n")[5], '│'), '┆')]
ex_flat(values; kw...) = collect(select(DataFrame((; a = values)), flatten(col("a"); kw...))["a"])

# py-polars: operations/test_explode.py::test_explode_multiple, ::test_explode_empty_df_3402
# py-polars: operations/test_explode.py::test_explode_empty_df_3460, ::test_explode_empty_df_3902
# py-polars: operations/test_explode.py::test_explode_empty_list_4003, ::test_explode_empty_list_4107
# py-polars: operations/test_explode.py::test_explode_params, ::test_explode_invalid_element_count
# py-polars: operations/test_explode.py::test_undefined_col_15852
@testset "explode: empty and missing lists, several columns" begin
    df = DataFrame((; a = [[1, 2], [3, 4]], b = [[5, 6], [7, 8]]))
    for out in (
            explode(df, ["a", "b"]; empty_as_null = false), explode(df, "a", "b"; empty_as_null = false),
            explode(df, names(df); empty_as_null = false),
        )
        @test names(out) == ["a", "b"] && ex_cols(out) == [[1, 2, 3, 4], [5, 6, 7, 8]]
    end

    for input in (Vector{Int32}[], [Int32[]])
        out = explode(DataFrame((; a = input)), "a"; empty_as_null = true)
        @test ex_dtypes(out) == ["i32"]
        @test isequal(collect(out["a"]), fill(missing, length(input)))
    end

    df = DataFrame((; first = [1, 2, 3, 4, 5], second = [["a"], String[], ["b", "c"], String[], ["d", "f", "g"]]))
    @test isequal(
        ex_cols(explode(df, "second"; empty_as_null = true)),
        [[1, 2, 3, 3, 4, 5, 5, 5], ["a", missing, "b", "c", missing, "d", "f", "g"]],
    )
    df = DataFrame((; id = [1, 2, 3], nested = [Int[], [1], [2]]))
    @test isequal(ex_cols(explode(df, "nested"; empty_as_null = true)), [[1, 2, 3], [missing, 1, 2]])

    df = with_row_index(DataFrame((; b = repeat([[1], [2], Int[]], 2))))
    out = explode(df, "b"; empty_as_null = true)
    @test isequal(ex_cols(out), [0:5, [1, 2, missing, 1, 2, missing]])
    @test isequal(ex_cols(with_row_index(select(out, col("b")))), ex_cols(out))

    df = DataFrame((; a = Union{Missing, Vector{Int}}[[1, 2, 3], missing, [4, 5, 6], []], b = [1, 2, 3, 4]))
    for (empty_as_null, keep_nulls, a, b) in (
            (true, true, [1, 2, 3, missing, 4, 5, 6, missing], [1, 1, 1, 2, 3, 3, 3, 4]),
            (false, true, [1, 2, 3, missing, 4, 5, 6], [1, 1, 1, 2, 3, 3, 3]),
            (true, false, [1, 2, 3, 4, 5, 6, missing], [1, 1, 1, 3, 3, 3, 4]),
            (false, false, [1, 2, 3, 4, 5, 6], [1, 1, 1, 3, 3, 3]),
        )
        @test isequal(ex_cols(explode(df, "a"; empty_as_null, keep_nulls)), [a, b])
    end

    df = with_row_index(
        DataFrame((; col1 = [["X", "Y", "Z"], ["F", "G"], ["P"]], col2 = [["A", "B", "C"], ["C"], ["D", "E"]]))
    )
    @test_throws PolarsError explode(df, ["col1", "col2"]; empty_as_null = false)

    lf = lazy(DataFrame((; foo = [1])))
    @test_throws PolarsError collect(innerjoin(explode(lf, ["bar"]; empty_as_null = false), lf, "foo"))
end

# py-polars: operations/test_explode.py::test_explode_nullable_list
@testset "explode of several nullable list columns" begin
    df = with_columns(
        DataFrame((; layout1 = [missing, [1, 2]], b = [false, true])),
        alias(when(col("b"), implode(lit([1, 2])), missing), "layout2"),
    )
    out = explode(df, "layout1", "layout2"; empty_as_null = true)
    @test isequal(ex_cols(out), [[missing, 1, 2], [false, true, true], [missing, 1, 2]])
    out = select(df, flatten(col("layout1"); empty_as_null = true), flatten(col("layout2"); empty_as_null = true))
    @test names(out) == ["layout1", "layout2"] && isequal(ex_cols(out), [[missing, 1, 2], [missing, 1, 2]])
end

# py-polars: operations/test_explode.py::test_explode_correct_for_slice, ::test_sliced_null_explode
# py-polars: operations/test_explode.py::test_explode_17648, ::test_explode_null_list
@testset "explode and flatten of sliced frames" begin
    df = DataFrame((; b = [[1, 1], [2, 2], [3, 3], [4, 4]]))
    @test collect(explode(slice(df, 2, 2), "b"; empty_as_null = false)["b"]) == [3, 3, 4, 4]

    lists = DataFrame((; b = [[1, 2, 3], [2, 3], [4], [1, 2, 3], [0]]))
    crossed = crossjoin(DataFrame((; group = 0:4)), lists)
    df = with_row_index(sort(crossed, "group"; stable = true))
    out = explode(slice(df, 0, 10), "b"; empty_as_null = false)
    @test ex_dtypes(out) == ["u32", "i64", "i64"]
    @test ex_cols(out) == [
        [0, 0, 0, 1, 1, 2, 3, 3, 3, 4, 5, 5, 5, 6, 6, 7, 8, 8, 8, 9],
        [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
        [1, 2, 3, 2, 3, 4, 1, 2, 3, 0, 1, 2, 3, 2, 3, 4, 1, 2, 3, 0],
    ]

    for (values, sliced4, sliced2, with_null) in (
            ([[1], [2], [3], [4], Int[], [6]], [3, 4, missing, 6], [3, 4], [missing, 4, missing, 6]),
            (
                [["a"], ["b"], ["c"], ["d"], String[], ["e"]], ["c", "d", missing, "e"], ["c", "d"],
                [missing, "d", missing, "e"],
            ),
            (
                [[false], [false], [true], [false], Bool[], [true]], [true, false, missing, true], [true, false],
                [missing, false, missing, true],
            ),
        )
        df = DataFrame((; a = values))
        flat(d) = collect(select(d, flatten(col("a"); empty_as_null = true))["a"])
        @test isequal(flat(slice(df, 2, 4)), sliced4)
        @test flat(slice(df, 2, 2)) == sliced2
        nulled = Union{Missing, eltype(values)}[values[1], values[2], missing, values[4], values[5], values[6]]
        @test isequal(flat(slice(DataFrame((; a = nulled)), 2, 4)), with_null)
    end

    df = DataFrame((; a = [[1, 3], [2, 6, 7], [3, 9, 2], [4], [5, 1, 2, 3, 4]]))
    # py-polars' `int_ranges(list.len())` is a range per list
    counted = with_columns(slice(df, 1, 2), alias(Lists.apply(col("a"), int_range(0, len())), "count"))
    @test ex_cols(explode(counted, "a", "count"; empty_as_null = false)) == [[2, 6, 7, 3, 9, 2], [0, 1, 2, 0, 1, 2]]

    df = DataFrame((; a = Union{Missing, Vector{String}}[["a"], missing]))
    @test isequal(collect(select(slice(df, 1, 1), Lists.min(col("a")))["a"]), [missing])
end

# py-polars: operations/test_explode.py::test_group_by_flatten_list, ::test_explode_in_agg_context
# py-polars: operations/test_explode.py::test_explode_inner_lists_3985, ::test_group_by_flatten_string
# py-polars: operations/test_explode.py::test_logical_explode
@testset "flatten and explode around group_by" begin
    df = DataFrame((; group = ["a", "b", "b"], values = [[1, 2], [2, 3], [4]]))
    flat = flatten(col("values"); keep_nulls = false, empty_as_null = false)
    out = collect(agg(group_by(lazy(df), "group"; maintain_order = true), flat))
    @test ex_cols(out) == [["a", "b"], [[1, 2], [2, 3, 4]]]

    df = DataFrame((; idxs = [[0], [1], [0, 2]], array = [[0.0, 3.5], [4.6, 0.0], [0.0, 7.8, 0.0]]))
    indexed = explode(with_row_index(lazy(df)), "idxs"; empty_as_null = false)
    for maintain_order in (false, true)
        flat = flatten(col("array"); keep_nulls = false, empty_as_null = false)
        out = collect(agg(group_by(indexed, "index"; maintain_order), flat))
        maintain_order || (out = sort(out, "index"))
        @test ex_cols(out) == [[0, 1, 2], [[0.0, 3.5], [4.6, 0.0], [0.0, 7.8, 0.0, 0.0, 7.8, 0.0]]]
        @test ex_dtypes(out) == ["u32", "list[f64]"]
    end

    df = DataFrame((; id = [1, 1, 1], categories = [["a"], ["b"], ["a", "c"]]))
    inner = Lists.apply(col("categories"), flatten(element(); empty_as_null = false))
    out = collect(with_columns(agg(group_by(lazy(df), "id"), col("categories")), inner))
    @test ex_cols(out) == [[1], [["a", "b", "a", "c"]]]

    df = DataFrame((; group = ["a", "b", "b"], values = ["foo", "bar", "baz"]))
    chars = flatten(Strings.split(col("values"), ""); empty_as_null = false)
    out = collect(agg(group_by(lazy(df), "group"; maintain_order = true), chars))
    @test ex_cols(out) == [["a", "b"], [["f", "o", "o"], ["b", "a", "r", "b", "a", "z"]]]

    cats = select(DataFrame((; cats = ["Value1", "Value2", "Value1"])), cast_categorical(col("cats")))
    grouped = collect(agg(group_by(lazy(cats), lit(1)), as_struct(col("cats"))))
    out = unnest(explode(grouped, "cats"; empty_as_null = false), "cats")
    @test ex_dtypes(out) == ["i64", "cat"]
    @test collect(out["cats"]) == ["Value1", "Value2", "Value1"]
end

# py-polars: operations/test_explode.py::test_list_struct_explode_6905, ::test_explode_binary
# py-polars: operations/test_explode.py::test_explode_inner_null, ::test_explode_null_struct
# py-polars: operations/test_explode.py::test_explode_struct_nulls, ::test_string_list_agg_explode
# py-polars: operations/test_explode.py::test_fast_explode_merge_right_16923, ::test_fast_explode_merge_left_16923
@testset "explode of struct, binary, null and concatenated lists" begin
    P = @NamedTuple{params::Vector{Int32}}
    df = DataFrame((; group = [P[], P[(params = Int32[1],), (params = Int32[],)]]))
    out = collect(select(df, flatten(col("group"); empty_as_null = true))["group"])
    @test isequal(map(v -> ismissing(v) ? v : collect(v.params), out), [missing, [1], Int32[]])

    df = DataFrame((; a = [[1, 2], [3]]))
    binary = Lists.apply(col("a"), cast(element(), Vector{UInt8}))
    out = select(df, flatten(binary; empty_as_null = false))
    @test ex_dtypes(out) == ["binary"] && collect(out["a"]) == [b"1", b"2", b"3"]

    out = explode(DataFrame((; A = [Missing[], Missing[]])), "A"; empty_as_null = true)
    @test ex_dtypes(out) == ["null"] && isequal(collect(out["A"]), [missing, missing])

    S = @NamedTuple{field1::Union{Missing, Int}, field2::Union{Missing, String}, field3::Union{Missing, String}}
    rows = S[(field1 = missing, field2 = missing, field3 = missing), (field1 = missing, field2 = "some", field3 = "value")]
    out = explode(DataFrame((; col1 = Union{Missing, Vector{S}}[missing, rows])), "col1"; empty_as_null = true)
    @test isequal(collect(out["col1"]), [missing; rows])

    B = @NamedTuple{B::Int}
    df = DataFrame((; A = Vector{Union{Missing, B}}[[(B = 1,)], [missing], []]))
    @test isequal(collect(explode(df, "A"; empty_as_null = true)["A"]), [(B = 1,), missing, missing])

    filtered = select(
        DataFrame((; a = [[missing], ["b"]])),
        Lists.apply(col("a"), filter(element(), is_not_null(element()))),
    )
    plain = DataFrame((; a = [String[], ["b"]]))
    @test collect(filtered["a"]) == collect(plain["a"]) == [String[], ["b"]]
    for df in (filtered, plain)
        @test isequal(collect(explode(df, "a"; empty_as_null = true)["a"]), [missing, "b"])
    end

    lists = DataFrame((; foo = [["a", "b"], ["c"]]))
    null = DataFrame((; foo = Union{Missing, Vector{String}}[missing]))
    for (frames, expected) in (([lists, null], ["a", "b", "c", missing]), ([null, lists], [missing, "a", "b", "c"]))
        out = explode(concat(frames; how = :diagonal), "foo"; empty_as_null = true)
        @test isequal(collect(out["foo"]), expected)
    end
end

# py-polars: operations/test_explode.py::test_explode_array, ::test_df_explode_with_array
# py-polars: operations/test_explode.py::test_explode_array_parameters
# py-polars: operations/namespaces/array/test_array.py::test_array_explode, ::test_explode_19049
@testset "explode of Array columns" begin
    # an Array column can't be read into Julia; concatenating it onto an empty List column casts it to one
    listed(df, name) = collect(
        concat(
            [DataFrame(NamedTuple{(Symbol(name),)}((Vector{Missing}[],))), select(df, col(name))];
            how = :vertical_relaxed,
        )[name]
    )

    df = select(DataFrame((; a = [[1, 2], [2, 3]], b = [1, 2])), Lists.to_array(col("a"), 2), col("b"))
    out = collect(explode(lazy(df), "a"; empty_as_null = false))
    @test ex_cols(out) == [[1, 2, 2, 3], [1, 1, 2, 2]]

    arr = [["a", "b"], ["c", missing], missing, ["d", "e"]]
    list = Union{Missing, Vector{Union{Missing, Int}}}[[1, 2], [3], [4, missing], missing]
    df = select(DataFrame((; arr, list, val = ["x", "y", "z", "q"])), Lists.to_array(col("arr"), 2), col("list"), col("val"))
    out = explode(df, "arr"; empty_as_null = true)
    @test isequal(
        ex_cols(out),
        [
            ["a", "b", "c", missing, missing, "d", "e"],
            [[1, 2], [1, 2], [3], [3], [4, missing], missing, missing],
            ["x", "x", "y", "y", "z", "q", "q"],
        ],
    )
    out = explode(df, "list"; empty_as_null = true)
    @test ex_dtypes(out) == ["array[str, 2]", "i64", "str"]
    @test isequal(listed(out, "arr"), [["a", "b"], ["a", "b"], ["c", missing], missing, missing, ["d", "e"]])
    @test isequal(collect(out["list"]), [1, 2, 3, 4, missing, missing])
    @test collect(out["val"]) == ["x", "x", "y", "z", "z", "q"]

    list = Union{Missing, Vector{Union{Missing, Int}}}[[1, 2], [3, 4], missing, [5, missing]]
    df = select(DataFrame((; arr, list, val = [missing, 1, 2, missing])), Lists.to_array(col("arr"), 2), col("list"), col("val"))
    out = explode(df, "arr", "list"; empty_as_null = true)
    @test ex_dtypes(out) == ["str", "i64", "i64"]
    @test isequal(
        ex_cols(out),
        [
            ["a", "b", "c", missing, missing, "d", "e"],
            [1, 2, 3, 4, missing, 5, missing],
            [missing, missing, 1, 1, 2, missing, missing],
        ],
    )

    array(values, width) = select(DataFrame((; a = values)), Lists.to_array(col("a"), width))
    exploded(df; kw...) = collect(explode(df, "a"; kw...)["a"])
    @test exploded(array([[1, 2, 3], [4, 5, 6], [7, 8, 9]], 3); empty_as_null = true) == 1:9
    V = Union{Missing, Vector{Int}}
    s = array(V[[1, 2, 3], [4, 5, 6], missing], 3)
    @test isequal(exploded(s; empty_as_null = true), [1:6; missing])
    @test exploded(s; keep_nulls = false, empty_as_null = true) == 1:6
    s = array(V[[], [], missing], 0)
    @test isequal(exploded(s; empty_as_null = true), [missing, missing, missing])
    @test isequal(exploded(s; keep_nulls = false, empty_as_null = true), [missing, missing])
    @test isequal(exploded(s; empty_as_null = false), [missing])
    @test isempty(exploded(s; empty_as_null = false, keep_nulls = false))
    @test ex_dtypes(explode(s, "a"; empty_as_null = false, keep_nulls = false)) == ["i64"]

    # `arr.explode` of py-polars is the same operation
    nested = Union{Missing, Vector{Vector{Union{Missing, Int}}}}[[[1, 2], [3]], [[], [4, missing]], missing]
    dates = Union{Missing, Vector{Union{Missing, Date}}}[
        [Date(1998, 1, 1), Date(2000, 10, 1)], [Date(2024, 1, 1), missing], missing,
    ]
    df = select(
        DataFrame((; str = Union{Missing, Vector{Union{Missing, String}}}[["a", "b"], ["c", missing], missing], nested, dates)),
        Lists.to_array(col("str"), 2), Lists.to_array(col("nested"), 2), Lists.to_array(col("dates"), 2),
    )
    out = select(df, flatten(col("str")), flatten(col("nested")), flatten(col("dates")))
    @test isequal(collect(out["str"]), ["a", "b", "c", missing, missing])
    @test isequal(collect(out["nested"]), [[1, 2], [3], [], [4, missing], missing])
    @test isequal(
        collect(out["dates"]),
        [Date(1998, 1, 1), Date(2000, 10, 1), Date(2024, 1, 1), missing, missing],
    )
    days = [[Date(1998, 1, 1), Date(1999, 1, 3)], [Date(2000, 1, 1), Date(2023, 10, 1)]]
    out = select(array(days, 2), flatten(col("a"); empty_as_null = false))
    @test ex_dtypes(out) == ["date"] && collect(out["a"]) == reduce(vcat, days)
    @test collect(select(array([[1, 2, 3]], 3), flatten(col("a")))["a"]) == [1, 2, 3]
end

# py-polars: operations/test_explode.py::test_explode_basic
@testset "flatten: empty_as_null and keep_nulls" begin
    V = Union{Missing, Vector{Union{Missing, Int}}}
    @test ex_flat(V[[1, 2, 3]]) == [1, 2, 3]
    @test isequal(ex_flat(V[[1, 2, 3], missing]), [1, 2, 3, missing])
    @test isequal(ex_flat(V[[1, 2, 3], []]), [1, 2, 3, missing])
    for second in (V[[1, 2]], V[[]])
        df = DataFrame((; a = [V[[1, 2, 3]]; second; V[[1, 2]]], m = [true, false, true]))
        out = select(df, flatten(when(col("m"), col("a"), missing); empty_as_null = true))
        @test isequal(collect(out["a"]), [1, 2, 3, missing, 1, 2])
    end
    @test ex_flat(V[[1, 2, 3]]; empty_as_null = false, keep_nulls = false) == [1, 2, 3]
    @test ex_flat(V[[1, 2, 3], missing]; keep_nulls = false) == [1, 2, 3]
    @test isequal(ex_flat(V[[1, 2, 3], [missing]]; keep_nulls = false), [1, 2, 3, missing])
    @test ex_flat(V[[1, 2, 3], []]; empty_as_null = false) == [1, 2, 3]
    @test isequal(ex_flat(V[[1, 2, 3], [missing]]; empty_as_null = false), [1, 2, 3, missing])
end

# py-polars: operations/test_explode.py::test_explode_parametric
# A few fixed inputs in place of hypothesis' series.
@testset "explode of imploded columns" begin
    for values in (
            [1, missing, 3], ["a", "b"], [true, false, missing], [DateTime(2020, 1, 1)], [1.5, NaN],
            [[1, 2], missing], [(x = 1,), (x = 2,)],
        )
        s = DataFrame((; a = values))
        si = select(s, implode(col("a")))
        empty = select(select(filter(s, lit(false)), col("a")), implode(col("a")))
        null = select(si, when(lit(false), col("a"), missing))
        S = collect(s["a"])
        for empty_as_null in (false, true), keep_nulls in (false, true)
            exploded(frames...) = collect(explode(concat(collect(frames)), "a"; empty_as_null, keep_nulls)["a"])
            E = empty_as_null ? [missing] : []
            N = keep_nulls ? [missing] : []
            @test isequal(exploded(si), S)
            @test isequal(exploded(empty), E)
            @test isequal(exploded(null), N)
            @test isequal(exploded(si, empty, si), [S; E; S])
            @test isequal(exploded(si, null, si), [S; N; S])
            for mask in ((false, false, false), (true, false, true), (false, false, true), (true, false, false), (false, true, false))
                stacked = with_columns(concat([si, si, si]), alias(lit(collect(mask)), "m"))
                masked = select(stacked, when(col("m"), col("a"), missing))
                @test isequal(exploded(masked), reduce(vcat, [m ? S : N for m in mask]))
            end
            for k in (2, 3, 7, 15)
                many = fill(si, k)
                @test isequal(exploded(many...), repeat(S, k))
                @test isequal(exploded(empty, many...), [E; repeat(S, k)])
                @test isequal(exploded(many..., empty), [repeat(S, k); E])
                @test isequal(exploded(null, many...), [N; repeat(S, k)])
                @test isequal(exploded(many..., null), [repeat(S, k); N])
            end
        end
    end
end

# py-polars: operations/aggregation/test_implode.py::test_implode_22192_22191, ::test_implode_agg_lit
# py-polars: operations/aggregation/test_implode.py::test_implode_explode_agg, ::test_implode_unordered
# py-polars: operations/aggregation/test_implode.py::test_implode_and_list_sort_aggregated_27252
@testset "implode in group_by and over" begin
    df = DataFrame((; x = [5, 6, 7, 8, 9], g = [1, 2, 3, 3, 3]))
    out = sort(collect(agg(group_by(lazy(df), "g"), implode(col("x")))), "x")
    @test ex_cols(out) == [[1, 2, 3], [[5], [6], [7, 8, 9]]]
    @test collect(select(df, over(implode(col("x")), col("g")))["x"]) == [[5], [6], [7, 8, 9], [7, 8, 9], [7, 8, 9]]

    empty = lazy(DataFrame((; a = Int[])))
    x = alias(Lists.union(implode(lit(3)), implode(lit(1))), "x")
    out = collect(agg(group_by(empty, lit(1)), x))
    @test names(out) == ["literal", "x"] && ex_cols(out) == [[1], [[3, 1]]]
    total = Base.sum(flatten(implode(col("a")); empty_as_null = false))
    out = collect(agg(group_by(lazy(DataFrame((; a = [1, 2]))), lit(1)), total))
    @test names(out) == ["literal", "a"] && ex_cols(out) == [[1], [3]]

    df = DataFrame((; x = [1, 2, 5], y = [3, 4, 3]))
    out = sort(collect(agg(group_by(lazy(df), "y"), alias(implode(as_struct(col("x"), col("y"))), "x"))), "y")
    @test collect(out["y"]) == [3, 4]
    @test [sort([(v.x, v.y) for v in l]) for l in out["x"]] == [[(1, 3), (5, 3)], [(2, 4)]]

    df = DataFrame((; a = [1, 1, 1, 2, 2, 2, 3, 3, 3], b = [1, 2, 1, 3, 1, 2, 3, 3, 1]))
    uniq = sort(Lists.unique_stable(implode(col("b"))))
    out = sort(collect(agg(group_by(lazy(df), "a"), uniq)), "a")
    @test ex_cols(out) == [[1, 2, 3], [[1, 2], [3, 1, 2], [3, 1]]]
end
