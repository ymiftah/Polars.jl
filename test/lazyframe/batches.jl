# `collect_batches`, `sink_batches` and `iter_slices`. Ctrl-C and leaving Julia are in expr/udf.jl.

heights(batches) = [size(batch, 1) for batch in batches]

@testset "collect_batches" begin
    lf = lazy(DataFrame((; x = 1:10, s = string.(1:10))))
    for engine in (:default, :streaming, :in_memory)
        batches = collect(collect_batches(lf; chunk_size = 4, engine))
        @test batches isa Vector{DataFrame} && heights(batches) == [4, 4, 2]
        @test vcat(batches...) == collect(lf)
    end
    # polars decides on the size.
    many = lazy(DataFrame((; x = 1:300_000)))
    @test reduce(vcat, [collect(df["x"]) for df in collect_batches(many)]) == 1:300_000
    @test sum(heights(collect_batches(many; maintain_order = false, chunk_size = 1000))) == 300_000
    @test isempty(collect(collect_batches(filter(lf, col("x") > 100); chunk_size = 4)))

    # It can be read once, and goes on where it was left.
    for later in (false, true)
        batches = collect_batches(lf; chunk_size = 3, lazy = later)
        @test collect(first(batches)["x"]) == 1:3
        @test heights(batches) == [3, 3, 1]
        @test isempty(collect(batches))
    end
    # Two at once
    @test sum(size(a, 1) * size(b, 1) for a in collect_batches(lf; chunk_size = 3) for b in collect_batches(lf; chunk_size = 5)) == 100
end

@testset "collect_batches: errors" begin
    lf = lazy(DataFrame((; x = 1:10)))
    @test_throws "at least 1" collect_batches(lf; chunk_size = 0)
    @test_throws "unknown engine fast" collect_batches(lf; engine = :fast)
    # An error of the query comes with the batch that it is about, once.
    batches = collect_batches(select(lf, col("nope")))
    @test_throws PolarsError iterate(batches)
    @test iterate(batches) === nothing
    failing = with_columns(lf, col("x") |> map_batches(_ -> error("no luck"); return_type = Int64))
    @test_throws "no luck" collect(collect_batches(failing))
end

@testset "collect_batches: a query with Julia functions" begin
    lf = lazy(DataFrame((; x = 1:10)))
    # They run on other threads, and need Julia's event loop.
    slow(s) = (sleep(0.001); 2 .* collect(s))
    batches = collect_batches(select(lf, col("x") |> map_batches(slow; return_type = Int64)); chunk_size = 5)
    @test [collect(df["x"]) for df in batches] == [2:2:10, 12:2:20]
    # A function can read batches itself.
    rows(_) = sum(heights(collect_batches(lf; chunk_size = 3)))
    @test select(DataFrame((; x = [1])), col("x") |> map_batches(rows; return_type = Int64))[1, 1] == 10
end

@testset "collect_batches: a query that isn't read to its end" begin
    lf = lazy(DataFrame((; x = 1:1000)))
    stopped() = timedwait(() -> (GC.gc(); Polars.polars_batches_stop_all() == 0), 30) === :ok
    for _ in 1:50
        for df in collect_batches(lf; chunk_size = 1)
            break
        end
    end
    # The garbage collector finds them. Else all of these threads would wait forever.
    @test stopped()

    batches = collect_batches(lf; chunk_size = 1)
    first(batches)
    finalize(batches)
    @test_throws "no longer holds" iterate(batches)
    @test stopped()

    # Nor more than polars has threads for them, which is 512, while the garbage collector has no reason to run.
    @test all(size(first(collect_batches(lf; chunk_size = 1))) == (1, 1) for _ in 1:600)
    @test stopped()

    # An exception from elsewhere doesn't have to wait for the query, which goes on for minutes.
    numbers = lazy(DataFrame((; a = 1:1_000_000)))
    endless = select(crossjoin(numbers, rename(numbers, "a" => "b")), sum(col("a") - col("b")))
    batches = collect_batches(endless)
    reader = @async collect(batches)
    sleep(0.3)
    schedule(reader, ErrorException("stop"); error = true)
    @test timedwait(() -> istaskdone(reader), 30) === :ok
    @test_throws TaskFailedException wait(reader)
    Polars.polars_interrupt_queries()
    # It could have lost a batch, so this isn't the end of the result.
    @test_throws "interrupted" iterate(batches)
    @test_throws "interrupted" iterate(batches)
    @test stopped()
    @test collect(lf) == DataFrame((; x = 1:1000)) # polars goes on
