@testset "Series" begin
    values = [1, 2, 3, 4, 5]
    s = Series(:values, values)
    @test sum(values) == sum(s)
end

@testset "Series name" begin
    s = Series(:test_col, [1, 2, 3])
    @test Polars.name(s) == "test_col"

    df = DataFrame((; x = [10, 20, 30], y = ["a", "b", "c"]))
    s_x = df[:x]
    @test Polars.name(s_x) == "x"
    s_y = df[:y]
    @test Polars.name(s_y) == "y"

    result = select(df, col("x") |> alias("renamed"))
    s_renamed = result[:renamed]
    @test Polars.name(s_renamed) == "renamed"
end

@testset "Series dtype" begin
    df = DataFrame(
        (;
            i = Int64[1, 2, 3],
            f = Float64[1.0, 2.0, 3.0],
            s = ["a", "b", "c"],
            bo = [true, false, true],
            d = [Date(2020, 1, 1), Date(2020, 1, 2), Date(2020, 1, 3)],
            dt = [DateTime(2020, 1, 1), DateTime(2020, 1, 2), DateTime(2020, 1, 3)],
            bin = [UInt8[1, 2], UInt8[3], UInt8[]],
        )
    )

    @test Polars.dtype(df[:i]) == Polars.API.PolarsValueTypeInt64
    @test Polars.dtype(df[:f]) == Polars.API.PolarsValueTypeFloat64
    @test Polars.dtype(df[:s]) == Polars.API.PolarsValueTypeString
    @test Polars.dtype(df[:bo]) == Polars.API.PolarsValueTypeBoolean
    @test Polars.dtype(df[:d]) == Polars.API.PolarsValueTypeDate
    @test Polars.dtype(df[:dt]) == Polars.API.PolarsValueTypeDatetime
    @test Polars.dtype(df[:bin]) == Polars.API.PolarsValueTypeBinary

    # A List column reports List, not its inner dtype.
    lst = select(df, implode(col(:i)))[:i]
    @test Polars.dtype(lst) == Polars.API.PolarsValueTypeList

    # Agrees with `eltype` for plain non-null dtypes (`eltype` unwraps `missing` on top).
    @test Polars.nomissing(eltype(df[:i])) == Int64
    @test Polars.dtype(df[:i]) == Polars.API.PolarsValueTypeInt64
end

@testset "Series getindex across dtypes" begin
    s_str = Series(:names, ["a", "b", missing, "d"])
    @test s_str[1] == "a"
    @test s_str[2] == "b"
    @test ismissing(s_str[3])
    @test s_str[4] == "d"

    s_bool = Series(:flags, [true, false, true, missing])
    @test s_bool[1] == true
    @test s_bool[2] == false
    @test s_bool[3] == true
    @test ismissing(s_bool[4])

    s_date = Series(:dates, [Date(2024, 1, 1), missing, Date(2024, 1, 3)])
    @test s_date[1] == Date(2024, 1, 1)
    @test ismissing(s_date[2])
    @test s_date[3] == Date(2024, 1, 3)

    s_dt = Series(:dts, [DateTime(2024, 1, 1, 1, 2, 3), missing])
    @test s_dt[1] == DateTime(2024, 1, 1, 1, 2, 3)
    @test ismissing(s_dt[2])

    # eltype is the real Dates.DateTime (not an internal wrapper), so collect/copy/broadcast
    # all work directly -- no more direct-indexing-only workaround needed.
    @test eltype(s_dt) == Union{Missing, DateTime}
    @test isequal(collect(s_dt), [DateTime(2024, 1, 1, 1, 2, 3), missing])
    @test isequal(copy(s_dt), collect(s_dt))

    # Subtracting two datetimes gives a Duration at their resolution, microseconds.
    df_dt = DataFrame(
        (;
            a = [DateTime(2024, 1, 1, 10, 0, 0), DateTime(2024, 1, 2, 0, 0, 0)],
            b = [DateTime(2024, 1, 1, 8, 0, 0), DateTime(2024, 1, 1, 0, 0, 0)],
        )
    )
    diffs = select(df_dt, (col("a") - col("b")) |> alias("diff"))[:diff]
    @test diffs[1] == Dates.Nanosecond(2 * 3600 * 1_000_000_000)
    @test diffs[2] == Dates.Nanosecond(24 * 3600 * 1_000_000_000)

    # eltype is the real, resolution-specific Dates.Microsecond -- collect works here too
    @test eltype(diffs) == Dates.Microsecond
    @test collect(diffs) == [Dates.Nanosecond(2 * 3600 * 1_000_000_000), Dates.Nanosecond(24 * 3600 * 1_000_000_000)]
