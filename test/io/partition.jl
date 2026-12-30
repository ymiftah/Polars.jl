# Partitioned sinks, ported from py-polars' io/test_partition.py. Files can be partitioned only by
# key: a constant key stands in for upstream's partitioning by size alone, and puts the
# files under `literal=1/`.

_part_files(dir) = sort(reduce(vcat, [joinpath.(root, files) for (root, _, files) in walkdir(dir)]; init = String[]))
_part_len(path) = only(collect(collect(select(scan_parquet(path), len()))[:len]))
_by_size(dir; kw...) = PartitionByKey(dir; by = lit(1), include_key = false, kw...)

# py-polars: io/test_partition.py::test_max_size_partition, ::test_partition_by_max_rows_per_file
@testset "PartitionByKey max_rows_per_file" begin
    for (n, max_size) in ((0, 1), (7, 3))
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
    # a fixed frame in place of the hypothesis strategy
    df = DataFrame((; k = [2.5, -0.0, 2.5, missing], v = ["a", "b", missing, "d"]))
    dir = mktempdir()
    sink_parquet(df, PartitionByKey(dir; by = "k"))
    out = collect(scan_parquet(dir; hive_partitioning = false))
    @test sort(out, "v") == sort(df, "v")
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
@testset "PartitionByKey raises if two partitions have the same file" begin
    function write_(keys)
        dir = mktempdir()
        sink_parquet(DataFrame((; k = keys, x = eachindex(keys))), PartitionByKey(dir; by = "k"))
        return dir
    end
    # `missing` has this name. The one that is written last would replace the other.
    @test_throws "the same file" write_(["__HIVE_DEFAULT_PARTITION__", missing])
    @test size(collect(scan_parquet(write_(["a", missing]))), 1) == 2

    ignores_case = mktempdir(dir -> (touch(joinpath(dir, "a")); ispath(joinpath(dir, "A"))))
    if ignores_case # macOS and Windows, usually
        @test_throws "the same file" write_(["a", "A"])
    else
        @test size(collect(scan_parquet(write_(["a", "A"]))), 1) == 2
    end
    # what the documentation says to do instead
    dir = mktempdir()
    df = DataFrame((; k = ["a", "A", "b"], x = 1:3))
    sink_parquet(df, PartitionByKey(dir; by = alias(Strings.lowercase(col("k")), "k_lower")))
    @test sort(readdir(dir)) == ["k_lower=a", "k_lower=b"]
    @test isequal(collect(collect(sort(scan_parquet(dir), "x"))[:k]), ["a", "A", "b"])
end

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

# py-polars: io/test_partition.py::test_partition_by_key, ::test_max_size_partition
@testset "PartitionByKey for other formats: $ext" for (sink, read_files, ext) in (
        (sink_csv, scan_csv, "csv"), (sink_ipc, scan_ipc, "ipc"), (sink_ndjson, scan_ndjson, "jsonl"),
    )
    df = DataFrame((; a = [i % 4 for i in 0:6], b = ["é$i" for i in 0:6]))
    dir = mktempdir()
    sink(lazy(df), PartitionByKey(dir; by = "a"))
    @test _part_files(dir) == [joinpath(dir, "a=$v", "00000000.$ext") for v in 0:3]
    options = ext == "ipc" ? (; hive_partitioning = false) : (;)
    for v in 0:3
        out = collect(read_files(joinpath(dir, "a=$v", "00000000.$ext"); options...))
        @test sort(collect(out["b"])) == ["é$i" for i in v:4:6]
        @test names(out) == ["a", "b"] && all(==(v), collect(out["a"]))
    end
    dir = mktempdir()
    sink(df, PartitionByKey(dir; by = "a", include_key = false, max_rows_per_file = 1))
    @test length(_part_files(dir)) == 7
    out = collect(read_files(joinpath(dir, "a=3", "00000000.$ext"); options...))
    @test names(out) == ["b"] && collect(out["b"]) == ["é3"]
    # several keys, and an expression
    dir = mktempdir()
    sink(DataFrame((; a = [1])), PartitionByKey(dir; by = [alias(col("a"), "b"), alias(col("a") + 42, "c")]))
    @test _part_files(dir) == [joinpath(dir, "b=1", "c=43", "00000000.$ext")]
end

@testset "PartitionByKey with the options of the format" begin
    df = DataFrame((; k = [1, 1], x = [1.5, missing]))
    dir = mktempdir()
    sink_csv(df, PartitionByKey(dir; by = "k", include_key = false); separator = ';', decimal_comma = true, null_value = "NA")
    @test read(only(_part_files(dir)), String) == "x\n1,5\nNA\n"
    dir = mktempdir()
    sink_ipc(df, PartitionByKey(dir; by = "k"); compression = :zstd)
    @test isequal(read_ipc(only(_part_files(dir)); hive_partitioning = false), df)
    # nested values, which polars 0.55 writes wrongly after a filter if it isn't worked around
    df = DataFrame((; k = [1, 2, 1], x = [[1, 2], [3], [4, missing]], y = [(; a = 1), (; a = 2), (; a = 3)]))
    dir = mktempdir()
    sink_ndjson(df, PartitionByKey(dir; by = "k"))
    @test read.(_part_files(dir), String) == [
        "{\"k\":1,\"x\":[1,2],\"y\":{\"a\":1}}\n{\"k\":1,\"x\":[4,null],\"y\":{\"a\":3}}\n",
        "{\"k\":2,\"x\":[3],\"y\":{\"a\":2}}\n",
    ]
    dir = mktempdir()
    sink_ndjson(df, PartitionByKey(dir; by = "k", include_key = false))
    @test read(first(_part_files(dir)), String) == "{\"x\":[1,2],\"y\":{\"a\":1}}\n{\"x\":[4,null],\"y\":{\"a\":3}}\n"
    @test_throws PolarsError sink_csv(DataFrame((; k = [1], x = [[1]])), PartitionByKey(mktempdir(); by = "k"))
    # py-polars: io/test_partition.py::test_sink_partitioned_forbid_non_elementwise_key_expr_25535
    # A key has to be elementwise, also if nested values make us compute it before the sink.
    df = select(df, "k", s = concat_list(as_struct("k")))
    for key in (sum(col("k")), cum_sum(col("k")), over(sum(col("k")), "k"))
        dir = joinpath(mktempdir(), "out")
        @test_throws PolarsError sink_ndjson(select(df, "k"), PartitionByKey(dir; by = alias(key, "key")))
        @test_throws PolarsError sink_ndjson(df, PartitionByKey(dir; by = alias(key, "key")))
        @test !ispath(dir)
    end
    dir = mktempdir()
    sink_ndjson(df, PartitionByKey(dir; by = alias(col("k") + 1, "key"), include_key = false))
    @test read(first(_part_files(dir)), String) == "{\"k\":1,\"s\":[{\"k\":1}]}\n{\"k\":1,\"s\":[{\"k\":1}]}\n"
end
