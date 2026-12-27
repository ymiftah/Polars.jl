# Partitioned sinks, ported from py-polars' io/test_partition.py. Only Parquet can be partitioned,
# and only by key: a constant key stands in for upstream's partitioning by size alone, and puts the
# files under `literal=1/`.

_part_files(dir) = sort(reduce(vcat, [joinpath.(root, files) for (root, _, files) in walkdir(dir)]; init = String[]))
_part_len(path) = only(collect(collect(select(scan_parquet(path), len()))[:len]))
_by_size(dir; kw...) = PartitionByKey(dir; by = lit(1), include_key = false, kw...)

# py-polars: io/test_partition.py::test_max_size_partition, ::test_partition_by_max_rows_per_file
@testset "PartitionByKey max_rows_per_file" begin
    for n in (0, 1, 4, 5, 6, 7), max_size in (1, 2, 3)
        dir = mktempdir()
        sink_parquet(DataFrame((; a = collect(0:(n - 1)))), _by_size(dir; max_rows_per_file = max_size))
        expected = [min(max_size, n - i) for i in 0:max_size:(n - 1)]
        files = [joinpath(dir, "literal=1", "$(lpad(i - 1, 8, '0')).parquet") for i in eachindex(expected)]
        @test _part_files(dir) == files
        @test _part_len.(files) == expected
    end

    dir = mktempdir()
    df = DataFrame((; x = collect(0:99)))
    sink_parquet(df, _by_size(dir; max_rows_per_file = 10))
    @test _part_len.(_part_files(dir)) == fill(10, 10)
    @test collect(scan_parquet(dir; hive_partitioning = false)) == df
end

# py-polars: io/test_partition.py::test_partition_by_file_naming_preserves_order, ::test_parquet_preserve_order_within_partition_23376
@testset "PartitionByKey file names keep the row order" begin
    for n in (100, 20)
        dir = mktempdir()
        df = DataFrame((; x = collect(0:(n - 1))))
        sink_parquet(df, _by_size(dir; max_rows_per_file = 1))
        @test length(_part_files(dir)) == n
        @test collect(scan_parquet(dir; hive_partitioning = false)) == df
    end
end

# py-polars: io/test_partition.py::test_partition_by_key
@testset "PartitionByKey writes one directory per key" begin
    df = DataFrame((; a = [i % 4 for i in 0:6]))
    for (key, T) in ((col("a"), Int64), (cast(col("a"), String), String))
        dir = mktempdir()
        sink_parquet(df, PartitionByKey(dir; by = key))
        for (v, n) in ((0, 2), (1, 2), (2, 2), (3, 1))
            out = read_parquet(joinpath(dir, "a=$v", "00000000.parquet"); hive_partitioning = false)
            @test collect(out[:a]) == fill(T === String ? string(v) : v, n)
            @test eltype(out[:a]) <: Union{Missing, T}
        end
    end
end

# py-polars: io/test_partition.py::test_partition_by_key_parametric
@testset "PartitionByKey round-trip" begin
    # fixed frames in place of the hypothesis strategy
    for df in (
            DataFrame((; k = [2.5, -0.0, 2.5, missing], v = ["a", "b", missing, "d"])),
            DataFrame((; k = [true, false, true], v = [1, 2, 3])),
            DataFrame((; k = ["x y", "a=b", "c/d"], v = [Date(2020), missing, Date(2022)])),
        )
        dir = mktempdir()
        sink_parquet(df, PartitionByKey(dir; by = "k"))
        out = collect(scan_parquet(dir; hive_partitioning = false))
        @test sort(out, "v") == sort(df, "v")
    end
end

# py-polars: io/test_partition.py::test_partition_key_order_22645
@testset "PartitionByKey nests keys in the order given" begin
    dir = mktempdir()
    sink_parquet(
        DataFrame((; a = [1])),
        PartitionByKey(dir; by = [col("a") |> alias("b"), (col("a") + 42) |> alias("c")]),
    )
    @test read_parquet(joinpath(dir, "b=1", "c=43")) == DataFrame((; a = [1], b = [1], c = [43]))
end

