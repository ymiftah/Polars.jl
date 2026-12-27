@testset "explode" begin
    # build a list-typed column via group_by + implode (no direct Vector{Vector} construction
    # path from Julia yet, see CLAUDE.md's known sharp edges), then explode it back
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))
    listed = agg(group_by(lazy(df), "g"), Polars.implode(col("x"))) |> collect

    exploded = explode(listed, ["x"])
    @test size(exploded) == (5, 2)
    @test Set(zip(exploded[:g], exploded[:x])) == Set(zip(df[:g], df[:x]))

    # LazyFrame entry point agrees
    exploded_lazy = explode(lazy(listed), ["x"]) |> collect
    @test size(exploded_lazy) == size(exploded)

    # columns also accept Symbol identifiers
    exploded_sym = explode(listed, [:x])
    @test size(exploded_sym) == size(exploded)
end

@testset "explode: empty list rows, whole-row-null lists, and mismatched element counts (py-polars test_explode_params, test_explode_invalid_element_count)" begin
    # default kwargs (empty_as_null=true, keep_nulls=true) match upstream's own defaults: an
    # empty list row and a whole-row-null list row each explode to one `missing` row, rather
    # than disappearing.
    df = DataFrame((; a = Union{Missing, Vector{Int}}[[1, 2, 3], missing, [4, 5, 6], Int[]], b = [1, 2, 3, 4]))
    r = explode(df, ["a"])
    @test isequal(collect(r[:a]), [1, 2, 3, missing, 4, 5, 6, missing])
    @test r[:b] == [1, 1, 1, 2, 3, 3, 3, 4]

    # exploding columns whose per-row element counts don't match is a clean PolarsError, not a
    # process abort or silently-wrong zip
    mismatched = DataFrame(
        (;
            col1 = [["X", "Y", "Z"], ["F", "G"], ["P"]],
            col2 = [["A", "B", "C"], ["C"], ["D", "E"]],
        )
    )
    @test_throws PolarsError explode(mismatched, ["col1", "col2"])
end

@testset "explode: empty_as_null / keep_nulls kwargs (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = Union{Missing, Vector{Int}}[[1, 2, 3], missing, [4, 5, 6], Int[]], b = [1, 2, 3, 4]))

    # empty_as_null=false: an empty list row disappears entirely instead of becoming one
    # `missing` row (the whole-row-null row still becomes `missing`, unaffected)
    r_no_empty = explode(df, ["a"]; empty_as_null = false)
    @test isequal(collect(r_no_empty[:a]), [1, 2, 3, missing, 4, 5, 6])
    @test r_no_empty[:b] == [1, 1, 1, 2, 3, 3, 3]

    # keep_nulls=false: a whole-row-null list row disappears instead of becoming one `missing`
    # row (the empty-list row still becomes `missing`, unaffected)
    r_no_nulls = explode(df, ["a"]; keep_nulls = false)
    @test isequal(collect(r_no_nulls[:a]), [1, 2, 3, 4, 5, 6, missing])
    @test r_no_nulls[:b] == [1, 1, 1, 3, 3, 3, 4]

    # both false: both kinds of row disappear entirely
    r_both = explode(df, ["a"]; empty_as_null = false, keep_nulls = false)
    @test collect(r_both[:a]) == [1, 2, 3, 4, 5, 6]
    @test r_both[:b] == [1, 1, 1, 3, 3, 3]
end

