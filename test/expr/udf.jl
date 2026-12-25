# SCAFFOLD: set this to `false` once `map_batches` works. The expected values below were checked
# against a prototype.
const SKIP_UDF = true

const ENGINES = (:in_memory, :streaming)

"""What `f()` raises, or `nothing`."""
function raised(f)
    try
        f()
    catch err
        return err
    end
    return nothing
end

"""The values of `expr` in a query on `table`."""
udf_values(table, expr; engine) = collect(collect(select(lazy(DataFrame(table)), alias(expr, "out")); engine)["out"])

@testset "map_batches: $engine" for engine in ENGINES
    values(table, expr) = udf_values(table, expr; engine)
    x = (; x = [1, 2, 3])

    @testset "inputs" begin
        @test values(x, map_batches(s -> 2 .* collect(s), col("x"); return_type = Int64)) == [2, 4, 6] skip = SKIP_UDF
        @test values(x, map_batches(s -> 2 .* collect(s), "x"; return_type = Int64)) == [2, 4, 6] skip = SKIP_UDF
        @test values(x, col("x") |> map_batches(s -> 2 .* collect(s); return_type = Int64)) == [2, 4, 6] skip = SKIP_UDF
        xy = (; x = [1, 2, 3], y = [10, 20, 30])
        @test values(xy, map_batches((a, b) -> collect(a) .+ collect(b), [col("x"), "y"]; return_type = Int64)) == [11, 22, 33] skip = SKIP_UDF
        @test isequal(values((; x = [1, missing, 3]), map_batches(s -> collect(s) .+ 1, col("x"); return_type = Int64)), [2, missing, 4]) skip = SKIP_UDF
        @test isequal(values((; x = ["é", missing]), map_batches(s -> collect(s) .* "ß", col("x"); return_type = String)), ["éß", missing]) skip = SKIP_UDF
        @test values((; x = Int[]), map_batches(s -> collect(s) .+ 1, col("x"); return_type = Int64)) == [] skip = SKIP_UDF
    end

    @testset "results: $T" for (T, result) in [
            Bool => [true, false, true], Float32 => Float32[1, 2, 3], String => ["a", "bé", ""],
            Date => Date(2024) .+ Day.(1:3), DateTime => DateTime(2024) .+ Day.(1:3),
            Vector{Int64} => [[1], [2, 2], Int[]], @NamedTuple{a::Int64, b::String} => [(a = i, b = "$i") for i in 1:3],
            Int64 => [missing, missing, missing],
        ]
        @test isequal(values(x, map_batches(s -> result, col("x"); return_type = T)), result) skip = SKIP_UDF
    end

    @testset "return_type" begin
        # Another type than the declared one is an error, even if it could be converted.
        @test raised(() -> values(x, map_batches(s -> string.(collect(s)), col("x"); return_type = Int64))) isa PolarsError skip = SKIP_UDF
        @test raised(() -> values(x, map_batches(s -> Int32.(collect(s)), col("x"); return_type = Int64))) isa PolarsError skip = SKIP_UDF
        # Left out: found by calling the function.
        @test values(x, map_batches(s -> string.(collect(s)), col("x"))) == ["1", "2", "3"] skip = SKIP_UDF
        @test collect_schema(select(lazy(DataFrame(x)), map_batches(s -> string.(collect(s)), col("x")))).types == (Union{Missing, String},) skip = SKIP_UDF
    end

    @testset "elementwise promises one value per row" begin
        @test raised(() -> values(x, map_batches(s -> repeat(collect(s), 2), col("x"); return_type = Int64, elementwise = true))) isa PolarsError skip = SKIP_UDF
    end

    @testset "groups, windows and filters" begin
        lf = lazy(DataFrame((; g = [1, 1, 2, 2, 3], x = [1, 2, 3, 4, 5])))
        by_group(expr) = collect(collect(sort(agg(group_by(lf, "g"), alias(expr, "out")), "g"); engine)["out"])
        @test by_group(map_batches(s -> sum(collect(s)), col("x"); return_type = Int64, returns_scalar = true)) == [3, 7, 5] skip = SKIP_UDF
        @test by_group(map_batches(s -> cumsum(collect(s)), col("x"); return_type = Int64)) == [[1, 3], [3, 7], [5]] skip = SKIP_UDF
        @test collect(collect(select(lf, over(map_batches(s -> cumsum(collect(s)), col("x"); return_type = Int64), col("g"))); engine)["x"]) == [1, 3, 3, 7, 5] skip = SKIP_UDF
        @test collect(collect(filter(lf, map_batches(s -> collect(s) .> 3, col("x"); return_type = Bool)); engine)["x"]) == [4, 5] skip = SKIP_UDF
    end

    @testset "a function that reuses its output buffer" begin
        # One buffer per thread. Its results must be copied, or later calls change the earlier ones.
        reuse(s) = (buffer = get!(() -> Int[], task_local_storage(), :buffer)::Vector{Int}; resize!(buffer, length(s)); buffer .= collect(s))
        lf = lazy(DataFrame((; g = repeat(1:1000; inner = 2), x = 1:2000)))
        @test reduce(vcat, collect(collect(sort(agg(group_by(lf, "g"), map_batches(reuse, col("x"); return_type = Int64)), "g"); engine)["x"])) == 1:2000 skip = SKIP_UDF
    end

    @testset "errors" begin
        failing() = map_batches(s -> throw(DomainError(-1, "désolé")), col("x"); return_type = Int64)
        @test occursin("désolé", raised(() -> values(x, failing())).message) skip = SKIP_UDF
        @test values(x, col("x")) == [1, 2, 3] # and the next query works
    end

    @testset "a query inside the function" begin
        inner(s) = only(collect(select(DataFrame((; q = collect(s))), sum(col("q")))["q"]))
        lf = lazy(DataFrame((; g = repeat(1:50, 20), x = 1:1000)))
        @test sum(collect(collect(agg(group_by(lf, "g"), map_batches(inner, col("x"); return_type = Int64, returns_scalar = true)); engine)["x"])) == sum(1:1000) skip = SKIP_UDF
    end

    @testset "sinks" begin
        mktempdir() do dir
            path = joinpath(dir, "out.parquet")
            doubled() = map_batches(s -> 2 .* collect(s), col("x"); return_type = Int64, elementwise = true)
            @test (sink_parquet(select(lazy(DataFrame(x)), doubled()), path); collect(read_parquet(path)["x"])) == [2, 4, 6] skip = SKIP_UDF
        end
    end
