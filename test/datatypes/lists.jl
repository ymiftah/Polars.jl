@testset "Lists namespace" begin
    # a List column as the result of a query
    base = DataFrame((; g = ["a", "a", "a", "b", "b"], v = [1, 2, 3, 4, 5]))
    lst = group_by(lazy(base), "g") |> x -> agg(x, implode(col("v"))) |> collect

    r = select(
        lst, col("g"), Lists.max(col("v")) |> alias("max"),
        Lists.min(col("v")) |> alias("min"),
        Lists.sum(col("v")) |> alias("sum"),
        Lists.mean(col("v")) |> alias("mean"),
        Lists.first(col("v")) |> alias("first"),
        Lists.last(col("v")) |> alias("last"),
        Lists.reverse(col("v")) |> alias("rev"),
        Lists.arg_max(col("v")) |> alias("arg_max"),
        Lists.arg_min(col("v")) |> alias("arg_min")
    )
    # group_by doesn't guarantee row order, so index results by group key (house convention)
    by_group(colname) = Dict(zip(r[:g], r[colname]))
    @test by_group(:max) == Dict("a" => 3, "b" => 5)
    @test by_group(:min) == Dict("a" => 1, "b" => 4)
    @test by_group(:sum) == Dict("a" => 6, "b" => 9)
    @test by_group(:mean) == Dict("a" => 2.0, "b" => 4.5)
    @test by_group(:first) == Dict("a" => 1, "b" => 4)
    @test by_group(:last) == Dict("a" => 3, "b" => 5)
    @test by_group(:arg_max) == Dict("a" => 2, "b" => 1)  # 0-based index of the max within each list
    @test by_group(:arg_min) == Dict("a" => 0, "b" => 0)

    rev_by_group = Dict(g => collect(rev) for (g, rev) in zip(r[:g], r[:rev]))
    @test rev_by_group == Dict("a" => [3, 2, 1], "b" => [5, 4])

    head_r = select(lst, col("g"), Lists.head(col("v"), lit(2)) |> alias("h"))
    head_by_group = Dict(g => collect(h) for (g, h) in zip(head_r[:g], head_r[:h]))
    @test head_by_group == Dict("a" => [1, 2], "b" => [4, 5])

    # unique / unique_stable
    base2 = DataFrame((; g = ["a", "a", "a", "a"], v = [1, 2, 2, 1]))
    lst2 = group_by(lazy(base2), "g") |> x -> agg(x, implode(col("v"))) |> collect
    r2 = select(lst2, Lists.unique(col("v")) |> alias("u"), Lists.unique_stable(col("v")) |> alias("us"))
    @test sort(collect(only(r2[:u]))) == [1, 2]
    @test collect(only(r2[:us])) == [1, 2]

    r3 = select(
        lst, col("g"),
        Lists.lengths(col("v")) |> alias("len"),
        Lists.get(col("v"), lit(0)) |> alias("get0"),
        Lists.get(col("v"), lit(99); null_on_oob = true) |> alias("get_oob"),
        Lists.contains(col("v"), lit(2)) |> alias("has2"),
    )
    by_group3(colname) = Dict(zip(r3[:g], r3[colname]))
    @test by_group3(:len) == Dict("a" => 3, "b" => 2)
    @test by_group3(:get0) == Dict("a" => 1, "b" => 4)
    @test all(ismissing, values(by_group3(:get_oob)))
    @test by_group3(:has2) == Dict("a" => true, "b" => false)

    # `get` errors (rather than returning null) on an out-of-bounds index by default.
    @test_throws Exception collect(select(lst, Lists.get(col("v"), lit(99))))
end

@testset "Lists namespace with nested nulls and empty lists" begin
    df = DataFrame(
        (;
            v = [[1, 2, 3], Int64[], [missing, 4, 5]],
        )
    )

    # Lists.head on empty list should return empty list
    r_head_empty = select(df, Lists.head(col("v"), lit(1)) |> alias("h"))
    @test collect(r_head_empty[:h][2]) == Int64[]

    # Lists.max/min on lists with nulls should handle correctly
    r_max = select(df, Lists.max(col("v")) |> alias("max"))
    max_vals = collect(r_max[:max])
    @test max_vals[1] == 3  # [1, 2, 3] -> 3
    @test ismissing(max_vals[2])  # [] -> missing
    @test max_vals[3] == 5  # [missing, 4, 5] -> 5

    # Lists.lengths on empty lists
    r_len = select(df, Lists.lengths(col("v")) |> alias("len"))
    @test r_len[:len] == [3, 0, 3]

    # Lists.get with null elements
    r_get = select(df, Lists.get(col("v"), lit(0); null_on_oob = true) |> alias("g0"))
    get_vals = collect(r_get[:g0])
    @test get_vals[1] == 1
    @test ismissing(get_vals[2])  # empty list -> null
    @test ismissing(get_vals[3])  # [missing, ...] at index 0 is missing
end

@testset "Lists.get: negative indices, null index, whole-row-null list (py-polars test_list_arr_get*)" begin
    df = DataFrame((; a = [[1, 2, 3], [4, 5], [6, 7, 8, 9]]))
    # negative index counts from the end, matching Python's list.get(-1)
    r_last = select(df, Lists.get(col("a"), lit(-1)) |> alias("last"))
    @test collect(r_last[:last]) == [3, 5, 9]
    r_neg3 = select(df, Lists.get(col("a"), lit(-3); null_on_oob = true) |> alias("n3"))
    @test isequal(collect(r_neg3[:n3]), [1, missing, 7])  # out-of-range negative -> null

    # a null index (not an out-of-bounds value index) propagates to a null result
    r_nullidx = select(df, Lists.get(col("a"), lit(missing)) |> alias("g"))
    @test isequal(collect(r_nullidx[:g]), [missing, missing, missing])

    # a whole-row-null list (the list itself is missing, not just an element within it)
    df2 = DataFrame((; a = Union{Missing, Vector{Int}}[missing, [1, 2]]))
    r2 = select(df2, Lists.get(col("a"), lit(0); null_on_oob = true) |> alias("g"))
    @test isequal(collect(r2[:g]), [missing, 1])
end

@testset "Lists.sum over Boolean lists (py-polars test_list_sum_and_dtypes)" begin
    df = DataFrame((; a = [[true], [true, true], [true, false, true], [true, true, true]]))
    r = select(df, Lists.sum(col("a")) |> alias("s"))
    @test collect(r[:s]) == [1, 2, 2, 3]
end

@testset "Lists.mean/min/max with a whole-row-null list, not just a null element within a list (py-polars test_list_mean, test_list_min_max_13978)" begin
    df_mean = DataFrame((; a = Union{Missing, Vector{Int}}[[1], [1, 2, 3], [1, 2, 3, 4], missing]))
    r_mean = select(df_mean, Lists.mean(col("a")) |> alias("m"))
    @test isequal(collect(r_mean[:m]), [1.0, 2.0, 2.5, missing])

    df_mm = DataFrame((; a = Union{Missing, Vector{Int}}[missing, [1, 2, 3]]))
    r_mm = select(df_mm, Lists.min(col("a")) |> alias("mn"), Lists.max(col("a")) |> alias("mx"))
    @test isequal(collect(r_mm[:mn]), [missing, 1])
    @test isequal(collect(r_mm[:mx]), [missing, 3])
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

