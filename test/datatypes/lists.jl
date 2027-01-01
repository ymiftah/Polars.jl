@testset "Lists.sum over Boolean lists (py-polars test_list_sum_and_dtypes)" begin
    df = DataFrame((; a = [[true], [true, true], [true, false, true], [true, true, true]]))
    r = select(df, Lists.sum(col("a")) |> alias("s"))
    @test collect(r[:s]) == [1, 2, 2, 3]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_ordering
@testset "Lists.sort (py-polars test_list_ordering)" begin
    df = DataFrame((; a = [[2, 1], [1, 3, 2]]))
    r = select(df, alias(Lists.sort(col("a")), "s"))
    @test collect(r[:s]) == [[1, 2], [1, 2, 3]]

    df_nulls = DataFrame((; a = [Union{Missing, Int64}[missing, 1, 2], Union{Missing, Int64}[-1, missing, 9]]))
    r_last = select(df_nulls, alias(Lists.sort(col("a"); nulls_last = true), "s"))
    @test isequal(collect(r_last[:s]), [[1, 2, missing], [-1, 9, missing]])

    r_first = select(df_nulls, alias(Lists.sort(col("a"); nulls_last = false), "s"))
    @test isequal(collect(r_first[:s]), [[missing, 1, 2], [missing, -1, 9]])

    r_rev = select(df, alias(Lists.reverse(col("a")), "s"))
    @test collect(r_rev[:s]) == [[1, 2], [2, 3, 1]]

    r_desc = select(df, alias(Lists.sort(col("a"); descending = true), "s"))
    @test collect(r_desc[:s]) == [[2, 1], [3, 2, 1]]

    # curried form for |> pipelines
    r_curried = select(df, alias(col("a") |> Lists.sort(), "s"))
    @test collect(r_curried[:s]) == collect(r[:s])
end

# py-polars: operations/namespaces/list/test_list.py::test_list_join
@testset "Lists.join (py-polars test_list_join)" begin
    df = DataFrame(
        (;
            a = Union{Missing, Vector{Union{Missing, String}}}[["ab", "c", "d"], ["e", "f"], ["g"], String[], missing],
            separator = Union{Missing, String}["&", missing, "*", "_", "*"],
        )
    )
    r_lit = select(df, alias(Lists.join(col("a"), lit("-")), "j"))
    @test isequal(collect(r_lit[:j]), ["ab-c-d", "e-f", "g", "", missing])

    r_col = select(df, alias(Lists.join(col("a"), col("separator")), "j"))
    @test isequal(collect(r_col[:j]), ["ab&c&d", missing, "g", "", missing])

    # ignore_nulls
    df2 = DataFrame(
        (;
            a = Union{Missing, Vector{Union{Missing, String}}}[
                ["a", missing, "b", missing], missing, [missing, missing], ["c", "d"], String[],
            ],
            separator = ["-", "&", " ", "@", "/"],
        )
    )
    # the default is ignore_nulls=true (py-polars: `join(separator, *, ignore_nulls=True)`) --
    # pinned here with no keyword at all, since df's own default-vs-explicit calls above happen
    # to agree (no *inner* nulls in that fixture) and so can't catch a wrong default
    r_default = select(df2, alias(Lists.join(col("a"), lit("-")), "j"))
    @test isequal(collect(r_default[:j]), ["a-b", missing, "", "c-d", ""])

    r_ignore = select(df2, alias(Lists.join(col("a"), lit("-"); ignore_nulls = true), "j"))
    @test isequal(collect(r_ignore[:j]), ["a-b", missing, "", "c-d", ""])

    r_ignore_col = select(df2, alias(Lists.join(col("a"), col("separator"); ignore_nulls = true), "j"))
    @test isequal(collect(r_ignore_col[:j]), ["a-b", missing, "", "c@d", ""])

    r_propagate = select(df2, alias(Lists.join(col("a"), lit("-"); ignore_nulls = false), "j"))
    @test isequal(collect(r_propagate[:j]), [missing, missing, missing, "c-d", ""])
    r_propagate_col = select(df2, alias(Lists.join(col("a"), col("separator"); ignore_nulls = false), "j"))
    @test isequal(collect(r_propagate_col[:j]), [missing, missing, missing, "c@d", ""])

    # curried form for |> pipelines
    r_curried = select(df, alias(col("a") |> Lists.join("-"), "j"))
    @test isequal(collect(r_curried[:j]), collect(r_lit[:j]))
end

@testset "Lists.slice, curried (py-polars test_list_slice)" begin
    df = DataFrame((; lst = [[1, 2, 3, 4], [10, 2, 1]]))

    # curried form for |> pipelines
    r_curried = select(df, alias(col("lst") |> Lists.slice(1, 2), "s"))
    @test collect(r_curried[:s]) == [[2, 3], [2, 1]]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_diff
