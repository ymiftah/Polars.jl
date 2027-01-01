# Builds a frame sharing the memory of a fresh `Vector`, and hands back a weak reference to that
# memory. `@noinline`, so that no reference to the `Vector` lingers in the caller's frame.
@noinline function _shared_frame(build, n = 1_000)
    x = collect(1:n)
    return build(x), WeakRef(x.ref.mem)
end

# Likewise: a `Series` left over from reading the column shares the memory too.
@noinline _reads_as(df, expected) = collect(df[:x]) == expected

_collected(ref::WeakRef) = (foreach(_ -> GC.gc(true), 1:4); ref.value === nothing)

@testset "a frame keeps the memory it shares alive for exactly as long as it needs it" begin
    # Numeric `Vector`s cross without a copy, so polars reads Julia's memory. Dropping it early is a
    # use-after-free and never dropping it is a leak. Checked through a derived frame too, since
    # polars' own reference counting is then what holds the export.
    for build in (
            x -> DataFrame((; x)),
            x -> DataFrame((; x, nested = [[[i], [i, i]] for i in x], s = [(a = (b = i,),) for i in x])),
            x -> collect(lazy(DataFrame((; x)))),
        )
        df, ref = _shared_frame(build)
        @test !_collected(ref)
        @test _reads_as(df, 1:1_000)
        finalize(df)
        @test _collected(ref)
    end
end

@testset "a failed construction leaks nothing" begin
    # Column `x` is fine, and shares its memory; the second column is what fails. The failures are
    # at each stage in turn: while preparing the column, inside Arrow.jl, and inside polars, which
    # by then owns the exported array.
    failures = (
        InexactError => [typemax(DateTime)],
        ArgumentError => [big(1)],
        ArgumentError => [1, 2],
        # `DataFrame` checks the types, except in the form that it brings the columns into itself.
        PolarsError => Union{Int, String}["a"],
    )
    for (E, bad) in failures
        ref = _shared_frame(1) do x
            @test_throws E DataFrame(E === PolarsError ? Polars.WireTable([:x, :bad], Any[x, bad]) : (; x, bad))
        end[2]
        @test _collected(ref)
    end
end

@testset "a frame can be released while another task is building one" begin
    # A release usually happens in a GC finalizer, which must neither wait for a lock another task
    # holds nor switch tasks. Build and drop frames from every thread with the GC running throughout.
    ok = Threads.Atomic{Int}(0)
    @sync for t in 1:4
        Threads.@spawn for i in 1:50
            df = DataFrame((; a = collect(1:(100t)), b = [[i, t], [i]][mod1.(1:(100t), 2)]))
            sum(collect(df[:a])) == sum(1:(100t)) && Threads.atomic_add!(ok, 1)
            i % 10 == 0 && GC.gc(false)
        end
    end
    @test ok[] == 200
end

@testset "resizing a source column after DataFrame(table) is memory-safe" begin
    # Numeric columns cross to polars without a copy. The export keeps the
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

# A `Vector` over foreign memory which a finalizer on the `Vector` gives back. The finalizer wipes the
# memory instead of freeing it, so that reading it too early gives a wrong answer every time rather
# than depending on what the allocator does with freed pages.
@noinline function _df_over_finalized_vector(p, n, column)
    x = unsafe_wrap(Array, p, n; own = false)
    x .= 1:n
    finalizer(a -> fill!(a, -1), x)
    return DataFrame((; x = column(x)))
end

@testset "a column whose Array finalizer gives back its storage stays valid" begin
    for n in (3, 2^20), column in (identity, x -> view(x, 1:(n - 1)))
        p = Ptr{Int64}(Libc.malloc(n * sizeof(Int64)))
        df = _df_over_finalized_vector(p, n, column)
        GC.gc(true)
        GC.gc(true)
        @test unsafe_load(p) == -1 # the finalizer did run, so the check below means something
        @test collect(df[:x]) == column(1:n)
        Libc.free(p)
    end
end

@testset "_borrows_memory tells foreign memory from Julia's own" begin
    # It reads the layout of `Memory`, which a Julia release could change: this is what notices.
    # Sizes on both sides of where a `Memory` stops storing its data inline.
    for n in (1, 10, 255, 256, 257, 10_000, 10^6)
        grown = Int64[]
        append!(grown, 1:n)
        for own in (zeros(Int64, n), collect(1:n), grown, vec(zeros(Int64, n, 1)), zeros(UInt8, n))
            @test !Polars._borrows_memory(own)
        end
        p = Ptr{Int64}(Libc.malloc(n * sizeof(Int64)))
        foreign = unsafe_wrap(Array, p, n; own = false)
        @test Polars._borrows_memory(foreign)
        @test Polars._borrows_memory(view(foreign, 1:n))
        @test !Polars._borrows_memory(copy(foreign))
        Libc.free(p)
    end
    @test !Polars._borrows_memory(Int64[])
end

# A finalizer takes these locks too: `_release_udf` when an expression is freed, `_Unborrow` when a
# vector over polars' memory is. Were it to run on a thread that holds one, which allocates meanwhile,
# the first would wait forever and the second change a table that is being changed.
@testset "no finalizer runs on a thread that holds the lock of a registry" begin
    # Hidden from the compiler, which would run the finalizer of an object that goes nowhere right away.
    @noinline garbage(ran) = (finalizer(_ -> ran[] = true, Base.inferencebarrier(Ref(0))); nothing)
    for guard in (Polars.LIVE_UDFS_LOCK, Polars.LIVE_BORROWED_ARRAYS_LOCK)
        ran = Ref(false)
        @lock guard begin
            garbage(ran)
            foreach(_ -> GC.gc(true), 1:4)
            @test !ran[]
        end
        foreach(_ -> GC.gc(true), 1:4)
        @test ran[]
    end
    # The same with the registries themselves, which grow by many entries under their locks.
    df = DataFrame((; x = collect(1:1000)))
    @noinline function fill_registries()
        exprs = [col("x") |> map_batches(identity; return_type = Int64) for _ in 1:50]
        borrowed = [Polars.read_series(df["x"]; zerocopy = true) for _ in 1:50]
        return length(exprs) + sum(length, borrowed)
    end
    foreach(_ -> GC.gc(true), 1:4)
    before = (length(Polars.LIVE_UDFS), length(Polars.LIVE_BORROWED_ARRAYS))
    for _ in 1:100
        @test fill_registries() == 50_050
        GC.gc(false)
    end
    foreach(_ -> GC.gc(true), 1:4)
    @test (length(Polars.LIVE_UDFS), length(Polars.LIVE_BORROWED_ARRAYS)) == before
end