@testset "unpivot" begin
    wide = DataFrame((; id = [1, 2], a = [10, 20], b = [100, 200]))

    long = unpivot(wide, ["id"])
    @test Tables.columnnames(long) == (:id, :variable, :value)
    @test long[:id] == [1, 2, 1, 2]
    @test long[:variable] == ["a", "a", "b", "b"]
    @test long[:value] == [10, 20, 100, 200]

    # restrict to a subset of melted columns, custom output names
    partial = unpivot(wide, ["id"]; on = ["a"], variable_name = "key", value_name = "val")
    @test Tables.columnnames(partial) == (:id, :key, :val)
    @test partial[:key] == ["a", "a"]
    @test partial[:val] == [10, 20]

    # LazyFrame entry point agrees
    long_lazy = unpivot(lazy(wide), ["id"]) |> collect
    @test long_lazy[:value] == long[:value]

    # index/on also accept Symbol identifiers
    long_sym = unpivot(wide, [:id]; on = [:a])
    @test long_sym[:value] == partial[:val]

    # no `on` given and nothing left to melt (index covers every column) -- an empty result with
    # the variable/value columns still present, not an error (py-polars test_unpivot_no_on)
    only_index = DataFrame((; a = [1, 2, 3]))
    r_no_on = unpivot(only_index, ["a"])
    @test Tables.columnnames(r_no_on) == (:a, :variable, :value)
    @test size(r_no_on) == (0, 3)

    # unpivoting on a nonexistent index column -- clean PolarsError, not a crash
    # (py-polars test_unpivot_index_not_found_23165)
    @test_throws PolarsError unpivot(DataFrame((; a = [1])), ["b"])

    # a custom `variable_name`/`value_name` that collides with an existing (non-`on`) column is a
    # clean PolarsError (py-polars test_unpivot_name_collides_with_existing_column)
    @test_throws PolarsError unpivot(wide, ["id"]; variable_name = "id")
end

@testset "pivot" begin
    df = DataFrame((; id = [1, 1, 2, 2], var = ["a", "b", "a", "b"], val = [10, 20, 30, 40]))

    r = pivot(df, "var", "id", "val")
    r = sort(r, col("id"))
    @test Set(string.(Tables.columnnames(r))) == Set(["id", "a", "b"])
    @test r[:id] == [1, 2]
    @test r[:a] == [10, 30]
    @test r[:b] == [20, 40]

    # several values for one (id, var) pair: an error, unless `agg` says what to do with them
    df2 = DataFrame((; id = [1, 1, 1, 2], var = ["a", "a", "b", "a"], val = [10, 20, 30, 40]))
    @test_throws PolarsError pivot(df2, "var", "id", "val")
    first_ones = sort(pivot(df2, "var", "id", "val"; agg = Base.first(element())), col("id"))
    @test first_ones[:a] == [10, 40]
    @test isequal(collect(first_ones[:b]), [30, missing])
    # a pair that isn't there is null
    gap = sort(pivot(filter(df2, col("val") != 20), "var", "id", "val"), col("id"))
    @test isequal(collect(gap[:b]), [30, missing])
    r2 = sort(pivot(df2, "var", "id", "val"; agg = Base.sum(element())), col("id"))
    @test r2[:a] == [30, 40]
    @test r2[:b] == [30, 0]

    # multiple `values` columns: column names combine value+on-value (auto behavior for >1 values)
    df3 = DataFrame((; id = [1, 2], var = ["a", "b"], v1 = [1, 2], v2 = [10, 20]))
    r3 = pivot(df3, "var", "id", ["v1", "v2"])
    @test Set(string.(Tables.columnnames(r3))) == Set(["id", "v1_a", "v1_b", "v2_a", "v2_b"])
    r3 = sort(r3, col("id"))
    @test isequal(r3[:v1_a], [1, missing])
    @test isequal(r3[:v1_b], [missing, 2])

    # Vector on/index/values args accepted alongside plain strings
    r4 = sort(pivot(df, ["var"], ["id"], ["val"]), col("id"))
    @test r4[:a] == r[:a]

    @test_throws ErrorException pivot(df, "var", "id", "val"; column_naming = :bogus)

    # zero-row input still resolves an `index`-only schema, across every integer index dtype
    # (py-polars test_pivot_empty_index_dtypes)
    df_empty = DataFrame((; index = Int32[], on = String[], values = Int64[]))
    r_empty = pivot(df_empty, "on", "index", "values")
    @test size(r_empty) == (0, 1)
    @test Tables.columnnames(r_empty) == (:index,)

    # `index` naming the same column twice (e.g. via a caller-built list) is a Step-5 abort-safety
    # check: a clean PolarsError, not a crash (py-polars test_duplicate_column_names_which_should_raise_14305)
    df_dup = DataFrame((; a = [1, 3, 2], c = ["a", "a", "a"], d = [7, 8, 9]))
    @test_throws PolarsError pivot(df_dup, "c", ["a", "a"], "d")