@testset "Lists.slice (py-polars test_list_slice)" begin
    df = DataFrame((; lst = [[1, 2, 3, 4], [10, 2, 1]], offset = [1, 2], len = [3, 2]))

    r = select(df, alias(Lists.slice(col("lst"), col("offset"), col("len")), "s"))
    @test collect(r[:s]) == [[2, 3, 4], [1]]

    r_len1 = select(df, alias(Lists.slice(col("lst"), col("offset"), lit(1)), "s"))
    @test collect(r_len1[:s]) == [[2], [1]]

    r_negoff = select(df, alias(Lists.slice(col("lst"), lit(-2), col("len")), "s"))
    @test collect(r_negoff[:s]) == [[3, 4], [2, 1]]

    # null length extends to the end of the list
    r_toend = select(df, alias(Lists.slice(col("lst"), lit(1), lit(missing)), "s"))
    @test collect(r_toend[:s]) == [[2, 3, 4], [2, 1]]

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

@testset "Lists.to_struct: one field per list position (see plans/parity/gap_closure_scope.md Group C, batch-9-lists-structs.md)" begin
    df = DataFrame((; a = [[1, 2], [3, 4]]))
    r = select(df, alias(Lists.to_struct(col("a"), ["x", "y"]), "s"))
    vals = collect(r[:s])
    @test vals[1] == (x = 1, y = 2)
    @test vals[2] == (x = 3, y = 4)

    # a shorter list gets missing for the trailing fields, not an error
    df_short = DataFrame((; a = [[1], [3, 4]]))
    r_short = select(df_short, alias(Lists.to_struct(col("a"), ["x", "y"]), "s"))
    vals_short = collect(r_short[:s])
    @test vals_short[1].x == 1
    @test ismissing(vals_short[1].y)
    @test vals_short[2] == (x = 3, y = 4)
end

@testset "Lists.median / Lists.drop_nulls (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[1, 2, 3], [1, 2, 3, 4]]))
    r_med = select(df, alias(Lists.median(col("a")), "m"))
    @test collect(r_med[:m]) == [2.0, 2.5]

    df_dn = DataFrame((; a = [Union{Missing, Int}[1, missing, 2], Union{Missing, Int}[missing, missing]]))
    r_dn = select(df_dn, alias(Lists.drop_nulls(col("a")), "d"))
    @test collect(r_dn[:d]) == [[1, 2], []]
end

@testset "Lists.tail / Lists.shift (not exported -- collide with the top-level Polars.tail/shift; see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[1, 2, 3, 4], [10, 20]]))

    r_tail = select(df, alias(Lists.tail(col("a"), lit(2)), "t"))
    @test collect(r_tail[:t]) == [[3, 4], [10, 20]]
    r_tail_curried = select(df, alias(col("a") |> Lists.tail(2), "t"))
    @test collect(r_tail_curried[:t]) == collect(r_tail[:t])

    r_shift = select(df, alias(Lists.shift(col("a"), lit(1)), "s"))
    @test isequal(collect(r_shift[:s]), [[missing, 1, 2, 3], [missing, 10]])
    r_shift_curried = select(df, alias(col("a") |> Lists.shift(1), "s"))
    @test isequal(collect(r_shift_curried[:s]), collect(r_shift[:s]))
end

@testset "Lists.gather / Lists.gather_every (not exported -- collide with the top-level row-level gather/gather_every; see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[10, 20, 30, 40]]))

    # index must be a genuinely List-typed expression (implode(...)) to avoid triggering upstream's
    # `list.gather with a flat datatype is deprecated` warning -- see Lists.gather's docstring
    r_gather = select(df, alias(Lists.gather(col("a"), implode(lit([0, -1]))), "g"))
    @test collect(only(r_gather[:g])) == [10, 40]

    r_oob = select(df, alias(Lists.gather(col("a"), implode(lit([0, 99])); null_on_oob = true), "g"))
    @test isequal(collect(only(r_oob[:g])), [10, missing])

    r_ge = select(df, alias(Lists.gather_every(col("a"), 2), "g"))
    @test collect(only(r_ge[:g])) == [10, 30]

    r_ge_offset = select(df, alias(Lists.gather_every(col("a"), 2; offset = 1), "g"))
    @test collect(only(r_ge_offset[:g])) == [20, 40]
end

@testset "Lists.sample_n / Lists.sample_fraction: correct output length and seed-reproducibility (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [collect(1:10)]))

    r_sn = select(df, alias(Lists.sample_n(col("a"), 3; seed = 42), "s"))
    out_sn = collect(only(r_sn[:s]))
    @test length(out_sn) == 3
    @test all(in(1:10), out_sn)

    r_sf = select(df, alias(Lists.sample_fraction(col("a"), 0.5; seed = 42), "s"))
    out_sf = collect(only(r_sf[:s]))
    @test length(out_sf) == 5

    # same seed -> same sample
    r_sn2 = select(df, alias(Lists.sample_n(col("a"), 3; seed = 42), "s"))
    @test collect(only(r_sn2[:s])) == out_sn
end

@testset "Lists.count_matches (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[1, 2, 1, 3, 1]]))
    r = select(df, alias(Lists.count_matches(col("a"), 1), "c"))
    @test only(collect(r[:c])) == 3
    r_curried = select(df, alias(col("a") |> Lists.count_matches(1), "c"))
    @test collect(r_curried[:c]) == collect(r[:c])
end

@testset "Lists.union / set_difference / set_intersection / set_symmetric_difference (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[1, 2, 3]], b = [[2, 3, 4]]))

    r_union = select(df, alias(Lists.union(col("a"), col("b")), "u"))
    @test sort(collect(only(r_union[:u]))) == [1, 2, 3, 4]

    r_diff = select(df, alias(Lists.set_difference(col("a"), col("b")), "d"))
    @test sort(collect(only(r_diff[:d]))) == [1]

    r_inter = select(df, alias(Lists.set_intersection(col("a"), col("b")), "i"))
    @test sort(collect(only(r_inter[:i]))) == [2, 3]

    r_symdiff = select(df, alias(Lists.set_symmetric_difference(col("a"), col("b")), "sd"))
    @test sort(collect(only(r_symdiff[:sd]))) == [1, 4]

    # curried form
    r_union_curried = select(df, alias(col("a") |> Lists.union(col("b")), "u"))
    @test sort(collect(only(r_union_curried[:u]))) == sort(collect(only(r_union[:u])))
end

@testset "Lists.std / Lists.var (not exported -- collide with top-level Polars.std/var; see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[1.0, 2.0, 3.0, 4.0]]))
    r_std = select(df, alias(Lists.std(col("a")), "s"))
    r_var = select(df, alias(Lists.var(col("a")), "v"))
    @test only(collect(r_std[:s])) ≈ 1.2909944487358056
    @test only(collect(r_var[:v])) ≈ 1.6666666666666667
end

@testset "Lists.apply / Lists.agg: per-row evaluation over element() (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[3, 1, 2, 1], [5, 4]]))

    # apply stays list-shaped even though `unique` reduces duplicates within each row
    r_apply = select(df, alias(Lists.apply(col("a"), unique(element())), "u"))
    @test sort.(collect.(collect(r_apply[:u]))) == [[1, 2, 3], [4, 5]]

    # agg unwraps a scalar-reducing evaluation to a bare value per row, unlike apply
    r_agg = select(df, alias(Lists.agg(col("a"), Polars.sum(element())), "s"))
    @test collect(r_agg[:s]) == [7, 9]
end

