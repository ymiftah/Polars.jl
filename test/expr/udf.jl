using CategoricalArrays, TimeZones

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

struct UnshowableError <: Exception end
Base.showerror(::IO, ::UnshowableError) = error("can't show this")

@testset "map_batches: $engine" for engine in ENGINES
    values(table, expr) = udf_values(table, expr; engine)
    x = (; x = [1, 2, 3])

    @testset "inputs" begin
        @test values(x, map_batches(s -> 2 .* collect(s), col("x"); return_type = Int64)) == [2, 4, 6]
        @test values(x, map_batches(s -> 2 .* collect(s), "x"; return_type = Int64)) == [2, 4, 6]
        @test values(x, col("x") |> map_batches(s -> 2 .* collect(s); return_type = Int64)) == [2, 4, 6]
        xy = (; x = [1, 2, 3], y = [10, 20, 30])
        @test values(xy, map_batches((a, b) -> collect(a) .+ collect(b), [col("x"), "y"]; return_type = Int64)) == [11, 22, 33]
        @test isequal(values((; x = [1, missing, 3]), map_batches(s -> collect(s) .+ 1, col("x"); return_type = Int64)), [2, missing, 4])
        @test isequal(values((; x = ["é", missing]), map_batches(s -> collect(s) .* "ß", col("x"); return_type = String)), ["éß", missing])
        @test values((; x = Int[]), map_batches(s -> collect(s) .+ 1, col("x"); return_type = Int64)) == []
    end

    @testset "results: $T" for (T, result) in [
            Bool => [true, false, true], Float32 => Float32[1, 2, 3], String => ["a", "bé", ""],
            Date => Date(2024) .+ Day.(1:3), DateTime => DateTime(2024) .+ Day.(1:3),
            Vector{Int64} => [[1], [2, 2], Int[]], @NamedTuple{a::Int64, b::String} => [(a = i, b = "$i") for i in 1:3],
            Int64 => [missing, missing, missing],
        ]
        @test isequal(values(x, map_batches(s -> result, col("x"); return_type = T)), result)
    end

    @testset "results that aren't a plain Vector" begin
        returning(result) = values(x, map_batches(s -> result, col("x"); return_type = Int64))
        @test returning(1:3) == [1, 2, 3]
        @test returning(Any[1, 2, 3]) == [1, 2, 3]
        @test returning(Series("another name", [1, 2, 3])) == [1, 2, 3]
        @test returning(7) == [7]
        @test isequal(returning(missing), [missing])
        @test returning(Union{}[]) == []
        @test values(x, map_batches(s -> s .> 1, col("x"); return_type = Bool)) == [false, true, true]
        @test values(x, map_batches(identity, col("x"))) == [1, 2, 3]
        @test occursin("returned `nothing`", raised(() -> returning(nothing)).message)
        floats(result) = values(x, map_batches(s -> result, col("x"); return_type = Float64))
        @test floats(Union{Int64, Float64}[1, 2.5, 3]) == [1, 2.5, 3]
        @test isequal(floats(Union{Missing, Int64, Float64}[1, 2.5, missing]), [1, 2.5, missing])
        # `collect` doesn't make a `Vector` of this one.
        labels = categorical(["a", "b", "a"])
        @test values(x, map_batches(s -> labels, col("x"))) == labels
    end

    @testset "the column keeps its name" begin
        for f in (s -> Series("another name", collect(s)), collect), elementwise in (false, true)
            lf = select(lazy(DataFrame(x)), map_batches(f, col("x"); return_type = Int64, elementwise))
            @test names(collect(lf; engine)) == ["x"]
        end
    end

    @testset "return_type" begin
        # Another type than the declared one is an error, even if it could be converted.
        @test raised(() -> values(x, map_batches(s -> string.(collect(s)), col("x"); return_type = Int64))) isa PolarsError
        @test raised(() -> values(x, map_batches(s -> Int32.(collect(s)), col("x"); return_type = Int64))) isa PolarsError
        # Left out: found by calling the function.
        @test values(x, map_batches(s -> string.(collect(s)), col("x"))) == ["1", "2", "3"]
        @test collect_schema(select(lazy(DataFrame(x)), map_batches(s -> string.(collect(s)), col("x")))).types == (Union{Missing, String},)
        # One expression can be used on columns of several types.
        same = map_batches(identity, col("x"))
        @test values(x, same) == [1, 2, 3]
        @test values((; x = ["a", "é"]), same) == ["a", "é"]
    end

    @testset "elementwise promises one value per row" begin
        @test raised(() -> values(x, map_batches(s -> repeat(collect(s), 2), col("x"); return_type = Int64, elementwise = true))) isa PolarsError
    end

    @testset "groups, windows and filters" begin
        lf = lazy(DataFrame((; g = [1, 1, 2, 2, 3], x = [1, 2, 3, 4, 5])))
        by_group(expr) = collect(collect(sort(agg(group_by(lf, "g"), alias(expr, "out")), "g"); engine)["out"])
        @test by_group(map_batches(s -> sum(collect(s)), col("x"); return_type = Int64, returns_scalar = true)) == [3, 7, 5]
        @test by_group(map_batches(s -> cumsum(collect(s)), col("x"); return_type = Int64)) == [[1, 3], [3, 7], [5]]
        @test collect(collect(select(lf, over(map_batches(s -> cumsum(collect(s)), col("x"); return_type = Int64), col("g"))); engine)["x"]) == [1, 3, 3, 7, 5]
        @test collect(collect(filter(lf, map_batches(s -> collect(s) .> 3, col("x"); return_type = Bool)); engine)["x"]) == [4, 5]
    end

    @testset "a value for each row or group" begin
        lf = lazy(DataFrame((; g = [1, 1, 2], x = [1, 2, 3])))
        total = map_batches(s -> sum(collect(s)), col("x"); return_type = Int64, returns_scalar = true)
        repeated(expr) = collect(collect(with_columns(lf, alias(expr, "out")); engine)["out"])
        @test repeated(total) == [6, 6, 6]
        @test repeated(over(total, col("g"))) == [3, 3, 3]
        # A vector counts as several values, so a list needs another one around it.
        reversed(s) = [reverse(collect(s))]
        lists = map_batches(reversed, col("x"); return_type = Vector{Int64}, returns_scalar = true)
        @test collect(collect(sort(agg(group_by(lf, "g"), lists), "g"); engine)["x"]) == [[2, 1], [3]]
    end

    @testset "a function that reuses its output buffer" begin
        # One buffer per thread. Its results must be copied, or later calls change the earlier ones.
        # `Series` shares the memory of `Float16` as well, though `polars_series_new_primitive` can't take it.
        for T in (Int64, Float16, Bool, Date, String, Vector{Int64})
            column = T === Date ? Date(2024) .+ Day.(1:2000) : T === String ? string.(1:2000) :
                T === Vector{Int64} ? [[i] for i in 1:2000] : T === Bool ? isodd.(cld.(1:2000, 3)) : T.(1:2000)
            function reuse(s)
                buffer = get!(() -> T[], task_local_storage(), (:buffer, T))::Vector{T}
                return copyto!(resize!(buffer, length(s)), collect(s))
            end
            lf = lazy(DataFrame((; g = repeat(1:1000; inner = 2), x = column)))
            groups = agg(group_by(lf, "g"), map_batches(reuse, col("x"); return_type = T))
            @test reduce(vcat, collect(collect(sort(groups, "g"); engine)["x"])) == column
        end
    end

    @testset "errors" begin
        failing() = map_batches(s -> throw(DomainError(-1, "désolé")), col("x"); return_type = Int64)
        @test occursin("désolé", raised(() -> values(x, failing())).message)
        @test values(x, col("x")) == [1, 2, 3] # and the next query works
        # Even if the exception can't be shown.
        unshowable() = map_batches(s -> throw(UnshowableError()), col("x"); return_type = Int64)
        @test occursin("UnshowableError", raised(() -> values(x, unshowable())).message)
        # A type that has no Julia counterpart, before one that has.
        decimals = [cast_decimal(col("x"), 10, 2), col("x")]
        @test occursin("unknown schema format", raised(() -> values(x, map_batches((a, b) -> b, decimals; return_type = Int64))).message)
    end

    @testset "a query inside the function" begin
        inner(s) = only(collect(select(DataFrame((; q = collect(s))), sum(col("q")))["q"]))
        lf = lazy(DataFrame((; g = repeat(1:50, 20), x = 1:1000)))
        @test sum(collect(collect(agg(group_by(lf, "g"), map_batches(inner, col("x"); return_type = Int64, returns_scalar = true)); engine)["x"])) == sum(1:1000)
    end

    @testset "sinks" begin
        mktempdir() do dir
            path = joinpath(dir, "out.parquet")
            doubled() = map_batches(s -> 2 .* collect(s), col("x"); return_type = Int64, elementwise = true)
            @test (sink_parquet(select(lazy(DataFrame(x)), doubled()), path); collect(read_parquet(path)["x"])) == [2, 4, 6]
        end
    end
