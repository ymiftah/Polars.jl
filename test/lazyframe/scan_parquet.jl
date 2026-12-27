# Captures the error message from calling `f`, or `nothing` if `f` doesn't throw. Used below by
# the cloud IO testsets so an unexpectedly-successful call fails cleanly (`err_message === nothing`
# short-circuits the downstream `occursin` check) instead of surfacing as a `MethodError` from
# `occursin(pattern, nothing)`.
function _capture_error_message(f)
    try
        f()
        return nothing
    catch e
        return sprint(showerror, e)
    end
end

@testset "scan_parquet" begin
    dir = mktempdir()
    write_parquet(
        joinpath(mkpath(joinpath(dir, "year=2023")), "part.parquet"),
        DataFrame((; category = ["a", "b", "a", "b"], amount = [10, 20, 30, 40]))
    )
    write_parquet(
        joinpath(mkpath(joinpath(dir, "year=2024")), "part.parquet"),
        DataFrame((; category = ["a", "b", "a", "b"], amount = [100, 200, 300, 400]))
    )

    lf = scan_parquet(dir)
    @test lf isa Polars.LazyFrame

    all_rows = collect(lf)
    @test size(all_rows) == (8, 3)
    @test Set(all_rows[:year]) == Set([2023, 2024])

    result = lf |>
        x -> filter(x, col("year") == 2024) |>
        x -> group_by(x, "category") |>
        x -> agg(x, Polars.sum(col("amount"))) |>
        collect

    by_category = Dict(zip(result[:category], result[:amount]))
    @test by_category["a"] == 400
    @test by_category["b"] == 600
end

@testset "scan_parquet options" begin
    dir = mktempdir()
    write_parquet(
        joinpath(mkpath(joinpath(dir, "year=2023")), "part.parquet"),
        DataFrame((; category = ["a", "b", "a", "b"], amount = [10, 20, 30, 40]))
    )
    write_parquet(
        joinpath(mkpath(joinpath(dir, "year=2024")), "part.parquet"),
        DataFrame((; category = ["a", "b", "a", "b"], amount = [100, 200, 300, 400]))
    )

    @testset "n_rows truncates" begin
        @test size(read_parquet(dir; n_rows = 3)) == (3, 3)
    end

    @testset "row_index_name / row_index_offset" begin
        df = read_parquet(dir; row_index_name = "idx", row_index_offset = 5)
        @test Tables.columnnames(df)[1] == :idx
        @test Vector(df[:idx]) == 5:12
    end

    @testset "parallel strategies all succeed" begin
        for p in (:auto, :none, :columns, :row_groups)
            @test size(collect(scan_parquet(dir; parallel = p))) == (8, 3)
        end
        @test_throws Exception scan_parquet(dir; parallel = :bogus)
    end

    @testset "hive_partitioning=false disables partition-column detection" begin
        df = read_parquet(dir; hive_partitioning = false)
        @test Set(Tables.columnnames(df)) == Set([:category, :amount])
    end

    @testset "include_file_paths adds a source-path column" begin
        df = read_parquet(dir; include_file_paths = "src_path")
        @test length(unique(Vector(df[:src_path]))) == 2
    end

    @testset "rechunk / cache / glob / low_memory / use_statistics accepted, results unaffected" begin
        for kwargs in ((rechunk = true,), (cache = false,), (glob = false,), (low_memory = true,), (use_statistics = false,))
            @test size(collect(scan_parquet(dir; kwargs...))) == (8, 3)
        end
    end

    @testset "allow_missing_columns" begin
        multi = mkpath(joinpath(mktempdir(), "multi"))
        write_parquet(joinpath(multi, "f1.parquet"), DataFrame((; x = [1, 2], y = [3, 4])))
        write_parquet(joinpath(multi, "f2.parquet"), DataFrame((; x = [5, 6])))
        @test_throws Exception collect(scan_parquet(joinpath(multi, "*.parquet")))
        df = read_parquet(joinpath(multi, "*.parquet"); allow_missing_columns = true)
        @test size(df) == (4, 2)
        # missing column in f2 is filled with nulls
        @test isequal(sort(df, col("x"))[:y], [3, 4, missing, missing])
    end

    @testset "allow_missing_columns doesn't also cover extra columns; allow_extra_columns does (Group 1 gap closure)" begin
        # allow_missing_columns only covers files *missing* a column present in the reference
        # schema (whichever file is scanned first) -- it does not cover files with an *extra*
        # column beyond the reference schema, which is the separate `allow_extra_columns` policy
        # tested below.
        multi = mkpath(joinpath(mktempdir(), "extra"))
        write_parquet(joinpath(multi, "f1.parquet"), DataFrame((; x = [1, 2])))  # reference: 1 col
        write_parquet(joinpath(multi, "f2.parquet"), DataFrame((; x = [3, 4], y = [5, 6])))  # extra col
        glob = joinpath(multi, "*.parquet")
        @test_throws Exception collect(scan_parquet(glob; allow_missing_columns = true))
        @test_throws Exception collect(scan_parquet(glob)) # default: neither policy relaxed

        df = read_parquet(glob; allow_extra_columns = true)
        @test size(df) == (4, 1)
        @test Polars.names(df) == ["x"]
        @test sort(collect(df[:x])) == [1, 2, 3, 4] # f2's extra `y` column silently dropped
    end