@testset "Lists.diff (py-polars test_list_diff)" begin
    df = DataFrame((; a = [[1, 2], [10, 2, 1]]))
    r = select(df, alias(Lists.diff(col("a")), "d"))
    @test isequal(collect(r[:d]), [[missing, 1], [missing, -8, -1]])

    df2 = DataFrame((; a = [[1, 3, 6, 10]]))
    r_drop = select(df2, alias(Lists.diff(col("a"), 2; null_behavior = :drop), "d"))
    @test collect(r_drop[:d]) == [[5, 7]]

    @test_throws ErrorException Lists.diff(col("a"); null_behavior = :bogus)
end

# py-polars: operations/namespaces/list/test_list.py::test_list_n_unique
@testset "Lists.n_unique (py-polars test_list_n_unique)" begin
    df = DataFrame(
        (;
            a = Union{Missing, Vector{Union{Missing, Int64}}}[[1, 1, 2], [3, 3], [missing], missing, Int64[]],
        )
    )
    r = select(df, alias(Lists.n_unique(col("a")), "nu"))
    @test isequal(collect(r[:nu]), [2, 1, 1, missing, 0])
    @test eltype(collect(r[:nu])) == Union{Missing, UInt32}
end

@testset "Lists.any / Lists.all (py-polars test_list_any / test_list_all)" begin
    a = Vector{Union{Bool, Missing}}[
        [true], [false], [true, true], [true, false], [false, false], [missing], Bool[],
    ]
    df = DataFrame((; a = a))

    r_any = select(df, alias(Lists.any(col("a")), "any"))
    @test collect(r_any[:any]) == [true, false, true, true, false, false, false]

    r_all = select(df, alias(Lists.all(col("a")), "all"))
    @test collect(r_all[:all]) == [true, false, true, false, false, true, true]

    # ignore_nulls=false switches to three-valued (Kleene) logic: a null with no True (any) / no
    # False (all) makes the whole list's result null instead of false/true
    r_any_kleene = select(df, alias(Lists.any(col("a"); ignore_nulls = false), "any"))
    @test isequal(collect(r_any_kleene[:any]), [true, false, true, true, false, missing, false])

    r_all_kleene = select(df, alias(Lists.all(col("a"); ignore_nulls = false), "all"))
    @test isequal(collect(r_all_kleene[:all]), [true, false, true, false, false, missing, true])
end

@testset "Lists.count_matches" begin
    df = DataFrame((; a = [[1, 2, 1, 3, 1]]))
    r = select(df, alias(Lists.count_matches(col("a"), 1), "c"))
    r_curried = select(df, alias(col("a") |> Lists.count_matches(1), "c"))
    @test collect(r_curried[:c]) == collect(r[:c])
end

@testset "Lists.union / set_difference / set_intersection / set_symmetric_difference" begin
    df = DataFrame((; a = [[1, 2, 3]], b = [[2, 3, 4]]))
    r_union = select(df, alias(Lists.union(col("a"), col("b")), "u"))

    # curried form
    r_union_curried = select(df, alias(col("a") |> Lists.union(col("b")), "u"))
    @test sort(collect(only(r_union_curried[:u]))) == sort(collect(only(r_union[:u])))
end

@testset "nested list Series honours its own declared eltype" begin
    # `Series{T} <: AbstractVector{T}` promises `s[i]::T`. For a List-of-List column the
    # per-element path returned a narrower Vector type than `parse_format` declared, and Julia's
    # Vector is invariant -- so neither `s[1] isa eltype(s)` nor
    # `eltype(collect(s)) <: eltype(s)` held.
    s = DataFrame((; x = [[[1, 2]], [[3]], [[4, 5]]]))[:x]
    @test s[1] isa eltype(s)
    @test eltype(collect(s)) <: eltype(s)
    @test collect(s) == [[[1, 2]], [[3]], [[4, 5]]]

    # With an actual null in the inner list, so the declared MaybeMissing is not merely academic.
    s2 = DataFrame((; x = [Union{Vector{Int}, Missing}[[1, 2], missing], Union{Vector{Int}, Missing}[[3]]]))[:x]
    @test s2[1] isa eltype(s2)
    @test eltype(collect(s2)) <: eltype(s2)

    # A single-level list column already satisfied this; it must keep doing so.
    s3 = DataFrame((; x = [["a"], ["b"]]))[:x]
    @test s3[1] isa eltype(s3)
    @test eltype(collect(s3)) <: eltype(s3)
end

