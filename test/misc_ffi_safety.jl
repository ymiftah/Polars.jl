# FFI safety tests for the c-polars hardening pass (see plans/c_polars_hardening.md).
# Several of these exercise paths where a slip invokes undefined behaviour or aborts the whole
# process rather than raising a catchable Julia error -- so "the test process is still alive" is
# itself part of what is being asserted.

using TimeZones

@testset "empty expr list / null pointer into read_exprs (P0.3)" begin
    # `slice::from_raw_parts` requires a non-null aligned pointer even for len 0, and the Julia
    # side may pass null/dangling for an empty list -- constructing the slice regardless is UB,
    # so this must come back as a plain error return from polars itself, with the process intact.
    # polars rejects an empty horizontal fold -- but does not crash
    @test_throws PolarsError Polars.API.polars_expr_sum_horizontal(C_NULL, 0, true)
    @test_throws PolarsError Polars.API.polars_expr_all_horizontal(C_NULL, 0)

    # read_names with n == 0 is a legitimate no-op, not an error
    df = DataFrame((; x = [1, 2, 3]))
    @test size(Polars.collect(Polars.drop(lazy(df), String[]))) == (3, 1)
end

@testset "unencodable cast returns an error, not a silent Unknown cast (P1.1)" begin
    # `to_dtype` must reject the dtypes it can't encode (Datetime/Duration/List/Struct) rather than
    # mapping them to `Unknown(UnknownKind::Any)`, which would turn `cast(col, Datetime)` into a
    # silent cast-to-unknown. Drive the C ABI directly: Julia's own `cast` whitelist would reject
    # these before they ever reach Rust.
    e = col("x")

    for code in (
            Polars.API.PolarsValueTypeDatetime,
            Polars.API.PolarsValueTypeDuration,
            Polars.API.PolarsValueTypeList,
            Polars.API.PolarsValueTypeStruct,
            Polars.API.PolarsValueTypeUnknown,
        )
        @test_throws PolarsError Polars.API.polars_expr_cast(e, code)
    end

    # the arms that *are* encodable still work
    for code in (
            Polars.API.PolarsValueTypeInt64,
            Polars.API.PolarsValueTypeFloat64,
            Polars.API.PolarsValueTypeString,
            Polars.API.PolarsValueTypeBinary,
            Polars.API.PolarsValueTypeDate,
            Polars.API.PolarsValueTypeTime,
        )
        out = Polars.API.polars_expr_cast(e, code)
        @test out != C_NULL
        Polars.Expr(out) # roots the new handle for finalization
    end
end

@testset "invalid UTF-8 raises rather than corrupting (P0.5/P1.7)" begin
    bad = String(UInt8[0xff, 0xfe]) # not valid UTF-8
    df = DataFrame((; s = [(a = 1, b = 2)]))

    # struct_rename_fields must validate UTF-8; `from_utf8_unchecked` is UB on invalid input
    @test_throws Exception select(df, col("s") |> Structs.rename_fields([bad, "z"]))
    # struct_field_by_name must not answer with a null handle, which Julia would wrap and finalize
    @test_throws Exception select(df, col("s") |> Structs.field_by_name(bad))
end

@testset "row index offset does not wrap (P1.5)" begin
    df = DataFrame((; x = [1, 2, 3]))
    # the offset must be range-checked: an unguarded `offset as IdxSize` wraps a negative i64
    # into a huge u32
    @test_throws Exception Polars.collect(with_row_index(lazy(df), "idx"; offset = -1))

    r = Polars.collect(with_row_index(lazy(df), "idx"; offset = 10))
    @test collect(r[:idx]) == [10, 11, 12]
end

@testset "values larger than one callback chunk are not truncated (P1.6)" begin
    # `Write::write` may report a short count and silently drop the tail. Must be `write_all`.
    big = "x"^(1024 * 1024)
    @test collect(DataFrame((; s = [big]))[:s])[1] == big

    bin = rand(UInt8, 1024 * 1024)
    @test collect(DataFrame((; b = [bin]))[:b])[1] == bin