end

@testset "map_batches needs an expression" begin
    @test_throws ArgumentError map_batches(identity, [])
end

@testset "a function lives as long as something refers to it" begin
    function none_left()
        for i in 1:50
            expr = map_batches(s -> collect(s) .+ i, col("x"); return_type = Int64)
            collect(select(lazy(DataFrame((; x = [1]))), expr))
        end
        GC.gc()
        GC.gc()
        return isempty(Polars.LIVE_UDFS)
    end
    @test none_left() skip = SKIP_UDF
end

# SCAFFOLD: set this to `false` once `map_elements` works.
const SKIP_MAP_ELEMENTS = true

@testset "map_elements: $engine" for engine in ENGINES
    values(x, expr) = udf_values((; x), expr; engine)

    @test values([1, 2, 3], map_elements(x -> 2x + 1, col("x"); return_type = Int64)) == [3, 5, 7] skip = SKIP_MAP_ELEMENTS
    @test values([1, 2, 3], "x" |> map_elements(x -> 2x + 1; return_type = Int64)) == [3, 5, 7] skip = SKIP_MAP_ELEMENTS
    @test values([1, 2, 3], map_elements(string, col("x"))) == ["1", "2", "3"] skip = SKIP_MAP_ELEMENTS
    @test isequal(values(["a", "é", missing], map_elements(uppercase, col("x"); return_type = String)), ["A", "É", missing]) skip = SKIP_MAP_ELEMENTS
    @test values([Date(2023), Date(2024)], map_elements(year, col("x"); return_type = Int64)) == [2023, 2024] skip = SKIP_MAP_ELEMENTS
    @test values([[1, 2], [3]], map_elements(sum, col("x"); return_type = Int64)) == [3, 3] skip = SKIP_MAP_ELEMENTS

    # `f` doesn't see a `missing` unless asked to, and may return one either way.
    @test isequal(values([1, missing, 3], map_elements(x -> x + 1, col("x"); return_type = Int64)), [2, missing, 4]) skip = SKIP_MAP_ELEMENTS
    @test values([1, missing, 3], map_elements(x -> coalesce(x, 0), col("x"); return_type = Int64, skip_nulls = false)) == [1, 0, 3] skip = SKIP_MAP_ELEMENTS
    @test isequal(values([1, 2, 3], map_elements(x -> x == 2 ? missing : x, col("x"); return_type = Int64)), [1, missing, 3]) skip = SKIP_MAP_ELEMENTS

    # Nothing to infer an element type from.
    @test values(Int[], map_elements(x -> x + 1, col("x"); return_type = Int64)) == [] skip = SKIP_MAP_ELEMENTS
    @test isequal(values(Union{Missing, Int}[missing, missing], map_elements(x -> x + 1, col("x"); return_type = Int64)), [missing, missing]) skip = SKIP_MAP_ELEMENTS

    @test occursin("désolé", raised(() -> values([1], map_elements(x -> error("désolé"), col("x"); return_type = Int64))).message) skip = SKIP_MAP_ELEMENTS
