# py-polars: dataframe/test_df.py and functions/test_functions.py
@testset "align_frames" begin
    df1 = DataFrame((; dt = [Date(2022, 9, 1), Date(2022, 9, 2), Date(2022, 9, 3)], x = [3.5, 4.0, 1.0], y = [10.0, 2.5, 1.5]))
    df2 = DataFrame((; dt = [Date(2022, 9, 2), Date(2022, 9, 3), Date(2022, 9, 1)], x = [8.0, 1.0, 3.5], y = [1.5, 12.0, 5.0]))
    df3 = DataFrame((; dt = [Date(2022, 9, 3), Date(2022, 9, 2)], x = [2.0, 5.0], y = [2.5, 2.0]))
    a, b, c = align_frames(df1, df2, df3; on = "dt")
    @test collect(a["dt"]) == collect(b["dt"]) == collect(c["dt"]) == collect(df1["dt"])
    @test collect(b["y"]) == [5.0, 1.5, 12.0]
    @test isequal(collect(c["x"]), [missing, 5.0, 2.0])
    a, b, c = align_frames([df1, df2, df3]; on = "dt", select = ["x", "y"], how = :inner, descending = true)
    @test columns_of(a) == (; x = [1.0, 4.0], y = [1.5, 2.5])
    @test columns_of(c) == (; x = [2.0, 5.0], y = [2.5, 2.0])
    x, y = align_frames(lazy(df3), lazy(df1); on = col("dt"), select = col("x"), how = "left")
    @test columns_of(collect(y)) == (; x = [4.0, 1.0])

    # Keys that are null or repeated.
    left, right = DataFrame((; k = [2, missing], l = ["p", "q"])), DataFrame((; k = [missing, 2, 2], r = ["a", "b", "c"]))
    l, r = align_frames(left, right; on = "k")
    @test isequal(columns_of(l), (; k = [missing, 2, 2], l = ["q", "p", "p"]))
    @test isequal(columns_of(r), (; k = [missing, 2, 2], r = ["a", "b", "c"]))

    @test align_frames(DataFrame[]; on = "k") == []
    @test_throws PolarsError align_frames(df1, left; on = "dt")
end

@testset "rows as dictionaries, tuples and a struct" begin
    df = DataFrame((; k = ["x", "y", "y"], n = [1, 2, missing], v = [0.5, 1.5, 2.5]))
    rows = to_dicts(df)
    @test isequal(rows[3], Dict("k" => "y", "n" => missing, "v" => 2.5))
    @test to_dicts(head(df, 0)) == []
    @test isequal(rows_by_key(df, "k")["y"], [(2, 1.5), (missing, 2.5)])
    @test isequal(rows_by_key(df, "k"; named = true, include_key = true)["x"], [Dict("k" => "x", "n" => 1, "v" => 0.5)])
    @test rows_by_key(df, ["k", "n"]; unique = true)[("x", 1)] == (0.5,)
    @test_throws Exception rows_by_key(df, "nope")
    s = to_struct(df, "s")
    @test Polars.name(s) == "s" && isequal(s[3], (k = "y", n = missing, v = 2.5))
    @test same_frame(unnest(s), df)

    parts = partition_by(df, "k"; as_dict = true)
    @test collect(keys(parts)) |> sort == [("x",), ("y",)]
    @test size(parts[("y",)]) == (2, 3)
    @test names(partition_by(df, "k", "v"; as_dict = true, include_key = false)[("x", 0.5)]) == ["n"]
end

@testset "insert_column and replace_column" begin
    df = DataFrame((; a = [1, 2], b = [3, 4]))
    s = Series("n", [7, 8])
    @test [names(insert_column(df, i, s)) for i in (0, 1, 2, -1)] == [["n", "a", "b"], ["a", "n", "b"], ["a", "b", "n"], ["a", "n", "b"]]
    @test columns_of(insert_column(df, 0, col("a") * 2 |> alias("n"))).n == [2, 4]
    @test_throws Exception insert_column(df, 3, s)
    @test_throws PolarsError insert_column(df, 0, Series("n", [7]))
    @test_throws PolarsError insert_column(df, 0, Series("a", [7, 8]))
    @test columns_of(replace_column(df, 1, s)) == (; a = [1, 2], n = [7, 8])
    @test names(replace_column(df, -2, s)) == ["n", "b"]
    @test_throws Exception replace_column(df, 2, s)
    @test names(df) == ["a", "b"]
end