end

@testset "cloud IO (Phase 1: aws/gcp/azure Cargo features enabled)" begin
    @testset "s3:// scheme is recognized, no 'aws' feature must be enabled error" begin
        # Guards c-polars/Cargo.toml's `polars` dependency feature list: without the
        # "aws"/"gcp"/"azure" features, any s3:// path fails with the clean
        # `PolarsError: feature 'aws' must be enabled in order to use 'Aws' cloud urls` message
        # (cloud/async/http are transitively on regardless, so this is never a process abort -- see
        # CLAUDE.md/plans/cloud_io.md). This attempts a real connection and can be run with or
        # without network access -- the assertion is only about the error message, not a
        # successful round-trip, so it stays hermetic either way.
        err_message = _capture_error_message() do
            collect(scan_parquet("s3://some-bucket/some.parquet"))
        end
        @test err_message !== nothing
        @test err_message !== nothing && !occursin("feature 'aws' must be enabled", err_message)
    end

    if get(ENV, "POLARS_JL_NETWORK_TESTS", "") == "1"
        @testset "http(s) scan (network)" begin
            df = collect(scan_csv("https://raw.githubusercontent.com/pola-rs/polars/main/examples/datasets/foods1.csv"))
            @test size(df) == (27, 4)
        end
    end
end

@testset "cloud IO (Phase 2: storage_options)" begin
    # Task 2 (already merged) threads a `cloud_options: *const polars_cloud_options_t` handle
    # through all six scan/sink C functions; `_with_cloud_options` (src/io/parquet.jl) builds one
    # from a `storage_options::Dict` for the duration of a single ccall and always destroys it
    # afterward. These tests are hermetic (no real endpoint) -- the FFI-safety property under test
    # is "does a garbage/non-ASCII storage_options value crash the process or corrupt the string",
    # not "does the request succeed".
    @testset "unknown option key does not crash the process" begin
        # NOTE: contrary to the cloud_io.md plan's finding #7 ("upstream polars already rejects
        # unknown option keys with a clean error"), the actual upstream behavior in
        # polars-io-0.54.4's `parse_untyped_config` (cloud/options.rs) is to *silently filter out*
        # any key that doesn't parse as a known `AmazonS3ConfigKey` -- its own source comment reads
        # "Silently ignores custom upstream storage_options" -- rather than erroring. So this key
        # is dropped, not rejected: the scan proceeds with no explicit credentials and fails
        # downstream with a connection/credentials error instead of an "unknown key" error. What
        # this test still proves: passing a bogus key through the FFI boundary is safe (a clean
        # `Exception`, not a process abort) and reaches real `CloudOptions` construction rather
        # than being blocked by a missing Cargo feature (see the Phase 1 testset above).
        err_message = _capture_error_message() do
            collect(
                scan_parquet(
                    "s3://some-bucket/some.parquet";
                    storage_options = Dict("not_a_real_option_key" => "x")
                )
            )
        end
        @test err_message !== nothing
        @test err_message !== nothing && !occursin("feature 'aws' must be enabled", err_message)
        @test err_message !== nothing && !occursin("activate", err_message)
    end

    @testset "non-ASCII storage_options value survives the FFI round trip (ncodeunits regression guard)" begin
        # Regression guard for the `length` vs `ncodeunits` bug class documented in CLAUDE.md (24
        # sites truncated multi-byte UTF-8 mid-codepoint by passing a *character* count instead of
        # a *byte* count across the FFI boundary). `_with_cloud_options` builds its key/value
        # pointer arrays via `_name_ptrs` (src/verbs.jl), which is already correct (uses
        # `ncodeunits`) -- this proves it end-to-end: if the byte length were wrong, the value
        # would be truncated mid-codepoint and Rust's UTF-8 validation in
        # `polars_cloud_options_new` would reject it with an "incomplete utf-8 byte sequence"
        # error *before* any network attempt. There's no real endpoint at café.example.com, so
        # this is expected to fail either way -- the point is *how* it fails.
        err_message = _capture_error_message() do
            collect(
                scan_parquet(
                    "s3://some-bucket/some.parquet";
                    storage_options = Dict("aws_endpoint_url" => "https://café.example.com")
                )
            )
        end
        @test err_message !== nothing
        @test err_message !== nothing && !occursin("utf-8", lowercase(err_message))
        @test err_message !== nothing && !occursin("utf8", lowercase(err_message))
    end