end

@testset "unnest" begin
    # basic single struct column, via the DataFrame convenience wrapper
    people = DataFrame((; id = [1, 2], info = [(name = "Alice", age = 30), (name = "Bob", age = 25)]))
    u = unnest(people, ["info"])
    @test Tables.columnnames(u) == (:id, :name, :age)
    @test u[:id] == [1, 2]
    @test u[:name] == ["Alice", "Bob"]
    @test u[:age] == [30, 25]

    # multiple struct columns unnested at once, each in field order
    multi = DataFrame(
        (;
            id = [1, 2],
            a = [(x = 1, y = 2), (x = 3, y = 4)],
            b = [(p = "q", r = "s"), (p = "t", r = "u")],
        )
    )
    um = unnest(multi, ["a", "b"])
    @test Tables.columnnames(um) == (:id, :x, :y, :p, :r)
    @test um[:x] == [1, 3]
    @test um[:p] == ["q", "t"]

    # separator: absent -> bare field name; present -> "<column><separator><field>"
    u_nosep = unnest(people, ["info"])
    @test Tables.columnnames(u_nosep) == (:id, :name, :age)
    u_sep = unnest(people, ["info"]; separator = "_")
    @test Tables.columnnames(u_sep) == (:id, :info_name, :info_age)
    @test u_sep[:info_name] == ["Alice", "Bob"]

    # struct-of-struct, one level deep: unnesting the outer column leaves the inner field
    # still struct-typed (does not recursively flatten) -- a second unnest is needed
    nested = DataFrame(
        (;
            id = [1, 2],
            outer = [(inner = (a = 1, b = 2), z = 100), (inner = (a = 3, b = 4), z = 200)],
        )
    )
    once = unnest(nested, ["outer"])
    @test Tables.columnnames(once) == (:id, :inner, :z)
    @test once[:inner][1] isa NamedTuple
    @test once[:inner][1].a == 1
    twice = unnest(once, ["inner"])
    @test Tables.columnnames(twice) == (:id, :a, :b, :z)
    @test twice[:a] == [1, 3]
    @test twice[:b] == [2, 4]

    # whole-row-null struct entry: unnests to `missing` fields, not an error.
    base = DataFrame((; id = [1, 2], s = [(a = 1, b = 2), (a = 3, b = 4)]))
    nulled = with_columns(base, alias(when(col("id") == 1, lit(missing), col("s")), "s"))
    @test isequal(nulled[:s], [missing, (a = 3, b = 4)])
    un = unnest(nulled, ["s"])
    @test Tables.columnnames(un) == (:id, :a, :b)
    @test isequal(un[:a], [missing, 3])
    @test isequal(un[:b], [missing, 4])

    # name collision -> a clean PolarsError, not a crash: two unnested fields sharing a name
    collide = DataFrame(
        (;
            id = [1, 2],
            a = [(v = 1,), (v = 2,)],
            b = [(v = 10,), (v = 20,)],
        )
    )
    @test_throws PolarsError unnest(collide, ["a", "b"])

    # name collision -> an unnested field colliding with an existing column
    collide2 = DataFrame((; v = [100, 200], a = [(v = 1,), (v = 2,)]))
    @test_throws PolarsError unnest(collide2, ["a"])

    # unnesting a nonexistent column errors (strict-by-name), not a silent no-op
    @test_throws PolarsError unnest(people, ["nope"])

    # unnesting a non-struct-typed column also errors cleanly
    @test_throws PolarsError unnest(people, ["id"])

    # empty frame: schema still gets flattened, zero rows
    empty_people = filter(people, col("id") == 999)
    @test size(empty_people) == (0, 2)
    u_empty = unnest(empty_people, ["info"])
    @test Tables.columnnames(u_empty) == (:id, :name, :age)
    @test size(u_empty) == (0, 3)

    # exercised via the LazyFrame path directly, not only the DataFrame wrapper
    lf = lazy(people)
    lf_result = unnest(lf, ["info"])
    @test lf_result isa Polars.LazyFrame
    collected = collect(lf_result)
    @test Tables.columnnames(collected) == (:id, :name, :age)
    @test collected[:name] == ["Alice", "Bob"]

    # ...and the LazyFrame path surfaces the same strict-by-name error, not a crash
    @test_throws PolarsError collect(unnest(lf, ["nope"]))

    # columns also accept Symbol identifiers
    u_sym = unnest(people, [:info])
    @test Tables.columnnames(u_sym) == Tables.columnnames(u)
