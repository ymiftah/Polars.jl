cvals(df, e) = collect(select(df, alias(e, "r"))["r"])

# py-polars: functions/as_datatype/test_concat_list.py::test_list_concat, ::test_concat_list_with_lit
# py-polars: functions/as_datatype/test_concat_list.py::test_concat_list_empty_raises, ::test_list_concat_nulls
# py-polars: functions/as_datatype/test_concat_list.py::test_list_concat_supertype
# py-polars: functions/as_datatype/test_concat_list.py::test_categorical_list_concat_4762
@testset "concat_list: columns, literals, nulls, supertypes" begin
    df = DataFrame((; a = [[1, 2]], b = [[3, 4, 5]]))
    for e in (concat_list(["a", "b"]), concat_list([col("a"), col("b")]))
        @test isequal(cvals(df, e), [[1, 2, 3, 4, 5]])
    end

    n = DataFrame((; a = [1, 2, 3]))
    @test isequal(cvals(n, concat_list([col("a"), lit(1)])), [[1, 1], [2, 1], [3, 1]])
    @test isequal(cvals(n, concat_list([lit(1), col("a")])), [[1, 1], [1, 2], [1, 3]])
    @test_throws PolarsError with_columns(n, concat_list(Polars.Expr[]))

    nulls = DataFrame((; a = [["a", "b"], missing, ["c", "d", "e"], missing], t = [["x"], ["y"], missing, missing]))
    @test isequal(cvals(nulls, concat_list(["a", "t"])), [["a", "b", "x"], missing, missing, missing])

    u = DataFrame((; a = UInt8[1, 2], b = UInt16[10000, 20000]))
    out = cvals(u, concat_list([col(["a", "b"])]))
    @test eltype(out) == Vector{Union{Missing, UInt16}}
    @test isequal(out, [[1, 10000], [2, 20000]])

    cat_x = cast_categorical(col("x"))
    q = select(lazy(DataFrame((; x = ["a"]))), concat_list([cat_x, cat_x]))
    r = collect(q)
    @test isequal(collect(r["x"]), [["a", "a"]])
    @test size(select(explode(r, "x"), Selectors.categorical())) == (2, 1)
end

# py-polars: functions/as_datatype/test_concat_list.py::test_concat_list_in_agg_6397
@testset "concat_list in group_by agg" begin
    lf = lazy(DataFrame((; group = [1, 2, 2, 3], value = ["a", "b", "c", "d"])))
    r = sort(collect(agg(group_by(lf, "group"), concat_list([col("value")]))), "group")
    @test collect(r["group"]) == [1, 2, 3]
    @test isequal(collect(r["value"]), [[["a"]], [["b"], ["c"]], [["d"]]])
    r = sort(collect(agg(group_by(lf, "group"), alias(concat_list([implode(col("value"))]), "result"))), "group")
    @test isequal(collect(r["result"]), [["a"], ["b", "c"], ["d"]])
end

# py-polars: functions/as_datatype/test_concat_list.py::test_list_concat_rolling_window
@testset "concat_list of shifted columns" begin
    lags = ["A_lag_2", "A_lag_1", "A_lag_0"]
    lagged(df) = with_columns(df, [alias(shift(col("A"), i), "A_lag_$i") for i in 0:2]...)
    df = DataFrame((; A = [1.0, 2.0, 9.0, 2.0, 13.0]))
    out = cvals(lagged(df), concat_list(lags))
    @test isequal(
        out, [[missing, missing, 1.0], [missing, 1.0, 2.0], [1.0, 2.0, 9.0], [2.0, 9.0, 2.0], [9.0, 2.0, 13.0]],
    )

    r = select(lagged(DataFrame((; A = [[1.0], [2.0], [9.0], [2.0], [13.0]]))), col("*"), alias(concat_list(lags), "A_rolling"))
    @test size(r) == (5, 5)
    @test all(T -> nonmissingtype(T) == Vector{Union{Missing, Float64}}, Tables.schema(r).types)
    @test isequal(collect(r["A_rolling"]), [missing, missing, [1.0, 2.0, 9.0], [2.0, 9.0, 2.0], [9.0, 2.0, 13.0]])
end