end

if get(ENV, "POLARS_JL_MINIO_TESTS", "") == "1"
    @testset "storage_options MinIO round-trip (real, live; requires Docker)" begin
        # Spins up a throwaway local MinIO container and exercises a real S3-compatible
        # sink_*/scan_* round-trip through `storage_options`, gated behind
        # `POLARS_JL_MINIO_TESTS=1` since it needs Docker and a free port (CI has no Docker,
        # offline runs have no meaningful way to reach even localhost containers from a sandboxed
        # test runner) -- same gating pattern as `POLARS_JL_NETWORK_TESTS` above.
        #
        # This test drives the whole container lifecycle itself (start MinIO, wait for it to
        # become healthy, create a bucket via the `minio/mc` image, tear the container down in a
        # `finally` regardless of outcome). To reproduce/debug manually, the equivalent shell
        # commands are:
        #
        #   docker run -d --name polars-jl-minio-manual -p 0:9000 \
        #     -e MINIO_ROOT_USER=minioadmin -e MINIO_ROOT_PASSWORD=minioadmin \
        #     minio/minio server /data --console-address :9001
        #   HOST_PORT=$(docker port polars-jl-minio-manual 9000/tcp | head -1 | cut -d: -f2)
        #   # poll http://localhost:$HOST_PORT/minio/health/live until it returns 200
        #   docker run --rm --network container:polars-jl-minio-manual --entrypoint sh minio/mc -c \
        #     "mc alias set local http://localhost:9000 minioadmin minioadmin && mc mb local/polars-jl-test-bucket"
        #   # ... then aws_endpoint_url = "http://localhost:$HOST_PORT" in storage_options ...
        #   docker rm -f polars-jl-minio-manual
        #
        # (`--network container:<name>` shares the MinIO container's network namespace with the
        # short-lived `mc` container, so `mc` can reach it at `localhost:9000` without needing a
        # separate user-defined docker network.)
        @test Sys.which("docker") !== nothing

        container = "polars-jl-minio-test-$(getpid())"
        bucket = "polars-jl-test-bucket"
        try
            run(
                `docker run -d --name $container -p 0:9000 -e MINIO_ROOT_USER=minioadmin
                -e MINIO_ROOT_PASSWORD=minioadmin minio/minio server /data --console-address :9001`
            )

            port_info = readchomp(`docker port $container 9000/tcp`)
            host_port = parse(Int, split(split(port_info, '\n')[1], ':')[end])

            ready = false
            for _ in 1:60
                try
                    code = readchomp(
                        `curl -s -o /dev/null -w '%{http_code}' http://localhost:$host_port/minio/health/live`
                    )
                    if code == "200"
                        ready = true
                        break
                    end
                catch
                end
                sleep(0.5)
            end
            @test ready

            run(
                `docker run --rm --network container:$container --entrypoint sh minio/mc -c
                "mc alias set local http://localhost:9000 minioadmin minioadmin && mc mb local/$bucket"`
            )

            storage_options = Dict(
                "aws_endpoint_url" => "http://localhost:$host_port",
                "aws_access_key_id" => "minioadmin",
                "aws_secret_access_key" => "minioadmin",
                "aws_region" => "us-east-1",
                "aws_allow_http" => "true"
            )

            df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"], v = [1.5, 2.5, 3.5]))

            @testset "sink_parquet / scan_parquet" begin
                path = "s3://$bucket/roundtrip.parquet"
                sink_parquet(df, path; storage_options)
                df2 = collect(scan_parquet(path; storage_options))
                @test df2 == df
            end

            @testset "sink_csv / scan_csv" begin
                path = "s3://$bucket/roundtrip.csv"
                sink_csv(df, path; storage_options)
                df2 = collect(scan_csv(path; storage_options))
                @test df2 == df
            end

            @testset "sink_ipc / scan_ipc" begin
                path = "s3://$bucket/roundtrip.ipc"
                sink_ipc(df, path; storage_options)
                df2 = collect(scan_ipc(path; storage_options))
                @test df2 == df
            end
        finally
            try
                run(`docker rm -f $container`)
            catch e
                @warn "failed to remove MinIO test container $container -- manual cleanup needed" exception = e
            end
        end
    end
end