@testset "Lists.to_array: usable in a non-materializing pipeline despite the read-back gap (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = [[1, 2], [3, 4]]))
    lf = select(lazy(df), alias(Lists.to_array(col("a"), 2), "arr"))

    # collecting to a polars-side DataFrame and writing to parquet doesn't need Arrow
    # materialization into Julia, so both work fine
    dfr = collect(lf)
    @test size(dfr) == (2, 1)
    mktempdir() do dir
        path = joinpath(dir, "arr.parquet")
        write_parquet(path, dfr)
        @test filesize(path) > 0
    end

    # the schema has no Julia type for it, and reading it raises a clean error, not a process abort
    @test collect_schema(lf).types == (Any,)
    @test_throws ErrorException dfr[:arr]
end

@testset "Lists.unique on Boolean lists collapses repeated nulls to one (py-polars test_list_unique_boolean_22753)" begin
    df = DataFrame(
        (;
            a = [
                Union{Missing, Bool}[],
                Union{Missing, Bool}[missing],
                Union{Missing, Bool}[missing, missing],
                Union{Missing, Bool}[missing, missing, missing, false],
                Union{Missing, Bool}[
                    missing, missing, missing, false, missing, missing, missing, true, true,
                ],
            ],
        )
    )
    r = select(df, Lists.unique(col("a")) |> alias("u"))
    # unique's own element order isn't guaranteed (docstring), so compare as sets per row
    rows = [Set(collect(row)) for row in collect(r[:u])]
    @test rows == [
        Set{Union{Missing, Bool}}(), Set([missing]), Set([missing]), Set([missing, false]),
        Set([missing, false, true]),
    ]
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

@testset "Arithmetic on List and Array columns" begin
    df = DataFrame((; a = [[1, 2], [3], missing], b = [[10, 20], [30], [40]], n = [1, 2, 3]))
    vals(e) = collect(select(df, alias(e, "r"))[1])
    @test isequal(vals(col("a") + col("b")), [[11, 22], [33], missing])
    @test isequal(vals(col("a") * 2), [[2, 4], [6], missing])
    @test isequal(vals(col("b") - col("n")), [[9, 19], [28], [37]])
    @test isequal(vals(col("b") / 4), [[2.5, 5.0], [7.5], [10.0]])
    @test isequal(vals(fld(col("a"), 2)), [[0, 1], [1], missing])
    @test isequal(vals(mod(col("a"), 2)), [[1, 0], [1], missing])
    @test_throws PolarsError select(DataFrame((; a = [[1, 2]], b = [[1]])), col("a") + col("b"))
    arrays = select(DataFrame((; x = 1:4)), alias(reshape(col("x"), 2, 2) * 10, "r"))
    @test collect(explode(arrays, ["r"])[1]) == [10, 20, 30, 40]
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

lvals(df, e) = collect(select(df, alias(e, "r"))["r"])

# py-polars: operations/namespaces/list/test_list.py::test_list_arr_get, ::test_list_arr_get_null_on_oob
@testset "Lists.get/first/last: out of bounds with and without null_on_oob" begin
    a = DataFrame((; a = [[1, 2, 3], [4, 5], [6, 7, 8, 9]]))
    for oob in (false, true)
        @test lvals(a, Lists.get(col("a"), 0; null_on_oob = oob)) == [1, 4, 6]
        @test lvals(a, Lists.get(col("a"), -1; null_on_oob = oob)) == [3, 5, 9]
        @test isequal(lvals(a, Lists.get(col("a"), lit(missing); null_on_oob = oob)), [missing, missing, missing])
    end
    @test lvals(a, Lists.first(col("a"))) == [1, 4, 6]
    @test lvals(a, Lists.first(lit([[1, 2, 3], [4, 5], [6, 7, 8, 9]]))) == [1, 4, 6]
    @test lvals(a, Lists.last(col("a"))) == [3, 5, 9]
    @test lvals(a, Lists.last(lit([[1, 2, 3], [4, 5], [6, 7, 8, 9]]))) == [3, 5, 9]
    @test eltype(lvals(a, Lists.get(col("a"), lit(missing)))) == Union{Missing, Int64}
    @test isequal(lvals(a, Lists.get(col("a"), 3; null_on_oob = true)), [missing, missing, 9])
    @test isequal(lvals(a, Lists.get(col("a"), -3; null_on_oob = true)), [1, missing, 7])
    @test_throws PolarsError select(a, Lists.get(col("a"), 3))
    @test_throws PolarsError select(a, Lists.get(col("a"), -3))
    # py's list.item()
    @test lvals(DataFrame((; a = [[1], [4], [6]])), Lists.agg(col("a"), Polars.item(element()))) == [1, 4, 6]

    b = DataFrame((; a = [[1], [2], [3], [4, 5, 6], [7, 8, 9], [missing, 11]]))
    @test_throws PolarsError select(b, [alias(Lists.get(col("a"), i), "get_$i") for i in 0:3]...)
    r = select(b, [alias(Lists.get(col("a"), i; null_on_oob = true), "get_$i") for i in 0:3]...)
    @test isequal(collect(r["get_0"]), [1, 2, 3, 4, 7, missing])
    @test isequal(collect(r["get_1"]), [missing, missing, missing, 5, 8, 11])
    @test isequal(collect(r["get_2"]), [missing, missing, missing, 6, 9, missing])
    @test isequal(collect(r["get_3"]), fill(missing, 6))

    cars = DataFrame((; cars = [[1, 2, 3], [2, 3], [4], Int[]], indexes = [-2, 1, -3, 0]))
    @test_throws PolarsError select(cars, Lists.get(col("cars"), col("indexes")))
    @test isequal(lvals(cars, Lists.get(col("cars"), col("indexes"); null_on_oob = true)), [2, 3, missing, missing])

    edge = DataFrame((; index = [3, 3, 3], lists = [[3, 4, 5], [4, 5, 6], [7, 8, 9, 4]]))
    for index in (lit(3), col("index"))
        @test_throws PolarsError select(edge, Lists.get(col("lists"), index))
        @test isequal(lvals(edge, Lists.get(col("lists"), index; null_on_oob = true)), [missing, missing, 4])
    end
end

# py-polars: operations/namespaces/list/test_list.py::test_list_categorical_get, ::test_list_get_logical_types
# py-polars: operations/namespaces/list/test_list.py::test_list_get_logical_type, ::test_list_arr_get_8810
# py-polars: operations/namespaces/list/test_list.py::test_list_get_with_null, ::test_list_get_decimal_25830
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
    @test lvals(dates, Lists.get(col("a"), 0)) == [Date(1999, 1, 1), Date(2001, 10, 1)]
    @test lvals(dates, Lists.get(col("a"), lit([1, -2]))) == [Date(2000, 1, 1), Date(2001, 10, 1)]

    null_list = DataFrame((; a = Union{Missing, Vector{Int}}[missing]))
    @test isequal(lvals(null_list, Lists.get(col("a"), 0; null_on_oob = true)), [missing])

    # the two layouts of a null list: built by when/then, and built from data
    df = DataFrame((; a = [missing, [1, 2]], b = [false, true]))
    for list in (when(col("b"), implode(lit([1, 2])), lit(missing)), col("a"))
        @test isequal(lvals(df, Lists.get(list, 0; null_on_oob = true)), [missing, 1])
    end

    # Decimals can't be read into Julia: the values are compared as strings
    s = [
        "3170.047636167534520980", "3203.912032898265107424",
        "3170.047636167534520981", "3203.912032898265107425",
    ]
    dec = DataFrame((; data = [s[1:2], s[3:4]]))
    list = Lists.apply(col("data"), cast_decimal(element(), 38, 18))
    @test lvals(dec, cast(Lists.get(list, lit([0, 1])), String)) == [s[1], s[4]]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_gather_wrong_indices_list_type, ::test_list_gather