end

@testset "non-ASCII strings cross the FFI boundary intact" begin
    # The ABI wants a byte length, so every string argument travels as `ncodeunits(s)`; a
    # `length(s)` character count truncates any non-ASCII argument mid-string.
    df = DataFrame((; s = [(café = 1, ω = 2)]))
    renamed = select(df, col("s") |> Structs.rename_fields(["日本語", "naïve"]))
    @test collect(renamed[:s])[1] == (; 日本語 = 1, naïve = 2)

    @test collect(select(df, col("s") |> Structs.field_by_name("café"))[:café]) == [1]

    # value_counts' `name` argument travels the same (ptr, len) path; it names the count field of
    # the resulting struct rather than the column itself
    d = DataFrame((; x = [1, 1, 2]))
    vc = select(d, Polars.value_counts(col("x"); name = "número"))
    @test :número in keys(collect(vc[:x])[1])

    # col/alias/lit(::String) are the highest-traffic (ptr, len) sites of all
    caf = DataFrame((; café = [1, 2]))
    @test collect(select(caf, col("café"))[:café]) == [1, 2]
    @test collect(select(caf, col("café") |> alias("naïve"))[:naïve]) == [1, 2]
    @test collect(select(caf, col("café"), lit("ω") |> alias("l"))[:l]) == ["ω", "ω"]
    @test collect(select(caf, col("café") |> Polars.prefix("π_"))[:π_café]) == [1, 2]
end

@testset "non-ASCII file paths" begin
    df = DataFrame((; x = [1, 2, 3]))
    mktempdir() do dir
        p = joinpath(dir, "données_café.parquet")
        write_parquet(p, df)
        @test collect(Polars.collect(scan_parquet(p))[:x]) == [1, 2, 3]

        c = joinpath(dir, "données_café.csv")
        write_csv(c, df)
        @test collect(Polars.collect(scan_csv(c))[:x]) == [1, 2, 3]
    end
end

@testset "tail/rename are reachable unqualified (Julia-side P0.1)" begin
    # Both names are unexported Base bindings (`Base.tail`/`Base.rename`). Extending them without
    # a local binding to `export` would leave plain `tail(df, n)`/`rename(df, ...)` raising
    # `UndefVarError` even though the `Base.`-qualified call works.
    df = DataFrame((; x = [1, 2, 3, 4, 5]))
    @test collect(tail(df, 2)[:x]) == [4, 5]
    @test Tables.columnnames(rename(df, ["x"], ["y"])) == (:y,)
end

"""The Arrow format of every column of `table`, nested ones in parentheses, as sent to polars."""
function exported_formats(table)
    describe(s) = unsafe_string(s.format) * (
        s.n_children == 0 ? "" :
            "(" * join((describe(unsafe_load(unsafe_load(s.children, i))) for i in 1:s.n_children), ",") * ")"
    )
    schema, array = Ref{Polars.API.ArrowSchema}(), Ref{Polars.API.ArrowArray}()
    return GC.@preserve schema array begin
        schema_ptr = Base.unsafe_convert(Ptr{Polars.API.ArrowSchema}, schema)
        array_ptr = Base.unsafe_convert(Ptr{Polars.API.ArrowArray}, array)
        Polars._export_table!(schema_ptr, array_ptr, table)
        columns = unsafe_load(schema_ptr)
        formats = [describe(unsafe_load(unsafe_load(columns.children, i))) for i in 1:columns.n_children]
        Polars._release_or_throw(columns.release, Ptr{Cvoid}(schema_ptr))
        Polars._release_or_throw(unsafe_load(array_ptr).release, Ptr{Cvoid}(array_ptr))
        # a released structure is marked as such, so a second release is an error, not a crash
        @test_throws ErrorException Polars._release_or_throw(
            unsafe_load(schema_ptr).release, Ptr{Cvoid}(schema_ptr)
        )
        formats
    end
end