end

@testset "bulk/zero-copy Series materialization (read_series/collect)" begin
    # Bulk-copy path must agree with the existing per-element getindex path across every type
    # category read_series supports, both with and without nulls.
    @testset "numeric" begin
        for (values, T) in (
                (Int64[1, 2, 3, 4, 5], Int64),
                (Float64[1.5, 2.5, 3.5], Float64),
                (Int32[10, 20, 30], Int32),
            )
            s = Series(:x, values)
            bulk = collect(s)
            @test bulk == [s[i] for i in eachindex(s)]
            @test bulk isa Vector{T}
        end

        s = Series(:x, Union{Int64, Missing}[1, missing, 3, missing, 5])
        bulk = collect(s)
        @test isequal(bulk, [s[i] for i in eachindex(s)])
        @test bulk isa Vector{Union{Int64, Missing}}
    end

    @testset "bool" begin
        s = Series(:x, [true, false, true])
        @test collect(s) == [s[i] for i in eachindex(s)]

        s = Series(:x, Union{Bool, Missing}[true, missing, false])
        @test isequal(collect(s), [s[i] for i in eachindex(s)])
    end

    @testset "date/datetime" begin
        s = Series(:x, [Date(2024, 1, 1), Date(2024, 6, 15)])
        @test collect(s) == [s[i] for i in eachindex(s)]

        s = Series(:x, Union{Date, Missing}[Date(2024, 1, 1), missing])
        @test isequal(collect(s), [s[i] for i in eachindex(s)])

        s = Series(:x, [DateTime(2024, 1, 1, 10, 30, 0), DateTime(2024, 6, 15)])
        @test collect(s) == [s[i] for i in eachindex(s)]

        s = Series(:x, Union{DateTime, Missing}[DateTime(2024, 1, 1), missing])
        @test isequal(collect(s), [s[i] for i in eachindex(s)])
    end

    @testset "string/binary (P1.2 bulk read via Arrow view arrays)" begin
        # Bulk path must agree with the (still-correct, just slow) per-element getindex path
        # across short (<=12 bytes, inline in the Arrow "view" struct), long (out-of-line, in a
        # variadic data buffer), empty, and non-ASCII values.
        for (values, T) in (
                (["hi", "café", "a"^30, "", "π_test", "日本語"], String),
                ([UInt8[1, 2, 3], UInt8[], rand(UInt8, 30), rand(UInt8, 5)], Vector{UInt8}),
            )
            s = Series(:x, values)
            @test s.fmt in ("vu", "vz")
            bulk = collect(s)
            @test bulk == [s[i] for i in eachindex(s)]
            @test bulk isa Vector{T}
        end

        s = Series(:x, Union{String, Missing}["hi", missing, "a"^30, "", missing])
        @test isequal(collect(s), [s[i] for i in eachindex(s)])

        s = Series(:x, Union{Vector{UInt8}, Missing}[UInt8[1, 2], missing, rand(UInt8, 30)])
        @test isequal(collect(s), [s[i] for i in eachindex(s)])

        # sliced (non-zero ArrowArray offset) -- must still index the right logical rows
        df = DataFrame((; s = ["a", "bb", "café", missing, "e"^20, "f", "g"^15]))
        sl = df[:s][3:6]
        @test isequal(collect(sl), [sl[i] for i in eachindex(sl)])
        @test isequal(collect(sl), ["café", missing, "e"^20, "f"])
    end

    @testset "empty series" begin
        @test collect(Series(:x, Int64[])) == Int64[]
        @test collect(Series(:x, Date[])) == Date[]
    end

    @testset "sliced/offset series (post-filter/head)" begin
        df = DataFrame((; x = collect(1:20)))
        lf = lazy(df)

        s = Polars.collect(head(lf, 5))[:x]
        @test collect(s) == [s[i] for i in eachindex(s)] == 1:5

        s = Polars.collect(filter(lf, col("x") > 10))[:x]
        @test collect(s) == [s[i] for i in eachindex(s)] == 11:20
    end

    @testset "true zero-copy opt-in" begin
        s = Series(:x, Int64[10, 20, 30, 40, 50])
        arr = Polars.read_series(s; zerocopy = true)
        @test arr == collect(s)

        # the borrowed buffer must stay valid (and correct) after the source Series/DataFrame
        # are dropped and GC'd -- the whole point of the release-on-finalize keeper. Releasing the
        # exported buffers as soon as `arr` is built would free the very memory a zero-copy `arr`
        # still points at, so this guards against a use-after-free. A single non-forced `GC.gc()`
        # doesn't reliably surface such a bug (the freed pages often still hold their old bytes),
        # so force full collections and churn the heap with fresh allocations in between to
        # encourage the freed memory to actually be reused before checking.
        s = nothing
        GC.gc(true)
        junk = [rand(Int64, 64) for _ in 1:20_000]
        GC.gc(true)
        @test arr == [10, 20, 30, 40, 50]
    end

    @testset "zero-copy read: an alias keeps the buffer alive" begin
        # `reshape` builds a new Array over the same memory without referencing `arr`, so the
        # release must wait until the memory itself is unreachable, not just `arr`.
        # 8 MiB, so a premature release returns the buffer to the OS and the read below faults
        # instead of happening to see the old bytes.
        n = 2^20
        s = Series(:x, collect(Int64, 1:(2n)))
        arr = Polars.read_series(s; zerocopy = true)
        m = reshape(arr, n, 2)
        arr = nothing
        s = nothing
        GC.gc(true)
        junk = [rand(Int64, 1024) for _ in 1:2_000]
        GC.gc(true)
        @test m[:, 1] == 1:n
        @test m[:, 2] == (n + 1):(2n)
    end

    @testset "double-release is idempotent (no double-free)" begin
        s = Series(:x, Union{Int64, Missing}[1, missing, 3])
        h = Polars._export_carray(s)
        Polars.release!(h)  # eager release, as the copy path does
        Polars.release!(h)  # must be a no-op, not a double-free
        finalize(h)          # forcing the finalizer too must also be a no-op
        GC.gc()
    end

    @testset "List: bulk read vs per-element agreement" begin
        # A List<Int64> column IS a read_series bulk-read target -- elements
        # materialize as plain Vectors, not nested Series.
        df = DataFrame((; x = [[1, 2, 3], [4, 5]]))
        s = df[:x]
        @test Polars.read_series(s) !== nothing
        bulk = collect(s)
        # eltype conservatively includes Missing at the element level even though this column's
        # elements happen to have none -- parse_format can't know actual child nullability from
        # the schema alone (see _read_children's docstring); matches Series{T}'s declared eltype.
        @test bulk isa Vector{Vector{Union{Int64, Missing}}}
        @test bulk == [[1, 2, 3], [4, 5]]
        @test bulk == [s[i] for i in eachindex(s)] # bulk vs per-element agreement
        # getindex's single-row path is now widened to the declared eltype, same as bulk read --
        # Series{T} <: AbstractVector{T} promises s[i]::T.
        @test s[1] isa eltype(s)
        @test s[1] isa Vector{Union{Int64, Missing}}
    end

    @testset "nested columns: bulk read vs the source and vs per-element reads" begin
        # Each value differs from its neighbours, and nulls sit at every level, so that reading the
        # wrong row, child or validity bit shows. The slices below give the arrays offsets.
        n = 40
        every(k, i, x) = i % k == 0 ? missing : x
        t(i) = DateTime(2024) + Millisecond(i)
        columns = (;
            datetime = t.(1:n),
            datetime_null = every.(5, 1:n, t.(1:n)),
            duration = Microsecond.(1:n),
            struct_ = [(a = i, b = every(3, i, "s$i"), c = t(i), d = isodd(i)) for i in 1:n],
            struct_null = [every(4, i, (a = every(3, i, i), b = Date(2024) + Day(i))) for i in 1:n],
            struct_in_struct = [(p = every(4, i, (q = i, r = "$i")), z = i) for i in 1:n],
            list_of_lists = [[[i, every(3, i, -i)], Int[], [2i]][1:(i % 4)] for i in 1:n],
            list_of_lists_null = [every(5, i, [every(3, i + j, collect(1:j)) for j in 1:(i % 4)]) for i in 1:n],
            list_of_structs = [[(a = i, b = "$j") for j in 1:(i % 3)] for i in 1:n],
            struct_of_lists = [(l = collect(1:(i % 4)), m = every(3, i, ["$i"])) for i in 1:n],
            null_in_struct = [(a = missing, b = i) for i in 1:n],
        )
        df = with_row_index(DataFrame(columns), "row")
        frames = (
            df => (1:n), filter(df, col("row") >= 7) => (8:n), tail(df, 9) => ((n - 8):n),
            concat([tail(df, 5), head(df, 3)]) => [(n - 4):n; 1:3], head(df, 0) => (1:0),
        )
        for (frame, rows) in frames, name in keys(columns)
            s = frame[name]
            bulk = Polars.read_series(s)
            @test isequal(bulk, columns[name][rows])
            @test isequal(bulk, [s[i] for i in eachindex(s)])
            @test eltype(bulk) == eltype(s)
        end
        sliced = df[:list_of_lists][11:20]
        @test isequal(Polars.read_series(sliced), columns.list_of_lists[11:20])
    end

    @testset "nested columns: a Categorical leaf falls back to per-element reads" begin
        # The exported array has a Categorical's indices but not its categories.
        cats = select(DataFrame((; c = ["x", "y", "x"], i = 1:3)), cast_categorical(col("c")), col("i"))
        s = select(cats, as_struct(col("c"), col("i")) |> alias("s"))[:s]
        @test Polars.read_series(s) === nothing
        @test collect(s) == [(c = "x", i = 1), (c = "y", i = 2), (c = "x", i = 3)]
        l = select(cats, implode(col("c")) |> alias("l"))[:l]
        @test Polars.read_series(l) === nothing
        @test collect(l) == [["x", "y", "x"]]
    end
