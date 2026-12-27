@testset "unpivot" begin
    wide = DataFrame((; id = [1, 2], a = [10, 20], b = [100, 200]))

    # a custom `variable_name`/`value_name` that collides with an existing (non-`on`) column is a
    # clean PolarsError (py-polars test_unpivot_name_collides_with_existing_column)
    @test_throws PolarsError unpivot(wide, ["id"]; variable_name = "id")
end

@testset "pivot" begin
    df = DataFrame((; id = [1, 1, 2, 2], var = ["a", "b", "a", "b"], val = [10, 20, 30, 40]))

    @test_throws ErrorException pivot(df, "var", "id", "val"; column_naming = :bogus)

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

    # new_col_names of the WRONG length (relative to numeric's row count, 3) -- a clean
    # PolarsError (ShapeMismatch from transpose_impl's own polars_ensure!), not an
    # index-out-of-bounds panic (live-verified; flagged as a real panic-risk candidate in
    # plans/definitive_guide_gap_closure.md)
    @test_throws PolarsError transpose(numeric; new_col_names = ["only_one", "two"])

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

# py-polars: operations/test_unpivot.py::test_unpivot
@testset "unpivot: values, and no index at all" begin
    df = DataFrame((; A = ["a", "b", "c"], B = [1, 3, 5], C = [2, 4, 6]))
    for out in (unpivot(df, "A"; on = ["B", "C"]), collect(unpivot(lazy(df), ["A"]; on = ["B", "C"])))
        @test names(out) == ["A", "variable", "value"]
        @test collect(out[:A]) == ["a", "b", "c", "a", "b", "c"]
        @test collect(out[:variable]) == ["B", "B", "B", "C", "C", "C"]
        @test collect(out[:value]) == [1, 3, 5, 2, 4, 6]
    end
    @test collect(unpivot(df, "A"; on = "B")[:value]) == [1, 3, 5]
    for out in (unpivot(df, String[]), collect(unpivot(lazy(df), String[])))
        @test names(out) == ["variable", "value"]
        @test collect(out[:variable]) == repeat(["A", "B", "C"], inner = 3)
        @test collect(out[:value]) == ["a", "b", "c", "1", "3", "5", "2", "4", "6"]
    end
    named = unpivot(df, String[]; variable_name = "bar", value_name = "foo")
    @test names(named) == ["bar", "foo"]
    @test collect(named[:foo]) == ["a", "b", "c", "1", "3", "5", "2", "4", "6"]
end

# py-polars: operations/test_unpivot.py::test_unpivot_projection_pd_7747, ::test_unpivot_no_on, ::test_unpivot_raise_list, ::test_unpivot_empty_18170, ::test_unpivot_categorical, ::test_unpivot_index_not_found_23165, ::test_unpivot_variable_value_name_25681, ::test_unpivot_projection_pushdown_schema_25720
@testset "unpivot: dtypes, errors and pushdown" begin
    lf = lazy(DataFrame((; number = [1, 2, 1, 2, 1], age = [40, 30, 21, 33, 45], weight = [100, 103, 95, 90, 110])))
    r = collect(select(unpivot(with_columns(lf, alias(col("age"), "wgt")), "number"; on = "wgt"), "number", "value"))
    @test collect(r[:number]) == [1, 2, 1, 2, 1]
    @test collect(r[:value]) == [40, 30, 21, 33, 45]

    r = collect(unpivot(lazy(DataFrame((; a = [1, 2, 3]))), "a"))
    @test names(r) == ["a", "variable", "value"]
    @test eltype.([r[:a], r[:variable], r[:value]]) == [Int64, String, Missing]
    @test size(r) == (0, 3)

    nested = lazy(DataFrame((; a = ["x", "y"], b = [["test", "test2"], ["test3", "test4"]])))
    @test_throws PolarsError collect(unpivot(nested, String[]))

    r = unpivot(DataFrame(NamedTuple()), String[])
    @test names(r) == ["variable", "value"]
    @test eltype.([r[:variable], r[:value]]) == [String, Missing]

    df = DataFrame((; index = [0, 1], var"1" = ["a", "b"], var"2" = ["b", "c"]))
    df = with_columns(df, cast_categorical(col("1")), cast_categorical(col("2")))
    r = unpivot(df, "index"; on = ["1", "2"])
    @test names(select(r, Selectors.categorical())) == ["value"]
    @test eltype.([r[:index], r[:variable], r[:value]]) == [Int64, String, String]
    @test collect(r[:index]) == [0, 1, 0, 1]
    @test collect(r[:variable]) == ["1", "1", "2", "2"]
    @test collect(r[:value]) == ["a", "b", "b", "c"]

    @test_throws PolarsError unpivot(DataFrame((; a = [1])), "b")

    left = lazy(DataFrame((; date = ["2025-01-01"], var"1" = [true])))
    right = lazy(DataFrame((; date = ["2025-01-01"], id = ["1"], x = [1.0])))
    q = leftjoin(unpivot(left, "date"; variable_name = "id", value_name = "mask"), right, ["date", "id"])
    @test collect_schema(q).names == (:date, :id, :mask, :x)
    @test nonmissingtype.(collect_schema(q).types) == (String, String, Bool, Float64)
    r = collect(q)
    @test [collect(r[i]) for i in 1:4] == [["2025-01-01"], ["1"], [true], [1.0]]
