import Polars as Pl
using Test
import Dates

@testset "scan_parquet cast_policy" begin
    @testset "default cast_policy=nothing behaves as before" begin
        path = mktempdir()
        Pl.write_parquet("$path/a.parquet", Pl.DataFrame((; x = Int32[1, 2, 3])))

        result = Pl.collect(Pl.scan_parquet("$path/a.parquet"))
        @test size(result) == (3, 1)
    end

    @testset "cast_policy accepts a CastPolicy struct" begin
        path = mktempdir()
        Pl.write_parquet("$path/a.parquet", Pl.DataFrame((; x = Int32[1, 2, 3])))

        policy = Pl.CastPolicy(integer_upcast = true)
        result = Pl.collect(Pl.scan_parquet("$path/a.parquet"; cast_policy = policy))
        @test size(result) == (3, 1)
    end

    @testset "cast_policy accepts a Dict" begin
        path = mktempdir()
        Pl.write_parquet("$path/a.parquet", Pl.DataFrame((; x = Int32[1, 2, 3])))

        result = Pl.collect(
            Pl.scan_parquet("$path/a.parquet"; cast_policy = Dict(:float_upcast => true))
        )
        @test size(result) == (3, 1)
    end

    @testset "read_parquet forwards cast_policy" begin
        path = mktempdir()
        Pl.write_parquet("$path/a.parquet", Pl.DataFrame((; x = Int32[1, 2, 3])))

        result = Pl.read_parquet("$path/a.parquet"; cast_policy = Pl.CastPolicy(integer_upcast = true))
        @test size(result) == (3, 1)
    end

    @testset "CastPolicy defaults match upstream ERROR_ON_MISMATCH" begin
        p = Pl.CastPolicy()
        @test p.integer_upcast == false
        @test p.null_upcast == true
        @test p.missing_struct_fields_raise == true
        @test p.extra_struct_fields_raise == true
    end

    @testset "_dict_to_cast_policy rejects unknown keys" begin
        @test_throws MethodError Pl._dict_to_cast_policy(Dict(:not_a_real_field => true))
    end
end

# `scan_parquet` has no `schema` keyword: the scanned schema is that of the first file, here one
# without rows. Returns the pattern matching both files and the path of the second one.
function _cast_policy_files(reference, data; kwargs...)
    dir = mktempdir()
    Pl.write_parquet(joinpath(dir, "0.parquet"), Pl.head(reference, 0))
    path = joinpath(dir, "1.parquet")
    Pl.write_parquet(path, data; kwargs...)
    return joinpath(dir, "*.parquet"), path
end

# Overwrites the pages of a file and leaves its footer, so that reading a value from it fails.
function _cast_policy_destroy_pages(path)
    bytes = read(path)
    footer = Int(ltoh(reinterpret(UInt32, bytes[(end - 7):(end - 4)])[1]))
    bytes[5:(end - 8 - footer)] .= 0xff
    return write(path, bytes)
end

# py-polars: io/test_parquet.py::test_scan_parquet_skip_row_groups_with_cast,
# ::test_scan_parquet_skip_row_groups_with_cast_inclusions
@testset "row groups are skipped through a cast" begin
    policy = Pl.CastPolicy(
        integer_upcast = true, float_upcast = true, float_downcast = true, datetime_convert_timezone = true,
        datetime_nanoseconds_downcast = true, missing_struct_fields_raise = false,
    )
    x(values) = Pl.DataFrame((; x = values))
    # the instant of 2025-01-01 00:00 in Amsterdam, which is 10:00 in Sydney
    instant = Dates.DateTime(2024, 12, 31, 23)
    zoned(values, time_unit, time_zone) =
        Pl.with_columns(x(values), Pl.cast_datetime(Pl.col("x"); time_unit, time_zone))
    sydney = Pl.cast_datetime(Pl.lit(instant); time_unit = :ms, time_zone = "Australia/Sydney")
    amsterdam = zoned([instant], :ns, "Europe/Amsterdam")
    in_sydney = zoned([instant], :ms, "Australia/Sydney")
    field = Pl.Structs.field_by_name(Pl.col("x"), "a")

    for (data, target, excluding, including) in (
            (x(Int8[1]), x(Int16[1]), Pl.col("x") > 1, Pl.col("x") == 1),
            (x([1.0]), x([1.0f0]), Pl.col("x") < 0.0f0, Pl.col("x") == 1.0f0),
            (x([1.0f0]), x([1.0]), Pl.col("x") < 0.0, Pl.col("x") == 1.0),
            (amsterdam, in_sydney, Pl.col("x") != sydney, Pl.col("x") == sydney),
            (x([(a = Int8(1),)]), x([(a = 1,)]), nothing, field == 1),
        )
        pattern, path = _cast_policy_files(target, data)
        out = Pl.collect(Pl.filter(Pl.scan_parquet(pattern; cast_policy = policy), including))
        @test size(out) == (1, 1) && Pl.native_repr(out) == Pl.native_repr(target)
        # py-polars notes that skipping through a struct cast is not implemented
        excluding === nothing && continue
        _cast_policy_destroy_pages(path)
        lf = Pl.scan_parquet(pattern; cast_policy = policy)
        @test_throws Pl.PolarsError Pl.collect(lf)
        out = Pl.collect(Pl.filter(lf, excluding))
        @test size(out) == (0, 1) && Pl.schema(out) == Pl.schema(Pl.head(target, 0))
    end
end

# py-polars: io/test_parquet.py::test_predicate_pushdown_null_column_schema_override_26974
@testset "filtering an all-missing column scanned as Boolean" begin
    pattern, _ = _cast_policy_files(Pl.DataFrame((; x = [true])), Pl.DataFrame((; x = [missing])))
    lf = Pl.scan_parquet(pattern)
    out = Pl.collect(Pl.filter(lf, Pl.col("x")))
    @test size(out) == (0, 1) && Pl.schema(out).types == (Bool,)
    @test isequal(collect(Pl.collect(lf)[:x]), [missing])
end

# py-polars: io/test_lazy_parquet.py::test_scan_parquet_prefilter_with_cast
@testset "filtering a column that is cast while scanning" begin
    a = ["A", "B", "C", "D", "E", "F"]
    b = [1, 1, 1, 1, 0, 1]
    pattern, path = _cast_policy_files(
        Pl.DataFrame((; a, b = Int16.(b))), Pl.DataFrame((; a, b = UInt8.(b))); row_group_size = 3,
    )
    lf = Pl.scan_parquet(pattern; cast_policy = Pl.CastPolicy(integer_upcast = true), include_file_paths = "file_path")
    out = Pl.collect(Pl.filter(lf, Pl.col("b") - 1 == Pl.lit(Int16(-1))))
    @test Pl.names(out) == ["a", "b", "file_path"]
    @test collect(out[:a]) == ["E"] && collect(out[:b]) == [0] && collect(out[:file_path]) == [path]
    @test Pl.schema(out).types == (String, Int16, String)
end