@testset "contains and is_in look into the right lists, wherever these begin" begin
    # polars 0.55 looked at the wrong elements of lists that don't begin at the start of their buffer.
    n = 40
    word(i) = i % 9 == 0 ? missing : "w$(i % 5)"
    l = [i % 11 == 0 ? missing : [word(i * j) for j in 1:(i % 4)] for i in 1:n]
    k = [word(i + 1) for i in 1:n]
    df = DataFrame((; i = 1:n, l, k))
    as_ints(e) = cast(Strings.strip_prefix(e, "w"), Int64)
    ints = select(df, col("i"), alias(Lists.apply(col("l"), as_ints(element())), "l"), as_ints(col("k")))
    odd = col("i") % 2 == 1
    for (kind, df) in (("strings", df), ("integers", ints)),
            (part, f) in (
                ("filter", filter(df, odd)), ("slice", slice(df, 7, 20)), ("tail", tail(df, 3)),
                ("chunks", concat([filter(df, odd), slice(df, 11, 9)])),
            ),
            engine in (:in_memory, :streaming)

        @testset "$kind, $part, $engine" begin
            r = collect(
                select(
                    lazy(f), col("i"), alias(Lists.contains(col("l"), col("k")), "contains"),
                    alias(is_in(col("k"), col("l")), "is_in"),
                    alias(Lists.contains(col("l"), Base.first(col("k"))), "first")
                ); engine
            )
            rows = collect(r[:i])
            found(k, i) = l[i] === missing ? missing : any(isequal(k), l[i])
            @test isequal(collect(r[:contains]), [found(k[i], i) for i in rows])
            @test isequal(collect(r[:first]), [found(k[rows[1]], i) for i in rows])
            there = [i for i in rows if k[i] !== missing]
            @test isequal(collect(r[:is_in])[k[rows] .!== missing], [found(k[i], i) for i in there])
        end
    end
end

@testset "a part of a List or Struct column reads only its own rows" begin
    n = 1000
    rows = Any[
        [collect(1:(i % 4)) for i in 1:n], [i % 5 == 0 ? missing : collect(1:(i % 4)) for i in 1:n],
        [(a = i, b = i % 3 == 0 ? missing : string(i)) for i in 1:n], [i % 5 == 0 ? missing : (a = i,) for i in 1:n],
        [[(a = i, b = [string(i), "é"])] for i in 1:n], [(l = [i, missing], s = (t = [[i]],)) for i in 1:n],
    ]
    for values in rows
        s = DataFrame((; s = [values; missing]))["s"]
        whole = collect(s)
        for part in (1:0, 1:1, 4:6, 7:7, 500:900, 995:1001, 1001:1001)
            @test isequal(collect(s[part]), whole[part])
            @test isequal(collect(s[part][1:min(2, end)]), whole[part][1:min(2, end)])
        end
    end
    # not the rows before it, nor after it
    s = DataFrame((; s = [collect(1:1000) for _ in 1:2000]))["s"]
    collect(s[5:6])
    @test @allocated(collect(s[1500:1501])) < 10^6
end


# py-polars: operations/namespaces/list/test_list.py::test_list_arr_get, ::test_list_arr_get_null_on_oob
@testset "Lists.get/first/last: out of bounds with and without null_on_oob" begin
    a = DataFrame((; a = [[1, 2, 3], [4, 5], [6, 7, 8, 9]]))
    for oob in (false, true)
        @test values_of(a, Lists.get(col("a"), 0; null_on_oob = oob)) == [1, 4, 6]
        @test values_of(a, Lists.get(col("a"), -1; null_on_oob = oob)) == [3, 5, 9]
        @test isequal(values_of(a, Lists.get(col("a"), lit(missing); null_on_oob = oob)), [missing, missing, missing])
    end
    @test values_of(a, Lists.first(col("a"))) == [1, 4, 6]
    @test values_of(a, Lists.first(lit([[1, 2, 3], [4, 5], [6, 7, 8, 9]]))) == [1, 4, 6]
    @test values_of(a, Lists.last(col("a"))) == [3, 5, 9]
    @test values_of(a, Lists.last(lit([[1, 2, 3], [4, 5], [6, 7, 8, 9]]))) == [3, 5, 9]
    @test eltype(values_of(a, Lists.get(col("a"), lit(missing)))) == Union{Missing, Int64}
    @test isequal(values_of(a, Lists.get(col("a"), 3; null_on_oob = true)), [missing, missing, 9])
    @test isequal(values_of(a, Lists.get(col("a"), -3; null_on_oob = true)), [1, missing, 7])
    @test_throws PolarsError select(a, Lists.get(col("a"), 3))
    @test_throws PolarsError select(a, Lists.get(col("a"), -3))
    # py's list.item()
    @test values_of(DataFrame((; a = [[1], [4], [6]])), Lists.agg(col("a"), Polars.item(element()))) == [1, 4, 6]

    b = DataFrame((; a = [[1], [2], [3], [4, 5, 6], [7, 8, 9], [missing, 11]]))
    @test_throws PolarsError select(b, [alias(Lists.get(col("a"), i), "get_$i") for i in 0:3]...)
    r = select(b, [alias(Lists.get(col("a"), i; null_on_oob = true), "get_$i") for i in 0:3]...)
    @test isequal(collect(r["get_0"]), [1, 2, 3, 4, 7, missing])
    @test isequal(collect(r["get_1"]), [missing, missing, missing, 5, 8, 11])
    @test isequal(collect(r["get_2"]), [missing, missing, missing, 6, 9, missing])
    @test isequal(collect(r["get_3"]), fill(missing, 6))
end

