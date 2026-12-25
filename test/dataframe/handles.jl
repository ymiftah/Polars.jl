@testset "a handle never hands Rust a dangling or null pointer" begin
    frame() = DataFrame((; a = collect(1:1000)))
    # One constructor and one operation that dereferences the handle, per handle type.
    handles = [
        (frame, df -> size(df)),
        (() -> frame()[:a], s -> collect(s)),
        (() -> lazy(frame()), lf -> collect(lf)),
        (() -> group_by(lazy(frame()), "a"), gb -> agg(gb, col("a") |> alias("b"))),
        (() -> col("a") + 1, ex -> select(frame(), ex)),
    ]

    @testset "deepcopy of $(nameof(typeof(make())))" for (make, use) in handles
        # The default `deepcopy` duplicated the raw pointer into an object that did not own it, so
        # the copy dangled once the original was collected. A segfault, not a failure, when broken.
        @noinline copy_and_drop() = deepcopy((; nested = [make()])).nested[1]
        copied = copy_and_drop()
        GC.gc(true)
        GC.gc(true)
        [frame() for _ in 1:50] # reuse whatever the collection freed
        @test use(copied) !== nothing
    end

    @testset "use after finalize of $(nameof(typeof(make())))" for (make, use) in handles
        # `finalize` leaves the same null pointer behind as restoring a handle from a precompiled
        # package or through `Serialization` does, so this covers those as well.
        x = make()
        @test use(x) !== nothing
        finalize(x)
        @test_throws "no longer holds any polars data" use(x)
    end

    # A handle passed inside a list takes a different path (a pointer vector, not `unsafe_convert`).
    dead = col("a")
    finalize(dead)
    @test_throws "no longer holds any polars data" select(frame(), col("a"), dead)
    @test_throws "no longer holds any polars data" sum_horizontal(col("a"), dead)
    dead_series = frame()[:a]
    finalize(dead_series)
    @test_throws "no longer holds any polars data" DataFrame([dead_series])
end