# py-polars: operations/namespaces/list/test_list.py::test_list_gather_oob_10079, ::test_list_gather_logical_type
@testset "Lists.gather: index dtypes, negative and out of bounds indices" begin
    a = DataFrame((; a = [[1, 2, 3], [4, 5], [6, 7, 8, 9]], i = [[0, 1], [0], [0, 3]]))
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        # cast on the list's values: a Julia `Vector{UInt8}` would be a Binary value, not a list
        idx = Lists.apply(col("i"), cast(element(), T))
        @test isequal(lvals(a, Lists.gather(col("a"), idx)), [[1, 2], [4], [6, 9]])
    end
    bad = DataFrame((; index = [["2"], ["2"], ["2"]], lists = [[3, 4, 5], [4, 5, 6], [7, 8, 9, 4]]))
    @test_throws PolarsError select(bad, Lists.gather(col("lists"), col("index")))

    s = DataFrame((; a = [[1, 2, 3], [4, 5], [6, 7, 8]], i = [[-1, 1], [-1, 1], [-1, -2]]))
    @test isequal(lvals(s, Lists.gather(col("a"), lit(0))), [[1], [4], [6]])
    @test isequal(lvals(s, Lists.gather(col("a"), implode(lit([0, 1])))), [[1, 2], [4, 5], [6, 7]])
    @test isequal(lvals(s, Lists.gather(col("a"), implode(lit([-1, 1])))), [[3, 2], [5, 5], [8, 7]])
    @test isequal(lvals(s, Lists.gather(col("a"), col("i"))), [[3, 2], [5, 5], [8, 7]])
    @test_throws PolarsError select(s, Lists.gather(col("a"), implode(lit([1, 2]))))
    @test isequal(lvals(s, Lists.gather(col("a"), 0)), [[1], [4], [6]])
    @test isequal(lvals(s, Lists.gather(col("a"), [0, 1])), [[1, 2], [4, 5], [6, 7]])
    @test_throws PolarsError select(s, Lists.gather(col("a"), [1, 2]))
    @test isequal(
        lvals(s, Lists.gather(col("a"), [1, 2, missing]; null_on_oob = true)),
        [[2, 3, missing], [5, missing, missing], [7, 8, missing]],
    )

    strs = DataFrame((; a = [["A", "B", "C"], ["A"], ["B"], ["1", "2"], ["e"]]))
    @test isequal(
        lvals(strs, Lists.gather(col("a"), implode(lit([0, 2])); null_on_oob = true)),
        [["A", "C"], ["A", missing], ["B", missing], ["1", missing], ["e", missing]],
    )
    @test isequal(
        lvals(strs, Lists.gather(col("a"), implode(lit([0, 1, 2])); null_on_oob = true)),
        [["A", "B", "C"], ["A", missing, missing], ["B", missing, missing], ["1", "2", missing], ["e", missing, missing]],
    )
    t = DataFrame((; a = [[42, 1, 2], [5, 6, 7]], i = [[0, 1, 2, 3], [0, 1, 2, 3]]))
    @test_throws PolarsError select(t, Lists.gather(col("a"), col("i")))
    @test isequal(
        lvals(t, Lists.gather(col("a"), implode(lit([0, 1, 2, 3])); null_on_oob = true)),
        [[42, 1, 2, missing], [5, 6, 7, missing]],
    )

    oob = DataFrame((; a = [[1, 2, 3], Int[], [missing, 3], [5, 6, 7]], b = [["2"], ["3"], [missing], ["3", "Hi"]]))
    @test_throws PolarsError select(oob, gather(col("a"), 999))

    one = select(
        DataFrame((; foo = [["foo", "foo", "bar"]], bar = [[5.0, 10.0, 12.0]])),
        Lists.apply(col("foo"), cast_categorical(element())), col("bar"),
    )
    r = select(concat([one, one]), gather(col("*"), [0, 1]))
    @test isequal(collect(r["foo"]), fill(["foo", "foo", "bar"], 2))
    @test isequal(collect(r["bar"]), fill([5.0, 10.0, 12.0], 2))
end

# py-polars: operations/namespaces/list/test_list.py::test_contains, ::test_list_contains_invalid_datatype
# py-polars: operations/namespaces/list/test_list.py::test_list_contains_wildcard_expansion, ::test_list_contains
# py-polars: operations/namespaces/list/test_list.py::test_arr_contains_categorical
@testset "Lists.contains: nulls, wildcard, categorical, wrong dtype" begin
    a = DataFrame((; a = [[1, 2, 3], [2, 5], [6, 7, 8, 9]]))
    @test lvals(a, Lists.contains(col("a"), 2)) == [true, true, false]
    @test lvals(a, Lists.contains(lit([[1, 2, 3], [2, 5], [6, 7, 8, 9]]), 2)) == [true, true, false]

    arr = select(DataFrame((; a = [Int8[1, 2], Int8[3, 4]])), Lists.to_array(col("a"), 2))
    @test_throws PolarsError select(arr, Lists.contains(col("a"), 2))

    r = select(DataFrame((; a = [[1, 2]], b = [[3, 4]])), Lists.contains(col("*"), 3))
    @test collect(r["a"]) == [false]
    @test collect(r["b"]) == [true]

    s = DataFrame((; a = [[1, 2, missing], [missing], missing]))
    for (item, nulls_equal, expected) in (
            (missing, false, [missing, missing, missing]), (missing, true, [true, true, missing]),
            (1, false, [true, false, missing]), (1, true, [true, false, missing]),
        )
        out = lvals(s, Lists.contains(col("a"), item; nulls_equal))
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
# py-polars: operations/namespaces/list/test_list.py::test_list_count_match_categorical
# py-polars: operations/namespaces/list/test_list.py::test_list_count_matches_wildcard_expansion
@testset "Lists.count_matches: booleans, categorical, wildcard" begin
    b = DataFrame((; a = [[true, missing, false]]))
    @test lvals(b, Lists.count_matches(col("a"), true)) == [1]
    cats = select(
        DataFrame((; list = [["0"], ["1"], ["1", "2", "3", "2"], ["1", "2", "1"], ["4", "4"]])),
        Lists.apply(col("list"), cast_categorical(element())),
    )
    @test lvals(cats, Lists.count_matches(col("list"), "2")) == [0, 0, 2, 1, 0]
    r = select(DataFrame((; a = [[1, 2]], b = [[3, 4]])), Lists.count_matches(col("*"), 3))
    @test collect(r["a"]) == [0]
    @test collect(r["b"]) == [1]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_concat
@testset "Lists concatenation with a list literal or vector" begin
    df = DataFrame((; a = [[1, 2], [1], [1, 2, 3]]))
    for (tail, first_row) in (
            (lit([[1, 2]]), [1, 2, 1, 2]), (implode(lit([1, 4])), [1, 2, 1, 4]), (implode(lit([4, 1])), [1, 2, 4, 1]),
        )
        out = lvals(df, concat_list([col("a"), tail]))
        @test out[1] == first_row
        @test out[3] == [1; 2; 3; first_row[3:4]]
    end
end