# py-polars: operations/namespaces/list/test_list.py::test_list_categorical_get, ::test_list_get_logical_types
# py-polars: operations/namespaces/list/test_list.py::test_list_get_logical_type, ::test_list_arr_get_8810
# py-polars: operations/namespaces/list/test_list.py::test_list_get_with_null
@testset "Lists.get on logical dtypes and null lists" begin
    cats = select(
        DataFrame((; actions = Union{Missing, Vector{Union{Missing, String}}}[["a", "b"], ["c"], [missing], missing])),
        Lists.apply(col("actions"), cast_categorical(element())),
    )
    r = select(cats, Lists.get(col("actions"), 0; null_on_oob = true))
    @test isequal(collect(r["actions"]), ["a", "c", missing, missing])
    @test size(select(r, Selectors.categorical())) == (4, 1)

    df = DataFrame(
        (;
            date_col = [[Date(2023, 2, 1), Date(2023, 2, 2)]],
            datetime_col = [[DateTime(2023, 2, 1), DateTime(2023, 2, 2)]],
        )
    )
    r = select(df, suffix(Lists.get(col("*"), 1), "_element_1"))
    @test collect(r["date_col_element_1"]) == [Date(2023, 2, 2)]
    @test collect(r["datetime_col_element_1"]) == [DateTime(2023, 2, 2)]

    dates = DataFrame((; a = [[Date(1999, 1, 1), Date(2000, 1, 1)], [Date(2001, 10, 1), missing]]))
    @test values_of(dates, Lists.get(col("a"), 0)) == [Date(1999, 1, 1), Date(2001, 10, 1)]
    @test values_of(dates, Lists.get(col("a"), lit([1, -2]))) == [Date(2000, 1, 1), Date(2001, 10, 1)]

    null_list = DataFrame((; a = Union{Missing, Vector{Int}}[missing]))
    @test isequal(values_of(null_list, Lists.get(col("a"), 0; null_on_oob = true)), [missing])

    # the two layouts of a null list: built by when/then, and built from data
    df = DataFrame((; a = [missing, [1, 2]], b = [false, true]))
    for list in (when(col("b"), implode(lit([1, 2])), lit(missing)), col("a"))
        @test isequal(values_of(df, Lists.get(list, 0; null_on_oob = true)), [missing, 1])
    end
end

# py-polars: operations/namespaces/list/test_list.py::test_list_gather_wrong_indices_list_type, ::test_list_gather
@testset "Lists.gather: index dtypes, negative and out of bounds indices" begin
    a = DataFrame((; a = [[1, 2, 3], [4, 5], [6, 7, 8, 9]], i = [[0, 1], [0], [0, 3]]))
    for T in (Int8, UInt64)
        # cast on the list's values: a Julia `Vector{UInt8}` would be a Binary value, not a list
        idx = Lists.apply(col("i"), cast(element(), T))
        @test isequal(values_of(a, Lists.gather(col("a"), idx)), [[1, 2], [4], [6, 9]])
    end
    bad = DataFrame((; index = [["2"], ["2"], ["2"]], lists = [[3, 4, 5], [4, 5, 6], [7, 8, 9, 4]]))
    @test_throws PolarsError select(bad, Lists.gather(col("lists"), col("index")))

    s = DataFrame((; a = [[1, 2, 3], [4, 5], [6, 7, 8]], i = [[-1, 1], [-1, 1], [-1, -2]]))
    @test isequal(values_of(s, Lists.gather(col("a"), lit(0))), [[1], [4], [6]])
    @test isequal(values_of(s, Lists.gather(col("a"), implode(lit([0, 1])))), [[1, 2], [4, 5], [6, 7]])
    @test isequal(values_of(s, Lists.gather(col("a"), implode(lit([-1, 1])))), [[3, 2], [5, 5], [8, 7]])
    @test isequal(values_of(s, Lists.gather(col("a"), col("i"))), [[3, 2], [5, 5], [8, 7]])
    @test_throws PolarsError select(s, Lists.gather(col("a"), implode(lit([1, 2]))))
    @test isequal(values_of(s, Lists.gather(col("a"), 0)), [[1], [4], [6]])
    @test isequal(values_of(s, Lists.gather(col("a"), [0, 1])), [[1, 2], [4, 5], [6, 7]])
    @test_throws PolarsError select(s, Lists.gather(col("a"), [1, 2]))
    @test isequal(
        values_of(s, Lists.gather(col("a"), [1, 2, missing]; null_on_oob = true)),
        [[2, 3, missing], [5, missing, missing], [7, 8, missing]],
    )
end

