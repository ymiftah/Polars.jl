@testset "version" begin
    v = Polars.version()
    @test v == v"0.55.2"
end

@testset "PolarsError (Julia-side P2.3)" begin
    # FFI errors (via `polars_error`) raise an exported `PolarsError` carrying the raw polars-side
    # message unmodified, so callers can `catch` a polars-originated failure (a bad column name, an
    # unencodable cast, ...) specifically, rather than a plain `ErrorException` indistinguishable
    # from a bug in their own code.
    df = DataFrame((; x = [1, 2, 3]))
    err = try
        select(df, col("nonexistent"))
        nothing
    catch e
        e
    end
    @test err isa PolarsError
    @test occursin("nonexistent", err.message)
    @test startswith(sprint(showerror, err), "PolarsError: ")
end

@testset "nth: two that pick the same column raise" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6]))
    # a clean PolarsError, not a crash (py-polars functions/test_nth.py::test_nth_duplicate)
    @test_throws PolarsError select(df, nth(1), nth(1))
end

@testset "collect(::DataFrame) raises a message that names the right fix" begin
    df = DataFrame((; a = [1, 2, 3]))

    # Without an explicit method this falls through to Base's generic iteration and reports
    # `MethodError: no method matching length(::DataFrame)`, which points at the wrong thing.
    err = try
        collect(df)
    catch e
        e
    end
    @test err isa ArgumentError
    @test contains(err.msg, "already materialized")
    @test contains(err.msg, "df[name] for name in names(df)")
end