# The rows of py-polars' tests/unit/io/files/foods1.parquet and foods2.parquet.
function _scan_foods(rows)
    fields = split.(split(rows), ',')
    return DataFrame(
        (;
            category = String[f[1] for f in fields], calories = parse.(Int, getindex.(fields, 2)),
            fats_g = parse.(Float64, getindex.(fields, 3)), sugars_g = parse.(Int, getindex.(fields, 4)),
        )
    )
end

const _SCAN_FOODS1 = "vegetables,45,.5,2 seafood,150,5,0 meat,100,5,0 fruit,60,0,11 seafood,140,5,1 meat,120,10,1 " *
    "vegetables,20,0,2 fruit,30,0,5 seafood,130,5,0 fruit,50,4.5,0 meat,110,7,0 vegetables,25,0,2 " *
    "fruit,30,0,3 vegetables,22,0,3 vegetables,25,0,4 seafood,100,5,0 seafood,200,10,0 seafood,200,7,2 " *
    "fruit,60,0,11 meat,110,7,0 vegetables,25,0,3 seafood,200,7,2 seafood,130,1.5,0 fruit,130,0,25 " *
    "meat,100,7,0 vegetables,30,0,5 fruit,50,0,11"

const _SCAN_FOODS2 = "meat,101,8,0 vegetables,44,0.3,3 seafood,129,4,1 fruit,49,4.4,0 meat,95,4,0 " *
    "vegetables,24,0,1 fruit,123,0,24 fruit,59,0,9 fruit,27,0,2 vegetables,21,0,3 fruit,61,0,12 " *
    "vegetables,26,0,4 seafood,146,6,2 vegetables,23,0,2 fruit,51,1,13 meat,111,8,2 seafood,104,4,1 " *
    "meat,123,12,0 seafood,201,8,4 vegetables,35,1,7 vegetables,21,1,3 seafood,133,1.6,1 meat,110,5,0 " *
    "seafood,192,6,0 seafood,142,4,0 fruit,31,0,4 seafood,194,12,1"

function _scan_file(df; name = "x.parquet", kwargs...)
    path = joinpath(mktempdir(), name)
    write_parquet(path, df; kwargs...)
    return path
end

# Writes the frames as "1", "2", ... into one directory, which is returned.
function _scan_files(frames...; kwargs...)
    dir = mktempdir()
    for (i, df) in enumerate(frames)
        write_parquet(joinpath(dir, "$i"), df; kwargs...)
    end
    return dir
end

_scan_values(df) = Tuple(collect(df[n]) for n in Polars.names(df))

# py-polars: io/test_lazy_parquet.py::test_scan_parquet, ::test_scan_parquet_local_with_async,
# ::test_row_index, ::test_row_index_len_16543, ::test_row_index_schema_parquet,
# ::test_row_index_empty_file, ::test_io_struct_async_12500
@testset "scan_parquet basics and row index" begin
    path = _scan_file(_scan_foods(_SCAN_FOODS1))
    @test size(collect(scan_parquet(path))) == (27, 4)
    cd(dirname(path)) do
        @test size(collect(head(scan_parquet(basename(path)), 1))) == (1, 4)
    end

    df = read_parquet(path; row_index_name = "row_index")
    @test collect(df[:row_index]) == 0:26
    vegetables = col("category") == "vegetables"
    out = collect(filter(scan_parquet(path; row_index_name = "row_index"), vegetables))
    @test collect(out[:row_index]) == [0, 6, 11, 13, 14, 20, 25]
    lf = with_row_index(scan_parquet(path; row_index_name = "row_index"), "foo"; offset = 10)
    @test collect(collect(filter(lf, vegetables))[:foo]) == [10, 16, 21, 23, 24, 30, 35]

    q = select(with_row_index(scan_parquet(path)), col("*"))
    @test collect(collect(select(q, Polars.len()))[:len]) == [27]

    out = collect(select(scan_parquet(path; row_index_name = "id"), col("id"), col("category")))
    @test Polars.schema(out).types == (UInt32, String)

    empty = _scan_file(head(select(DataFrame((; a = [1.0])), cast(col("a"), Float32)), 0))
    out = collect(with_row_index(scan_parquet(empty), "idx"))
    @test Polars.names(out) == ["idx", "a"] && Polars.schema(out).types == (UInt32, Float32)

    c1 = [(a = "foo", b = "bar")]
    path = _scan_file(DataFrame((; c1, c2 = [18])))
    out = collect(select(scan_parquet(path), col("c1")))
    @test Polars.names(out) == ["c1"] && collect(out[:c1]) == c1
end