@testset "String/binary/list write path uses 64-bit offsets (Julia-side P0.7)" begin
    # The 32-bit-offset formats ("u"/"z"/"+l") cap a column at 2 GiB of string data, or 2^31 list
    # elements. This doesn't fabricate multi-GB data (impractical for a test) -- it checks the
    # formats sent and exercises the actual round trip through polars.
    @test exported_formats((; s = ["a"])) == ["U"]
    @test exported_formats((; b = [UInt8[1]])) == ["Z"]
    @test exported_formats((; l = [[1]], ll = [[[1]]])) == ["+L(l)", "+L(+L(l))"]

    df = DataFrame((; s = ["hello", "café", missing], x = [[1, 2, 3], [4], Int[]]))
    @test isequal(collect(df[:s]), ["hello", "café", missing])
    @test collect(df[:x])[1] == [1, 2, 3]

    mktempdir() do dir
        p = joinpath(dir, "t.parquet")
        write_parquet(p, df)
        r = read_parquet(p)
        @test isequal(collect(r[:s]), ["hello", "café", missing])
        @test collect(r[:x])[1] == [1, 2, 3]
    end
end

@testset "DateTime is sent as microseconds at every nesting level" begin
    # Arrow.jl's own choice is milliseconds. polars compares at the coarser of two units, so one
    # millisecond column would silently truncate whatever it is compared with.
    t = DateTime(2024, 1, 2, 3, 4, 5, 678)
    table = (;
        plain = [t], nullable = [t, missing][1:1], list = [[t]], nested = [[[t]]],
        named = [(a = t, b = 1)], tuple = [(t, 1)], dict = [Dict("k" => t)], int_dict = [Dict(1 => t)], any = Any[t],
        any_list = Any[Any[t]], zoned = [ZonedDateTime(t, tz"UTC")],
        # an abstract type inside a concrete one, as parsed JSON has
        any_in_list = [Any[t]], any_in_dict = [Dict{String, Any}("k" => [t])], any_in_tuple = Any[(t, missing)],
    )
    @test exported_formats(table) == [
        "tsu:", "tsu:", "+L(tsu:)", "+L(+L(tsu:))", "+s(tsu:,l)", "+s(tsu:,l)", "+s(tsu:)", "+L(+s(l,tsu:))",
        "tsu:", "+L(tsu:)", "tsu:UTC", "+L(tsu:)", "+s(+L(tsu:))", "+s(tsu:,n)",
    ]
    df = DataFrame(table)
    @test df[:plain][1] == t
    @test only(df[:list][1]) == t
    @test df[:named][1] == (a = t, b = 1)
    @test df[:dict][1] == (k = t,)
    @test df[:int_dict][1][1] == (key = 1, value = t)
    @test df[:zoned][1] == ZonedDateTime(t, tz"UTC")
end

@testset "GC stress: Value accessors survive interleaved GC" begin
    # The `Value` ccalls (polars_value_duration_get/datetime_get/date_get/time_get) pass `value`
    # itself, not the raw `value.ptr`, so the `unsafe_convert`-based rooting keeps the wrapper (and
    # the Rust-owned pointee) alive for the ccall's duration. Passing the bare pointer instead
    # would let a GC running on another thread mid-ccall finalize (and destroy) the `Value` while
    # Rust is still using it. That race can't be reproduced deterministically (it needs an unlucky
    # concurrent GC), but repeatedly materializing every affected accessor with a `GC.gc()` forced
    # in between at least exercises those call sites under GC pressure.
    #
    # The companion guarantee -- the Series constructor destroying its owned pointer when
    # `parse_format` throws on an unsupported dtype (`src/series.jl`) -- has no independent test
    # here: there's no way to construct a genuinely unsupported-dtype `Series` through this
    # package's public API, so the only assertion available
    # is that ordinary construction installs a working finalizer, which the rest of this suite
    # already exercises continuously.
    df = DataFrame(
        (;
            dt = [DateTime(2024, 1, 1) + Dates.Day(i) for i in 1:50],
            dt2 = [DateTime(2024, 1, 1) for _ in 1:50],
            d = [Date(2024, 1, 1) + Dates.Day(i) for i in 1:50],
            t = [Dates.Time(0, 0, 0) + Dates.Second(i) for i in 1:50],
        )
    )
    # Duration columns have no write-side arrow support (see test/datatypes/series.jl) -- derive
    # one from datetime subtraction instead, same as that file does.
    dur = select(df, (col("dt") - col("dt2")) |> alias("dur"))[:dur]
    for i in 1:50
        v = df[:dt][i]
        GC.gc()
        @test v isa DateTime

        v = df[:d][i]
        GC.gc()
        @test v isa Date

        v = df[:t][i]
        GC.gc()
        @test v isa Dates.Time

        v = dur[i]
        GC.gc()
        @test v isa Dates.Microsecond
    end