end

@testset "Series getindex out-of-bounds raises BoundsError" begin
    # `Series{T} <: AbstractVector{T}`, so an out-of-range scalar index must raise `BoundsError`
    # like any other Julia array -- `getindex` `checkbounds` first and never reaches the FFI, so
    # the failure is a `BoundsError` rather than a `PolarsError` carrying a Rust-flavoured message.
    # (See the testset below for the separate, still-load-bearing guarantee that the C ABI itself
    # stays fallible rather than panicking.)
    s_str = Series(:names, ["a", "b"])
    @test_throws BoundsError s_str[5]
    @test s_str[1] == "a" # in-bounds access still correct

    s_date = Series(:dates, [Date(2024, 1, 1)])
    @test_throws BoundsError s_date[5]
    @test s_date[1] == Date(2024, 1, 1)

    s_dt = Series(:dts, [DateTime(2024, 1, 1)])
    @test_throws BoundsError s_dt[5]
    @test s_dt[1] == DateTime(2024, 1, 1)

    df_list = DataFrame((; x = [1, 2, 3]))
    s_list = select(df_list, implode(col("x")) |> alias("l"))[:l]
    @test_throws BoundsError s_list[5]
    @test s_list[1] isa Vector

    df_struct = DataFrame((; a = [1], b = ["x"]))
    s_struct = select(df_struct, as_struct(col("a"), col("b")) |> alias("s"))[:s]
    @test_throws BoundsError s_struct[5]
    @test s_struct[1].a == 1

    # numeric/bool go through the separate `gen_series_get!`-backed getters
    s_num = Series(:nums, [1, 2, 3])
    @test_throws BoundsError s_num[5]
    @test s_num[1] == 1

    s_bool = Series(:flags, [true, false])
    @test_throws BoundsError s_bool[5]
    @test s_bool[1] == true

    # the all-null (Null dtype) series has its own getindex method, which checks bounds too
    s_null = select(DataFrame((; x = [1, 2])), alias(lit(missing), "n"))[:n]
    @test ismissing(s_null[1])
    @test_throws BoundsError s_null[5]