# py-polars: functions/as_datatype/test_concat_list.py::test_concat_list_reverse_struct_fields
# py-polars: functions/as_datatype/test_concat_list.py::test_cross_join_concat_list_18587
@testset "concat_list of struct columns" begin
    s = select(
        DataFrame((; nums = [1, 2, 3, 4], letters = ["a", "b", "c", "d"])),
        col("nums"),
        alias(as_struct([col("letters"), col("nums")]), "combo"),
        alias(as_struct([col("nums"), col("letters")]), "reverse_combo"),
    )
    r1 = select(s, concat_list(["combo", "reverse_combo"]))
    r2 = select(s, concat_list(["combo", "combo"]))
    @test Tables.schema(r1) == Tables.schema(r2)
    @test isequal(collect(r1["combo"]), collect(r2["combo"]))
    @test isequal(collect(r1["combo"]), [fill((letters = string('a' + i - 1), nums = i), 2) for i in 1:4])

    lf = lazy(DataFrame((; u32 = UInt32[0, 1], str = ["a", "b"])))
    wrapped(name) = select(lf, alias(as_struct([col("*")]), name))
    q = crossjoin(crossjoin(wrapped("1"), wrapped("2")), wrapped("3"))
    out = collect(collect(select(q, concat_list(["1", "2", "3"])))["1"])
    vals = [(u32 = 0, str = "a"), (u32 = 1, str = "b")]
    @test isequal(out, [[a, b, c] for a in vals for b in vals for c in vals])
end

# py-polars: functions/as_datatype/test_concat_list.py::test_concat_list_empty, ::test_concat_list_empty_struct
# py-polars: functions/as_datatype/test_concat_list.py::test_concat_list_lit_first_returns_empty_df_26428
# py-polars: functions/as_datatype/test_concat_list.py::test_concat_list_broadcast_empty
@testset "concat_list on empty frames" begin
    for a in (Missing[], NamedTuple{(:b,), Tuple{Bool}}[])
        r = select(DataFrame((; a)), concat_list(["a"]))
        @test size(r) == (0, 1)
    end
    r = select(DataFrame((; a = String[])), concat_list([lit("b"), col("a")]))
    @test size(r) == (0, 1)
    @test Tables.schema(r).names == (:literal,)
    @test Tables.schema(r).types == (Vector{Union{Missing, String}},)
    r = select(DataFrame((; a = Float64[])), concat_list([lit(0.0), lit(0.0), col("a")]))
    @test size(r) == (0, 1)
    @test Tables.schema(r).names == (:literal,)
    @test Tables.schema(r).types == (Vector{Union{Missing, Float64}},)
end

# py-polars: functions/as_datatype/test_concat_list.py::test_datetime_broadcast_concat_list_23102
@testset "concat_list of a Datetime list literal" begin
    df = DataFrame((; timestamps = [[DateTime(2024, 1, 1)], [DateTime(2024, 1, 2)]]))
    new = DateTime(2024, 2, 1)
    for literal in (implode(lit([new])), lit([[new]]))
        r = with_columns(df, concat_list([col("timestamps"), literal]))
        @test Tables.schema(r).types == (Vector{Union{Missing, DateTime}},)
        @test isequal(collect(r["timestamps"]), [[DateTime(2024, 1, 1), new], [DateTime(2024, 1, 2), new]])
    end
end

# py-polars: functions/as_datatype/test_concat_list.py::test_list_function, ::test_list_function_w_scalars
@testset "concat_list as py-polars' pl.list: scalar, list and literal inputs" begin
    lf = lazy(
        DataFrame(
            (;
                a = [1, 2, missing], b = [4, 5, 6], c = [[1], [2, 3], missing], d = [[3, 4], [5], [6]],
                i = [0, 1, 2],
            )
        )
    )
    # names and inner types, leaving out whether a column allows `missing`
    function same_schema(q)
        planned, got = collect_schema(q), Tables.schema(collect(q))
        return planned.names == got.names && map(nonmissingtype, planned.types) == map(nonmissingtype, got.types)
    end
    # one list per row around a list value, which `pl.list` does and `concat_list` doesn't
    wrap(name) = over(implode(col(name)), col("i"))
    q = with_columns(
        lf, alias(concat_list([col("a"), col("b")]), "a_b"), alias(concat_list([wrap("c"), wrap("d")]), "c_d"),
    )
    r = collect(q)
    @test isequal(collect(r["a_b"]), [[1, 4], [2, 5], [missing, 6]])
    @test isequal(collect(r["c_d"]), [[[1], [3, 4]], [[2, 3], [5]], [missing, [6]]])
    @test same_schema(q)

    q = with_columns(lf, alias(concat_list([col("a"), col("b"), lit(3)]), "a_b_lit"))
    @test isequal(collect(collect(q)["a_b_lit"]), [[1, 4, 3], [2, 5, 3], [missing, 6, 3]])
    @test same_schema(q)

    q = select(lf, alias(concat_list([lit(Int32(1)), lit(Int32(2))]), "literals"))
    out = collect(collect(q)["literals"])
    @test eltype(out) == Vector{Union{Missing, Int32}}
    @test isequal(out, [[1, 2]])
    @test same_schema(q)
end