end

@testset "GC stress: tz-aware Value accessor survives interleaved GC (P1 fix, PolarsTimeZonesExt)" begin
    # Same rationale as above, for the extension's `load_value(::Value{ZonedDateTime})` method,
    # which also fixed a cross-statement borrow: `polars_value_time_zone` returns a pointer into
    # `value`'s Rust-owned memory, and the subsequent `unsafe_string` call (itself a GC point) used
    # to read through it outside of any `GC.@preserve`.
    df = DataFrame((; t = [DateTime(2024, 6, 15, 12, 0, 0) + Dates.Hour(i) for i in 1:50]))
    utc = select(df, alias(Dt.replace_time_zone(col("t"), "UTC"), "t"))
    for i in 1:50
        v = utc[:t][i]
        GC.gc()
        @test v isa ZonedDateTime
    end
end

# `@cfunction` needs a name resolvable at top level, so this release callback -- a no-op, only
# present to satisfy `ArrowArray`'s release-pointer field contract and never actually invoked
# below -- must live outside the `@testset`'s local scope rather than as a closure.
_noop_release_offset_carray(::Ptr{Polars.API.ArrowArray}) = nothing

@testset "_read_offset: classic Utf8/LargeUtf8 bulk reader (Julia-side P1.2)" begin
    # polars itself only ever exports the view formats ("vu"/"vz"), which `_read_view` handles
    # and the "string/binary" testset in datatypes/series.jl exercises live -- `_read_offset`
    # (classic Utf8/LargeUtf8/Binary/LargeBinary, Int32/Int64 offset buffers) is unreachable
    # through the normal polars-backed API, so it's driven directly here against a hand-built
    # `ArrowArray` to confirm the offset arithmetic itself is correct.
    noop_ptr = @cfunction(_noop_release_offset_carray, Cvoid, (Ptr{Polars.API.ArrowArray},))

    function make_offset_carray(::Type{OffT}, strs::Vector{Union{String, Missing}}) where {OffT}
        n = length(strs)
        nc = count(ismissing, strs)
        validity = zeros(UInt8, cld(n, 8))
        for i in 0:(n - 1)
            ismissing(strs[i + 1]) || (validity[1 + i ÷ 8] |= UInt8(1) << (i % 8))
        end
        lens = [ismissing(s) ? 0 : sizeof(s) for s in strs]
        offsets = Vector{OffT}(undef, n + 1)
        offsets[1] = 0
        cumsum!(@view(offsets[2:end]), lens)
        data = reduce(vcat, (codeunits(s) for s in strs if !ismissing(s)); init = UInt8[])
        bufptrs = Ptr{Cvoid}[nc > 0 ? pointer(validity) : C_NULL, pointer(offsets), pointer(data)]
        ca = Polars.API.ArrowArray(n, nc, 0, 3, 0, pointer(bufptrs), C_NULL, C_NULL, noop_ptr, C_NULL)
        return ca, (validity, offsets, data, bufptrs) # keep the backing arrays alive
    end

    strs = Union{String, Missing}["hi", missing, "café", "", "x"^30]
    for OffT in (Int32, Int64)
        ca, keepalive = make_offset_carray(OffT, strs)
        GC.@preserve keepalive begin
            h = Polars.ExportedArray(ca)
            ca2, bufs = Polars._buffers(h)
            result = Polars._read_offset(String, OffT, ca2, bufs)
            @test isequal(result, strs)
        end
    end
