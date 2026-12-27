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

@testset "map_batches: ports of py-polars" begin
    column(df, name = "a") = collect(df[name])

    # py-polars: operations/map/test_map_batches.py::test_map_return_py_object
    ab = DataFrame((; A = [1, 2, 3], B = [4, 5, 6]))
    total = map_batches(s -> sum(collect(s)), col("*"); returns_scalar = true)
    @test Tables.columntable(select(ab, total)) == (; A = [6], B = [15])

    # py-polars: operations/map/test_map_batches.py::test_map_no_dtype_set_8531
    doubled = map_batches(x -> collect(x) .* 2, col("a"))
    @test column(with_columns(DataFrame((; a = [1])), shift_and_fill(doubled, 0, 0))) == [2]

    # py-polars: operations/map/test_map_batches.py::test_error_on_reducing_map
    df = DataFrame((; id = [0, 0, 0, 1, 1, 1], t = [2, 4, 5, 10, 11, 14], y = [0, 1, 1, 2, 3, 4]))
    average(t, y) = mean([collect(t); collect(y)])
    out = sort(agg(group_by(df, "id"), map_batches(average, [col("t"), col("y")]; return_type = Float64, returns_scalar = true)), "id")
    @test names(out) == ["id", "t"]
    @test column(out, "t") ≈ [13 / 6, 22 / 3]
    xg = DataFrame((; x = [1, 2, 3, 4], group = [1, 2, 1, 2]))
    shorter = map_batches(s -> collect(s)[1:1], col("x"); return_type = Int64, elementwise = true)
    @test_throws PolarsError select(xg, over(shorter, "group"))

    # py-polars: operations/map/test_map_batches.py::test_map_batches_group
    added(; kwargs...) = sort(agg(group_by(df, "id"), map_batches(s -> sum(collect(s)), col("t"); return_type = Int64, kwargs...)), "id")
    # A single value is allowed here without `returns_scalar`, as a list of one value.
    @test column(added(), "t") == [[11], [35]]
    @test Tables.columntable(added(; returns_scalar = true)) == (; id = [0, 1], t = [11, 35])

    # py-polars: operations/map/test_map_batches.py::test_ufunc_args
    ab = DataFrame((; a = [1, 2, 3], b = [2, 4, 6]))
    plus(x, y) = collect(x) .+ collect(y)
    @test column(select(ab, alias(map_batches(plus, [col("a"), col("b")]), "z")), "z") == [3, 6, 9]
    @test column(select(ab, alias(map_batches(x -> 2 .+ collect(x), col("a")), "z")), "z") == [3, 4, 5]

    # py-polars: operations/map/test_map_batches.py::test_map_batches_collect_schema_17327
    lf = lazy(DataFrame((; a = [1, 1, 1], b = [2, 3, 4])))
    q = agg(group_by(lf, "a"), map_batches(identity, col("b"); return_type = Int64))
    @test collect_schema(q).types == (Union{Missing, Int64}, Union{Missing, Vector{Union{Missing, Int64}}})

    # py-polars: operations/map/test_map_batches.py::test_map_batches_no_return_dtype_25601
    for (data, literal, expected) in (
            ([0, 1, 2, 3], 10, [10, 11, 12, 13]), ([0.0, 1.0, 2.0, 3.0], 10.5, [10.5, 11.5, 12.5, 13.5]),
            (["hello", "world"], " there", ["hello there", "world there"]),
        )
        combine(x, y) = eltype(x) <: Union{Missing, String} ? collect(x) .* collect(y) : collect(x) .+ collect(y)
        out = select(DataFrame((; colx = data)), map_batches(combine, [col("colx"), lit(literal)]))
        @test names(out) == ["colx"]
        @test column(out, "colx") == expected
    end
end

