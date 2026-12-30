# Multi-file scans and scan options, ported from py-polars' io tests. Where upstream
# scans a list of paths or buffers, these scan a directory or glob whose sorted order is the same.

const _MS_FORMATS = (
    ("parquet", scan_parquet, write_parquet), ("ipc", scan_ipc, write_ipc),
    ("csv", scan_csv, write_csv), ("ndjson", scan_ndjson, write_ndjson),
)

"""Writes each frame to its own file of a new directory, named so that they sort in order."""
function _ms_dir(write_, frames)
    dir = mktempdir()
    for (i, df) in enumerate(frames)
        write_(joinpath(dir, "f$(lpad(i, 4, '0')).bin"), df)
    end
    return dir
end

# py-polars: io/test_scan.py::test_scan_include_file_paths
@testset "scan include_file_paths" begin
    for (ext, scan, write_) in _MS_FORMATS
        dir = mktempdir()
        for x in ("1", "2")
            write_(joinpath(dir, "$x.bin"), DataFrame((; x = fill(x, 10))))
        end
        kw = ext == "csv" ? (; schema_overrides = Dict("x" => String)) : (;)
        paths = [fill(joinpath(dir, "1.bin"), 10); fill(joinpath(dir, "2.bin"), 10)]
        xs = [fill("1", 10); fill("2", 10)]

        @test_throws PolarsError collect(scan(dir; include_file_paths = "x", kw...))
        @test collect(scan(dir; include_file_paths = "path", kw...)) == DataFrame((; x = xs, path = polars_path.(paths)))
    end
end

# py-polars: io/test_scan.py::test_streaming_scan_csv_with_row_index_19172
@testset "scan_csv with a row index, streaming" begin
    path = joinpath(mktempdir(), "data.csv")
    write(path, "category,calories\nvegetables,45\nseafood,150\n")
    q = head(select(with_row_index(scan_csv(path; infer_schema_length = 0)), col("calories"), col("index")), 1)
    @test collect(q; engine = :streaming) == DataFrame((; calories = ["45"], index = [0]))
end

# py-polars: io/test_scan.py::test_only_project_row_index, ::test_only_project_include_file_paths
@testset "only the row index or the file path of a scan" begin
    for (_, scan, write_) in _MS_FORMATS
        path = joinpath(mktempdir(), "f")
        write_(path, DataFrame((; a = UInt32[1, 2, 3])))
        out = collect(select(scan(path; row_index_name = "row_index", row_index_offset = 42), col("row_index")))
        @test out == DataFrame((; row_index = [42, 43, 44]))
        out = collect(select(scan(path; include_file_paths = "file_path"), col("file_path")))
        @test out == DataFrame((; file_path = fill(polars_path(path), 3)))
    end
end

# py-polars: io/test_scan.py::test_scan_no_glob_special_chars_23292
@testset "glob=false reads a path with glob characters" begin
    path = joinpath(mktempdir(), "[")
    write_ipc(path, DataFrame((; a = [1])))
    @test collect(collect(scan_ipc(path; glob = false))[:a]) == [1]
    @test collect(collect(scan_ipc(file_uri(path); glob = false))[:a]) == [1]
end

# Cast options (`cast_policy`): the first file sets the schema, the second is cast to it.

function _ms_cast_scan(a, b; kw...)
    dir = _ms_dir(write_parquet, [a, b])
    return collect(scan_parquet(dir; kw...))
end
_ms_literal(e) = select(DataFrame((; z = [0])), e |> alias("literal"))
_ms_datetime(v, unit; tz = nothing) = cast_datetime(cast(lit(v), Int64); time_unit = unit, time_zone = tz)
_ms_json(df) = sprint(io -> write_ndjson(io, df))

