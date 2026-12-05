@testset "GC C Data interface" begin
    GC.gc(true)

    Polars._reap_released!() # release callbacks only flag; reaping unroots
    @test isempty(Polars.LIVE_ARRAYS)
    @test isempty(Polars.LIVE_SCHEMAS)
end

@testset "GC releases depth-≥2 nested schemas/arrays (P0.6)" begin
    # Nesting deeper than one level must not leave anything rooted in
    # `LIVE_SCHEMAS`/`LIVE_ARRAYS`: a list-of-list-of-list and a struct-with-a-struct-field both
    # have grandchildren, which are reachable only transitively through their parents. Build both
    # shapes, drop every reference, and force collection.
    for _ in 1:20
        df = DataFrame((; x = [[[1, 2], [3]], [[4]], Vector{Vector{Int}}()]))
        df = nothing
    end
    for _ in 1:20
        df = DataFrame((; s = [(a = (b = 1, c = 2),)]))
        df = nothing
    end
    GC.gc(true)
    GC.gc(true)

    Polars._reap_released!() # release callbacks only flag; reaping unroots
    @test isempty(Polars.LIVE_ARRAYS)
    @test isempty(Polars.LIVE_SCHEMAS)
end

@testset "arrowtable does not leak LIVE_ARRAYS/LIVE_SCHEMAS on partial construction failure" begin
    # `arrowtable` roots only the top-level array/schema, and only once every column has been
    # built without error, so a throw partway through column construction (a column built before
    # the failing one, or a partially built schema tree) leaves nothing rooted that no owner will
    # ever release -- such an entry would leak permanently, since nothing else references it.
    # Exercise several
    # distinct failure shapes: an out-of-range `DateTime` (ms->ns `InexactError` in `arrowvector`),
    # a bare-`Any` column (the deliberate `format(::Type{Any})` error), and a mutable struct column
    # (the deliberate `format` rejection, which fails before any buffer is built). A nullable
    # `NamedTuple` column used to be a fourth shape here -- a bare `MethodError` from the array
    # builder, since `arrowvector` had no method for it -- but the generic struct fallback added
    # for that column shape means every immutable struct type now either builds or raises a
    # specific error from `format`, so a bare `MethodError` is no longer reachable at all.
    for _ in 1:5
        @test_throws InexactError DataFrame((; a = Int64[1], b = [DateTime(1600, 1, 1)]))
    end
    for _ in 1:5
        @test_throws ErrorException DataFrame((; a = Int64[1], b = Any[1, "two"]))
    end
    for _ in 1:5
        @test_throws ErrorException DataFrame(
            (;
                a = Int64[1],
                b = [MutableColumnElement(1)],
            )
        )
    end
    GC.gc(true)
    GC.gc(true)

    Polars._reap_released!() # release callbacks only flag; reaping unroots
    @test isempty(Polars.LIVE_ARRAYS)
    @test isempty(Polars.LIVE_SCHEMAS)
end

# Builds and checks the frame in its own frame, handing back only a `Ref`: the caller must never
# dereference it, or the frame could linger in one of the caller's stack slots and survive GC.
@noinline function _df_ref_for_gc_test()
    df = DataFrame((; a = collect(1:100), b = [[1, 2], [3]][rand(1:2, 100)]))
    size(df) == (100, 2) || error("unexpected frame size $(size(df))")
    return Ref{Any}(df)
end

@testset "release callbacks never take the registry locks (finalizer-safe)" begin
    # The release callbacks are usually reached from a GC finalizer (`DataFrame` finalizer -> Rust
    # drop -> callback). Waiting on a lock another task holds throws inside a finalizer, and that
    # throw would unwind through Rust's drop frames. Hold both registry locks from another task
    # while the DataFrame is collected: the callbacks must still complete, only flagging the
    # objects, and reaping afterwards must unroot them.
    # Build the frame *before* taking the locks: `DataFrame(table)` itself roots its export under
    # them, so building it while they are held would just wait for the holder. It lives only in
    # `holder_ref`, built in a `@noinline` helper and never dereferenced here, so no stale stack
    # slot in this frame can keep it alive.
    holder_ref = _df_ref_for_gc_test()

    held = Channel{Nothing}(1)
    done = Channel{Nothing}(1)
    holder = @async lock(Polars.LIVE_ARRAYS_LOCK) do
        lock(Polars.LIVE_SCHEMAS_LOCK) do
            put!(held, nothing)
            take!(done)
        end
    end
    take!(held)
    holder_ref[] = nothing
    GC.gc(true)
    GC.gc(true)
    put!(done, nothing)
    wait(holder)

    # A callback that had waited on a lock would have thrown before unrooting anything, leaving
    # its array rooted for good; reaping must now find every export released.

    Polars._reap_released!()
    @test isempty(Polars.LIVE_ARRAYS)
    @test isempty(Polars.LIVE_SCHEMAS)
end

@testset "resizing a source column after DataFrame(table) is memory-safe" begin
    # Numeric columns cross to polars without a copy on Julia 1.11+. The export keeps the
    # column's backing `Memory` alive, so growing the caller's `Vector` afterwards moves *it* to
    # new storage and leaves polars reading the old, intact one. The columns are 8 MiB so the
    # storage a resize frees is returned to the OS rather than recycled quietly: reading it after
    # a free then faults instead of happening to see the old bytes.
    n = 2^20
    expected_y = Union{Int64, Missing}[i % 7 == 0 ? missing : i for i in 1:n]
    for op! in (v -> append!(v, 1:(4n)), v -> (sizehint!(v, length(v)); push!(v, v[1])))
        x = collect(Int64, 1:n)
        y = copy(expected_y)
        df = DataFrame((; x, y))
        op!(x)
        op!(y)
        GC.gc(true)
        junk = [rand(Int64, 1024) for _ in 1:2_000]
        GC.gc(true)
        @test collect(df[:x]) == 1:n
        @test isequal(collect(df[:y]), expected_y)
    end
end

# A `Vector` whose storage is freed by a finalizer on the `Array` object itself: the export must
# keep the `Vector` alive, not just its `Memory`, or the finalizer frees the storage under polars.
@noinline function _df_over_finalized_vector(n)
    p = Ptr{Int64}(Libc.malloc(n * sizeof(Int64)))
    x = unsafe_wrap(Array, p, n; own = false)
    x .= 1:n
    finalizer(a -> Libc.free(pointer(a)), x)
    return DataFrame((; x))
end

@testset "a column whose Array finalizer frees its storage stays valid" begin
    n = 2^20
    df = _df_over_finalized_vector(n)
    GC.gc(true)
    junk = [rand(Int64, 1024) for _ in 1:2_000]
    GC.gc(true)
    @test collect(df[:x]) == 1:n
end