@testset "clear, is_empty, equals" begin
    df = DataFrame((; a = [1, missing], t = ["x", "y"]))
    @test size(Polars.clear(df)) == (0, 2)
    @test dtype_names(Polars.clear(df)) == dtype_names(df)
    @test isequal(columns_of(Polars.clear(df, 2)), (; a = [missing, missing], t = [missing, missing]))
    @test size(collect(Polars.clear(lazy(df), 1))) == (1, 2)
    @test_throws ArgumentError Polars.clear(df, -1)
    @test is_empty(Polars.clear(df)) && !is_empty(df)
    @test equals(df, df)
    @test !equals(df, df; null_equal = false)
    @test !equals(df, reverse(df))
    @test !equals(df, rename(df, "a" => "b"))
end

@testset "hashes and chunks" begin
    df = DataFrame((; a = [1, 2, 1], t = ["x", "y", "x"]))
    hashes = collect(hash_rows(df, 42))
    @test eltype(hashes) == UInt64 && hashes[1] == hashes[3] != hashes[2]
    @test hashes != collect(hash_rows(df))
    two = concat([df, df])
    @test n_chunks(two) == 2
    @test n_chunks(two; strategy = :all) == [2, 2]
    @test n_chunks(rechunk(two)) == 1 && rechunk(two) == two
    @test chunk_lengths(two["a"]) == [3, 3]
    @test n_chunks(rechunk(two["a"])) == 1
end

@testset "one value for each row" begin
    df = DataFrame((; a = [1, 2, missing], b = [4, 5, 6], c = [0.5, missing, 1.5]))
    @test isequal(collect(fold((x, y) -> x .+ y, df)), [5.5, missing, missing])
    @test isequal(collect(sum_horizontal(df)), [5.5, 7.0, 7.5])
    @test isequal(collect(sum_horizontal(df; ignore_nulls = false)), [5.5, missing, missing])
    @test isequal(collect(mean_horizontal(df)), [5.5 / 3, 3.5, 3.75])
    @test isequal(collect(max_horizontal(df)), [4.0, 5.0, 6.0])
    @test isequal(collect(min_horizontal(df)), [0.5, 2.0, 1.5])
end

# py-polars: lazyframe/test_match_to_schema.py
@testset "match_to_schema" begin
    df = DataFrame((; a = Int32[1, 2], f = Float32[0.5, 1.5], s = [(x = 1,), (x = 2,)]))
    S = @NamedTuple{x::Int64}
    own = ["a" => Int32, "f" => Float32, "s" => S]
    @test same_frame(match_to_schema(df, own), df)
    # in the order of the schema
    @test names(match_to_schema(df, reverse(own))) == ["s", "f", "a"]
    wide = ["a" => Int64, "f" => Float64, "s" => S]
    @test_throws PolarsError match_to_schema(df, wide)
    @test_throws PolarsError match_to_schema(df, wide; integer_cast = :upcast)
    out = match_to_schema(df, wide; integer_cast = :upcast, float_cast = Dict("f" => :upcast))
    @test dtype_names(out)[1:2] == ["i64", "f64"]
    @test_throws PolarsError match_to_schema(df, own[1:2])
    @test names(match_to_schema(df, own[1:2]; extra_columns = :ignore)) == ["a", "f"]
    more = [own; "z" => String]
    @test_throws PolarsError match_to_schema(df, more)
    @test isequal(collect(match_to_schema(df, more; missing_columns = :insert)["z"]), [missing, missing])
    @test collect(match_to_schema(df, [own; "z" => Int32]; missing_columns = Dict("z" => col("a") * 2))["z"]) == [2, 4]
    fields = ["a" => Int32, "f" => Float32, "s" => @NamedTuple{y::String}]
    @test_throws PolarsError match_to_schema(df, fields; missing_struct_fields = :insert)
    out = match_to_schema(df, fields; missing_struct_fields = :insert, extra_struct_fields = :ignore)
    @test isequal(collect(out["s"]), [(y = missing,), (y = missing,)])
    @test_throws ArgumentError match_to_schema(df, own; extra_columns = :insert)
    @test collect(match_to_schema(lazy(df), own)) == df
end

@testset "to_struct: the name as a Symbol, and no options for max_horizontal" begin
    df = DataFrame((; a = [1, 2], b = [3, 0]))
    @test Polars.name(to_struct(df, :s)) == Polars.name(to_struct(df, "s")) == "s"
    @test max_horizontal(df) == [3, 2] && min_horizontal(df) == [1, 0]
end