end

@testset "Symbol column names survive a GC between marshalling and the ccall" begin
    # Every verb below takes a `Vector{<:ColId}` and marshals it through `_names`. With a
    # `Vector{Symbol}` that conversion allocates, and only `ccall` keeps the converted strings from
    # being reclaimed before polars reads them -- reclaiming them is a use-after-free that surfaces as
    # garbage column names or a crash, nondeterministically.
    # Forcing a full GC on each iteration makes the window as hostile as it can be made from Julia.
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"], c = [1.5, 2.5, 3.5]))
    lists = DataFrame((; g = ["p", "q"], l = [[1, 2], [3]]))
    wide = DataFrame((; id = [1, 2], m = [10, 20], n = [30, 40]))

    for _ in 1:25
        GC.gc(true)

        @test names(drop(df, [:b])) == ["a", "c"]
        @test names(Base.rename(df, [:a], [:renamed])) == ["renamed", "b", "c"]
        @test size(Base.unique(df, [:a])) == (3, 3)
        @test size(drop_nulls(df, [:a])) == (3, 3)
        @test names(transpose(df; new_col_names = [:r1, :r2, :r3])) == ["r1", "r2", "r3"]

        @test size(explode(lists, [:l])) == (3, 2)
        long = unpivot(wide, [:m, :n]; index = [:id])
        @test size(long) == (4, 3)

        # selector/struct paths marshal names through the same helper
        @test sort(names(select(df, Selectors.by_name("a", "c")))) == ["a", "c"]
    end
end

# Creates each `Series` when it is indexed, so that nothing but the callee refers to it.
struct LazySeries <: AbstractVector{Series}
    n::Int
end
Base.size(v::LazySeries) = (v.n,)
Base.getindex(::LazySeries, i::Int) = (GC.gc(false); Series("c$i", collect(1:1000) .+ i))

@testset "Text and names stay alive while C reads them" begin
    # Text of 1 MB, whose memory is unmapped as soon as it is freed, so that reading it too late is a
    # crash. With short text it usually isn't noticed: the bytes stay until something else needs the place.
    # In a process of its own, because of that crash, and because it takes a second Julia thread.
    script = """
    using Polars
    big(i) = string("é", i, "_")^(1_000_000 ÷ ncodeunits(string("é", i, "_")))
    df = DataFrame((; a = 1:3, b = ["x", "y", "z"]))
    function round_(i)
        renamed = rename(df, :a => Symbol("a", i), :b => Symbol(big(i)))
        same = names(renamed) == [string("a", i), big(i)]
        same &= names(drop(renamed, [Symbol(big(i))])) == [string("a", i)]
        same &= names(rename(df, "a" => big(i))) == [big(i), "b"]
        same &= names(select(df, alias(col("a"), big(i)))) == [big(i)]
        same &= names(select(df, alias(col("a"), SubString(big(i), 1)))) == [big(i)]
        same &= select(df, alias(lit(big(i)), "o"))[:o][1] == big(i)
        same || error("round \$i has another text")
    end
    round_(1) # compiled before the collections start
    done = Threads.Atomic{Bool}(false)
    collector = Threads.@spawn while !done[]
        GC.gc(false)
        start = time_ns()
        while time_ns() - start < 50_000 # not `sleep`, whose shortest time of 1 ms makes this miss most errors
        end
    end
    foreach(round_, 2:11) # without the protection, the first of them fails already
    done[] = true
    wait(collector)
    print("no crash")
    """
    cmd = `$(Base.julia_cmd()) --project=$(Base.active_project()) --startup-file=no --threads=2 -e $script`
    # glibc otherwise stops unmapping after the first large text.
    cmd = addenv(cmd, "MALLOC_MMAP_THRESHOLD_" => "65536")
    output = IOBuffer()
    process = run(pipeline(ignorestatus(cmd); stdout = output))
    @test (process.exitcode, process.termsignal, String(take!(output))) == (0, 0, "no crash")
