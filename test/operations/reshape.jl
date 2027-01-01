@testset "unpivot" begin
    # a custom `variable_name`/`value_name` that collides with an existing (non-`on`) column is a
    # clean PolarsError (py-polars test_unpivot_name_collides_with_existing_column)
    wide = DataFrame((; id = [1, 2], a = [10, 20], b = [100, 200]))
    @test_throws PolarsError unpivot(wide; index = ["id"], variable_name = "id")
end

@testset "pivot" begin
    df = DataFrame((; id = [1, 1, 2, 2], var = ["a", "b", "a", "b"], val = [10, 20, 30, 40]))

    @test_throws ErrorException pivot(df, "var", "id", "val"; column_naming = :bogus)

    # `index` naming the same column twice (e.g. via a caller-built list) is
    # a clean PolarsError, not a crash (py-polars test_duplicate_column_names_which_should_raise_14305)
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
    # index-out-of-bounds panic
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
    @test names(unpivot(df; index = ["i"], variable_name = "")) == ["i", "", "value"]
    @test names(unpivot(df; index = ["i"], value_name = "")) == ["i", "variable", ""]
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
    long = unpivot(df, ["v"]; index = ["id"], variable_name = s("var"), value_name = s("val"))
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
    for (frame, (one, two, three)) in ((df, ("l", "m", "s")), (lazy(df), (:l, :m, :s)), (df, (SubString("l"), :m, "s")))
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
        @test same(collect(lazy(unpivot(frame, :a; index = "id"))), unpivot(wide, ["a"]; index = ["id"]))
        @test collect(collect(lazy(drop_nulls(frame, "a")))[:id]) == [1]
        @test isempty(collect(collect(lazy(drop_nulls(frame, :a, "b")))[:id]))
    end
end

# py-polars: operations/test_unpivot.py::test_unpivot
@testset "unpivot: values, and no index at all" begin
    df = DataFrame((; A = ["a", "b", "c"], B = [1, 3, 5], C = [2, 4, 6]))
    out = unpivot(df, ["B", "C"]; index = "A")
    @test names(out) == ["A", "variable", "value"]
    @test collect(out[:A]) == ["a", "b", "c", "a", "b", "c"]
    @test collect(out[:variable]) == ["B", "B", "B", "C", "C", "C"]
    @test collect(out[:value]) == [1, 3, 5, 2, 4, 6]
    @test collect(unpivot(df, "B"; index = "A")[:value]) == [1, 3, 5]
    out = unpivot(df)
    @test names(out) == ["variable", "value"]
    @test collect(out[:variable]) == repeat(["A", "B", "C"], inner = 3)
    @test collect(out[:value]) == ["a", "b", "c", "1", "3", "5", "2", "4", "6"]
    named = unpivot(df; variable_name = "bar", value_name = "foo")
    @test names(named) == ["bar", "foo"]
    @test collect(named[:foo]) == ["a", "b", "c", "1", "3", "5", "2", "4", "6"]
end

# py-polars: operations/test_unpivot.py::test_unpivot_no_on, ::test_unpivot_raise_list,
# ::test_unpivot_empty_18170, ::test_unpivot_categorical, ::test_unpivot_index_not_found_23165
@testset "unpivot: dtypes and errors" begin
    r = collect(unpivot(lazy(DataFrame((; a = [1, 2, 3]))); index = "a"))
    @test names(r) == ["a", "variable", "value"]
    @test eltype.([r[:a], r[:variable], r[:value]]) == [Int64, String, Missing]
    @test size(r) == (0, 3)

    nested = lazy(DataFrame((; a = ["x", "y"], b = [["test", "test2"], ["test3", "test4"]])))
    @test_throws PolarsError collect(unpivot(nested))

    r = unpivot(DataFrame(NamedTuple()))
    @test names(r) == ["variable", "value"]
    @test eltype.([r[:variable], r[:value]]) == [String, Missing]

    df = DataFrame((; index = [0, 1], var"1" = ["a", "b"], var"2" = ["b", "c"]))
    df = with_columns(df, cast_categorical(col("1")), cast_categorical(col("2")))
    r = unpivot(df, ["1", "2"]; index = "index")
    @test names(select(r, Selectors.categorical())) == ["value"]
    @test eltype.([r[:index], r[:variable], r[:value]]) == [Int64, String, String]
    @test collect(r[:index]) == [0, 1, 0, 1]
    @test collect(r[:variable]) == ["1", "1", "2", "2"]
    @test collect(r[:value]) == ["a", "b", "b", "c"]

    @test_throws PolarsError unpivot(DataFrame((; a = [1])); index = "b")