end

@testset "polars_series_get stays fallible out-of-bounds" begin
    # `checkbounds` in `getindex` (above) stops an out-of-range index before it reaches the C ABI,
    # so drive the ABI directly to cover it: an out-of-bounds `polars_series_get` must return an
    # error pointer, never `.unwrap()` a Rust panic across the `extern "C"` boundary (which aborts
    # the whole Julia process, uncatchably).
    s_str = Series(:names, ["a", "b"])
    out = Ref{Ptr{Polars.polars_value_t}}()
    err = Polars.API.polars_series_get(s_str, 99, out)
    @test err != C_NULL
    Polars.API.polars_error_destroy(err)

    # ... and so must the numeric getter family
    s_num = Series(:nums, [1, 2, 3])
    num_out = Ref{Int64}()
    num_err = Polars.API.polars_series_get_i64(s_num, 99, num_out)
    @test num_err != C_NULL
    Polars.API.polars_error_destroy(num_err)

    # `polars_series_is_null` is documented to answer `false` (not error) out of bounds
    @test Polars.API.polars_series_is_null(s_num, 99) == false
end

@testset "Series getindex with negative/zero index" begin
    # No negative-index support (no wraparound-from-end semantics) -- these are simply
    # invalid indices, and raise `BoundsError` like any other Julia array.
    s_num = Series(:nums, [1, 2, 3])
    @test_throws BoundsError s_num[-1]
    @test_throws BoundsError s_num[0]

    s_str = Series(:names, ["a", "b"])
    @test_throws BoundsError s_str[-1]
    @test_throws BoundsError s_str[0]
