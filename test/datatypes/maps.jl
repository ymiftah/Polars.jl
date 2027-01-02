# Columns of maps: Polars' type `Map`, and the functions of `Maps`.

@testset "Maps" begin
    entries = [[(key = "a", value = 1), (key = "b", value = 2)], @NamedTuple{key::String, value::Int}[], missing]
    df = select(DataFrame((; m = entries)), col("m") |> Lists.to_map)
    f(expr) = values_of(df, expr)
    @test isequal(f(col("m")), [Dict("a" => 1, "b" => 2), Dict(), missing])
    @test isequal(f(col("m") |> Maps.entries), entries)
    @test isequal(f(col("m") |> Maps.keys), [["a", "b"], [], missing])
    @test isequal(f(col("m") |> Maps.values), [[1, 2], [], missing])
    @test isequal(f(col("m") |> Maps.lengths), [2, 0, missing])
    @test isequal(f(col("m") |> Maps.contains_key("a")), [true, false, missing])
    @test isequal(f(col("m") |> Maps.get("b")), [2, missing, missing])
    @test_throws PolarsError f(col("m") |> Maps.get(1))
    @test_throws PolarsError select(DataFrame((; x = [1])), col("x") |> Maps.keys)
end

@testset "dictionaries as values" begin
    # With names as keys, a dictionary is a struct, and any other is a map.
    df = DataFrame((; m = [Dict(1 => "x"), Dict(2 => missing), missing]))
    @test isequal(collect(df["m"]), [Dict(1 => "x"), Dict(2 => missing), missing])
    @test isequal(df[1, "m"], Dict(1 => "x"))
    @test occursin("{1 => \"x\"}", sprint(show, MIME("text/plain"), df))
    mktempdir() do dir
        for (write, read, name) in ((write_parquet, read_parquet, "m.parquet"), (write_ipc, read_ipc, "m.arrow"))
            path = joinpath(dir, name)
            write(df, path)
            @test same_frame(read(path), df)
        end
    end
end