end

# py-polars: operations/test_unpivot.py::test_unpivot_empty_on_25474
@testset "unpivot: no `on`, and an empty one" begin
    df = DataFrame((; a = ["x", "y"], b = [1, 3], c = [2, 4], d = ["str_a", "str_b"]))
    run(index, on) = unpivot(df, on; index, variable_name = "var", value_name = "val")
    r = run("a", nothing) # every other column
    @test collect(r[:var]) == ["b", "b", "c", "c", "d", "d"]
    @test collect(r[:val]) == ["1", "3", "2", "4", "str_a", "str_b"]
    r = run(["b", "a"], nothing)
    @test names(r) == ["b", "a", "var", "val"]
    @test collect(r[:b]) == [1, 3, 1, 3]
    @test collect(r[:var]) == ["c", "c", "d", "d"]
    @test collect(r[:val]) == ["2", "4", "str_a", "str_b"]
    # Nothing to unpivot
    for on in (String[], Selectors.boolean())
        r = run("a", on)
        @test names(r) == ["a", "var", "val"] && size(r, 1) == 0
    end
end

# py-polars: operations/test_transpose.py::test_transpose_supertype, ::test_transpose_tz_naive_and_tz_aware
@testset "transpose: a String supertype, and naive with time zone aware" begin
    r = transpose(DataFrame((; a = [1, 2, 3], b = ["foo", "bar", "ham"])))
    @test [name => collect(r[name]) for name in names(r)] == ["column_0" => ["1", "foo"], "column_1" => ["2", "bar"], "column_2" => ["3", "ham"]]
    df = DataFrame((; a = [DateTime(2020)], b = [DateTime(2020)]))
    zoned = with_columns(df, Dt.replace_time_zone(col("b"), "Asia/Kathmandu"))
    @test_throws PolarsError transpose(zoned)
end

# py-polars: operations/test_transpose.py::test_transpose_arguments, ::test_transpose_duplicate_names_24907
@testset "transpose: header and column names" begin
    df = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    values_ = [[1, 1], [2, 2], [3, 3]]
    header(out) = [name => collect(out[name]) for name in names(out)]
    @test header(transpose(df; keep_names_as = "column")) ==
        ["column" => ["a", "b"]; ["column_0", "column_1", "column_2"] .=> values_]
    @test header(transpose(df; new_col_names = ["a", "b", "c"])) == (["a", "b", "c"] .=> values_)
    @test header(transpose(df; keep_names_as = "foo", new_col_names = ["a", "b", "c"])) ==
        ["foo" => ["a", "b"]; ["a", "b", "c"] .=> values_]

    indexed = with_row_index(DataFrame((; x = ["a", "a", "b"])))
    @test_throws PolarsError transpose(indexed; new_col_names = ["x", "x", "x"])
end

# py-polars: dataframe/test_df.py::test_to_dummies, ::test_to_dummies_drop_first, ::test_to_dummies_drop_nulls
@testset "to_dummies" begin
    df = DataFrame((; foo = [1, 2, missing], bar = ["a", "b", "a"], ham = [1.5, NaN, 1.5]))

    out = to_dummies(df)
    @test names(out) == ["foo_1", "foo_2", "foo_null", "bar_a", "bar_b", "ham_1.5", "ham_NaN"]
    @test collect(out[:foo_null]) == [0, 0, 1]
    @test collect(out[:bar_a]) == [1, 0, 1]
    @test eltype(out[:bar_a]) == UInt8

    # only the columns asked for, given as a name, names or a selector
    for columns in ("bar", :bar, ["bar"], Selectors.string())
        out = to_dummies(df, columns)
        @test names(out) == ["foo", "bar_a", "bar_b", "ham"]
        @test collect(out[:bar_b]) == [0, 1, 0]
    end
    @test names(to_dummies(df, String[])) == names(df)
    @test names(to_dummies(df, ["bar", "foo"]; separator = "→")) ==
        ["foo→1", "foo→2", "foo→null", "bar→a", "bar→b", "ham"]

    @test names(to_dummies(df, ["foo", "bar"]; drop_first = true)) == ["foo_2", "foo_null", "bar_b", "ham"]
    @test names(to_dummies(df, "foo"; drop_nulls = true)) == ["foo_1", "foo_2", "bar", "ham"]
    out = to_dummies(df, "foo"; drop_first = true, drop_nulls = true)
    @test names(out) == ["foo_2", "bar", "ham"]
    @test collect(out[:foo_2]) == [0, 1, 0]

    @test size(to_dummies(head(df, 0))) == (0, 0)
    @test_throws ArgumentError to_dummies(df, "nope")
    @test_throws PolarsError to_dummies(DataFrame((; a = ["x"], a_x = [1])), "a") # the name exists already
    @test_throws MethodError to_dummies(lazy(df))