end

# A mistake in what follows hangs or kills the process, so each case runs in one of its own.

"""Runs `script` in a new Julia process, and kills it if it takes longer than `limit` seconds."""
function run_udf_script(script; limit = 180)
    setup = """
    using Polars
    lf = lazy(DataFrame((; g = repeat(1:100, 100), x = 1:10_000)))
    run_with(f; engine) = collect(agg(group_by(lf, "g"), map_batches(f, col("x"); return_type = Int64, returns_scalar = true)); engine)
    """
    out, err = IOBuffer(), IOBuffer()
    cmd = `$(Base.julia_cmd()) --project=$(Base.active_project()) --startup-file=no --threads=2 -e $(setup * script)`
    process = run(pipeline(ignorestatus(cmd); stdout = out, stderr = err); wait = false)
    finished = timedwait(() -> process_exited(process), limit) === :ok
    finished || kill(process, Base.SIGKILL)
    wait(process)
    return (; ok = finished && success(process), out = String(take!(out)), err = String(take!(err)))
end

@testset "in a process of its own: $name" for (name, script) in [
        "the function collects garbage" => """
            for engine in (:in_memory, :streaming)
                run_with(s -> (GC.gc(false); sum(collect(s))); engine)
            end
            print("done")
            """,
        "the function prints and sleeps" => """
            for engine in (:in_memory, :streaming)
                run_with(s -> (println(stderr, "hi"); sleep(0.001); sum(collect(s))); engine)
            end
            print("done")
            """,
        "another task writes a file meanwhile" => """
            query = @async run_with(s -> (GC.gc(false); sum(collect(s))); engine = :in_memory)
            while !istaskdone(query)
                write_parquet(tempname(), DataFrame((; a = rand(100_000))))
                yield()
            end
            wait(query)
            print("done")
            """,
        "an interrupt" => """
            main = current_task()
            @async (sleep(0.5); schedule(main, InterruptException(); error = true))
            try
                run_with(s -> (sleep(0.05); sum(collect(s))); engine = :in_memory)
            catch err
                err isa InterruptException && print("done")
            end
            """,
    ]
    @test (r = run_udf_script(script); r.ok && r.out == "done") skip = SKIP_UDF
end

@testset "leaving Julia while a function runs" begin
    # The exit code was 0 even when Julia crashed at exit, so look at what it printed as well.
    script = """
    busy(s) = (for _ in 1:40; [rand(10) for _ in 1:200]; sleep(0.001); end; sum(collect(s)))
    @async run_with(busy; engine = :in_memory)
    sleep(0.5)
    print("leaving")
    """
    @test (r = run_udf_script(script); r.ok && r.out == "leaving" && !occursin("signal", r.err)) skip = SKIP_UDF
end