# py-polars: operations/namespaces/list/test_list.py::test_contains, ::test_list_contains_invalid_datatype
# py-polars: operations/namespaces/list/test_list.py::test_list_contains
# py-polars: operations/namespaces/list/test_list.py::test_arr_contains_categorical
@testset "Lists.contains: nulls, categorical, wrong dtype" begin
    a = DataFrame((; a = [[1, 2, 3], [2, 5], [6, 7, 8, 9]]))
    @test values_of(a, Lists.contains(col("a"), 2)) == [true, true, false]
    @test values_of(a, Lists.contains(lit([[1, 2, 3], [2, 5], [6, 7, 8, 9]]), 2)) == [true, true, false]

    arr = select(DataFrame((; a = [Int8[1, 2], Int8[3, 4]])), Lists.to_array(col("a"), 2))
    @test_throws PolarsError select(arr, Lists.contains(col("a"), 2))

    s = DataFrame((; a = [[1, 2, missing], [missing], missing]))
    for (item, nulls_equal, expected) in (
            (missing, false, [missing, missing, missing]), (missing, true, [true, true, missing]),
            (1, false, [true, false, missing]), (1, true, [true, false, missing]),
        )
        out = values_of(s, Lists.contains(col("a"), item; nulls_equal))
        @test isequal(out, expected)
        @test eltype(out) == Union{Missing, Bool}
    end

    df = DataFrame((; str = ["A", "B", "A", "B", "C"], group = [1, 1, 2, 1, 2]))
    groups = agg(group_by(with_columns(lazy(df), cast_categorical(col("str"))), "group"), alias(col("str"), "str_list"))
    r = collect(filter(groups, Lists.contains(col("str_list"), "C")))
    @test collect(r["group"]) == [2]
    @test isequal(collect(r["str_list"]), [["A", "C"]])
end

# py-polars: operations/namespaces/list/test_list.py::test_list_count_match_boolean_nulls_9141
# py-polars: operations/namespaces/list/test_list.py::test_list_count_matches_boolean_nulls_9141
@testset "Lists.count_matches of booleans" begin
    b = DataFrame((; a = [[true, missing, false]]))
    @test values_of(b, Lists.count_matches(col("a"), true)) == [1]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_arr_empty, ::test_list_argminmax
# py-polars: operations/namespaces/list/test_list.py::test_utf8_empty_series_arg_min_max_10703
# py-polars: operations/namespaces/list/test_list.py::test_list_amortized_apply_explode_5812
# py-polars: operations/namespaces/list/test_list.py::test_list_lengths
@testset "Lists reductions on empty, null and string lists" begin
    s = DataFrame((; a = [[1, 2], [3, 2, 1]]))
    @test values_of(s, Lists.arg_min(col("a"))) == [0, 2]
    @test values_of(s, Lists.arg_max(col("a"))) == [1, 0]
    @test eltype(values_of(s, Lists.arg_min(col("a")))) == UInt32

    strs = DataFrame((; list = [["a"], String[]]))
    @test isequal(values_of(strs, Lists.arg_min(col("list"))), [0, missing])
    @test isequal(values_of(strs, Lists.arg_max(col("list"))), [0, missing])

    n = DataFrame((; a = Union{Missing, Vector{Int}}[missing, [1, 3], [0, -3], [1, 2, 2]]))
    @test isequal(values_of(n, Lists.sum(col("a"))), [missing, 4, -3, 5])
    @test isequal(values_of(n, Lists.min(col("a"))), [missing, 1, -3, 1])
    @test isequal(values_of(n, Lists.max(col("a"))), [missing, 3, 0, 2])
    @test isequal(values_of(n, Lists.arg_min(col("a"))), [missing, 0, 1, 0])
    @test isequal(values_of(n, Lists.arg_max(col("a"))), [missing, 1, 0, 1])

    t = DataFrame((; a = [[1, 2], [1, 2, 3]]))
    @test values_of(t, Lists.sum(col("a"))) == [3, 6]
    @test values_of(t, Lists.mean(col("a"))) == [1.5, 2.0]
    @test values_of(t, Lists.max(col("a"))) == [2, 3]
    @test values_of(t, Lists.min(col("a"))) == [1, 1]
    @test values_of(t, Lists.lengths(col("a"))) == [2, 3]
    @test eltype(values_of(t, Lists.lengths(col("a")))) == UInt32
    @test values_of(DataFrame((; a = [[1, 2, missing], [5]])), Lists.lengths(col("a"))) == [3, 1]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_shift
@testset "Lists.shift by a number and by a column" begin
    s = DataFrame((; a = [[1, 2], [3, 2, 1]]))
    @test isequal(values_of(s, Lists.shift(col("a"), 1)), [[missing, 1], [missing, 3, 2]])
    df = DataFrame(
        (;
            values = [[1, 2, missing], [1, 2, 3], [missing, 1, 2], [missing, missing, missing], [1, 2]],
            by = [1, -2, 3, 2, missing],
        )
    )
    @test isequal(
        values_of(df, Lists.shift(col("values"), col("by"))),
        [[missing, 1, 2], [3, missing, missing], fill(missing, 3), fill(missing, 3), missing],
    )
end

# py-polars: operations/namespaces/list/test_list.py::test_list_drop_nulls_eager, ::test_list_drop_nulls_lazy
@testset "Lists.drop_nulls of null, empty and null-holding lists" begin
    s = DataFrame((; values = [[1, missing, 2, missing], [missing, missing], [1, 2], missing]))
    @test isequal(values_of(s, Lists.drop_nulls(col("values"))), [[1, 2], Int[], [1, 2], missing])
    d = DataFrame((; values = [[missing, 1, missing, 2], [missing], [3, 4]]))
    @test isequal(values_of(d, Lists.drop_nulls(col("values"))), [[1, 2], Int[], [3, 4]])
end