end

@testset "collect_batches: Ctrl-C while others aren't read" begin
    lf = lazy(DataFrame((; x = 1:1000)))
    unread, finished = collect_batches(lf; chunk_size = 1), collect_batches(lf)
    @test size(first(unread)) == (1, 1) && size(first(finished)) == (1000, 1) && iterate(finished) === nothing
    Polars.polars_interrupt_queries()
    Polars._wait_for_stopped_batches()
    @test collect(lf) == DataFrame((; x = 1:1000)) # polars goes on
    @test_throws "interrupted" foreach(identity, unread)
    @test_throws "interrupted" iterate(unread)
    @test iterate(finished) === nothing
end

@testset "collect_batches: several tasks" begin
    slow(s) = (sleep(0.01); collect(s))
    lf = select(lazy(DataFrame((; x = 1:40))), col("x") |> map_batches(slow; return_type = Int64))
    batches, seen = collect_batches(lf; chunk_size = 5), Int[]
    readers = [@async(foreach(df -> append!(seen, df["x"]), batches)) for _ in 1:3]
    @test timedwait(() -> all(istaskdone, readers), 60) === :ok
    @test sort(seen) == 1:40

    # `finalize` ends the waiting of another task.
    numbers = lazy(DataFrame((; a = 1:1_000_000)))
    batches = collect_batches(select(crossjoin(numbers, rename(numbers, "a" => "b")), sum(col("a") - col("b"))))
    reader = @async collect(batches)
    sleep(0.1)
    finalize(batches)
    @test timedwait(() -> istaskdone(reader), 30) === :ok
    @test_throws "no longer holds" fetch(reader)
    Polars.polars_interrupt_queries()
    Polars._wait_for_stopped_batches()

    # Also while the other task is just then reading, in which case that one frees them.
    lf = lazy(DataFrame((; x = 1:200)))
    for i in 1:30
        batches = collect_batches(lf; chunk_size = 1)
        reader = Threads.@spawn try
            length(collect(batches))
        catch err
            sprint(showerror, err)
        end
        i == 1 ? wait(reader) : i % 3 == 0 ? sleep(0.001) : yield()
        finalize(batches)
        @test timedwait(() -> istaskdone(reader), 30) === :ok
        result = fetch(reader)
        @test i == 1 ? result == 200 : result == 200 || contains(result, "no longer holds") || contains(result, "interrupted")
        @test batches.users == 0 && batches.news === nothing
    end

    # And while others read on after the end. That called a function of libuv with a null pointer.
    read_on(batches) = try
        while true
            iterate(batches)
        end
    catch err
        sprint(showerror, err)
    end
    for _ in 1:200
        batches = collect_batches(lf)
        @test length(collect(batches)) >= 1 && batches.news === nothing
        readers = [Threads.@spawn(read_on(batches)) for _ in 1:2]
        yield()
        finalize(batches)
        @test all(contains(r"no longer holds|interrupted"), fetch.(readers)) && batches.users == 0 && batches.news === nothing
    end
end

@testset "sink_batches" begin
    lf = lazy(DataFrame((; x = 1:10)))
    seen = Int[]
    @test sink_batches(df -> append!(seen, df["x"]), lf; chunk_size = 3) === nothing
    @test seen == 1:10
    # `true` stops the query. Anything else goes on.
    calls = 0
    sink_batches(lf; chunk_size = 2) do df
        calls += 1
        calls == 2 || "go on"
    end
    @test calls == 2
    @test_throws "no luck" sink_batches(_ -> error("no luck"), lf)
    @test_throws MethodError sink_batches(identity, lf; lazy = true)
end

@testset "iter_slices" begin
    df = DataFrame((; x = 1:5))
    @test [collect(part["x"]) for part in iter_slices(df, 2)] == [[1, 2], [3, 4], [5]]
    @test only(iter_slices(df)) == df
    @test isempty(iter_slices(head(df, 0)))
    @test_throws ArgumentError iter_slices(df, 0)
end