end

@testset "transpose" begin
    # numeric-only frame: the fast `numeric_transpose` path
    numeric = DataFrame((; a = [1, 2, 3], b = [10, 20, 30]))
    t = transpose(numeric)
    @test size(t) == (2, 3)
    @test Tables.columnnames(t) == (:column_0, :column_1, :column_2)
    @test collect(t[:column_0]) == [1, 10]
    @test collect(t[:column_1]) == [2, 20]
    @test collect(t[:column_2]) == [3, 30]

    # mixed-dtype frame: the generic supertype-cast path (numeric + string -> all String)
    mixed = DataFrame((; a = [1, 2], b = ["x", "y"]))
    tm = transpose(mixed)
    @test size(tm) == (2, 2)
    @test collect(tm[:column_0]) == ["1", "x"]
    @test collect(tm[:column_1]) == ["2", "y"]

    # keep_names_as: prepends a column holding the original column names
    t_keep = transpose(numeric; keep_names_as = "orig")
    @test Tables.columnnames(t_keep) == (:orig, :column_0, :column_1, :column_2)
    @test collect(t_keep[:orig]) == ["a", "b"]

    # new_col_names: explicit names, one per original row (numeric has 3 rows -> 3 output cols)
    t_named = transpose(numeric; new_col_names = ["r1", "r2", "r3"])
    @test Tables.columnnames(t_named) == (:r1, :r2, :r3)

    # both keep_names_as and new_col_names together
    t_both = transpose(numeric; keep_names_as = "orig", new_col_names = ["r1", "r2", "r3"])
    @test Tables.columnnames(t_both) == (:orig, :r1, :r2, :r3)

    # new_col_names of the WRONG length (relative to numeric's row count, 3) -- a clean
    # PolarsError (ShapeMismatch from transpose_impl's own polars_ensure!), not an
    # index-out-of-bounds panic (live-verified; flagged as a real panic-risk candidate in
    # plans/definitive_guide_gap_closure.md)
    @test_throws PolarsError transpose(numeric; new_col_names = ["only_one", "two"])
    @test_throws PolarsError transpose(numeric; new_col_names = ["a", "b", "c", "d", "e"])

    # explicitly-empty new_col_names behaves like omitting it (auto-generated names)
    t_empty_names = transpose(numeric; new_col_names = String[])
    @test Tables.columnnames(t_empty_names) == (:column_0, :column_1, :column_2)

    # new_col_names also accepts Symbol identifiers
    t_named_sym = transpose(numeric; new_col_names = [:r1, :r2, :r3])
    @test Tables.columnnames(t_named_sym) == (:r1, :r2, :r3)

    # Struct column -- surfaces a clean PolarsError (analogous to the source's Object-dtype
    # polars_bail!, which this crate can never hit since the `object` Cargo feature isn't
    # enabled), not a crash
    df_struct = DataFrame((; id = [1, 2], info = [(name = "Alice", age = 30), (name = "Bob", age = 25)]))
    @test_throws PolarsError transpose(df_struct)

    # List column -- also a clean PolarsError (falls through to the generic supertype-cast path,
    # which can't cast a List to the frame's inferred supertype), not a crash
    listed_base = DataFrame((; g = ["a", "a", "b", "b"], x = [1, 2, 10, 20]))
    listed = agg(group_by(lazy(listed_base), "g"), Polars.implode(col("x"))) |> collect
    @test_throws PolarsError transpose(listed)

    # empty frame (0 rows, non-zero columns): errors rather than producing an empty result
    df = DataFrame((; a = [1, 2, 3], b = [10, 20, 30]))
    empty_df = filter(df, col("a") .> 999)
    @test size(empty_df) == (0, 2)
    @test_throws PolarsError transpose(empty_df)

    # truly empty (0 rows, 0 columns) frame also errors
    @test_throws PolarsError transpose(DataFrame(NamedTuple()))