# py-polars: operations/namespaces/list/test_list.py::test_slice, ::test_list_slice, ::test_list_slice_5866
# py-polars: operations/namespaces/list/test_list.py::test_list_tail_underflow_9087
# py-polars: operations/namespaces/list/test_list.py::test_list_slice_broadcast_27480
@testset "Lists.head/tail/slice bounds and broadcasting" begin
    s = DataFrame((; a = [[1, 2, 3, 4], [10, 2, 1]]))
    for (e, expected) in (
            (Lists.head(col("a"), 2), [[1, 2], [10, 2]]),
            (Lists.tail(col("a"), 2), [[3, 4], [2, 1]]),
            (Lists.tail(col("a"), 200), [[1, 2, 3, 4], [10, 2, 1]]),
            (Lists.head(col("a"), 200), [[1, 2, 3, 4], [10, 2, 1]]),
            (Lists.slice(col("a"), 1, 2), [[2, 3], [2, 1]]),
            (Lists.slice(col("a"), -5, 2), [[1], Int[]]),
            (Lists.slice(col("a"), 1, missing), [[2, 3, 4], [2, 1]]),
        )
        @test isequal(values_of(s, e), expected)
    end
    strs = DataFrame((; a = [["a", "b", "c"]]))
    @test values_of(strs, Lists.tail(col("a"), lit(UInt32(1)))) == [["c"]]

    one = DataFrame((; z = [0]))
    three = DataFrame((; a = fill([0, 1, 2], 3)))
    for (offset, len, expected) in (
            (0, lit([1, 2, 3]), [[0], [0, 1], [0, 1, 2]]),
            (lit([0, 1, 2]), 2, [[0, 1], [1, 2], [2]]),
            (lit([0, 1, 2]), lit([3, 2, 1]), [[0, 1, 2], [1, 2], [2]]),
        )
        @test isequal(values_of(one, Lists.slice(lit([[0, 1, 2]]), offset, len)), expected)
        @test isequal(values_of(three, Lists.slice(col("a"), offset, len)), expected)
    end

    z = DataFrame((; a = [["a"], ["eb", "d"]]))
    # a Julia vector is a column of per-row values here; py-polars rejects it
    @test isequal(values_of(z, Lists.slice(col("a"), 0, [0, 0])), [String[], String[]])
    @test isequal(values_of(z, Lists.slice(col("a"), [0, 0], 1)), [["a"], ["eb"]])
end

# py-polars: operations/namespaces/list/test_list.py::test_list_unique, ::test_list_unique2
# py-polars: operations/namespaces/list/test_unique.py::test_list_unique_boolean_22753
@testset "Lists.unique / unique_stable" begin
    u = DataFrame((; a = [[1, 1, 2, 2, 3], [3, 3, 3, 2, 1, 2]]))
    @test isequal(values_of(u, Lists.unique_stable(col("a"))), [[1, 2, 3], [3, 2, 1]])
    u = DataFrame((; a = [[2, 1], [1, 2, 2]]))
    @test isequal(sort.(values_of(u, Lists.unique(col("a")))), [[1, 2], [1, 2]])

    N = missing
    b = DataFrame(
        (;
            a = Vector{Union{Missing, Bool}}[
                [], [N], [N, N], [N, N, N], [N, N, N, false], [N, N, N, false, N], [N, N, N, false, N],
                [N, N, N, false, N, N, N], [N, N, N, false, N, N, N], [N, N, N, false, N, N, N, true, true],
            ],
        )
    )
    expected = [
        Bool[], [N], [N], [N], [N, false], [N, false], [N, false], [N, false], [N, false], [N, false, true],
    ]
    @test isequal(values_of(b, Lists.sort(Lists.unique(col("a")))), expected)
end

# py-polars: operations/namespaces/list/test_list.py::test_list_to_struct, ::test_list_to_struct_all_null_12119
@testset "Lists.to_struct with named fields" begin
    df = DataFrame((; n = [[0, 1, 2], [0, 1]]))
    @test isequal(
        values_of(df, Lists.to_struct(col("n"), ["one", "two", "three"])),
        [(one = 0, two = 1, three = 2), (one = 0, two = 1, three = missing)],
    )

    null = DataFrame((; n = Union{Missing, Vector{Int}}[missing]))
    @test isequal(values_of(null, Lists.to_struct(col("n"), ["a", "b", "c"])), [(a = missing, b = missing, c = missing)])
end

# py-polars: operations/namespaces/list/test_list.py::test_list_gather_every, ::test_gather_every_nzero_22027
@testset "Lists.gather_every with per-row n and offset" begin
    df = DataFrame(
        (;
            lst = [[1, 2, 3], Int[], [4, 5], missing, [6, 7, 8], [9, 10, 11, 12]],
            n = [2, 2, 1, 3, missing, 2],
            offset = [missing, 1, 0, 1, 2, 2],
        )
    )
    for (e, expected) in (
            (Lists.gather_every(col("lst"), col("n"); offset = 0), [[1, 3], Int[], [4, 5], missing, missing, [9, 11]]),
            (Lists.gather_every(col("lst"), 2; offset = col("offset")), [missing, Int[], [4], missing, [8], [11]]),
            (Lists.gather_every(col("lst"), col("n"); offset = col("offset")), [missing, Int[], [4, 5], missing, missing, [11]]),
            (Lists.gather_every(col("lst"), 2; offset = 0), [[1, 3], Int[], [4], missing, [6, 8], [9, 11]]),
        )
        @test isequal(values_of(df, e), expected)
    end
    z = DataFrame((; a = [["a"], ["eb", "d"]], n = [0, 0]))
    @test_throws PolarsError select(z, Lists.gather_every(col("a"), col("n")))