# py-polars: operations/namespaces/list/test_list.py::test_list_arr_empty, ::test_list_argminmax
# py-polars: operations/namespaces/list/test_list.py::test_utf8_empty_series_arg_min_max_10703
# py-polars: operations/namespaces/list/test_list.py::test_list_amortized_apply_explode_5812
# py-polars: operations/namespaces/list/test_list.py::test_list_arithmetic, ::test_list_lengths
# py-polars: operations/namespaces/list/test_list.py::test_list_sum_bool_schema
@testset "Lists reductions on empty, null and string lists" begin
    df = DataFrame((; cars = [[1, 2, 3], [2, 3], [4], Int[]]))
    r = select(
        df, alias(Lists.first(col("cars")), "cars_first"),
        alias(when(Lists.first(col("cars")) == 2, 1, when(Lists.contains(col("cars"), 2), 2, 3)), "cars_literal"),
    )
    @test isequal(collect(r["cars_first"]), [1, 2, 4, missing])
    @test collect(r["cars_literal"]) == [2, 1, 3, 3]

    s = DataFrame((; a = [[1, 2], [3, 2, 1]]))
    @test lvals(s, Lists.arg_min(col("a"))) == [0, 2]
    @test lvals(s, Lists.arg_max(col("a"))) == [1, 0]
    @test eltype(lvals(s, Lists.arg_min(col("a")))) == UInt32

    strs = DataFrame((; list = [["a"], String[]]))
    @test isequal(lvals(strs, Lists.arg_min(col("list"))), [0, missing])
    @test isequal(lvals(strs, Lists.arg_max(col("list"))), [0, missing])

    n = DataFrame((; a = Union{Missing, Vector{Int}}[missing, [1, 3], [0, -3], [1, 2, 2]]))
    @test isequal(lvals(n, Lists.sum(col("a"))), [missing, 4, -3, 5])
    @test isequal(lvals(n, Lists.min(col("a"))), [missing, 1, -3, 1])
    @test isequal(lvals(n, Lists.max(col("a"))), [missing, 3, 0, 2])
    @test isequal(lvals(n, Lists.arg_min(col("a"))), [missing, 0, 1, 0])
    @test isequal(lvals(n, Lists.arg_max(col("a"))), [missing, 1, 0, 1])

    t = DataFrame((; a = [[1, 2], [1, 2, 3]]))
    @test lvals(t, Lists.sum(col("a"))) == [3, 6]
    @test lvals(t, Lists.mean(col("a"))) == [1.5, 2.0]
    @test lvals(t, Lists.max(col("a"))) == [2, 3]
    @test lvals(t, Lists.min(col("a"))) == [1, 1]
    @test lvals(t, Lists.lengths(col("a"))) == [2, 3]
    @test eltype(lvals(t, Lists.lengths(col("a")))) == UInt32
    @test lvals(DataFrame((; a = [[1, 2, missing], [5]])), Lists.lengths(col("a"))) == [3, 1]
    for (cond, expected) in (([true, false], [2, missing]), ([false, false], [missing, missing]))
        w = DataFrame((; cond, x = [[1, 1], [1, 1]]))
        @test isequal(lvals(w, Lists.lengths(when(col("cond"), col("x"), lit(missing)))), expected)
    end

    q = select(lazy(DataFrame((; x = [[true, true, false]]))), Lists.sum(col("x")))
    @test collect_schema(q).types == (Union{Missing, UInt32},)
end

# py-polars: operations/namespaces/list/test_list.py::test_list_shift, ::test_list_shift_unequal_lengths_22018
# py-polars: operations/namespaces/list/test_list.py::test_list_shift_self_broadcast
@testset "Lists.shift by a column, broadcasting and length mismatch" begin
    s = DataFrame((; a = [[1, 2], [3, 2, 1]]))
    @test isequal(lvals(s, Lists.shift(col("a"), 1)), [[missing, 1], [missing, 3, 2]])
    df = DataFrame(
        (;
            values = [[1, 2, missing], [1, 2, 3], [missing, 1, 2], [missing, missing, missing], [1, 2]],
            by = [1, -2, 3, 2, missing],
        )
    )
    @test isequal(
        lvals(df, Lists.shift(col("values"), col("by"))),
        [[missing, 1, 2], [3, missing, missing], fill(missing, 3), fill(missing, 3), missing],
    )
    @test_throws PolarsError select(DataFrame((; a = [[1, 2], [1, 2]])), Lists.shift(col("a"), lit([1, 2, 3])))
    @test isequal(
        lvals(DataFrame((; a = [[1, 2]])), Lists.shift(col("a"), lit([-5, -1, 0, 1, 5, missing]))),
        [[missing, missing], [2, missing], [1, 2], [missing, 1], [missing, missing], missing],
    )
end

# py-polars: operations/namespaces/list/test_list.py::test_list_drop_nulls_eager, ::test_list_drop_nulls_lazy
# py-polars: operations/namespaces/list/test_list.py::test_list_diff_invalid_type, ::test_list_df_invalid_type_in_planner
# py-polars: operations/namespaces/list/test_list.py::test_list_diff_schema, ::test_list_agg_all_null
@testset "Lists.drop_nulls / diff: null lists, both engines, schemas and wrong dtypes" begin
    s = DataFrame((; values = [[1, missing, 2, missing], [missing, missing], [1, 2], missing]))
    @test isequal(lvals(s, Lists.drop_nulls(col("values"))), [[1, 2], Int[], [1, 2], missing])
    d = DataFrame((; values = [[missing, 1, missing, 2], [missing], [3, 4]]))
    @test isequal(lvals(d, Lists.drop_nulls(col("values"))), [[1, 2], Int[], [3, 4]])
    for data in ([missing, ["value"]], [missing, ["value", missing]], [missing, [missing, "value", missing]]),
            engine in (:in_memory, :streaming)

        r = collect(with_columns(lazy(DataFrame((; foo = data))), Lists.drop_nulls(col("foo"))); engine)
        @test isequal(collect(r["foo"]), [missing, ["value"]])
    end

    @test_throws PolarsError select(DataFrame((; b = [1, 2, 3])), Lists.diff(col("b")))
    q = agg(group_by(lazy(DataFrame((; a = [1, 1], b = [0, 1]))), "a"), Lists.drop_nulls(col("b")))
    @test_throws PolarsError collect_schema(q)

    lf = lazy(DataFrame((; a = [[1, 2]])))
    for (inner, T, step) in (
            (cast_datetime, Microsecond, Microsecond(1)),
            (e -> cast(e, Date), Microsecond, Microsecond(Day(1))),
            (e -> cast(e, Dates.Time), Nanosecond, Nanosecond(1)),
            (e -> cast(e, UInt64), Int64, 1), (e -> cast(e, UInt32), Int64, 1), (e -> cast(e, UInt8), Int16, 1),
            (e -> cast(e, Int8), Int8, 1), (e -> cast(e, Float32), Float32, 1),
        )
        q = select(lf, Lists.diff(Lists.apply(col("a"), inner(element())), 1))
        @test collect_schema(q).types == (Union{Missing, Vector{Union{Missing, T}}},)
        out = collect(collect(q)["a"])
        @test eltype(out) == Vector{Union{Missing, T}}
        @test isequal(out, [[missing, step]])
    end

    for (reduce, T, R) in (
            (Lists.sum, Int8, Int64), (Lists.max, Int8, Int8), (Lists.sum, Millisecond, Millisecond),
            (Lists.min, Millisecond, Millisecond), (Lists.min, String, String), (Lists.max, String, String),
        )
        nulls = DataFrame((; a = Union{Missing, Vector{T}}[missing, missing]))
        out = lvals(nulls, reduce(col("a")))
        @test isequal(out, [missing, missing])
        @test eltype(out) == Union{Missing, R}
    end
end