end

@testset "Series fancy/range indexing (py-polars series/test_getitem.py)" begin
    # A `UnitRange` has its own zero-copy `getindex` method (see "Series slicing" below) and
    # returns a `Series`. An arbitrary index *vector* has no such dedicated method, so it falls
    # through to Julia's generic `AbstractArray` fallback (built from repeated scalar `getindex`
    # calls) and returns a plain materialized `Vector`, not a `Series` -- a real, documented
    # difference in *type* (not value) from range indexing, worth pinning down explicitly.
    s = Series(:x, ["x", "y", "z"])
    r = s[[1, 3]]
    @test r == ["x", "z"]
    @test r isa Vector{String}

    # py-polars disallows negative/zero indices and boolean-mask indexing outright (raises
    # `TypeError`); this wrapper instead follows plain Julia array semantics throughout -- no
    # special-casing, no negative-index wraparound (see the existing "Series getindex with
    # negative/zero index" testset above), and a `Vector{Bool}` mask is valid, standard Julia
    # fancy indexing rather than a rejected input.
    s_bool_mask = Series(:y, [10, 20, 30])
    @test s_bool_mask[[true, false, true]] == [10, 30]
end

@testset "Series declares IndexLinear" begin
    # `getindex` takes a single linear index; without this declaration `Series` would inherit
    # `AbstractArray`'s `IndexCartesian` default and generic Base code would take the slow path.
    @test IndexStyle(Polars.Series) == IndexLinear()
    @test IndexStyle(Series(:nums, [1, 2, 3])) == IndexLinear()
end

@testset "Series slicing" begin
    # Zero-copy row-range slicing via UnitRange getindex, backed by polars_series_slice.
    s = Series(:nums, [1, 2, 3, 4, 5])
    @test collect(s[1:2]) == [1, 2]
    @test collect(s[2:4]) == [2, 3, 4]

    # full range
    @test collect(s[1:5]) == [1, 2, 3, 4, 5]

    # empty range
    @test collect(s[3:2]) == Int64[]

    # range at the end
    @test collect(s[4:5]) == [4, 5]

    # out-of-bounds range raises
    @test_throws BoundsError s[4:10]

    # non-numeric element types slice correctly too
    s_str = Series(:names, ["a", "b", "c", "d"])
    @test collect(s_str[2:3]) == ["b", "c"]

    # null propagation through a slice
    s_null = Series(:vals, Union{Int64, Missing}[1, missing, 3, missing, 5])
    sub = s_null[2:4]
    @test isequal(collect(sub), [missing, 3, missing])
    @test sub.null_count == 2

    # scalar indexing is unaffected by the new UnitRange method
    @test s[1] == 1
    @test_throws BoundsError s[100]