# py-polars: io/test_partition.py::test_partition_empty_string_24545
@testset "PartitionByKey with empty and missing string keys" begin
    df = DataFrame((; a = ["", missing, "abc", "xyz"], b = [1, 2, 3, 4]))
    for include_key in (true, false)
        dir = mktempdir()
        sink_parquet(df, PartitionByKey(dir; by = "a", include_key))
        @test isdir(joinpath(dir, "a=")) && isdir(joinpath(dir, "a=__HIVE_DEFAULT_PARTITION__"))
        out = read_parquet(dir)
        @test isequal(collect(out[:a]), ["", missing, "abc", "xyz"])
        @test collect(out[:b]) == [1, 2, 3, 4]
    end
end

# py-polars: io/test_partition.py::test_partition_empty_dtype_24545
@testset "a null partition of a non-string key" begin
    base = DataFrame((; b = [1, 2, 3, 4]))
    for T in (Int64, Date, DateTime)
        df = with_columns(base, cast(col("b"), T) |> alias("a"))
        extra = select(DataFrame((; z = [0])), lit(0) |> alias("b"), cast(lit(missing), T) |> alias("a"))
        dir = mktempdir()
        sink_parquet(df, PartitionByKey(dir; by = "a"))
        sink_parquet(extra, joinpath(dir, "a=", "000.parquet"); mkdir = true)
        out = read_parquet(dir)
        expected = concat([extra, df])
        @test isequal(collect_schema(lazy(out)), collect_schema(lazy(expected)))
        # compare the stored integers: Julia's DateTime is coarser than the column's
        physical(d) = collect(select(d, cast(col("a"), Int64))[:a])
        @test isequal(physical(out), physical(expected))
        @test collect(out[:b]) == [0, 1, 2, 3, 4]
    end
end

# py-polars: io/test_partition.py::test_partition_approximate_size
@testset "PartitionByKey approximate_bytes_per_file" begin
    n = 500_000
    df = select(DataFrame((; b = collect(0:(n - 1)))), cast(lit(0), Int32) |> alias("a"), col("b"))
    dir = mktempdir()
    sink_parquet(df, _by_size(dir; approximate_bytes_per_file = 200_000); row_group_size = 10_000)
    files = _part_files(dir)
    @test length(files) == 30
    @test _part_len.(files) == [fill(16667, 29); 16657]
    @test collect(scan_parquet(dir; hive_partitioning = false)) == df
end

# py-polars: io/test_partition.py::test_sink_partitioned_forbid_non_elementwise_key_expr_25535
@testset "PartitionByKey rejects an aggregating key" begin
    dir = mktempdir()
    @test_throws PolarsError sink_parquet(DataFrame((; a = [1])), PartitionByKey(dir; by = sum(col("a"))))
end

# py-polars: io/test_partition.py::test_sink_partitioned_no_columns_in_file_25535
@testset "PartitionByKey leaving no column for the files" begin
    dir = mktempdir()
    df = DataFrame((; x = [1, 1, 1, 1, 1]))
    sink_parquet(df, PartitionByKey(dir; by = "x", include_key = false))
    @test collect(scan_parquet(dir)) == df
end

# py-polars: io/test_partition.py::test_partition_by_scalar_expr_26294
@testset "PartitionByKey with a constant key" begin
    dir = mktempdir()
    sink_parquet(DataFrame((; x = collect(1:5))), PartitionByKey(dir; by = lit(1)))
    @test collect(scan_parquet(dir)) == DataFrame((; x = 1:5, literal = fill(1, 5)))
end

# py-polars: io/test_partition.py::test_partition_by_diff_expr_26370
@testset "PartitionByKey after a diff of decimals" begin
    dir = mktempdir()
    q = select(lazy(DataFrame((; x = [1, 2]))), cast_decimal(col("x"), 1, 0))
    q = with_columns(q, diff(col("x")) |> alias("y"), lit(1) |> alias("z"))
    sink_parquet(q, PartitionByKey(dir; by = "z"))
    out = read_parquet(dir)
    expected = collect(q)
    @test isequal(collect_schema(lazy(out)), collect_schema(q))
    @test sprint(write_ndjson, out) == sprint(write_ndjson, expected)
end