# py-polars: io/test_scan_options.py::test_scan_cast_options
@testset "scan_parquet cast_policy" begin
    i32(v) = cast(lit(v), Int32)
    f32(v) = cast(lit(v), Float32)
    dt = _ms_datetime
    ams, syd = "Europe/Amsterdam", "Australia/Sydney"
    # 2025-01-01 and 2025-01-02 midnight in Amsterdam and Sydney, as UTC milliseconds and nanoseconds
    first_ms = 1735689600000 - 3600000
    second_ns = (1735776000000 - 11 * 3600000) * 1000000
    arr(e) = Lists.to_array(implode(e), 1)
    tz_policy = CastPolicy(datetime_nanoseconds_downcast = true, datetime_convert_timezone = true)
    tz_json = "{\"literal\":\"2025-01-01T00:00:00+01:00\"}\n{\"literal\":\"2025-01-01T14:00:00+01:00\"}\n"
    naive_json(a, b) = "{\"literal\":\"2025-01-01 $a\"}\n{\"literal\":\"2025-01-02 $b\"}\n"

    cases = [
        (lit(1; dtype = Int64), i32(2), CastPolicy(integer_upcast = true), "{\"literal\":1}\n{\"literal\":2}\n"),
        (lit(1.0), f32(2), CastPolicy(float_upcast = true), "{\"literal\":1.0}\n{\"literal\":2.0}\n"),
        (f32(1), lit(2.0), CastPolicy(float_upcast = true, float_downcast = true), "{\"literal\":1.0}\n{\"literal\":2.0}\n"),
        (
            dt(1735689600111, :ms), dt(1735776000123456000, :ns),
            CastPolicy(datetime_nanoseconds_downcast = true), naive_json("00:00:00.111", "00:00:00.123"),
        ),
        (dt(first_ms, :ms; tz = ams), dt(second_ns, :ns; tz = syd), tz_policy, tz_json),
        (
            as_struct(arr(i32(1)) |> alias("a"), i32(1) |> alias("b")),
            as_struct(arr(cast(lit(2), Int8)) |> alias("a")),
            CastPolicy(integer_upcast = true, missing_struct_fields_raise = false),
            "{\"literal\":{\"a\":[1],\"b\":1}}\n{\"literal\":{\"a\":[2],\"b\":null}}\n",
        ),
        (
            dt(1735689600111, :ms), dt(1735776000123456, :us),
            CastPolicy(datetime_microseconds_downcast = true), naive_json("00:00:00.111", "00:00:00.123"),
        ),
        (
            dt(1735689600123456, :us), dt(1735776000789, :ms),
            CastPolicy(datetime_milliseconds_upcast = true), naive_json("00:00:00.123456", "00:00:00.789"),
        ),
        (
            dt(1735689600123456000, :ns), dt(1735776000654321, :us),
            CastPolicy(datetime_microseconds_upcast = true), naive_json("00:00:00.123456", "00:00:00.654321"),
        ),
    ]
    @testset "case $n" for (n, (a, b, policy, expected)) in enumerate(cases)
        a, b = _ms_literal(a), _ms_literal(b)
        @test_throws PolarsError _ms_cast_scan(a, b)
        out = _ms_cast_scan(a, b; cast_policy = policy)
        @test _ms_json(out) == expected
        @test isequal(collect_schema(lazy(out)), collect_schema(lazy(a)))
    end
end

# py-polars: io/test_scan_options.py::test_scan_cast_options_forbid_int_downcast, ::test_scan_cast_options_extra_struct_fields, ::test_cast_options_ignore_extra_columns, ::test_scan_cast_options_extra_columns, ::test_scan_cast_options_integer_to_float
@testset "cast_policy and extra columns" begin
    a = _ms_literal(as_struct(cast(lit(1), Int32) |> alias("a")))
    b = _ms_literal(as_struct(cast(lit(2), Int32) |> alias("a"), cast(lit(1), Int32) |> alias("extra_field")))
    @test_throws PolarsError _ms_cast_scan(a, b)
    out = _ms_cast_scan(a, b; cast_policy = CastPolicy(extra_struct_fields_raise = false))
    @test collect(out[:literal]) == [(; a = 1), (; a = 2)]
    @test isequal(collect_schema(lazy(out)), collect_schema(lazy(a)))

    # upstream passes the float `schema` to the scan; here the first file provides it
    a, b = _ms_literal(cast(lit(0.0), Float64)), _ms_literal(lit(1))
    @test_throws PolarsError _ms_cast_scan(a, b)
    out = _ms_cast_scan(a, b; cast_policy = CastPolicy(integer_to_float_cast = true))
    @test collect(out[:literal]) == [0, 1]
    @test eltype(out[:literal]) == Float64
end

# py-polars: io/test_lazy_count_star.py::test_count_compressed_ndjson
@testset "read_ndjson of a gzipped file" begin
    path = joinpath(mktempdir(), "data.gz")

    # gzip of the NDJSON rows {"x":0} to {"x":4}
    write(
        path, UInt8[
            31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 171, 86, 170, 80, 178, 50, 168, 229, 170, 6, 209, 134, 80, 218,
            8, 74, 27, 67, 105, 147, 90, 46, 0, 59, 36, 130, 5, 40, 0, 0, 0,
        ]
    )
    @test read_ndjson(path) == DataFrame((; x = 0:4))
end