end

# py-polars: operations/test_unpivot.py::test_unpivot_empty_on_25474
@testset "unpivot: `on` picked by a selector, or empty" begin
    df = DataFrame((; a = ["x", "y"], b = [1, 3], c = [2, 4], d = ["str_a", "str_b"]))
    for frame in (identity, lazy)
        run(index, on) = collect(lazy(unpivot(frame(df), index; on, variable_name = "var", value_name = "val")))
        r = run("a", String[])
        # `String[]` means every other column. Upstream's `on=[]` (which is what its selector of no
        # columns expands to) unpivots nothing.
        @test collect(r[:var]) == ["b", "b", "c", "c", "d", "d"]
        @test collect(r[:val]) == ["1", "3", "2", "4", "str_a", "str_b"]
        r = run(["b", "a"], String[])
        @test names(r) == ["b", "a", "var", "val"]
        @test collect(r[:b]) == [1, 3, 1, 3]
        @test collect(r[:var]) == ["c", "c", "d", "d"]
        @test collect(r[:val]) == ["2", "4", "str_a", "str_b"]
    end
end

# py-polars: operations/test_unpivot.py::test_unpivot_predicate_pd, ::test_unpivot_filter_opt
@testset "unpivot followed by a filter" begin
    day_a, day_b = Date(2995, 4, 3), Date(2333, 4, 3)
    df = DataFrame((; a = ["x", "y", "z"], b = [1, 3, 1], c = [2, 4, 7], d = [day_a, day_a, day_b]))
    other = DataFrame((; a = [5, 2, 8, 2], b = [99, 33, 77, 44]))
    for frame in (identity, lazy)
        r = collect(lazy(filter(unpivot(frame(df), ["b", "a"]), col("b") == 1)))
        @test collect(r[:b]) == [1, 1, 1, 1]
        @test collect(r[:a]) == ["x", "z", "x", "z"]
        @test collect(r[:variable]) == ["c", "c", "d", "d"]
        @test collect(r[:value]) == [2, 7, 374466, 132675]
        r = collect(lazy(filter(unpivot(frame(df), ["b", "a"]; on = names(select(df, Selectors.date()))), col("b") == 1)))
        @test collect(r[:variable]) == ["d", "d"]
        @test collect(r[:value]) == [day_a, day_b]

        r = collect(lazy(filter(unpivot(frame(other), "a"; on = "b"), col("a") == 2)))
        @test names(r) == ["a", "variable", "value"]
        @test collect(r[:a]) == [2, 2]
        @test collect(r[:variable]) == ["b", "b"]
        @test collect(r[:value]) == [33, 44]
        r = collect(lazy(filter(unpivot(frame(other), ["b", "a"]; on = "b"), col("b") != 33)))
        @test collect(r[:b]) == [99, 77, 44]
        @test collect(r[:a]) == [5, 8, 2]
        @test collect(r[:value]) == [99, 77, 44]
    end
end

