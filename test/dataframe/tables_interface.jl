# Tables.jl interface conformance for `DataFrame`/`DataFrameColumns`, plus the column-name cache
# that positional access depends on.

@testset "Tables.columns is idempotent" begin
    # Anything `Tables.columns` returns must itself answer `Tables.columns` -- generic Tables.jl
    # machinery (`columntable`, `rows`, ...) re-normalizes a table before consuming it.
    df = DataFrame((; a = [1, 2], b = ["x", "y"]))
    cols = Tables.columns(df)
    @test Tables.columns(cols) === cols
    @test Tables.schema(cols) == Tables.schema(df)
end

@testset "column names are cached per handle" begin
    # An unmemoized `_column_names` call costs a ccall plus a full Arrow schema export and parse,
    # which would make positional column access O(ncols) *per column*. The cache is sound because
    # no C entry point renames/adds/drops a column of an existing frame in place.
    df = DataFrame((; a = [1, 2], b = ["x", "y"], c = [1.5, 2.5]))
    @test df.column_names === nothing # nothing computed until asked

    @test Tables.columnnames(df) == (:a, :b, :c)
    @test df.column_names == ["a", "b", "c"] # ... and memoized from then on
    @test Tables.columnnames(df) == (:a, :b, :c) # second read is served from the cache
    @test names(df) == ["a", "b", "c"]

    # positional access agrees with by-name access, cache or no cache
    @test collect(Tables.getcolumn(df, 1)) == [1, 2]
    @test collect(Tables.getcolumn(df, 3)) == [1.5, 2.5]
    @test collect(df[2]) == ["x", "y"]

    # a derived frame is a separate handle with its own (independent) cache
    dropped = drop(df, ["b"])
    @test dropped.column_names === nothing
    @test names(dropped) == ["a", "c"]
    @test names(df) == ["a", "b", "c"] # the original is untouched
end

@testset "DataFrame column indexing accepts any AbstractString" begin
    df = DataFrame((; abc = [1, 2, 3]))

    # a `SubString` is an `AbstractString` like any other, so it indexes the same way
    @test collect(df[SubString("abc_suffix", 1, 3)]) == [1, 2, 3]
    @test collect(get_column(df, SubString("abc_suffix", 1, 3))) == [1, 2, 3]

    # a missing column still raises, whichever spelling is used
    @test_throws PolarsError df["nope"]
    @test_throws PolarsError df[:nope]
end

@testset "tables with other columns share the compiled code" begin
    # A schema with the names and types as type parameters would have Julia compile everything that takes it anew.
    one, other = DataFrame((; a = [1])), DataFrame((; b = ["x"], c = [1.5]))
    @test typeof(Tables.columns(one)) == typeof(Tables.columns(other))
    @test typeof(Polars._TextTable(one)) == typeof(Polars._TextTable(other))
    @test Tables.schema(Polars._TextTable(other)) == Tables.Schema([:b, :c], [String, Float64], stored = true)
    # the public one has them
    @test Tables.schema(other) isa Tables.Schema{(:b, :c), Tuple{String, Float64}}
end

@testset "what is run when the package is precompiled raises no error" begin
    @test Polars._workload() === nothing
end