# py-polars: operations/namespaces/list/test_list.py::test_slice, ::test_list_slice, ::test_list_slice_5866
# py-polars: operations/namespaces/list/test_list.py::test_list_tail_underflow_9087
# py-polars: operations/namespaces/list/test_list.py::test_list_slice_broadcast_27480
# py-polars: operations/namespaces/list/test_list.py::test_list_slice_invalid_length_type_22025
# py-polars: operations/namespaces/list/test_list.py::test_list_sliced_get_5186
@testset "Lists.head/tail/slice bounds, broadcasting and sliced frames" begin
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
        @test isequal(lvals(s, e), expected)
    end
    strs = DataFrame((; a = [["a", "b", "c"]]))
    @test lvals(strs, Lists.tail(col("a"), lit(UInt32(1)))) == [["c"]]

    one = DataFrame((; z = [0]))
    three = DataFrame((; a = fill([0, 1, 2], 3)))
    for (offset, len, expected) in (
            (0, lit([1, 2, 3]), [[0], [0, 1], [0, 1, 2]]),
            (lit([0, 1, 2]), 2, [[0, 1], [1, 2], [2]]),
            (lit([0, 1, 2]), lit([3, 2, 1]), [[0, 1, 2], [1, 2], [2]]),
        )
        @test isequal(lvals(one, Lists.slice(lit([[0, 1, 2]]), offset, len)), expected)
        @test isequal(lvals(three, Lists.slice(col("a"), offset, len)), expected)
    end

    z = DataFrame((; a = [["a"], ["eb", "d"]]))
    # a Julia vector is a column of per-row values here; py-polars rejects it
    @test isequal(lvals(z, Lists.slice(col("a"), 0, [0, 0])), [String[], String[]])
    @test isequal(lvals(z, Lists.slice(col("a"), [0, 0], 1)), [["a"], ["eb"]])
    @test_throws MethodError Lists.slice(col("a"), (0, 0), 1)
    @test_throws MethodError Lists.slice(col("a"), 0, Set([0, 1]))

    n = 30
    df = DataFrame((; ind = 0:(n - 1), inds = [[i, -i] for i in 0:(n - 1)]))
    exprs = (col("ind"), alias(Lists.first(col("inds")), "first"), alias(Lists.last(col("inds")), "last"))
    for r in (slice(select(df, exprs...), 10, 10), select(slice(df, 10, 10), exprs...))
        @test collect(r["ind"]) == 10:19
        @test collect(r["first"]) == 10:19
        @test collect(r["last"]) == -10:-1:-19
    end
end

# py-polars: operations/namespaces/list/test_list.py::test_list_ternary_concat, ::test_list_concat_struct_19279
@testset "concat_list inside when/then, and of struct columns" begin
    df = DataFrame((; list1 = [["123", "456"], missing], list2 = [["789"], ["zzz"]]))
    both = concat_list([col("list1"), col("list2")])
    @test isequal(lvals(df, when(is_null(col("list1")), both, col("list2"))), [["789"], missing])
    @test isequal(lvals(df, when(is_null(col("list1")), col("list2"), both)), [["123", "456", "789"], ["zzz"]])

    s = select(DataFrame((; s = ["a", "b", "c", "d"], i = 0:3)), alias(as_struct([col("s"), col("i")]), "s"))
    out = lvals(concat([head(s, 2), tail(s, 2)]), concat_list([col("s")]))
    @test isequal(out, [[(s = "a", i = 0)], [(s = "b", i = 1)], [(s = "c", i = 2)], [(s = "d", i = 3)]])
end

# py-polars: operations/namespaces/list/test_list.py::test_list_function_group_awareness
@testset "Lists.get/gather/slice on implode within group_by" begin
    df = DataFrame((; a = [100, 103, 105, 106, 105, 104, 103, 106, 100, 102], group = [0, 0, 1, 1, 1, 1, 1, 1, 2, 2]))
    for maintain_order in (false, true)
        r = agg(
            group_by(lazy(df), "group"; maintain_order),
            alias(Polars.get(col("a"), 0), "get_scalar"),
            alias(gather(col("a"), [0]), "take_no_implode"),
            alias(Lists.get(implode(col("a")), 0), "implode_get"),
            alias(Lists.gather(implode(col("a")), implode(lit([0]))), "implode_take"),
            alias(Lists.slice(implode(col("a")), 0, 3), "implode_slice"),
        ) |> collect
        maintain_order || (r = sort(r, "group"))
        @test collect(r["group"]) == [0, 1, 2]
        @test collect(r["get_scalar"]) == [100, 105, 100]
        @test isequal(collect(r["take_no_implode"]), [[100], [105], [100]])
        @test collect(r["implode_get"]) == [100, 105, 100]
        @test isequal(collect(r["implode_take"]), [[100], [105], [100]])
        @test isequal(collect(r["implode_slice"]), [[100, 103], [105, 106, 105], [100, 102]])
    end
end

# py-polars: operations/namespaces/list/test_list.py::test_list_unique, ::test_list_unique2
# py-polars: operations/namespaces/list/test_unique.py::test_list_unique_boolean_22753
@testset "Lists.unique / unique_stable" begin
    u = DataFrame((; a = [[1, 1, 2, 2, 3], [3, 3, 3, 2, 1, 2]]))
    @test isequal(lvals(u, Lists.unique_stable(col("a"))), [[1, 2, 3], [3, 2, 1]])
    u = DataFrame((; a = [[2, 1], [1, 2, 2]]))
    @test isequal(sort.(lvals(u, Lists.unique(col("a")))), [[1, 2], [1, 2]])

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
    @test isequal(lvals(b, Lists.sort(Lists.unique(col("a")))), expected)
end

# py-polars: operations/namespaces/list/test_list.py::test_list_to_struct, ::test_list_to_struct_all_null_12119
# py-polars: operations/namespaces/list/test_list.py::test_select_from_list_to_struct_11143
@testset "Lists.to_struct with named fields" begin
    df = DataFrame((; n = [[0, 1, 2], [0, 1]]))
    @test isequal(
        lvals(df, Lists.to_struct(col("n"), ["one", "two", "three"])),
        [(one = 0, two = 1, three = 2), (one = 0, two = 1, three = missing)],
    )
    @test isequal(
        lvals(df, Lists.to_struct(col("n"), ["field_0", "field_1", "field_2"])),
        [(field_0 = 0, field_1 = 1, field_2 = 2), (field_0 = 0, field_1 = 1, field_2 = missing)],
    )
    q = select(lazy(df), alias(Structs.field_by_name(Lists.to_struct(col("n"), ["a", "b"]), "a"), "a"))
    @test collect(collect(q)["a"]) == [0, 0]

    q = select(lazy(df), Lists.to_struct(col("n"), ["0", "1"]))
    r = unnest(collect(q), "n")
    @test collect_schema(lazy(r)).names == (Symbol("0"), Symbol("1"))
    @test collect_schema(lazy(r)).types == (Union{Missing, Int64}, Union{Missing, Int64})
    @test collect(r["0"]) == [0, 0]
    @test collect(r["1"]) == [1, 1]

    null = DataFrame((; n = Union{Missing, Vector{Int}}[missing]))
    @test isequal(lvals(null, Lists.to_struct(col("n"), ["a", "b", "c"])), [(a = missing, b = missing, c = missing)])

    lf = select(lazy(DataFrame((; some_col = [[1.0, 2.0], [1.5, 3.0]]))), Lists.to_struct(col("some_col"), ["a", "b"]))
    @test collect(collect(select(lf, Structs.field_by_name(col("some_col"), "a")))["a"]) == [1.0, 1.5]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_to_array, ::test_list_to_array_wrong_lengths