# py-polars: operations/test_transpose.py::test_transpose_supertype, ::test_transpose_tz_naive_and_tz_aware, ::test_transpose_struct, ::test_transpose_logical_data, ::test_transpose_multiple_chunks, ::test_nested_struct_transpose_21923
@testset "transpose: supertypes of temporal and struct columns" begin
    r = transpose(DataFrame((; a = [1, 2, 3], b = ["foo", "bar", "ham"])))
    @test [name => collect(r[name]) for name in names(r)] == ["column_0" => ["1", "foo"], "column_1" => ["2", "bar"], "column_2" => ["3", "ham"]]
    df = DataFrame((; a = [DateTime(2020)], b = [DateTime(2020)]))
    zoned = with_columns(df, Dt.replace_time_zone(col("b"), "Asia/Kathmandu"))
    @test_throws PolarsError transpose(zoned)

    structs = [(a = Date(2022, 1, 1), b = true), (a = Date(2022, 1, 2), b = false), (a = Date(2022, 1, 3), b = false)]
    r = transpose(DataFrame((; a = ["foo", "bar", "ham"], b = structs)))
    @test [collect(r[i]) for i in 1:3] == [["foo", "{2022-01-01,true}"], ["bar", "{2022-01-02,false}"], ["ham", "{2022-01-03,false}"]]
    r = transpose(DataFrame((; b = structs)))
    @test names(r) == ["column_0", "column_1", "column_2"]
    @test [only(r[i]) for i in 1:3] == structs
    r = transpose(
        DataFrame(
            (;
                a = [Date(2022, 2, 1), Date(2022, 2, 2), Date(2022, 1, 3)],
                b = [DateTime(2022, 1, 1), DateTime(2022, 1, 2), DateTime(2022, 1, 3)],
            )
        )
    )
    @test eltype(r[1]) == DateTime
    @test [collect(r[i]) for i in 1:3] == [
        [DateTime(2022, 2, 1), DateTime(2022, 1, 1)],
        [DateTime(2022, 2, 2), DateTime(2022, 1, 2)],
        [DateTime(2022, 1, 3), DateTime(2022, 1, 3)],
    ]

    one = DataFrame((; a = ["1"]))
    r = transpose(vstack(one, one))
    @test names(r) == ["column_0", "column_1"]
    @test (collect(r[1]), collect(r[2])) == (["1"], ["1"])

    nested = DataFrame((; x = [(a = (b = 1, c = 2),)]))
    @test Polars.item(transpose(nested)) == Polars.item(nested)
end

# py-polars: operations/test_transpose.py::test_transpose_arguments, ::test_transpose_categorical_data, ::test_transpose_name_from_column_13777, ::test_transpose_duplicate_names_24907
@testset "transpose: header and column names" begin
    df = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    values_ = [[1, 1], [2, 2], [3, 3]]
    header(out) = [name => collect(out[name]) for name in names(out)]
    @test header(transpose(df; keep_names_as = "column")) ==
        ["column" => ["a", "b"]; ["column_0", "column_1", "column_2"] .=> values_]
    @test header(transpose(df; new_col_names = ["a", "b", "c"])) == (["a", "b", "c"] .=> values_)
    @test header(transpose(df; keep_names_as = "foo", new_col_names = ["a", "b", "c"])) ==
        ["foo" => ["a", "b"]; ["a", "b", "c"] .=> values_]

    cats = DataFrame((; x = ["a", "b", "c", "d"], y = ["c", "g", "c", "d"], z = ["d", "b", "c", "d"]))
    cats = with_columns(cats, cast_categorical(col("x")), cast_categorical(col("y")), cast_categorical(col("z")))
    r = transpose(cats)
    @test names(select(r, Selectors.categorical())) == ["column_0", "column_1", "column_2", "column_3"]
    @test [collect(r[i]) for i in 1:4] == [["a", "c", "d"], ["b", "g", "b"], ["c", "c", "c"], ["d", "d", "d"]]
    # Upstream's `column_names="id"` takes the names from a column; here they are read off first.
    csv = read_csv(write_temp_csv(DataFrame((; id = ["hi"], kc = [3]))))
    r = transpose(select(csv, "kc"); new_col_names = collect(csv[:id]))
    @test names(r) == ["hi"]
    @test collect(r[:hi]) == [3]

    indexed = with_row_index(DataFrame((; x = ["a", "a", "b"])))
    @test_throws PolarsError transpose(indexed; new_col_names = ["x", "x", "x"])
end