# py-polars: io/test_lazy_parquet.py::test_categorical_parquet_statistics, ::test_categorical,
# ::test_predicate_push_down_categorical_17744
@testset "scan_parquet categoricals" begin
    df = DataFrame(
        (;
            book = ["bookA", "bookA", "bookB", "bookA", "bookA", "bookC", "bookC", "bookC"],
            transaction_id = 1:8, user = ["bob", "bob", "bob", "tim", "lucy", "lucy", "lucy", "lucy"],
        )
    )
    path = _scan_file(with_columns(df, cast_categorical(col("book"))); statistics = true)
    for parallel in (:auto, :columns, :row_groups, :none)
        out = collect(filter(scan_parquet(path; parallel), col("book") == "bookA"))
        @test size(out) == (4, 3) && collect(out[:transaction_id]) == [1, 2, 4, 5]
    end

    df = DataFrame((; name = ["Bob", "Alice", "Bob"], amount = [100, 200, 300]))
    path = _scan_file(with_columns(df, cast_categorical(col("name"))))
    out = collect(sort(agg(group_by(scan_parquet(path), "name"), sum(col("amount"))), "name"))
    @test collect(out[:name]) == ["Alice", "Bob"] && collect(out[:amount]) == [200, 400]
    @test occursin("cat", native_repr(out))

    df = DataFrame((; n = [1, 2, 3], ccy = ["USD", "JPY", "EUR"]))
    lf = scan_parquet(_scan_file(with_columns(df, cast_categorical(col("ccy")))))
    for predicate in (col("ccy") == "USD", is_in(col("ccy"), ["USD"]))
        out = collect(with_columns(filter(lf, predicate), cast(col("ccy"), String)))
        @test _scan_values(out) == ([1], ["USD"])
    end
end

# py-polars: io/test_lazy_parquet.py::test_parquet_eq_stats, ::test_parquet_is_in_stats,
# ::test_parquet_stats, ::test_parquet_statistics_filter_9925, ::test_parquet_statistics_filter_11069
@testset "scan_parquet filters with statistics" begin
    lf = scan_parquet(_scan_file(DataFrame((; a = [missing, 1.0, missing, 2, 3, 3, 4, 4, 5, 5]))))
    x = col("a")
    rows(predicate) = collect(collect(filter(lf, predicate))[:a])
    total(predicate) = collect(collect(select(filter(lf, predicate), sum(x)))[:a])
    @test rows(x == 4) == [4.0, 4.0]
    @test total(x == 2) == [2.0]
    @test rows(x == 5) == [5.0, 5.0]
    @test rows(is_in(x, [5])) == [5.0, 5.0]
    @test total(is_in(x, [5])) == [10.0]
    @test total(is_in(x, [1, 2, 3])) == [9.0]
    @test length(rows(is_in(x, [1, 2, 3, 4, 5]))) == 8
    @test rows(is_not_null(x) & (x > 4)) == [5.0, 5.0]
    @test total(x > 4) == [10.0]
    @test total(x < 4) == [9.0]
    @test length(rows(x * 10 > 5.0)) == 8

    path = _scan_file(DataFrame((; code = [300964, 300972, 500_000, 26])); statistics = true)
    out = collect(filter(scan_parquet(path), is_in(fld(col("code"), 100_000), [0, 3])))
    @test collect(out[:code]) == [300964, 300972, 26]

    path = _scan_file(DataFrame((; x = [1, missing])); statistics = false)
    out = collect(filter(scan_parquet(path), is_null(col("x"))))
    @test isequal(collect(out[:x]), [missing])
end

# py-polars: io/test_lazy_parquet.py::test_glob_n_rows, ::test_parquet_list_arg,
# ::test_parquet_many_row_groups_12297, ::test_parquet_different_schema, ::test_nested_slice_12480,
# ::test_parquet_row_groups_shift_bug_18739
@testset "scan_parquet several files and row groups" begin
    foods1, foods2 = _scan_foods(_SCAN_FOODS1), _scan_foods(_SCAN_FOODS2)
    dir = mktempdir()
    write_parquet(joinpath(dir, "foods1.parquet"), foods1)
    write_parquet(joinpath(dir, "foods2.parquet"), foods2)
    glob = joinpath(dir, "foods*.parquet")
    out = collect(scan_parquet(glob; n_rows = 40))
    @test size(out) == (40, 4)
    row(df, i) = Tuple(df[n][i] for n in (:category, :calories, :fats_g, :sugars_g))
    @test row(out, 1) == ("vegetables", 45, 0.5, 2)
    @test row(out, 40) == ("seafood", 146, 6.0, 2)
    out = collect(scan_parquet(glob))
    @test size(out) == (54, 4)
    @test row(out, 1) == ("vegetables", 45, 0.5, 2) && row(out, 54) == ("seafood", 194, 12.0, 1)

    df = DataFrame((; x = 0:99))
    for (rows, engine) in ((5, :default), (1, :default), (1, :streaming))
        out = collect(scan_parquet(_scan_file(df; row_group_size = rows)); engine)
        @test collect(out[:x]) == 0:99
    end

    dir = _scan_files(DataFrame((; a = [1.0], b = ["a"])), DataFrame((; a = [1], b = ["a"])))
    for engine in (:default, :streaming)
        out = collect(select(scan_parquet(dir), col("b")); engine)
        @test Polars.names(out) == ["b"] && collect(out[:b]) == ["a", "a"]
    end

    nested = DataFrame((; x = fill(Int32[1], 10_000)))
    path = _scan_file(nested; data_page_size = 1)
    @test size(collect(Polars.slice(scan_parquet(path), 0, 1))) == (1, 1)
