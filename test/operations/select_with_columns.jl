@testset "select" begin
    df = DataFrame((; x = [1, 2, 3], y = [10, 20, 30]))

    # subset + computed/renamed column
    sel = select(df, col("x"), (col("y") * 2) |> alias("y2"))
    @test Tables.columnnames(sel) == (:x, :y2)
    @test sel[:x] == [1, 2, 3]
    @test sel[:y2] == [20, 40, 60]

    # plain String column name shorthand
    sel_str = select(df, "x")
    @test Tables.columnnames(sel_str) == (:x,)

    # wildcard selects every column
    wildcard = select(df, col("*"))
    @test Tables.columnnames(wildcard) == (:x, :y)

    # LazyFrame form agrees
    sel_lazy = select(lazy(df), col("x")) |> collect
    @test sel_lazy[:x] == sel_str[:x]

    # selecting non-existent column raises error
    @test_throws PolarsError select(df, col("nonexistent"))
end

@testset "with_columns" begin
    df = DataFrame((; x = [1, 2, 3], y = [10, 20, 30]))

    wc = with_columns(df, (col("x") + col("y")) |> alias("total"))
    @test Tables.columnnames(wc) == (:x, :y, :total)
    @test wc[:total] == [11, 22, 33]

    # multiple expressions in one call
    wc2 = with_columns(df, (col("x") * 2) |> alias("x2"), (col("y") * 2) |> alias("y2"))
    @test Tables.columnnames(wc2) == (:x, :y, :x2, :y2)
    @test wc2[:x2] == [2, 4, 6]
    @test wc2[:y2] == [20, 40, 60]

    # with_columns overwriting an existing column name
    wc_overwrite = with_columns(df, col("x") * 10 |> alias("x"))
    @test Tables.columnnames(wc_overwrite) == (:x, :y)
    @test wc_overwrite[:x] == [10, 20, 30]
    @test wc_overwrite[:y] == [10, 20, 30]

    # zero expressions is a genuine no-op, not an error (py-polars test_with_columns_empty)
    wc_empty = with_columns(df)
    @test Tables.columnnames(wc_empty) == (:x, :y)
    @test wc_empty[:x] == df[:x]
end

@testset "select duplicate output name (py-polars test_select_duplicate_name)" begin
    # this is a Step-5-priority abort-safety check: two expressions producing the same output
    # name must be a clean PolarsError, not a process abort -- it's caught by the query planner
    # before any data is touched
    df = DataFrame((; x = [1]))
    @test_throws PolarsError select(df, col("x"), col("x"))
end

@testset "Symbol column references (Julia-side P2.4)" begin
    # `_as_expr` (expr/expr.jl) coerces String *or* Symbol column references to `col(...)` and is
    # shared by every verb below, so `select(df, :x)` reaches `col` as a `String` rather than
    # hitting `MethodError: ncodeunits(::Symbol)` inside it.
    df = DataFrame((; x = [1, 2, 3], y = [10, 20, 30]))

    @test collect(select(df, :x)[1]) == [1, 2, 3]
    @test collect(filter(df, col(:x) > 1)[:x]) == [2, 3]
    @test collect(sort(df, :x; rev = true)[:x]) == [3, 2, 1]

    gb = group_by(lazy(df), :x)
    r = collect(agg(gb, Base.sum(col(:y))))
    @test sort(collect(r[:y])) == [10, 20, 30]

    df2 = DataFrame((; x = [1, 2], z = ["a", "b"]))
    @test collect(innerjoin(df, df2, :x)[:z]) == ["a", "b"]

    # curried `over`/`sort_by` also accept Symbol partition/by-keys
    dfg = DataFrame((; g = ["a", "a", "b"], x = [1, 2, 3]))
    r2 = select(dfg, alias(Base.sum(col("x")) |> over(:g), "s"))
    @test collect(r2[:s]) == [3, 3, 3]

    r3 = select(df, alias(col("x") |> sort_by(:y; rev = true), "sb"))
    @test collect(r3[:sb]) == [3, 2, 1]
end

@testset "select/with_columns accept a vector of expressions" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6]))

    @test Polars.names(select(df, [:a, :b])) == ["a", "b"]
    @test Polars.names(select(df, ["a", "c"])) == ["a", "c"]
    @test Polars.names(select(df, [col("a"), col("b") |> alias("bb")])) == ["a", "bb"]
    @test Polars.names(select(df, :a, [:b, :c])) == ["a", "b", "c"]

    @test collect(with_columns(df, [col("a") * 2 |> alias("a2")])[:a2]) == [2, 4]

    # A horizontal reduction (a function of `exprs...`) too.
    @test collect(select(df, sum_horizontal([col("a"), col("b")]) |> alias("s"))[:s]) == [4, 6]
end

@testset "lit is not flattened by _expr_vector" begin
    # A genuine list *value* reaches the plan through `lit`, which returns an `Expr` -- so
    # `_expr_flatten`'s `AbstractVector` branch never sees the raw `[1, 2, 3]`, only the `Expr`
    # `lit([1, 2, 3])` wraps it in. `lit` of a Julia vector builds a literal Series (one row per
    # element, not one list-per-row) -- unchanged from before this flattening rule existed.
    df = DataFrame((; a = [1, 2]))
    r = select(df, lit([1, 2, 3]) |> alias("l"))
    @test size(r) == (3, 1)
    @test collect(r[:l]) == [1, 2, 3]