# py-polars: operations/namespaces/list/test_list.py::test_list_to_array_wrong_dtype
@testset "Lists.to_array: values through explode, wrong width and dtype" begin
    data = DataFrame((; a = [Float32[1, 2], Float32[3, 4]]))
    for (frame, expected) in ((data, Float32[1, 2, 3, 4]), (slice(data, 1, 1), Float32[3, 4]))
        arr = select(frame, Lists.to_array(col("a"), 2))
        # an Array column can't be read into Julia, so its values are read through explode
        @test size(select(arr, Selectors.array())) == (size(frame, 1), 1)
        values = collect(explode(arr, "a")["a"])
        @test eltype(values) <: Union{Missing, Float32}
        @test values == expected
    end
    dt = DataFrame(
        (;
            duration = Union{Missing, Vector{DateTime}}[
                [DateTime(1970, 1, 1, 0, 0, 0, 1), DateTime(1970, 1, 1, 0, 0, 0, 2)], missing,
            ],
        )
    )
    arr = select(dt, Lists.to_array(col("duration"), 2))
    @test size(select(arr, Selectors.array())) == (2, 1)
    @test isequal(
        collect(explode(arr, "duration")["duration"]),
        [DateTime(1970, 1, 1, 0, 0, 0, 1), DateTime(1970, 1, 1, 0, 0, 0, 2), missing],
    )
    @test_throws PolarsError select(data, Lists.to_array(col("a"), 3))
    @test_throws PolarsError select(DataFrame((; a = [1.0, 2.0])), Lists.to_array(col("a"), 2))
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
        @test isequal(lvals(df, e), expected)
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
        lvals(s, Lists.sample_n(col("values"), col("n"); shuffle = false, seed = 1)),
        [[3, missing], [missing], [2], missing],
    )
    @test isequal(
        lvals(s, Lists.sample_fraction(col("values"), col("f"); shuffle = false, seed = 1)),
        [[3, missing], [missing], [1, 2], missing],
    )
    d = DataFrame((; values = [[1, 2, 3, missing], [missing, missing], [3, 4]], n = [2, 1, 2], f = [0.5, 0.5, 1.0]))
    for e in (
            Lists.sample_n(col("values"), col("n"); shuffle = false, seed = 1),
            Lists.sample_fraction(col("values"), col("f"); shuffle = false, seed = 1),
        )
        @test isequal(lvals(d, e), [[3, missing], [missing], [3, 4]])
    end

    two = DataFrame((; a = [[1, 2], [1, 2]]))
    @test_throws PolarsError select(two, Lists.sample_n(col("a"), lit([1, 2, 1])))
    @test_throws PolarsError select(two, Lists.sample_fraction(col("a"), lit([0.5, 0.2, 0.4])))

    four = DataFrame((; a = [[1, 2, 3, 4]]))
    @test length.(lvals(four, Lists.sample_n(col("a"), lit([1, 2, 3]); seed = 0))) == [1, 2, 3]
    @test length.(lvals(four, Lists.sample_fraction(col("a"), lit([0.25, 0.5, 1.0]); seed = 0))) == [1, 2, 4]
    @test lvals(four, Lists.sample_n(col("a"), 2; shuffle = false, seed = 0)) == [[1, 2]]
    for shuffle in (false, true)
        out = only(lvals(four, Lists.sample_n(col("a"), 2; shuffle, seed = 0)))
        @test length(out) == 2 && allunique(out) && issubset(out, 1:4)
    end

    z = DataFrame((; a = [["a"], ["eb", "d"]]))
    for fraction in (1.2, -0.1, lit([0.5, 1.5]), lit([0.5, -0.1]))
        @test_throws PolarsError select(z, Lists.sample_fraction(col("a"), fraction))
    end
    @test isequal(lvals(z, Lists.sample_fraction(col("a"), 0.0)), [String[], String[]])
    @test isequal(sort.(lvals(z, Lists.sample_fraction(col("a"), 1.0))), [["a"], ["d", "eb"]])
    @test length.(lvals(z, Lists.sample_fraction(col("a"), lit([0.0, 1.0])))) == [0, 2]
    @test lvals(DataFrame((; x = [[1]])), Lists.sample_fraction(col("x"), 2; with_replacement = true)) == [[1, 1]]
end

# py-polars: operations/namespaces/list/test_list.py::test_list_eval_element_schema_19345
# py-polars: operations/namespaces/list/test_list.py::test_list_filter_simple, ::test_list_filter_result_empty
# py-polars: operations/namespaces/list/test_list.py::test_list_filter_null, ::test_list_struct_field_perf
# py-polars: operations/namespaces/list/test_list.py::test_list_elementwise_eval_logical_output_type
# py-polars: operations/namespaces/list/test_list.py::test_list_elementwise_eval_fallible_masked_sliced
# py-polars: operations/namespaces/list/test_list.py::test_list_eval_exceed_idx_size
@testset "Lists.apply: filter, struct fields, masked and sliced rows" begin
    ae = lazy(DataFrame((; a = [[(a = 1,)]])))
    q = select(ae, Lists.apply(col("a"), Structs.field_by_name(element(), "a")))
    @test isequal(collect(collect(q)["a"]), [[1]])

    e = DataFrame((; a = [[1, 2, 3, 4, 5], [1, 3, 7, 8], [6, 1, 4, 5]]))
    @test isequal(lvals(e, Lists.apply(col("a"), filter(element(), element() < 5))), [[1, 2, 3, 4], [1, 3], [1, 4]])
    e = DataFrame((; a = [["a"], ["b", "c"]]))
    @test isequal(lvals(e, Lists.apply(col("a"), filter(element(), element() == "d"))), [String[], String[]])
    e = DataFrame((; a = [[missing, 1, 2], [missing, missing], [1, 2]]))
    @test isequal(lvals(e, Lists.apply(col("a"), filter(element(), is_not_null(element())))), [[1, 2], Int[], [1, 2]])

    perf = DataFrame((; a = fill([(fld = 1,)], 100)))
    @test isequal(lvals(perf, Lists.apply(col("a"), Structs.field_by_name(element(), "fld"))), fill([1], 100))

    parse_dates = Lists.apply(col("a"), Strings.to_datetime(element(); format = "%Y-%m-%d"))
    day = DateTime(2025, 1, 1)
    out = lvals(DataFrame((; a = [["2025-01-01"], ["2025-01-01"]])), parse_dates)
    @test eltype(out) == Vector{Union{Missing, DateTime}}
    @test isequal(out, [[day], [day]])
    bad = DataFrame((; a = [["AAA"], ["2025-01-01"]], keep = [false, true]))
    @test_throws PolarsError select(bad, parse_dates)
    masked = with_columns(bad, alias(when(col("keep"), col("a"), lit(missing)), "a"))
    @test isequal(lvals(masked, parse_dates), [missing, [day]])
    sliced = slice(DataFrame((; a = [["AAA"], ["2025-01-01"], ["2025-01-01"]])), 1, 2)
    @test isequal(lvals(sliced, parse_dates), [[day], [day]])

    nulls = DataFrame((; a = [Union{Missing, Int}[missing, missing, missing]]))
    @test lvals(nulls, Lists.apply(col("a"), count(element()))) == [[0]]
    @test lvals(nulls, Lists.apply(col("a"), len())) == [[3]]
    @test isequal(lvals(nulls, Lists.apply(col("a"), unique(element()))), [[missing]])