end

@testset "wrong arguments of map_batches" begin
    @test_throws ArgumentError map_batches(identity, [])
    for T in (Integer, Any, NamedTuple, Tuple, Vector, Union{Int64, String})
        @test occursin("must be a concrete type", raised(() -> map_batches(identity, "x"; return_type = T)).msg)
    end
    @test occursin("no counterpart in polars", raised(() -> map_batches(identity, "x"; return_type = BigFloat)).msg)
    @test_throws PolarsError map_batches(identity, "x"; elementwise = true, returns_scalar = true)
end

@testset "a function lives as long as something refers to it" begin
    function none_left(map_with, f)
        for i in 1:50
            expr = map_with(f(i), col("x"); return_type = Int64)
            collect(select(lazy(DataFrame((; x = [1]))), expr))
        end
        GC.gc()
        GC.gc()
        return isempty(Polars.LIVE_UDFS)
    end
    @test none_left(map_batches, i -> (s -> collect(s) .+ i))
    @test none_left(map_elements, i -> (x -> x + i))
end

@testset "map_elements: $engine" for engine in ENGINES
    values(x, expr) = udf_values((; x), expr; engine)

    @testset "one value at a time" begin
        @test values([1, 2, 3], map_elements(x -> 2x + 1, col("x"); return_type = Int64)) == [3, 5, 7]
        @test values([1, 2, 3], "x" |> map_elements(x -> 2x + 1; return_type = Int64)) == [3, 5, 7]
        @test values(["a", "é"], map_elements(uppercase, col("x"); return_type = String)) == ["A", "É"]
        @test values([Date(2023), Date(2024)], map_elements(year, col("x"); return_type = Int64)) == [2023, 2024]
        @test values([[1, 2], [3]], map_elements(sum, col("x"); return_type = Int64)) == [3, 3]
        @test values([(; a = 1, b = 2)], map_elements(x -> x.a + x.b, col("x"); return_type = Int64)) == [3]
        @test values([1, 2], map_elements(x -> collect(1:x), col("x"); return_type = Vector{Int64})) == [[1], [1, 2]]
        many = 1:100_000 # more than one batch
        @test values(collect(many), map_elements(x -> 2x, col("x"); return_type = Int64)) == 2 .* many
    end

    @testset "missing" begin
        plus_one(; kwargs...) = map_elements(x -> x + 1, col("x"); kwargs...)
        for kwargs in ((; return_type = Int64), (;))
            @test isequal(values([1, missing, 3], plus_one(; kwargs...)), [2, missing, 4])
            @test isequal(values(Union{Missing, Int}[missing, missing], plus_one(; kwargs...)), [missing, missing])
            @test isequal(values([1, 2, 3], map_elements(x -> x == 2 ? missing : x, col("x"); kwargs...)), [1, missing, 3])
            @test values([1, missing, 3], map_elements(x -> coalesce(x, 0), col("x"); skip_nulls = false, kwargs...)) == [1, 0, 3]
        end
        @test isequal(values(["a", missing], map_elements(uppercase, col("x"); return_type = String)), ["A", missing])
        seen = Threads.Atomic{Int}(0)
        values([1, missing, 3], map_elements(x -> (Threads.atomic_add!(seen, 1); x), col("x"); return_type = Int64))
        @test seen[] == 2
    end

    @testset "return_type" begin
        @test values([1, 2, 3], map_elements(string, col("x"))) == ["1", "2", "3"]
        # Results are converted, as in an assignment.
        half = map_elements(x -> iseven(x) ? x ÷ 2 : x / 2, col("x"); return_type = Float64)
        @test values([1, 2, 3], half) == [0.5, 1.0, 1.5]
        @test values(["a-b"], map_elements(x -> first(split(x, "-")), col("x"); return_type = String)) == ["a"]
        @test occursin("InexactError", raised(() -> values([1], map_elements(x -> x / 2, col("x"); return_type = Int64))).message)
        # No rows, also if Julia can't tell the type of the result.
        for f in (x -> x + 1, x -> Base.inferencebarrier(x)), kwargs in ((; return_type = Int64), (;))
            lf = select(lazy(DataFrame((; x = Int[]))), map_elements(f, col("x"); kwargs...))
            @test collect_schema(lf).types == (Union{Missing, Int64},)
            @test isempty(collect(collect(lf; engine)["x"]))
        end
        @test_throws ArgumentError map_elements(identity, "x"; return_type = Integer)
        # polars' made-up value is 1.
        unlucky(; kwargs...) = map_elements(x -> x == 1 ? missing : x, col("x"); kwargs...)
        @test isequal(values([1, 2], unlucky(; return_type = Int64)), [missing, 2])
        @test occursin("only nulls", raised(() -> values([1, 2], unlucky())).message)
    end

    @testset "a column of many rows" begin
        # These are converted in blocks. The results must not depend on it.
        n = 2 * Polars.MAP_BLOCK + 3
        x = collect(1:n)
        nulls = [i == n - 1 ? missing : i for i in x]
        for return_type in (Int64, nothing)
            @test values(x, map_elements(x -> x + 1, col("x"); return_type)) == x .+ 1
            @test isequal(values(nulls, map_elements(x -> x + 1, col("x"); return_type)), nulls .+ 1)
            @test values([[i, i] for i in x], map_elements(sum, col("x"); return_type)) == 2 .* x
        end
        # only the last block has another type
        @test isequal(values(x, map_elements(x -> x == n ? missing : x, col("x"))), [x[1:(end - 1)]; missing])
        @test values(x, map_elements(x -> x == n ? 0.5 : float(x), col("x"))) == [x[1:(end - 1)]; 0.5]
    end

    @testset "several columns" begin
        xy = (; x = [1, 2, 3], y = [4, missing, 6])
        product = map_elements(row -> row.x * row.y, as_struct([col("x"), col("y")]); return_type = Int64)
        @test isequal(udf_values(xy, product; engine), [4, missing, 18])
        @test_throws ArgumentError map_elements(*, [col("x"), col("y")]; return_type = Int64)
    end

    @testset "time zones" begin
        # `return_type` can't say which one.
        @test_throws ArgumentError map_elements(identity, "x"; return_type = ZonedDateTime)
        noon = ZonedDateTime(2024, 1, 1, 12, tz"Europe/Paris")
        later = map_elements(x -> x + Hour(1), col("x"))
        @test isequal(values([noon, missing], later), [noon + Hour(1), missing])
        # Without a value, a column's type doesn't say either.
        table = lazy(DataFrame((; x = [noon, missing])))
        for f in (is_null(col("x")), is_null(col("x")) & is_not_null(col("x")))
            lf = select(filter(table, f), map_batches(s -> collect(s) .+ Hour(1), col("x")))
            @test all(ismissing, collect(collect(lf; engine)["x"]))
        end
    end

    @testset "in groups" begin
        lf = lazy(DataFrame((; g = [1, 1, 2], x = [1, 2, 3])))
        double = map_elements(x -> 2x, col("x"); return_type = Int64)
        per_group(expr) = collect(collect(sort(agg(group_by(lf, "g"), expr), "g"); engine)["x"])
        @test sort.(per_group(double)) == [[2, 4], [6]]
        @test per_group(sum(double)) == [6, 6]
    end

    @testset "errors" begin
        failing(f) = raised(() -> values([1], map_elements(f, col("x"); return_type = Int64))).message
        @test occursin("désolé", failing(x -> error("désolé")))
        @test occursin("returned `nothing`", failing(x -> nothing))
    end