end

# py-polars: io/test_lazy_parquet.py::test_parquet_schema_mismatch_panic_17067,
# ::test_parquet_unaligned_schema_read, ::test_parquet_unaligned_schema_read_dtype_mismatch,
# ::test_parquet_unaligned_schema_read_missing_cols_from_first, ::test_scan_parquet_empty_path_expansion,
# ::test_scan_parquet_ignores_dtype_mismatch_for_non_projected_columns_19249
@testset "scan_parquet files with different schemas" begin
    dir = _scan_files(DataFrame((; a = 1:3, b = 4:6)), DataFrame((; c = 1:3, d = 4:6)))
    for engine in (:default, :streaming)
        @test_throws PolarsError collect(scan_parquet(dir); engine)
    end

    dir = _scan_files(
        DataFrame((; a = [1], b = [10])), DataFrame((; b = [11], a = [2])),
        DataFrame((; x = [3], a = [3], y = [3], b = [12])),
    )
    lf = scan_parquet(dir; allow_extra_columns = true)
    @test _scan_values(collect(select(lf, col("a")))) == ([1, 2, 3],)
    @test _scan_values(collect(select(with_row_index(lf), col("a")))) == ([1, 2, 3],)
    out = collect(select(lf, col("b"), col("a")))
    @test Polars.names(out) == ["b", "a"] && _scan_values(out) == ([10, 11, 12], [1, 2, 3])
    out = collect(scan_parquet(joinpath(dir, "[12]")))
    @test Polars.names(out) == ["a", "b"] && _scan_values(out) == ([1, 2], [10, 11])
    @test_throws PolarsError collect(scan_parquet(dir))
    @test_throws PolarsError collect(with_row_index(scan_parquet(dir)))

    mismatch = _scan_files(DataFrame((; a = [1], b = [10])), DataFrame((; b = ["11"], a = ["2"])))
    missing_later = _scan_files(DataFrame((; a = [1], b = [10])), DataFrame((; b = [11])))
    for dir in (mismatch, missing_later), engine in (:default, :streaming)
        @test_throws PolarsError collect(scan_parquet(dir); engine)
    end

    @test_throws PolarsError collect(scan_parquet(mktempdir()))

    a = select(DataFrame((; a = [1], b = [1])), cast(col("a"), Int32), cast(col("b"), UInt8))
    b = select(a, col("a"), cast(col("b"), UInt64))
    dir = _scan_files(a, b)
    for allow_missing_columns in (false, true)
        out = collect(select(scan_parquet(dir; allow_missing_columns), col("a")))
        @test _scan_values(out) == ([1, 1],) && Polars.schema(out).types == (Int32,)
    end
end

# py-polars: io/test_parquet.py::test_allow_missing_columns,
# ::test_scan_parquet_filter_statistics_load_missing_column_21391
@testset "scan_parquet allow_missing_columns: strategies, engines, projections" begin
    dir = _scan_files(DataFrame((; a = [1], b = [1])), DataFrame((; a = [2])))
    full = ([1, 2], [1, missing])
    for parallel in (:columns, :row_groups, :none), engine in (:default, :streaming),
            (projection, expected) in ((col("*"), full), (col("b"), full[2:2]))

        @test_throws PolarsError collect(select(scan_parquet(dir; parallel), projection); engine)
        out = collect(select(scan_parquet(dir; parallel, allow_missing_columns = true), projection); engine)
        @test isequal(_scan_values(out), expected)
        read = select(read_parquet(dir; parallel, allow_missing_columns = true), projection)
        @test isequal(_scan_values(read), expected)
    end
    @test_throws PolarsError read_parquet(dir)

    dir = mktempdir()
    write_parquet(joinpath(dir, "0.parquet"), DataFrame((; x = [1], y = [1])))
    write_parquet(joinpath(dir, "1.parquet"), DataFrame((; x = [2])))
    out = collect(filter(scan_parquet(dir; allow_missing_columns = true), col("y") == 1))
    @test _scan_values(out) == ([1], [1])
end