end

# py-polars: operations/test_select.py::test_select_by_col_list
@testset "select: a list of columns" begin
    r = select(lazy(fruits_cars_df()), Base.sum(col(["A", "B"]))) |> collect
    @test names(r) == ["A", "B"]
    @test (collect(r[:A]), collect(r[:B])) == ([15], [15])
end

# py-polars: operations/test_select.py::test_select_empty, ::test_select_empty_list
@testset "select: nothing" begin
    # There is no frameless `pl.select`; a frame without columns plays that part.
    empty_df = DataFrame(NamedTuple())
    @test size(select(empty_df)) == (0, 0)
    @test size(select(empty_df, [])) == (0, 0)
end

# py-polars: operations/test_with_columns.py::test_with_columns
@testset "with_columns: mixed expressions and dtypes" begin
    df = DataFrame((; a = [1, 2, 3, 4], b = [0.5, 4, 10, 13], c = [true, true, false, true]))
    r = with_columns(
        df,
        alias(col("a") * col("b"), "d"),
        alias(!col("c"), "e"),
        alias(lit(Series("f", [3, 2, 1, 0])), "f"),
        alias(lit(true), "g"),
        alias(lit(Int32(1)), "h"),
        alias(lit(3.2), "i"),
        alias(col("a"), "j"),
        alias(lit(missing), "k"),
        alias(lit(DateTime(2001, 1, 1)), "l"),
    )
    expected = [
        "a" => [1, 2, 3, 4], "b" => [0.5, 4.0, 10.0, 13.0], "c" => [true, true, false, true],
        "d" => [0.5, 8.0, 30.0, 52.0], "e" => [false, false, true, false], "f" => [3, 2, 1, 0],
        "g" => fill(true, 4), "h" => Int32[1, 1, 1, 1], "i" => fill(3.2, 4), "j" => [1, 2, 3, 4],
        "k" => fill(missing, 4), "l" => fill(DateTime(2001, 1, 1), 4),
    ]
    @test names(r) == first.(expected)
    for (name, values) in expected
        @test isequal(collect(r[name]), values)
        @test eltype(r[name]) == eltype(values)
    end
end

# py-polars: operations/test_with_columns.py::test_with_columns_single_series
@testset "with_columns: a Series keeps its name" begin
    lf = lazy(DataFrame((; a = [1, 2])))
    b = Series("b", [3, 4])
    for out in (with_columns(lf, b) |> collect, with_columns(lf, lit(b)) |> collect, with_columns(collect(lf), [b]))
        @test names(out) == ["a", "b"]
        @test collect(out[:b]) == [3, 4]
    end
    @test names(select(lf, b, Series("c", ["x", "y"])) |> collect) == ["b", "c"]
    @test_throws PolarsError collect(with_columns(lf, Series("b", [1, 2, 3])))
end

# py-polars: operations/test_select.py::test_select_args_kwargs, ::test_select_named_inputs_reserved
# py-polars: operations/test_with_columns.py::test_with_columns
@testset "new columns as keywords" begin
    df = DataFrame((; foo = [1, 2], bar = [3, 4], ham = ["a", "b"]))
    for frame in (df, lazy(df))
        result(query) = query isa DataFrame ? query : collect(query)
        out = result(select(frame, "bar", "foo"; oof = "foo"))
        @test names(out) == ["bar", "foo", "oof"]
        @test collect(out[:oof]) == [1, 2]
        @test names(result(select(frame; oof = :foo))) == ["oof"]
        @test names(result(select(frame, ["ham", "bar"]; oof = col("foo") * 2, rab = col("bar") - 1))) == ["ham", "bar", "oof", "rab"]
        # a value that isn't a string or an expression is a literal
        out = result(with_columns(frame, col("ham") |> alias("ham2"); foo = col("foo") * 10, inputs = 1.5, structify = lit("x")))
        @test names(out) == ["foo", "bar", "ham", "ham2", "inputs", "structify"]
        @test collect(out[:foo]) == [10, 20]
        @test collect(out[:inputs]) == [1.5, 1.5]
        @test collect(out[:structify]) == ["x", "x"]
        out = result(agg(group_by(frame, "ham"; maintain_order = true), col("bar") |> max; n = len(), total = col("foo") |> sum, all = "foo"))
        @test names(out) == ["ham", "bar", "n", "total", "all"]
        @test collect(out[:total]) == [1, 2]
        @test collect(out[:all]) == [[1], [2]]
    end
    # A vector is a column of its values, where it is one list in py-polars. A Series takes the name of the keyword.
    out = with_columns(df; v = [5, 6], s = Series("other", [7, 8]), m = missing)
    @test collect(out[:v]) == [5, 6]
    @test collect(out[:s]) == [7, 8]
    @test isequal(collect(out[:m]), [missing, missing])
    windows = group_by_dynamic(DataFrame((; t = [Date(2024, 1, 1), Date(2024, 1, 1), Date(2024, 1, 2)], v = [1, 2, 4])), "t"; every = "1d")
    @test collect(agg(windows; total = col("v") |> sum)[:total]) == [3, 4]
    @test_throws ArgumentError select(df; n = nothing)
end
