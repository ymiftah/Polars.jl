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

    # select with zero expressions returns a fully empty DataFrame (0 rows, 0 cols) --
    # with no columns to carry a row count, there's nothing to preserve it against
    df_zero = select(df)
    @test size(df_zero) == (0, 0)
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

    # LazyFrame form agrees
    wc_lazy = with_columns(lazy(df), (col("x") + col("y")) |> alias("total")) |> collect
    @test wc_lazy[:total] == wc[:total]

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
    @test col(:x) isa Polars.Expr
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

    # A horizontal reduction (the @wrap_multi_expr_function family) too.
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

# py-polars: operations/test_select.py::test_select_by_col_list, ::test_select_args_kwargs
@testset "select: column lists, positional and renamed columns" begin
    r = select(lazy(fruits_cars_df()), Base.sum(col(["A", "B"]))) |> collect
    @test names(r) == ["A", "B"]
    @test (collect(r[:A]), collect(r[:B])) == ([15], [15])

    lf = lazy(DataFrame((; foo = [1, 2], bar = [3, 4], ham = ["a", "b"])))
    oof = alias(col("foo"), "oof")
    for (exprs, expected) in [
            (("foo",), ["foo" => [1, 2]]),
            ((["foo", "bar"],), ["foo" => [1, 2], "bar" => [3, 4]]),
            (("foo", "bar", "ham"), ["foo" => [1, 2], "bar" => [3, 4], "ham" => ["a", "b"]]),
            ((oof,), ["oof" => [1, 2]]),
            (("bar", "foo", oof), ["bar" => [3, 4], "foo" => [1, 2], "oof" => [1, 2]]),
        ]
        out = select(lf, exprs...) |> collect
        @test names(out) == first.(expected)
        @test [collect(out[n]) for n in names(out)] == last.(expected)
    end
end

# py-polars: operations/test_select.py::test_select_empty, ::test_select_empty_list, ::test_select_none, ::test_select_none_combined, ::test_select_named_inputs_reserved
@testset "select: nothing, a null literal and literal-only columns" begin
    # There is no frameless `pl.select`; a frame without columns plays that part.
    empty_df = DataFrame(NamedTuple())
    @test size(select(empty_df)) == (0, 0)
    @test size(select(empty_df, [])) == (0, 0)

    null_only = select(empty_df, lit(missing))
    @test size(null_only) == (1, 1)
    @test isequal(collect(null_only[1]), [missing])

    one = alias(lit(1), "one")
    r = select(empty_df, lit(missing), one)
    @test names(r) == ["literal", "one"]
    @test isequal(collect(r[1]), [missing])
    @test collect(r[2]) == [1]
    r = select(empty_df, one, lit(missing))
    @test names(r) == ["one", "literal"]
    @test collect(r[1]) == [1]
    @test isequal(collect(r[2]), [missing])

    named = select(empty_df, alias(lit(1.0), "inputs"), alias(lit("x"), "structify"))
    @test names(named) == ["inputs", "structify"]
    @test collect(named[:inputs]) == [1.0]
    @test collect(named[:structify]) == ["x"]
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

    lf = lazy(DataFrame((; x1 = [1, 2, 6], x2 = [1, 2, 3])))
    xs = Selectors.as_expr(Selectors.by_name("x1", "x2"))
    out = with_columns(
        lf,
        alias(as_struct(pct_change(xs, 1)), "pct_change"),
        alias(as_struct(suffix(Polars.max(col("*")), "_max")), "maxes"),
        alias(as_struct(col("^x.*\$")), "xcols"),
    ) |> collect
    @test names(out) == ["x1", "x2", "pct_change", "maxes", "xcols"]
    @test isequal(
        collect(out[:pct_change]),
        [(x1 = missing, x2 = missing), (x1 = 1.0, x2 = 1.0), (x1 = 2.0, x2 = 0.5)],
    )
    @test collect(out[:maxes]) == fill((x1_max = 6, x2_max = 3), 3)
    @test collect(out[:xcols]) == [(x1 = 1, x2 = 1), (x1 = 2, x2 = 2), (x1 = 6, x2 = 3)]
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

# py-polars: operations/test_with_columns.py::test_with_columns_seq, ::test_with_columns_scalar_20981, ::test_lazy_with_columns_to_select_28285, ::test_with_columns_invalid_type
@testset "with_columns: scalars broadcast, a frame is not an expression" begin
    df = DataFrame((; a = [1, 2]))
    r = with_columns(df, alias(lit(Int32(5)), "b"), alias(lit("foo"), "c"))
    @test collect(r[:b]) == [5, 5]
    @test eltype(r[:b]) == Int32
    @test collect(r[:c]) == ["foo", "foo"]

    lf = lazy(DataFrame((; a = [1.0, 2.0, 3.0])))
    @test collect((with_columns(lf, alias(lit(2.0), "a")) |> collect)[:a]) == [2.0, 2.0, 2.0]
    @test collect((with_columns(lf, mean(col("a"))) |> collect)[:a]) == [2.0, 2.0, 2.0]

    empty_lf = lazy(DataFrame(NamedTuple()))
    out = with_columns(with_columns(empty_lf, alias(int_range(0, 5), "a")), alias(lit(2), "a")) |> collect
    @test names(out) == ["a"]
    @test collect(out[:a]) == [2, 2, 2, 2, 2]

    @test_throws MethodError with_columns(lazy(df), lazy(df))
end

# py-polars: operations/test_select.py::test_select_duplicate_name
@testset "select: duplicate output name on a LazyFrame" begin
    lf = lazy(DataFrame((; x = [1])))
    @test_throws PolarsError collect(select(lf, "x", "x"))
end