end

@testset "element" begin
    # element() is only valid as the argument to an aggregate function passed to pivot's
    # `agg=` kwarg (it errors as "not allowed in this context" in a plain select) -- it stands
    # in for the values at each (index, on) cell being reduced.
    df = DataFrame((; id = [1, 1, 1, 2], var = ["a", "a", "b", "a"], val = [10, 20, 30, 40]))

    @test_throws PolarsError select(df, alias(Base.sum(element()), "total"))

    # sum aggregation of duplicates
    r_sum = sort(pivot(df, "var", "id", "val"; agg = Base.sum(element())), col("id"))
    @test r_sum[:a] == [30, 40]  # id=1: 10+20, id=2: 40
    @test r_sum[:b] == [30, 0]   # id=1: 30, id=2: 0 (missing)

    # mean aggregation of duplicates
    r_mean = sort(pivot(df, "var", "id", "val"; agg = mean(element())), col("id"))
    @test r_mean[:a] == [15.0, 40.0]  # id=1: mean(10,20), id=2: 40

    # max/min aggregation of duplicates
    r_max = sort(pivot(df, "var", "id", "val"; agg = Polars.max(element())), col("id"))
    @test r_max[:a] == [20, 40]
    r_min = sort(pivot(df, "var", "id", "val"; agg = Polars.min(element())), col("id"))
    @test r_min[:a] == [10, 40]
end

@testset "pivot output column order is deterministic" begin
    # `pivot` takes its new column names from a `unique` over the `on` columns. That defaulted to
    # `maintain_order = false`, so the *schema* varied run to run -- 6 distinct orders in 6 runs
    # at this size. The columns must come out in first-appearance order, every time.
    n = 60_000
    k = 30
    df = DataFrame(
        (;
            idx = [i % 40 for i in 1:n],
            on = ["g$(lpad(i % k, 2, '0'))" for i in 1:n],
            v = [Float64(i) for i in 1:n],
        )
    )

    orders = Set{Vector{String}}()
    for _ in 1:5
        push!(orders, Polars.names(pivot(df, "on", "idx", "v"; agg = Base.sum(element()))))
    end
    @test length(orders) == 1

    # First-appearance order, not sorted and not arbitrary: the frame is built so that "g01"
    # appears before "g02" before "g03".
    got = only(orders)
    @test got[1] == "idx"
    @test got[2:4] == ["g01", "g02", "g03"]

    # `maintain_order = false` must still give a *deterministic schema* -- it controls the row
    # order of the index, not whether the output has a stable set of columns.
    orders_unordered = Set{Vector{String}}()
    for _ in 1:5
        push!(
            orders_unordered,
            Polars.names(pivot(df, "on", "idx", "v"; agg = Base.sum(element()), maintain_order = false)),
        )
    end
    @test length(orders_unordered) == 1
end