end

# A mistake in what follows hangs or kills the process, so each case runs in one of its own.

"""
Runs `script` in a new Julia process, and kills it if it takes longer than `limit` seconds. `before` is
code to run before Polars is loaded.
"""
function run_udf_script(script; before = "", threads = 2, limit = 180)
    setup = before * """

        using Polars
        lf = lazy(DataFrame((; g = repeat(1:100, 100), x = 1:10_000)))
        run_with(f; engine) = collect(agg(group_by(lf, "g"), map_batches(f, col("x"); return_type = Int64, returns_scalar = true)); engine)
        calls, started = Threads.Atomic{Int}(0), Threads.Atomic{Bool}(false)
        """
    out, err = IOBuffer(), IOBuffer()
    cmd = `$(Base.julia_cmd()) --project=$(Base.active_project()) --startup-file=no --threads=$threads -e $(setup * script)`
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
        "Ctrl-C" => """
            Base.exit_on_sigint(false)
            function interrupted(s)
                # From here, as Julia might interrupt a task that sends it instead of the query.
                Threads.atomic_xchg!(started, true) || ccall(:kill, Cint, (Cint, Cint), getpid(), Base.SIGINT)
                sleep(0.01)
                Threads.atomic_add!(calls, 1)
                return sum(collect(s))
            end
            try
                run_with(interrupted; engine = :in_memory)
            catch err
                # Not before the query is over, since Rust writes its result to memory of Julia's.
                err isa InterruptException && calls[] == 100 && print("done")
            end
            """,
        "exceptions thrown into the waiting task" => """
            thrown = Base.Event()
            function waits(s)
                started[] = true
                wait(thrown)
                Threads.atomic_add!(calls, 1)
                return sum(collect(s))
            end
            main = current_task()
            @async begin
                timedwait(() -> started[], 100)
                for i in 1:3
                    schedule(main, ErrorException("number \$i"); error = true)
                    sleep(0.1)
                end
                notify(thrown)
            end
            try
                run_with(waits; engine = :in_memory)
            catch err
                err == ErrorException("number 1") && calls[] == 100 && print("done")
            end
            """,
        "exceptions thrown all the time" => """
            main = current_task()
            stop = Ref(false)
            @async while !stop[]
                schedule(main, ErrorException("again"); error = true)
                sleep(0.001)
            end
            for i in 1:20
                try
                    run_with(s -> sum(collect(s)); engine = :in_memory)
                catch err
                    err == ErrorException("again") || rethrow()
                end
            end
            stop[] = true
            # Else leaving Julia takes 10 s each time.
            Polars.RUNNING_QUERIES[] == 0 && print("done")
            """,
        "two tasks ask for the schema" => """
            # polars calls the function to find it, and holds a lock meanwhile.
            schema = select(lf, map_batches(s -> (sleep(0.1); s), col("x")))
            @sync for ask in (collect_schema, collect_schema, lf -> sprint(show, lf))
                @async ask(schema)
            end
            print("done")
            """,
        "two tasks write the same frame to files" => """
            # polars asks for the schema there as well.
            dir = mktempdir()
            frame = with_columns(head(lf, 3), map_batches(s -> (sleep(0.1); s), col("x")))
            in_parts(lf, path) = sink_parquet(lf, PartitionByKey(path; by = "g"))
            read_parts(path) = read_parquet(joinpath(path, "**", "*.parquet"))
            for (write_to, read_from) in (
                    sink_parquet => read_parquet, sink_csv => read_csv, sink_ipc => read_ipc,
                    sink_ndjson => read_ndjson, in_parts => read_parts,
                )
                paths = [joinpath(dir, string(write_to, i)) for i in 1:2]
                @sync for path in paths
                    @async write_to(frame, path)
                end
                all(path -> sort(collect(read_from(path)["x"])) == 1:3, paths) || exit(1)
            end
            print("done")
            """,
        "a function that calls itself through its own frame" => """
            # polars would take all the memory for its stack.
            for (use, return_type) in (collect_schema => nothing, collect => Int64, collect => nothing)
                itself = Ref{Any}()
                function f(s)
                    # Far more than allowed, but not enough to do harm.
                    Threads.atomic_add!(calls, 1) > 2000 && exit(1)
                    isassigned(itself) && use(itself[])
                    return s
                end
                itself[] = select(lf, map_batches(f, col("x"); return_type))
                message = try; use(itself[]); catch err; err.message; end
                occursin("nested calls", message) && length(message) < 500 || exit(1)
            end
            # `show` leaves out what it can't find.
            itself = Ref{Any}()
            itself[] = select(lf, map_batches(s -> (isassigned(itself) && sprint(show, itself[]); s), col("x")))
            sprint(show, itself[])
            print("done")
            """,
        "a query of many steps" => """
            unrelated = map_batches(identity, col("x"))
            for i in 1:90
                global lf = with_columns(lf, col("x") + 1)
            end
            collect(collect(lf)["x"]) == 91:10_090 && print("done")
            """,
        "a query in a finalizer" => """
            unrelated = map_batches(identity, col("x"))
            result = Ref{Any}()
            mutable struct Finalized end
            query(_) = (result[] = try; collect(collect(lf)["x"]) == 1:10_000; catch err; err; end)
            make() = (finalizer(query, Finalized()); nothing)
            make()
            GC.gc()
            GC.gc()
            # With a single thread, it is the main task that ran it.
            result[] === true && print("done")
            """,
        "precompiling a package" => """
            # That never ends once polars' threads have run Julia code, so it has to be an error.
            packages = mktempdir()
            write(
                joinpath(packages, "RunsAQuery.jl"), \"""
                module RunsAQuery
                using Polars
                const lf = lazy(DataFrame((; x = [1, 2])))
                const message = try
                    collect(select(lf, map_batches(identity, col("x"); return_type = Int64)))
                catch err
                    err.message
                end
                collect(select(lf, col("x"))) # this works
                end
                \"""
            )
            push!(LOAD_PATH, packages)
            pushfirst!(DEPOT_PATH, mktempdir())
            using RunsAQuery
            occursin("being precompiled", RunsAQuery.message) && print("done")
            """,
        "the exit hook after a signal" => """
            # Waiting would hang there, as the queries can't go on.
            Polars.RUNNING_QUERIES[] = 1
            (@elapsed Polars._wait_for_queries_at_exit(128)) < 1 && print("done")
            Polars.RUNNING_QUERIES[] = 0
            """,
    ]
    threads = name == "a query in a finalizer" ? 1 : 2
    @test (r = run_udf_script(script; threads); r.ok && r.out == "done")
end

@testset "leaving Julia while a function runs" begin
    # Without waiting, that crashed about one time in four. The exit code was 0 even then, so look at
    # what it printed as well. Exit hooks run in reverse order, so this one is the last.
    before = "atexit(() -> print(Polars.RUNNING_QUERIES[]))"
    script = """
    busy(s) = (for _ in 1:40; [rand(10) for _ in 1:200]; sleep(0.001); end; sum(collect(s)))
    @async run_with(busy; engine = :in_memory)
    sleep(0.5)
    print("left with ", Polars.RUNNING_QUERIES[], ", then ")
    """
    r = run_udf_script(script; before)
    @test r.ok && r.out == "left with 1, then 0" && !occursin("signal", r.err)

    # An exit hook of the user's can still run a query.
    script = """
    query() = size(run_with(s -> sum(collect(s)); engine = :in_memory))
    atexit(() -> print(query()))
    query()
    """
    r = run_udf_script(script)
    @test r.ok && r.out == "(100, 2)"
end