end

# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_oob, ::test_list_set_operations_float
# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_operations
@testset "Lists set operations: empty literal, floats, ints, dates, strings" begin
    a = DataFrame((; a = [[42], [23]]))
    @test isequal(lvals(a, Lists.set_intersection(col("a"), implode(lit(Int64[])))), [Int[], Int[]])

    lists = (; a = [[1, 2, 3], [1, 1, 1], [4]], b = [[4, 2, 1], [2, 1, 12], [4]])
    for T in (Float32, Int64)
        df = DataFrame(map(v -> Vector{T}.(v), lists))
        @test isequal(lvals(df, Lists.union(col("a"), col("b"))), [[1, 2, 3, 4], [1, 2, 12], [4]])
        @test isequal(lvals(df, Lists.set_intersection(col("a"), col("b"))), [[1, 2], [1], [4]])
        @test isequal(lvals(df, Lists.set_difference(col("a"), col("b"))), [[3], T[], T[]])
        @test isequal(lvals(df, Lists.set_difference(col("b"), col("a"))), [[4], [2, 12], T[]])
    end

    df = DataFrame(merge(lists, (; c = [[1, 2], [2, 1, 76], [8, 9]])))
    for (op, ea, eb) in (
            (Lists.set_intersection, [[1, 2], [1], Int[]], [[2, 1], [2, 1], Int[]]),
            (Lists.union, [[1, 2, 3], [1, 2, 76], [4, 8, 9]], [[4, 2, 1], [2, 1, 12, 76], [4, 8, 9]]),
            (Lists.set_difference, [[3], Int[], [4]], [[4], [12], [4]]),
            (Lists.set_symmetric_difference, [[3], [2, 76], [4, 8, 9]], [[4], [12, 76], [4, 8, 9]]),
        )
        r = select(df, op(col(["a", "b"]), col("c")))
        @test isequal(collect(r["a"]), ea)
        @test isequal(collect(r["b"]), eb)
    end

    as_date(name) = Lists.apply(col(name), cast(element(), Date))
    out = lvals(df, Lists.set_difference(as_date("b"), as_date("a")))
    @test eltype(out) == Vector{Union{Missing, Date}}

    s = DataFrame((; a = [["a", "b", "c"], ["b", "e", "z"]], b = [["b", "s", "a"], ["a", "e", "f"]]))
    @test isequal(lvals(s, Lists.union(col("a"), col("b"))), [["a", "b", "c", "s"], ["b", "e", "z", "a", "f"]])

    i = DataFrame((; a = [[2, 3, 3], [3, 1], [1, 2, 3]], b = [[2, 3, 4], [3, 3, 1], [3, 3]]))
    for (x, y) in (("a", "b"), ("b", "a"))
        @test isequal(lvals(i, Lists.set_intersection(col(x), col(y))), [[2, 3], [3, 1], [3]])
    end

    e = DataFrame((; a = [["a"], String[]], b = [String[], ["a"]]))
    joined = filter(crossjoin(e, DataFrame((; c = [true]))), col("c"))
    @test isequal(lvals(joined, Lists.set_intersection(col("a"), col("b"))), [String[], String[]])
    @test isequal(lvals(joined, Lists.set_symmetric_difference(col("a"), col("b"))), [["a"], ["a"]])
end

# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_operations_broadcast
# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_operation_different_length_chunk_12734
# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_operations_binary
# py-polars: operations/namespaces/list/test_set_operations.py::test_list_set_operations_broadcast_binary
# py-polars: operations/namespaces/list/test_set_operations.py::test_set_operations_14290
# py-polars: operations/namespaces/list/test_set_operations.py::test_broadcast_sliced
@testset "Lists set operations: broadcasting, chunks, binary and null lists" begin
    df = DataFrame((; a = [[2, 3, 3], [3, 1], [1, 2, 3]]))
    other = lit([[1, 2]])
    @test isequal(lvals(df, Lists.set_intersection(col("a"), other)), [[2], [1], [1, 2]])
    @test isequal(lvals(df, Lists.union(col("a"), other)), [[2, 3, 1], [3, 1, 2], [1, 2, 3]])
    @test isequal(lvals(df, Lists.set_difference(col("a"), other)), [[3], [3], [3]])
    @test isequal(lvals(df, Lists.set_difference(other, col("a"))), [[1], [2], Int[]])

    c = DataFrame((; a = [[2, 3, 3], [4, 1], [1, 2, 3]]))
    chunked = concat([slice(c, 0, 1), slice(c, 1, 1), slice(c, 2, 1)])
    @test isequal(lvals(chunked, Lists.set_difference(col("a"), other)), [[3], [4], [3]])

    bytes(xs...) = [Base.CodeUnits(String(x)) for x in xs]
    raw(rows...) = [[Vector{UInt8}(codeunits(x)) for x in row] for row in rows]
    b = DataFrame(
        (;
            a = [bytes("1", "2", "3"), bytes("1", "1", "1"), bytes("4")],
            b = [bytes("4", "2", "1"), bytes("2", "1", "12"), bytes("4")],
        )
    )
    @test isequal(lvals(b, Lists.union(col("a"), col("b"))), raw(["1", "2", "3", "4"], ["1", "2", "12"], ["4"]))
    @test isequal(lvals(b, Lists.set_intersection(col("a"), col("b"))), raw(["1", "2"], ["1"], ["4"]))
    @test isequal(lvals(b, Lists.set_difference(col("a"), col("b"))), raw(["3"], String[], String[]))
    @test isequal(lvals(b, Lists.set_difference(col("b"), col("a"))), raw(["4"], ["2", "12"], String[]))

    s = DataFrame((; a = [["2", "3", "3"], ["3", "1"], ["1", "2", "3"]], b = [["1", "2"], ["4"], ["5"]]))
    first_b = Base.first(col("b"))
    @test isequal(lvals(s, Lists.set_intersection(col("a"), first_b)), [["2"], ["1"], ["1", "2"]])
    @test isequal(lvals(s, Lists.union(col("a"), first_b)), [["2", "3", "1"], ["3", "1", "2"], ["1", "2", "3"]])
    @test isequal(lvals(s, Lists.set_difference(col("a"), first_b)), [["3"], ["3"], ["3"]])
    @test isequal(lvals(s, Lists.set_difference(first_b, col("a"))), [["1"], ["2"], String[]])

    n = with_columns(DataFrame((; a = [[1, 2], [2, 3]], b = [missing, [1, 2]])), alias(shift(col("a"), 1), "shifted"))
    @test isequal(lvals(n, Lists.set_difference(col("b"), col("a"))), [missing, [1]])
    @test isequal(lvals(n, Lists.set_difference(col("shifted"), col("a"))), [missing, [1]])

    sl = DataFrame((; a = [[1, 2], [3, 4]]))
    @test isequal(lvals(sl, Lists.set_difference(col("a"), slice(lit([[1], [2, 3, 4]]), 0, 1))), [[2], [3, 4]])
end

# py-polars docs: Expr.list.var
@testset "Lists.var: values, null and empty lists, not a list" begin
    var_of(a) = collect(select(DataFrame((; a)), Lists.var(col("a")))["a"])
    @test var_of([[-1, 0, 1], [1, 10]]) ≈ [1.0, 40.5]
    @test all(ismissing, var_of([missing, Int[], [3]]))
    @test isempty(var_of(Vector{Int}[]))
    @test_throws PolarsError select(DataFrame((; a = [1, 2])), Lists.var(col("a")))
end