# Cuts a file down to its footer, so that reading any data from it fails.
function _scan_keep_footer(path)
    bytes = read(path)
    footer = Int(ltoh(reinterpret(UInt32, bytes[(end - 7):(end - 4)])[1]))
    write(path, bytes[(end - 7 - footer):end])
    return path
end

# py-polars: io/test_lazy_parquet.py::test_parquet_slice_pushdown_non_zero_offset,
# ::test_dsl2ir_cached_metadata
@testset "scan_parquet slices read no data they don't need" begin
    frames = [DataFrame((; x = [i])) for i in 0:2]
    dir = _scan_files(frames...)
    one, two, three = joinpath.(dir, ["1", "2", "3"])
    foreach(_scan_keep_footer, (one, three))
    last_two = joinpath(dir, "[23]")
    for engine in (:default, :streaming)
        @test_throws PolarsError collect(scan_parquet(one); engine)
        @test _scan_values(collect(Polars.slice(scan_parquet(dir), 1, 1); engine)) == ([1],)
        @test _scan_values(collect(head(scan_parquet(last_two), 1); engine)) == ([1],)

        # three copies of the second file
        thrice = mktempdir()
        foreach(i -> cp(two, joinpath(thrice, "$i")), 1:3)
        for offset in (0, 1)
            lf = with_row_index(scan_parquet(thrice); offset)
            out = collect(Polars.slice(lf, 1, 1); engine)
            @test _scan_values(out) == ([1 + offset], [1])
        end
    end
    # negative offsets. A slice that stops before the last row is run as a filter (a work around for a
    # polars 0.55 bug), which reads every file: py-polars reads only the files it takes rows from.
    @test_broken _scan_values(collect(Polars.slice(scan_parquet(dir), -2, 1))) == ([1],)
    @test_broken size(collect(Polars.slice(scan_parquet(last_two), -99, 1))) == (0, 1)
    @test _scan_values(collect(tail(scan_parquet(joinpath(dir, "[12]")), 1))) == ([1],)
    intact = _scan_files(frames...)
    @test _scan_values(collect(Polars.slice(scan_parquet(intact), -2, 1))) == ([1],)
    @test size(collect(Polars.slice(scan_parquet(joinpath(intact, "[23]")), -99, 1))) == (0, 1)

    path = _scan_file(DataFrame((; x = 0:49)))
    @test _scan_values(collect(Polars.slice(scan_parquet(path), -100, 75))) == (0:24,)
    both = _scan_files(DataFrame((; x = 0:49)), DataFrame((; x = 0:49)))
    for offset in (0, 10)
        out = collect(Polars.slice(with_row_index(scan_parquet(both); offset), -25, 100))
        @test _scan_values(out) == ((75:99) .+ offset, 25:49)
    end
    @test _scan_values(collect(Polars.slice(scan_parquet(path), -1, typemax(UInt32)))) == ([49],)

    # a LazyFrame that was collected once keeps the footer
    path = _scan_file(DataFrame((; x = [1])))
    lf = scan_parquet(path)
    @test _scan_values(collect(lf)) == ([1],)
    bytes = read(path)
    footer = Int(ltoh(reinterpret(UInt32, bytes[(end - 7):(end - 4)])[1]))
    write(path, [bytes[1:(end - 8 - footer)]; codeunits("PAR1")])
    for engine in (:default, :streaming)
        @test _scan_values(collect(lf; engine)) == ([1],)
    end
end