end

# py-polars: dataframe/test_df.py::test_unstack
@testset "unstack" begin
    df = DataFrame((; col1 = string.(collect("ABCDEFGHI")), col2 = collect(0:8), col3 = collect(-9:-1)))

    out = unstack(df; step = 3)
    @test names(out) == ["col1_0", "col1_1", "col1_2", "col2_0", "col2_1", "col2_2", "col3_0", "col3_1", "col3_2"]
    @test collect(out[:col1_1]) == ["D", "E", "F"]
    @test collect(out[:col3_2]) == [-3, -2, -1]

    out = unstack(df; step = 3, how = :horizontal)
    @test collect(out[:col1_1]) == ["B", "E", "H"]
    @test collect(out[:col2_2]) == [2, 5, 8]

    for columns in (["col2", "col3"], Selectors.integer())
        out = unstack(df; step = 3, how = :horizontal, columns)
        @test names(out) == ["col2_0", "col2_1", "col2_2", "col3_0", "col3_1", "col3_2"]
        @test collect(out[:col3_0]) == [-9, -6, -3]
    end

    # rows that don't divide evenly are filled up
    @test isequal(collect(unstack(df; step = 4, columns = "col2")[:col2_2]), [8, missing, missing, missing])
    out = unstack(df; step = 4, columns = ["col1", "col2"], fill_values = ["-", 0])
    @test collect(out[:col1_2]) == ["I", "-", "-", "-"]
    @test collect(out[:col2_2]) == [8, 0, 0, 0]
    @test isequal(collect(unstack(df; step = 2, how = :horizontal, columns = "col2")[:col2_1]), [1, 3, 5, 7, missing])
    # the numbers have as many digits as the last one
    @test names(unstack(DataFrame((; x = collect(1:11))); step = 1))[[1, 11]] == ["x_00", "x_10"]

    @test_throws ArgumentError unstack(df; step = 0)
    @test_throws ArgumentError unstack(df; step = 3, how = :diagonal)
    @test_throws ArgumentError unstack(df; step = 4, fill_values = [0])
    @test_throws ArgumentError unstack(head(df, 0); step = 3)
end

@testset "unpivot: a column twice, and the results of Python" begin
    df = DataFrame((; a = [1, 2], b = [3, 4]))
    @test columns_of(unpivot(df, ["a", "a"])) == (variable = fill("a", 4), value = [1, 2, 1, 2])
    @test columns_of(unpivot(df, ["a", "a"]; index = "b")) == (b = [3, 4, 3, 4], variable = fill("a", 4), value = [1, 2, 1, 2])
end

@testset "pivot and transpose with the names of Python" begin
    df = DataFrame((; g = ["a", "b"], x = [1, 2], o = [3, 1]))
    @test pivot(df; on = "g", index = "o", values = "x") == pivot(df, "g"; index = "o", values = "x")
    numbers = select(df, "x", "o")
    @test columns_of(transpose(numbers; include_header = true, header_name = "h", column_names = ["p", "q"])) ==
        (h = ["x", "o"], p = [1, 3], q = [2, 1])
    @test columns_of(transpose(df; include_header = true, column_names = "g")) == (column = ["x", "o"], a = [1, 3], b = [2, 1])
    @test names(transpose(numbers; column_names = ("c$i" for i in 1:9))) == ["c1", "c2"]
    @test names(transpose(numbers; header_name = "unused")) == ["column_0", "column_1"]
    @test_throws Exception transpose(df; column_names = "x") # not a column of strings
end