end

@testset "Boolean Series all/any with nulls" begin
    # No dedicated Polars all/any override exists for Series -- Series{T} <: AbstractVector{T},
    # so Julia's generic all/any fallback (iteration-based) already implements correct
    # three-valued (Kleene) logic for free. Pure test-coverage gap, not a source gap.
    s_allmissing_true = Series(:flags, Union{Bool, Missing}[true, missing, true])
    @test ismissing(all(s_allmissing_true))  # can't rule out the missing being false
    @test any(s_allmissing_true) == true      # short-circuits on a definite true

    s_hasfalse = Series(:flags, Union{Bool, Missing}[false, missing])
    @test all(s_hasfalse) == false            # short-circuits on a definite false
    @test ismissing(any(s_hasfalse))          # can't rule out the missing being true

    s_empty = Series(:flags, Bool[])
    @test all(s_empty) == true
    @test any(s_empty) == false
end

@testset "Float16: elements and struct fields" begin
    s = DataFrame((; x = Float16[1.5, 2], y = [Float16(1), missing]))
    @test s[:x][2] === Float16(2)
    @test isequal(s[:y][2], missing)
    @test_throws BoundsError s[:x][3]

    df = DataFrame((; n = [(a = Float16(1), b = 2), (a = missing, b = 3)]))
    @test df[:n][1] == (a = Float16(1), b = 2)
    @test isequal(df[:n][2], (a = missing, b = 3))
    @test isequal(collect(df[:n]), [df[:n][1], df[:n][2]])

    # A Categorical next to it is read value by value, where polars has no Float16.
    mixed = select(
        DataFrame((; a = Float16[1], c = ["x"])),
        as_struct(col("a"), cast_categorical(col("c"))) |> alias("n"),
    )
    @test_throws "Float16" mixed[:n][1]
end

@testset "an empty column has the element type its series says" begin
    for x in (@NamedTuple{a::Int64}[], Vector{Int64}[], Float16[], DateTime[])
        s = DataFrame((; x))[:x]
        @test eltype(collect(s)) == eltype(s)
    end
    s = select(DataFrame((; x = String[])), as_struct(cast_categorical(col("x"))) |> alias("x"))[:x]
    @test collect(s) isa Vector{eltype(s)}
end

@testset "128-bit integers can be read" begin
    big1 = Int128(typemax(UInt64))
    path = joinpath(mktempdir(), "big.csv")
    write(path, "a,b\n$big1,1\n,2\n-3,3\n")
    df = read_csv(path)
    @test eltype(df[:a]) == Union{Missing, Int128}
    @test isequal(collect(df[:a]), [big1, missing, -3])
    @test df[:a][1] === big1
    @test ismissing(df[:a][2])
    @test isequal(collect(filter(df, col("b") > 2)[:a]), Int128[-3])
    @test isequal(collect(select(df, col("a") * 2)[1]), [2big1, missing, -6])
    @test occursin(string(big1), repr("text/plain", df))
    nested = select(df, alias(as_struct("a", "b"), "s"), alias(over(implode(col("a")), "b"), "l"))
    @test isequal(collect(nested[:s]), [(; a = big1, b = 1), (; a = missing, b = 2), (; a = Int128(-3), b = 3)])
    @test isequal(nested[:s][1], (; a = big1, b = 1))
    @test isequal(collect(nested[:l]), [[big1], [missing], [-3]])

    # UInt64 values above typemax(Int64) come back from text formats as such a column.
    ids = DataFrame((; id = [typemax(UInt64), UInt64(1)]))
    for (writer, reader) in ((write_csv, read_csv), (write_ndjson, read_ndjson), (write_json, read_json))
        file = joinpath(mktempdir(), "ids")
        writer(file, ids)
        @test collect(reader(file)[:id]) == collect(ids[:id])
    end
    parquet = joinpath(mktempdir(), "big.parquet")
    write_parquet(parquet, df)
    @test isequal(collect(read_parquet(parquet)[:a]), collect(df[:a]))
end