# py-polars: io/test_lazy_parquet.py::test_predicate_slice_pushdown_row_index_20485,
# ::test_scan_parquet_streaming_row_index_19606, ::test_scan_parquet_prefilter_panic_22452,
# ::test_prefilter_with_n_rows_23790, ::test_scan_parquet_filter_index_panic_23849,
# ::test_sink_large_rows_25834, ::test_scan_parquet_prefilter_is_between_non_column_input_26283
@testset "scan_parquet slices, row index and predicates" begin
    path = _scan_file(DataFrame((; ref = 0:299_999)); row_group_size = 100_000)
    out = collect(Polars.slice(with_row_index(scan_parquet(path)), 199_995, 10))
    @test _scan_values(out) == (199_995:200_004, 199_995:200_004)

    dir = _scan_files(DataFrame((; x = [0])), DataFrame((; x = [1])))
    for engine in (:default, :streaming)
        out = collect(with_row_index(scan_parquet(dir)); engine)
        @test _scan_values(out) == ([0, 1], [0, 1]) && Polars.schema(out).types == (UInt32, Int64)
    end

    path = _scan_file(DataFrame((; a = [1], b = [1], c = [1], d = [1], e = [1])))
    lf = scan_parquet(path)
    for c in ("a", "b", "c")
        lf = filter(lf, col(c) == 1)
    end
    @test size(collect(lf)) == (1, 5)

    df = DataFrame((; a = ["A", "B", "C", "D", "E", "F"], b = 1:6))
    path = _scan_file(df; row_group_size = 2)
    predicate = is_in(col("b"), [1, 3])
    out = collect(filter(scan_parquet(path; n_rows = 3), predicate))
    @test _scan_values(out) == (["A", "C"], [1, 3])
    lf = scan_parquet(path; n_rows = 3, row_index_name = "index", include_file_paths = "file_path")
    out = collect(filter(lf, predicate))
    @test Polars.names(out) == ["index", "a", "b", "file_path"]
    @test _scan_values(out) == ([0, 2], ["A", "C"], [1, 3], [path, path])

    path = _scan_file(DataFrame((; (Symbol("col_$i") => 0:2 for i in 0:4)...)))
    for parallel in (:auto, :columns, :row_groups, :none)
        predicate = (col("col_0") >= 0) & (col("col_0") < 4)
        @test size(collect(filter(scan_parquet(path; parallel), predicate))) == (3, 5)
    end

    df = DataFrame((; idx = fill(1, 20_000), bytes = fill(b"AAAAA", 20_000)))
    path = _scan_file(df)
    out = collect(scan_parquet(path))
    @test collect(out[:idx]) == fill(1, 20_000) && all(==(b"AAAAA"), collect(out[:bytes]))
    root = mktempdir()
    sink_parquet(df, PartitionByKey(root; by = "idx"))
    out = collect(scan_parquet(root))
    @test collect(out[:idx]) == fill(1, 20_000) && all(==(b"AAAAA"), collect(out[:bytes]))

    stamps = collect(DateTime(2026, 1, 1):Second(1):DateTime(2026, 1, 1, 0, 5))
    path = _scan_file(DataFrame((; timestamp = stamps)))
    day = cast_datetime(Dt.date(col("timestamp")))
    predicate = is_between(day, DateTime(2026, 1, 1), DateTime(2026, 1, 1))
    @test collect(collect(filter(scan_parquet(path), predicate))[:timestamp]) == stamps
end

# py-polars: io/test_parquet.py::test_regex_prefiltering_parametric, ::test_between_prefiltering_parametric
@testset "scan_parquet string and range predicates on one column" begin
    strings = ["aaa", "aaab", "baaa", missing, "a.a", "", "éaaaé", "xyz"]
    df = DataFrame((; a = strings))
    lf = scan_parquet(_scan_file(df))
    a = col("a")
    predicates = [Strings.starts_with(a, "aaa"), Strings.ends_with(a, "aaa"), Strings.contains(a, "aaa")]
    for it in ("aaa", "xyz", "a.a"), sub in (it, it[2:end], it[1:(end - 1)])
        append!(predicates, [Strings.starts_with(a, sub), Strings.ends_with(a, sub)])
        push!(predicates, Strings.contains_literal(a, sub))
    end
    push!(predicates, Strings.contains(a, raw"a\.a"))
    for predicate in predicates
        @test isequal(collect(collect(filter(lf, predicate))[:a]), collect(filter(df, predicate)[:a]))
    end

    for T in (Int8, UInt8, Int32, UInt64)
        values = Union{Missing, T}[0, 3, missing, 7, 100, 3, typemax(T), 1]
        df = DataFrame((; a = values))
        lf = scan_parquet(_scan_file(df; row_group_size = 3))
        lo, hi = T(3), T(100)
        for predicate in (
                is_between(a, lo, hi), a > lo, a < hi, a >= lo, a <= hi, is_in(a, [lo, hi]), a == lo,
                lit(true), lit(false),
            )
            out = collect(filter(lf, predicate))
            @test isequal(collect(out[:a]), collect(filter(df, predicate)[:a]))
        end
    end
end

# py-polars: io/test_lazy_parquet.py::test_parquet_prefiltering_inserted_column_23268
# `scan_parquet` has no `schema` keyword: the column is inserted into the second of two files instead.
@testset "scan_parquet filters on an inserted column" begin
    a = select(DataFrame((; a = [1, 2, 3, 4])), cast(col("a"), Int8))
    reference = with_columns(head(a, 0), alias(cast(col("a"), Int16), "b"))
    dir = _scan_files(reference, a)
    lf = scan_parquet(dir; allow_missing_columns = true)
    out = collect(filter(filter(lf, col("a") == 3), col("b") == 3))
    @test size(out) == (0, 2) && nonmissingtype.(Polars.schema(out).types) == (Int8, Int16)
    out = collect(filter(lf, col("a") == 3))
    @test isequal(_scan_values(out), ([3], [missing]))
end