end

# py-polars: operations/namespaces/list/test_list.py::test_list_sample, ::test_list_sample_n_unequal_lengths_22018
# py-polars: operations/namespaces/list/test_list.py::test_list_sample_fraction_unequal_lengths_22018
# py-polars: operations/namespaces/list/test_list.py::test_list_sample_n_self_broadcast
# py-polars: operations/namespaces/list/test_list.py::test_list_sample_fraction_self_broadcast
# py-polars: operations/namespaces/list/test_list.py::test_list_sample_fraction_out_of_range_22024
# py-polars: operations/namespaces/list/test_list.py::test_list_sample_fraction_boundary_values_22024
# py-polars: operations/namespaces/list/test_list.py::test_list_sample_fraction_with_replacement_27344
# py-polars: operations/namespaces/list/test_list.py::test_list_sample_reworked_shuffle_23557
@testset "Lists.sample_n / sample_fraction: per-row sizes, errors and seeds" begin
    s = DataFrame((; values = [[1, 2, 3, missing], [missing, missing], [1, 2], missing], n = [2, 1, 1, 1], f = [0.5, 0.5, 1.0, 0.3]))
    @test isequal(
        values_of(s, Lists.sample_n(col("values"), col("n"); shuffle = false, seed = 1)),
        [[3, missing], [missing], [2], missing],
    )
    @test isequal(
        values_of(s, Lists.sample_fraction(col("values"), col("f"); shuffle = false, seed = 1)),
        [[3, missing], [missing], [1, 2], missing],
    )
    d = DataFrame((; values = [[1, 2, 3, missing], [missing, missing], [3, 4]], n = [2, 1, 2], f = [0.5, 0.5, 1.0]))
    for e in (
            Lists.sample_n(col("values"), col("n"); shuffle = false, seed = 1),
            Lists.sample_fraction(col("values"), col("f"); shuffle = false, seed = 1),
        )
        @test isequal(values_of(d, e), [[3, missing], [missing], [3, 4]])
    end

    four = DataFrame((; a = [[1, 2, 3, 4]]))
    @test length.(values_of(four, Lists.sample_n(col("a"), lit([1, 2, 3]); seed = 0))) == [1, 2, 3]
    @test length.(values_of(four, Lists.sample_fraction(col("a"), lit([0.25, 0.5, 1.0]); seed = 0))) == [1, 2, 4]
    @test values_of(four, Lists.sample_n(col("a"), 2; shuffle = false, seed = 0)) == [[1, 2]]
    for shuffle in (false, true)
        out = only(values_of(four, Lists.sample_n(col("a"), 2; shuffle, seed = 0)))
        @test length(out) == 2 && allunique(out) && issubset(out, 1:4)
    end

    for twice in (Lists.sample_n, Lists.sample_fraction)
        @test values_of(DataFrame((; x = [[1]])), twice(col("x"), 2; with_replacement = true)) == [[1, 1]]
    end
    twenty = DataFrame((; x = [collect(1:20)]))
    for (sample, n) in ((Lists.sample_n, 20), (Lists.sample_fraction, 1.0))
        @test only(values_of(twenty, sample(col("x"), n; seed = 0))) == 1:20
        shuffled = only(values_of(twenty, sample(col("x"), n; shuffle = true, seed = 0)))
        @test shuffled != 1:20 && sort(shuffled) == 1:20
    end
end

# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_oob, ::test_list_set_operations
@testset "Lists set operations: empty literal, ints, strings" begin
    a = DataFrame((; a = [[42], [23]]))
    @test isequal(values_of(a, Lists.set_intersection(col("a"), implode(lit(Int64[])))), [Int[], Int[]])

    lists = (; a = [[1, 2, 3], [1, 1, 1], [4]], b = [[4, 2, 1], [2, 1, 12], [4]])
    df = DataFrame(lists)
    @test isequal(values_of(df, Lists.union(col("a"), col("b"))), [[1, 2, 3, 4], [1, 2, 12], [4]])
    @test isequal(values_of(df, Lists.set_intersection(col("a"), col("b"))), [[1, 2], [1], [4]])
    @test isequal(values_of(df, Lists.set_difference(col("a"), col("b"))), [[3], Int[], Int[]])
    @test isequal(values_of(df, Lists.set_difference(col("b"), col("a"))), [[4], [2, 12], Int[]])

    e = DataFrame((; a = [["a"], String[]], b = [String[], ["a"]]))
    joined = filter(crossjoin(e, DataFrame((; c = [true]))), col("c"))
    @test isequal(values_of(joined, Lists.set_intersection(col("a"), col("b"))), [String[], String[]])
    @test isequal(values_of(joined, Lists.set_symmetric_difference(col("a"), col("b"))), [["a"], ["a"]])