@testset "an empty string is a value, not an option left out" begin
    df = DataFrame((; i = [1], a = [2], b = [3]))
    @test names(unpivot(df, ["i"]; variable_name = "")) == ["i", "", "value"]
    @test names(unpivot(df, ["i"]; value_name = "")) == ["i", "variable", ""]
    @test names(transpose(df; keep_names_as = ""))[1] == ""

    nested = DataFrame((; s = [(a = 1, b = 2)]))
    @test names(unnest(nested, ["s"])) == ["a", "b"]
    @test names(unnest(nested, ["s"]; separator = "")) == ["sa", "sb"]

    # used to give "v_right"
    @test_throws PolarsError innerjoin(DataFrame((; k = [1], v = [1])), DataFrame((; k = [1], v = [2])), "k"; suffix = "")

    @test sprint(io -> write_csv(io, df; line_terminator = "")) == "i,a,b1,2,3"
    path = write_temp_parquet(df)
    @test names(read_parquet(path; row_index_name = "")) == ["", "i", "a", "b"]
end

@testset "Options that are strings can be any AbstractString" begin
    s(x) = SubString("_" * x * "_", 2, ncodeunits(x) + 1)
    df = DataFrame((; id = [1, 1], k = ["x", "y"], v = [1, 2], w = [3, 4]))
    long = unpivot(df, ["id"]; on = ["v"], variable_name = s("var"), value_name = s("val"))
    @test names(long) == ["id", "var", "val"]
    @test names(pivot(df, "k", "id", ["v", "w"]; separator = s("-"))) == ["id", "v-x", "v-y", "w-x", "w-y"]
    days = DataFrame((; t = [DateTime(2020), DateTime(2020, 1, 3)]))
    @test size(upsample(days, "t"; every = s("1d"))) == (3, 1)
    text = DataFrame((; t = ["03/02/2020"]))
    @test collect(select(text, Strings.to_date(col("t"); format = s("%d/%m/%Y")))[1]) == [Date(2020, 2, 3)]
    @test collect(select(text, col("t") |> Strings.to_datetime(; format = s("%d/%m/%Y")))[1]) == [DateTime(2020, 2, 3)]
end

@testset "a single column name, or several without a vector" begin
    df = DataFrame((; i = [1, 2], l = [[1, 2], [3]], m = [[4, 5], [6]], s = [(a = 1, b = 2), (a = 3, b = 4)], t = [(c = 5,), (c = 6,)]))
    same(a, b) = isequal(Tables.columntable(a), Tables.columntable(b))
    for frame in (df, lazy(df)), (one, two, three) in (("l", "m", "s"), (:l, :m, :s), (SubString("l"), :m, "s"))
        @test same(collect(lazy(explode(frame, one))), explode(df, ["l"]))
        @test same(collect(lazy(explode(frame, one, two))), explode(df, ["l", "m"]))
        @test same(collect(lazy(unnest(frame, three))), unnest(df, ["s"]))
        @test names(collect(lazy(unnest(frame, three, "t")))) == ["i", "l", "m", "a", "b", "c"]
        @test names(collect(lazy(unnest(frame, three; separator = "_")))) == ["i", "l", "m", "s_a", "s_b", "t"]
        @test names(collect(lazy(drop(frame, one)))) == ["i", "m", "s", "t"]
        @test names(collect(lazy(drop(frame, one, two, three)))) == ["i", "t"]
        @test names(collect(lazy(drop(frame, one, "nope"; strict = false)))) == ["i", "m", "s", "t"]
        @test_throws PolarsError collect(lazy(drop(frame, one, "nope")))
    end
    wide = DataFrame((; id = [1, 2], a = [10, missing], b = [missing, 200]))
    for frame in (wide, lazy(wide))
        @test same(collect(lazy(unpivot(frame, "id"; on = :a))), unpivot(wide, ["id"]; on = ["a"]))
        @test collect(collect(lazy(drop_nulls(frame, "a")))[:id]) == [1]
        @test isempty(collect(collect(lazy(drop_nulls(frame, :a, "b")))[:id]))
    end
end