@testset "map_elements: ports of py-polars" begin
    column(df, name = "a") = collect(df[name])
    mapped(values, f; kwargs...) = collect(select(DataFrame((; a = values)), map_elements(f, col("a"); kwargs...))["a"])

    # py-polars: operations/map/test_map_elements.py::test_map_elements_infer_list
    df = DataFrame((; int = [1, 2], str = ["a", "b"], bool = [true, missing]))
    out = select(df, map_elements(x -> [x], col("*")))
    @test all(name -> nonmissingtype(eltype(out[name])) <: Vector, names(out))
    @test column(out, "int") == [[1], [2]]
    @test column(out, "str") == [["a"], ["b"]]
    @test isequal(column(out, "bool"), [[true], missing])

    # py-polars: operations/map/test_map_elements.py::test_map_elements_upcast_null_dtype_empty_list
    empties = mapped([1, 2], _ -> []; return_type = Vector{Int64})
    @test empties == [Int64[], Int64[]]
    @test nonmissingtype(eltype(empties)) == Vector{Union{Missing, Int64}}

    # py-polars: operations/map/test_map_elements.py::test_map_elements_arithmetic_consistency
    df = DataFrame((; A = ["a", "a"], B = [2, 3]))
    out = agg(group_by(df, "A"), map_elements(x -> x .+ 1.0, implode(col("B")); return_type = Vector{Float64}))
    @test column(out, "B") == [[3.0, 4.0]]

    # py-polars: operations/map/test_map_elements.py::test_map_elements_struct
    df = DataFrame(
        (;
            A = ["a", "a", missing], B = [2, 3, missing], C = [true, false, missing], D = [12.0, missing, missing],
            E = [missing, [1], [2, 3]],
        )
    )
    s = with_columns(df, alias(as_struct([col(k) for k in names(df)]), "struct"))
    out = select(s, (alias(map_elements(x -> x[Symbol(k)], col("struct")), k * "_field") for k in names(df))...)
    for k in names(df)
        @test isequal(column(out, k * "_field"), column(df, k))
        @test nonmissingtype(eltype(out[k * "_field"])) == nonmissingtype(eltype(df[k]))
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_numpy_int_out
    @test mapped([2, 4, 8, 16], x -> x << 8) == [512, 1024, 2048, 4096]
    df = DataFrame((; col1 = [2, 4, 8, 16], shift = [1, 1, 2, 2]))
    shifted = map_elements(c -> c.col1 << c.shift, as_struct([col("col1"), col("shift")]))
    @test column(select(df, alias(shifted, "result")), "result") == [4, 8, 32, 64]

    # py-polars: operations/map/test_map_elements.py::test_datelike_identity
    for value in (DateTime(2000, 1, 1), Millisecond(Hour(2)), Date(2000, 1, 1))
        @test mapped([value], identity) == [value]
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_list_any_value_fallback
    XY = @NamedTuple{x::Int64, y::Int64}
    parsed = Dict("[]" => [], "one" => [(x = 1, y = 2)], "two" => [(x = 1, y = 2), (x = 3, y = 4)])
    for keys_ in (["two"], ["[]", "two", "one"])
        @test mapped(keys_, k -> parsed[k]; return_type = Vector{XY}) == [parsed[k] for k in keys_]
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_all_types
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float16, Float32, Float64)
        @test mapped(T[1, 2, 3, 4, 5], identity) == T[1, 2, 3, 4, 5]
    end
    numbers = DataFrame((; a = [1, 2, 3, 4, 5]))
    for T in (Date, Dates.Time, DateTime, Millisecond, Microsecond, Nanosecond)
        typed = select(numbers, cast(col("a"), T))
        @test isequal(column(select(typed, map_elements(identity, col("a")))), column(typed))
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_type_propagation
    CD = @NamedTuple{c::Union{Missing, Int64}, d::Union{Missing, Int64}}
    df = DataFrame((; a = [1, 2, 3], b = CD[(c = 1, d = 2), (c = 2, d = 3), (c = missing, d = missing)]))
    first_c(s) = ismissing(s[1].c) ? missing : Float64(s[1].c)
    mapped_c = map_elements(first_c, implode(col("b")); return_type = Float64)
    out = agg(group_by(df, "a"; maintain_order = true), when(!has_nulls(col("b")), mapped_c, missing))
    @test column(out) == [1, 2, 3]
    @test isequal(column(out, "b"), [1.0, 2.0, missing])

    # py-polars: operations/map/test_map_elements.py::test_empty_list_in_map_elements
    df = DataFrame((; a = [[1], [1, 2], [3, 4], [5, 6]], b = [[3], [1, 2], [1, 2], [4, 5]]))
    common = map_elements(row -> intersect(row.a, row.b), as_struct([col("a"), col("b")]))
    @test column(select(df, common)) == [Int64[], [1, 2], Int64[], [5]]

    # py-polars: operations/map/test_map_elements.py::test_map_elements_skip_nulls
    values_ = (1, true, "abc", [1, 2], (a = 1,))
    for value in values_, result in values_
        @test isequal(mapped([value, missing], _ -> result), [result, missing])
        @test mapped([value, missing], _ -> result; skip_nulls = false) == [result, result]
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_explicit_list_output_type
    df = DataFrame((; str = ["a", "b"]))
    for result in ([1, 2, 3], Series("", [1, 2, 3]))
        out = with_columns(df, map_elements(_ -> result, col("str"); return_type = Vector{Int64}))
        @test column(out, "str") == [[1, 2, 3], [1, 2, 3]]
        @test nonmissingtype(eltype(out["str"])) == Vector{Union{Missing, Int64}}
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_dict
    AB = @NamedTuple{A::Union{Missing, String}, B::Union{Missing, String}}
    for (keys_, rows) in (
            (["a", "b"], [(A = "Value1", B = missing), (A = missing, B = "Value2")]),
            (["a", "b"], [(A = "Value1", B = "Value2"), (A = missing, B = "Value3")]),
        )
        lookup = Dict(zip(keys_, rows))
        @test isequal(mapped(keys_, k -> lookup[k]; return_type = AB), rows)
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_binary
    blobs = select(DataFrame((; a = ["\x11"^12, "\x22"^12, "aa"])), cast(col("a"), Vector{UInt8}))
    @test column(select(blobs, map_elements(bytes2hex, col("a")))) == ["11"^12, "22"^12, "6161"]

    # py-polars: operations/map/test_map_elements.py::test_map_elements_set_datetime_output_8984
    @test mapped([""], _ -> DateTime(2001, 1, 1); return_type = DateTime) == [DateTime(2001, 1, 1)]

    # py-polars: operations/map/test_map_elements.py::test_map_elements_dict_order_10128
    result = only(collect(select(DataFrame((; a = [1])), map_elements(x -> (c = 1, b = 2, a = 3), lit("")))["literal"]))
    @test keys(result) == (:c, :b, :a)
    @test values(result) == (1, 2, 3)

    # py-polars: operations/map/test_map_elements.py::test_map_elements_10237
    @test mapped([1, 2, 3], x -> x > 50) == [false, false, false]

    # py-polars: operations/map/test_map_elements.py::test_map_elements_on_empty_col_10639
    df = DataFrame((; A = Float32[], B = Float32[]))
    out = agg(group_by(df, "B"), alias(map_elements(identity, col("A"); return_type = Int32), "Foo"))
    @test names(out) == ["B", "Foo"]
    @test size(out) == (0, 2)

    # py-polars: operations/map/test_map_elements.py::test_map_elements_chunked_14390
    chunked = vstack(DataFrame((; a = [1])), DataFrame((; a = [1])))
    @test column(select(chunked, map_elements(string, col("a"); return_type = String))) == ["1", "1"]

    # py-polars: operations/map/test_map_elements.py::test_map_elements_list_dtype_18472
    strings = Vector{Union{Missing, String}}[[missing], ["abc  ", missing]]
    stripped = mapped(strings, s -> [ismissing(x) ? missing : String(strip(x)) for x in s])
    @test isequal(stripped, [[missing], ["abc", missing]])

    # py-polars: operations/map/test_map_elements.py::test_map_elements_list_return_dtype
    out = mapped([[1], [2, 3]], s -> [x + 1 for x in s]; return_type = Vector{UInt16})
    @test out == [[2], [3, 4]]
    @test nonmissingtype(eltype(out)) == Vector{Union{Missing, UInt16}}

    # py-polars: operations/map/test_map_elements.py::test_map_elements_list_of_named_tuple_15425
    X = @NamedTuple{x::Int64}
    out = mapped([0, 1, 2], n -> X[(x = i,) for i in 0:(n - 1)]; return_type = Vector{X})
    @test out == [X[], [(x = 0,)], [(x = 0,), (x = 1,)]]

    # py-polars: operations/map/test_map_elements.py::test_map_elements_list_dtype_24006
    lists = [missing, [1, 2], [2, 3]]
    for kwargs in ((;), (; return_type = Vector{Int64}))
        out = mapped([0, 1, 2], i -> lists[i + 1]; kwargs...)
        @test isequal(out, lists)
        @test nonmissingtype(eltype(out)) == Vector{Union{Missing, Int64}}
    end

    # py-polars: operations/map/test_map_elements.py::test_map_elements_reentrant_mutable_no_deadlock
    shared = DataFrame((; a = [1, 2, 3]))
    @test mapped([1, 2, 3], _ -> first(collect(select(shared, col("a"))["a"]))) == [1, 1, 1]