end

# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_operations_binary
@testset "Lists set operations on binary lists" begin
    bytes(xs...) = [Base.CodeUnits(String(x)) for x in xs]
    raw(rows...) = [[Vector{UInt8}(codeunits(x)) for x in row] for row in rows]
    b = DataFrame(
        (;
            a = [bytes("1", "2", "3"), bytes("1", "1", "1"), bytes("4")],
            b = [bytes("4", "2", "1"), bytes("2", "1", "12"), bytes("4")],
        )
    )
    @test isequal(values_of(b, Lists.union(col("a"), col("b"))), raw(["1", "2", "3", "4"], ["1", "2", "12"], ["4"]))
    @test isequal(values_of(b, Lists.set_intersection(col("a"), col("b"))), raw(["1", "2"], ["1"], ["4"]))
    @test isequal(values_of(b, Lists.set_difference(col("a"), col("b"))), raw(["3"], String[], String[]))
    @test isequal(values_of(b, Lists.set_difference(col("b"), col("a"))), raw(["4"], ["2", "12"], String[]))
end

# py-polars docs: Expr.list.var
@testset "Lists.var: values, null and empty lists, not a list" begin
    var_of(a) = collect(select(DataFrame((; a)), Lists.var(col("a")))["a"])
    @test var_of([[-1, 0, 1], [1, 10]]) ≈ [1.0, 40.5]
    @test all(ismissing, var_of([missing, Int[], [3]]))
    @test isempty(var_of(Vector{Int}[]))
    @test_throws PolarsError select(DataFrame((; a = [1, 2])), Lists.var(col("a")))
end

# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_operations_broadcast
@testset "set operations with a vector" begin
    df = DataFrame((; l = [[1, 2], [3], [2]]))
    values(e) = sort.(collect(select(df, alias(e, "r"))["r"]))
    @test values(Lists.set_intersection(col("l"), [1, 2])) == [[1, 2], [], [2]]
    @test values(col("l") |> Lists.set_difference([1, 3])) == [[2], [], [2]]
    @test values(Lists.union(col("l"), Set([3]))) == [[1, 2, 3], [3], [2, 3]]
    @test values(col("l") |> Lists.set_symmetric_difference([2])) == [[1], [2, 3], []]
end

@testset "Lists.filter / Lists.item" begin
    df = DataFrame((; l = [[1, 2, 3], Int[], missing, [4], [missing]], k = 1:5))
    values(expr; df = df) = [l isa AbstractVector ? collect(l) : l for l in select(df, expr)[1]]
    @test isequal(values(Lists.filter(col("l"), element() > 1)), [[2, 3], Int[], missing, [4], Int[]])
    @test isequal(values(col("l") |> Lists.filter(is_null(element()))), [Int[], Int[], missing, Int[], [missing]])

    @test isequal(values(Lists.item(col("l")); df = df[4:5, :]), [4, missing])
    @test isequal(values(col("l") |> Lists.item(; allow_empty = true); df = df[2:5, :]), [missing, missing, 4, missing])
    @test_throws PolarsError select(df[2:2, :], Lists.item(col("l")))
    @test_throws PolarsError select(df, Lists.item(col("l"); allow_empty = true))
end

@testset "set operations keep the type of the list" begin
    df = DataFrame((; u = [UInt64[9007199254740993]], s = [Int8[1, 2]], a = [["x"]], b = [["y"]], i = [[1, 2, missing]]))
    for f in (Lists.union, Lists.set_difference, Lists.set_intersection, Lists.set_symmetric_difference)
        out = select(df, f(col("u"), [1]), f(col("s"), [1]))
        @test eltype(eltype(out["u"])) == Union{Missing, UInt64} && eltype(eltype(out["s"])) == Union{Missing, Int8}
    end
    @test values_of(df, col("u") |> Lists.union([1]) |> Lists.sort) == [UInt64[1, 9007199254740993]]
    @test values_of(df, col("s") |> Lists.set_difference([1])) == [[2]]
    @test isequal(values_of(df, col("i") |> Lists.set_intersection([2, missing, 5])), [[2, missing]])
    sizes = select(DataFrame((; l = [["S"], ["L", "S"]])), cast(col("l"), Vector{String}) |> Lists.apply(element() |> cast_enum(["S", "L"])))
    out = select(sizes, col("l") |> Lists.set_difference(["S"]))
    @test first_dtype(out) == first_dtype(sizes) && collect(out["l"]) == [[], ["L"]]
    # a name is a column, as in Python
    @test values_of(df, Lists.union(col("a"), "b")) == values_of(df, col("a") |> Lists.union("b")) == [["x", "y"]]
    @test values_of(df, Lists.set_intersection(col("a"), "b")) == [[]]
    @test values_of(df, col("a") |> Lists.set_symmetric_difference(:b)) == [["x", "y"]]
end