end

@testset "DataFrame(series) keeps series alive that only exist while it runs" begin
    for _ in 1:5
        df = DataFrame(LazySeries(4))
        @test [sum(collect(df["c$i"])) for i in 1:4] == [500_500 + 1000i for i in 1:4]
    end
end

@testset "Memory held by unreachable frames is collected" begin
    df = DataFrame((; a = zeros(2_000_000)))
    GC.gc()
    before = Polars._memory_in_use()
    peak = 0
    for _ in 1:200 # 16 MB each, and nothing for Julia's own garbage collector to notice
        select(df, col("a") + 1)
        peak = max(peak, Polars._memory_in_use() - before)
    end
    @test 16_000_000 < peak < 1.2e9
    GC.gc()
    @test Polars._memory_in_use() - before < 16_000_000
end

@testset "Julia can collect garbage while a query runs" begin
    # A named pipe can't be opened for writing before something reads it, so this query can't end
    # before the collection has. In a process of its own, because a failure is a hang, and because it
    # takes a second Julia thread.
    Sys.iswindows() || mktempdir() do dir
        script = """
        using Polars
        lf = lazy(DataFrame((; x = [1, 2])))
        sink_csv(lf, joinpath(ARGS[1], "compiled.csv"))
        pipe = joinpath(ARGS[1], "pipe.csv")
        run(`mkfifo \$pipe`)
        query = Threads.@spawn sink_csv(lf, pipe)
        sleep(1)
        istaskdone(query) && error("the query didn't wait for a reader")
        GC.gc()
        # polars opens the file twice, so the pipe needs a reader that stays until the query is done.
        reader = Base.Filesystem.open(pipe, Base.JL_O_RDONLY | Base.JL_O_NONBLOCK)
        wait(query)
        print(String(read!(reader, zeros(UInt8, 6))))
        """
        output = IOBuffer()
        cmd = `$(Base.julia_cmd()) --project=$(Base.active_project()) --startup-file=no --threads=2 -e $script $dir`
        process = run(pipeline(ignorestatus(cmd); stdout = output, stderr = stderr); wait = false)
        ended = timedwait(() -> process_exited(process), 180) === :ok
        ended || kill(process, Base.SIGKILL)
        wait(process)
        @test ended
        @test String(take!(output)) == "x\n1\n2\n"
    end
end

@testset "a Series without a name is an error, not a crash" begin
    # the vector was taken for a pointer
    for values in ([1, 2], [[1, 2], [3, 4]], ["a"])
        @test_throws MethodError Polars.Series(values)
    end
end

@testset "a nested Arrow type that can't be read in bulk is recognized" begin
    # polars has no such type so far, so the schemas are made by hand: a List of `format` of Int64.
    function readable(format)
        schema(format, children) = Polars.API.ArrowSchema(
            Base.unsafe_convert(Cstring, format), Cstring(C_NULL), Cstring(C_NULL), 0, length(children),
            isempty(children) ? C_NULL : pointer(children), C_NULL, C_NULL, C_NULL
        )
        GC.@preserve format begin
            leaf = Ref(schema("l", []))
            leaves = [Base.unsafe_convert(Ptr{Polars.API.ArrowSchema}, leaf)]
            GC.@preserve leaf leaves begin
                inner = Ref(schema(format, leaves))
                inners = [Base.unsafe_convert(Ptr{Polars.API.ArrowSchema}, inner)]
                return GC.@preserve inner inners Polars._bulk_readable(schema("+L", inners))
            end
        end
    end
    @test all(readable, ["+l", "+L", "+w:2", "+s"])
    @test !any(readable, ["+m", "+vl", "+vL", "+r", "+ud:0", "+us:0"])
end