end

# `group_by(..).map_groups(f)` of py-polars is a loop over the groups here, and `pl.map_groups` is
# `map_batches` inside `agg`.
@testset "map_groups: ports of py-polars" begin
    column(df, name) = collect(df[name])

    # py-polars: operations/map/test_map_groups.py::test_map_groups
    df = DataFrame((; a = ["a", "b", "a", "b", "b", "c"], b = [1, 2, 3, 4, 5, 6], c = [6, 5, 4, 3, 2, 1]))
    out = concat([sum(select(group, "c")) for (_, group) in group_by(df, "a")])
    @test sort(column(out, "c")) == [1, 10, 10]

    # py-polars: operations/map/test_map_groups.py::test_map_groups_rolling
    df = DataFrame((; a = [1, 2, 3, 4, 5], b = [1, 2, 3, 4, 5]))
    out = concat([select(group, min(col("a")), max(col("b"))) for (_, group) in rolling(df, "a"; period = "2i")])
    @test Tables.columntable(out) == (; a = [1, 1, 2, 3, 4], b = [1, 2, 3, 4, 5])

    # py-polars: operations/map/test_map_groups.py::test_map_groups_group_by_list_26672
    df = DataFrame((; a = [1, 1, 2], b = [4, 4, 5], x = [1, 2, 3], y = [4, 5, 6]))
    out = concat([group for (_, group) in group_by(df, "a", "b"; maintain_order = true)])
    @test Tables.columntable(out) == Tables.columntable(df)

    # py-polars: operations/map/test_map_groups.py::test_map_groups_none
    df = DataFrame((; g = [1, 1, 1, 2, 2, 2, 5], a = [2, 4, 5, 190, 1, 4, 1], b = [1, 3, 2, 1, 43, 3, 1]))
    inputs = [col("a"), col("b")^4, col("a") / 4]
    per_group(expr) = column(agg(group_by(df, "g"; maintain_order = true), alias(expr, "multiple")), "multiple")
    f(x, y, z) = collect(x) .* collect(y) .+ sum(collect(z))
    out = per_group(map_batches(f, inputs; return_type = Float64))
    @test out[1] == [4.75, 326.75, 82.75]
    @test out[2] == [238.75, 3418849.75, 372.75]
    product = map_batches((a, b) -> collect(a) .* collect(b), [col("a"), col("b")])
    @test column(select(df, product), "a") == [2, 12, 10, 190, 43, 12, 1]
    nothing_for_190(x, y, z) = x[1] == 190 ? missing : [collect(x)]
    out = per_group(map_batches(nothing_for_190, inputs; return_type = Vector{Int64}, returns_scalar = true))
    @test isequal(out, [[2, 4, 5], missing, [1]])

    # py-polars: operations/map/test_map_groups.py::test_map_groups_numpy_output_3057
    df = DataFrame((; id = [0, 0, 0, 1, 1, 1], t = [2.0, 4.3, 5, 10, 11, 14], y = [0.0, 1, 1.3, 2, 3, 4]))
    average = map_batches((y, t) -> mean([collect(y); collect(t)]), [col("y"), col("t")]; returns_scalar = true, return_type = Float64)
    out = agg(group_by(df, "id"; maintain_order = true), alias(average, "result"))
    @test column(out, "id") == [0, 1]
    @test column(out, "result") ≈ [13.6 / 6, 44 / 6]

    # py-polars: operations/map/test_map_groups.py::test_map_groups_return_all_null_15260
    df = DataFrame((; key = [0, 0, 1], a = [missing, missing, missing]))
    out = sort(agg(group_by(df, "key"), map_batches(x -> x[1:1], col("a"); returns_scalar = true)), "key")
    @test column(out, "key") == [0, 1]
    @test isequal(column(out, "a"), [missing, missing])
    @test eltype(out["a"]) == Missing

    # py-polars: operations/map/test_map_groups.py::test_map_groups_multiple_all_literal
    lf = lazy(DataFrame((; g = [10, 10, 20], a = [1, 2, 3], b = [2, 3, 4])))
    literals = [cast(lit(42), Int64), cast(lit(43), Int64)]
    for maintain_order in (true, false),
            (f, expected) in (((x, y) -> collect(x) .+ collect(y), [85]), ((x, y) -> [1, 2, 3], [1, 2, 3]))
        q = agg(group_by(lf, "g"; maintain_order), alias(map_batches(f, literals; return_type = Int64), "out"))
        out = collect(q)
        maintain_order || (out = sort(out, "g"))
        @test column(out, "g") == [10, 20]
        @test column(out, "out") == [expected, expected]
    end

    # py-polars: operations/map/test_map_groups.py::test_map_groups_multiple_all_literal_elementwise_raises
    three = map_batches((x, y) -> [1, 2, 3], [lit(42), lit(43)]; return_type = Int64, elementwise = true)
    for engine in ENGINES
        @test_throws PolarsError collect(agg(group_by(lf, "g"), alias(three, "out")); engine)
    end

    # py-polars: operations/map/test_map_groups.py::test_nested_query_with_streaming_dispatch_25172
    mktempdir() do dir
        function sinks(s)
            sink_parquet(lazy(DataFrame(NamedTuple())), tempname(dir))
            return 1
        end
        lf = lazy(DataFrame((; a = repeat(["A", "B"], 1000), b = fill(1, 2000))))
        q = agg(group_by(lf, "a"), map_batches(sinks, col("b"); return_type = Int64, returns_scalar = true))
        out = sort(collect(q; engine = :in_memory), "a")
        @test Tables.columntable(out) == (; a = ["A", "B"], b = [1, 1])
    end

    # py-polars: operations/map/test_map_groups.py::test_map_groups_udf_error_does_not_panic_26647
    two_arguments = map_batches((x, y) -> x, col("x"); return_type = Int64)
    @test_throws PolarsError agg(group_by(DataFrame((; x = [1])), "y"), two_arguments)
end
