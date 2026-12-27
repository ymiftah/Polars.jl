# Hive partitioned scans and partitioned writes.

"""Writes `df` to `dir/parts...`, creating the directories."""
function _hive_put(dir, df, parts...; write = write_parquet)
    path = joinpath(dir, parts...)
    mkpath(dirname(path))
    write(path, df)
    return path
end

_hive_files(dir) = sort!([joinpath(d, f) for (d, _, files) in walkdir(dir) for f in files])

# A file that is skipped is never opened, so it may as well be garbage.
_hive_destroy(path) = write(path, "not a parquet file")

_hive_same(a, b) = Polars.names(a) == Polars.names(b) && size(a) == size(b) &&
    native_repr(a) == native_repr(b) &&
    all(n -> isequal(collect(a[n]), collect(b[n])), Polars.names(a))

# py-polars' tests/unit/io/files/foods1.ipc
function _hive_foods()
    rows = "vegetables,45,.5,2 seafood,150,5,0 meat,100,5,0 fruit,60,0,11 seafood,140,5,1 meat,120,10,1 " *
        "vegetables,20,0,2 fruit,30,0,5 seafood,130,5,0 fruit,50,4.5,0 meat,110,7,0 vegetables,25,0,2 " *
        "fruit,30,0,3 vegetables,22,0,3 vegetables,25,0,4 seafood,100,5,0 seafood,200,10,0 seafood,200,7,2 " *
        "fruit,60,0,11 meat,110,7,0 vegetables,25,0,3 seafood,200,7,2 seafood,130,1.5,0 fruit,130,0,25 " *
        "meat,100,7,0 vegetables,30,0,5 fruit,50,0,11"
    fields = split.(split(rows), ',')
    return DataFrame(
        (;
            category = String[f[1] for f in fields], calories = parse.(Int, getindex.(fields, 2)),
            fats_g = parse.(Float64, getindex.(fields, 3)), sugars_g = parse.(Int, getindex.(fields, 4)),
        )
    )
end

# py-polars: io/test_hive.py::test_hive_partitioned_predicate_pushdown,
# ::test_hive_partitioned_predicate_pushdown_single_threaded_async_17155,
# ::test_hive_partitioned_slice_pushdown, ::test_hive_partitioned_projection_pushdown
@testset "hive dataset: predicates, slices, projections" begin
    df = _hive_foods()
    root = mktempdir()
    sink_parquet(df, PartitionByKey(root; by = ["category", "fats_g"], include_key = false))
    pattern = joinpath(root, "**", "*.parquet")

    q = scan_parquet(pattern; hive_partitioning = false)
    @test collect(String.(collect_schema(q).names)) == ["calories", "sugars_g"]
    @test Polars.names(collect(q)) == ["calories", "sugars_g"]

    q = scan_parquet(pattern; hive_partitioning = true)
    columns = ["calories", "sugars_g", "category", "fats_g"]
    @test collect(String.(collect_schema(q).names)) == columns

    by = col.(["fats_g", "category", "calories", "sugars_g"])
    expected = select(df, col.(columns)...)
    for engine in (:in_memory, :streaming), predicate in (
                col("category") == "vegetables", col("category") != "vegetables", col("fats_g") > 0.5,
                (col("fats_g") == 0.5) & (col("category") == "vegetables"),
            )
        engine = engine == :in_memory ? :default : engine
        out = collect(sort(filter(q, predicate), by); engine)
        @test _hive_same(out, sort(filter(expected, predicate), by))
    end
    @test size(collect(filter(q, col("sugars_g") == 25))) == (1, 4)
    out = collect(select(filter(q, col("fats_g") == 1225.0), col("category")))
    @test size(out) == (0, 1)

    for engine in (:default, :streaming)
        one = collect(head(q, 1); engine)
        @test size(one) == (1, 4)
        @test Polars.names(collect(head(q, 0); engine)) == columns
        out = collect(select(q, col("sugars_g"), col("category")); engine)
        @test Polars.names(out) == ["sugars_g", "category"]
    end
    for parallel in (:row_groups, :columns)
        q = scan_parquet(pattern; hive_partitioning = true, parallel)
        only = collect(select(q, col("category")))
        @test size(only) == (27, 1)
        @test collect(only[:category]) == collect(collect(q)[:category])
    end
end

# py-polars: io/test_hive.py::test_hive_partitioned_predicate_pushdown_skips_correct_number_of_files,
# ::test_hive_predicate_dates_14712, ::test_hive_filter_in_ir
@testset "hive predicates skip files" begin
    root = mktempdir()
    df = DataFrame((; d = 0:4, a = 0:4))
    sink_parquet(df, PartitionByKey(root; by = "a", include_key = false))
    q = scan_parquet(joinpath(root, "**", "*.parquet"); hive_partitioning = true)

    later = filter(q, col("a") > 2)
    joined = collect(sort(leftjoin(later, later, "a"), "a"))
    @test collect(joined[:a]) == [3, 4] && collect(joined[:d]) == [3, 4] && collect(joined[:d_right]) == [3, 4]

    foreach(k -> _hive_destroy(joinpath(root, "a=$k", "00000000.parquet")), (0, 2, 3))
    @test size(collect(filter(q, is_in(col("a"), [1, 4])))) == (2, 2)
    @test_throws PolarsError collect(q)

    root = mktempdir()
    sink_parquet(DataFrame((; a = [DateTime(2024, 1, 1)], x = [1])), PartitionByKey(root; by = "a"))
    # the footer, which the schema comes from, stays readable; the pages don't
    path = only(_hive_files(root))
    bytes = read(path)
    footer = Int(ltoh(reinterpret(UInt32, bytes[(end - 7):(end - 4)])[1]))
    bytes[5:(end - 8 - footer)] .= 0xff
    write(path, bytes)
    @test_throws PolarsError collect(scan_parquet(root))
    @test size(collect(filter(scan_parquet(root), col("a") != DateTime(2024, 1, 1)))) == (0, 2)

    root = mktempdir()
    _hive_put(root, DataFrame((; x = 0:4)), "a=1", "data.parquet")
    two = _hive_put(root, DataFrame((; x = 5:9)), "a=2", "data.parquet")
    out = collect(with_row_index(scan_parquet(root)) |> lf -> filter(lf, col("a") == 2))
    @test collect(out[:index]) == 5:9 && collect(out[:x]) == 5:9 && collect(out[:a]) == fill(2, 5)
    out = collect(filter(tail(scan_parquet(root), 1), col("a") == 1))
    @test size(out) == (0, 2) && Polars.schema(out).types == (Int64, Int64)
    @test startswith(explain(filter(scan_parquet(root), col("a") < 0)), "Parquet SCAN []")
    _hive_destroy(two)
    out = collect(filter(scan_parquet(root), col("a") == 1))
    @test collect(out[:x]) == 0:4 && collect(out[:a]) == fill(1, 5)
end

# py-polars: io/test_hive.py::test_hive_streaming_pushdown_is_in_22212,
# ::test_hive_filter_lit_true_24235
@testset "hive filters" begin
    root = mktempdir()
    sink_parquet(DataFrame((; x = 0:4)), PartitionByKey(root; by = "x"))
    lf = filter(scan_parquet(root; hive_partitioning = true), is_in(col("x"), [1, 4]))
    @test collect(collect(lf; engine = :streaming)[:x]) == [1, 4]

    df = DataFrame((; p = [1, 2, 3, 4, 5], x = [1, 1, 2, 2, 3]))
    root = mktempdir()
    sink_parquet(lazy(df), PartitionByKey(root; by = "p"))
    for keep in (true, lit(true))
        @test _hive_same(collect(filter(scan_parquet(root), convert(Polars.Expr, keep))), df)
    end
    for drop_ in (false, lit(false))
        out = collect(filter(scan_parquet(root), convert(Polars.Expr, drop_)))
        @test size(out) == (0, 2) && Polars.names(out) == ["p", "x"]
    end
end

# py-polars: io/test_hive.py::test_hive_partitioned_projection_skips_files
@testset "hive directory values with dots, file names with =" begin
    root = mktempdir()
    for (sqlver, namespace, a) in (("10012.0", "eos", 1), ("10013.0", "fda", 2))
        _hive_put(root, DataFrame((; a = [a])), "sqlver=$sqlver", "namespace=$namespace", "file=8484.parquet")
    end
    q = scan_parquet(joinpath(root, "**", "**", "*.parquet"); hive_partitioning = true)
    out = collect(select(q, col("sqlver"), col("namespace"), col("a")))
    @test size(collect(q)) == (2, 3)
    @test collect(out[:sqlver]) == [10012.0, 10013.0]
    @test collect(out[:namespace]) == ["eos", "fda"] && collect(out[:a]) == [1, 2]
end

# py-polars: io/test_hive.py::test_scan_parquet_hive_schema, ::test_hive_partition_schema_inference,
# ::test_hive_partition_force_async_17155, ::test_projection_only_hive_parts_gives_correct_number_of_rows
@testset "hive schema inference" begin
    root = mktempdir()
    _hive_put(root, DataFrame((; a = [1, 2], b = [11.0, 12.0])), "c=1", "one.parquet")
    _hive_put(root, DataFrame((; a = [3, 4], b = [13.0, 14.0])), "c=1", "two.parquet")
    _hive_put(root, DataFrame((; a = [5, 6], b = [15.0, 16.0])), "c=2", "three.parquet")
    q = scan_parquet(joinpath(root, "**", "*.parquet"); hive_partitioning = true)
    schema = collect_schema(q)
    @test collect(String.(schema.names)) == ["a", "b", "c"]
    @test nonmissingtype.(schema.types) == (Int64, Float64, Int64)

    root = mktempdir()
    for (i, (dir, expected)) in enumerate(
            (("a=1", [1]), ("a=1.5", [1.0, 1.5]), ("a=polars", ["1", "1.5", "polars"]))
        )
        _hive_put(root, DataFrame((; x = [i])), dir, "data.bin")
        a = collect(collect(sort(scan_parquet(root), "x"))[:a])
        @test a == expected && eltype(a) == eltype(expected)
    end

    root = mktempdir()
    for k in 1:3
        _hive_put(root, DataFrame((; x = [k])), "a=$k", "b=$k", "data.bin")
    end
    out = collect(scan_parquet(root))
    @test Polars.names(out) == ["x", "a", "b"]
    @test all(n -> collect(out[n]) == [1, 2, 3], Polars.names(out))

    for (scan, write) in ((scan_parquet, write_parquet), (scan_ipc, write_ipc))
        path = _hive_put(mktempdir(), DataFrame((; x = [1, 1, 1])), "a=3", "data.bin"; write)
        out = collect(select(scan(path; hive_partitioning = true), col("a")))
        @test Polars.names(out) == ["a"] && collect(out[:a]) == [3, 3, 3]
    end
end

# py-polars: io/test_hive.py::test_hive_partition_directory_scan
@testset "hive directory scan: $scan, glob = $glob" for (scan, write) in
        ((scan_parquet, write_parquet), (scan_ipc, write_ipc)), glob in (true, false)

    root = mktempdir()
    frames = map(((1, 1, 1), (2, 1, 2), (3, 22, 1), (4, 22, 2))) do (x, a, b)
        _hive_put(root, DataFrame((; x = fill(x, 5))), "a=$a", "b=$b", "data.bin"; write)
        DataFrame((; x = fill(x, 5), a = fill(a, 5), b = fill(b, 5)))
    end
    df = concat(collect(frames))
    x = select(df, col("x"))
    rows(predicate) = filter(df, predicate)
    opts = scan === scan_parquet ? (; glob) : (;)
    read(path; kwargs...) = collect(scan(path; opts..., kwargs...))
    file = joinpath(root, "a=1", "b=1", "data.bin")

    @test _hive_same(read(root; hive_partitioning = true), df)
    @test _hive_same(read(root; hive_partitioning = false), x)
    a1 = rows(col("a") == 1)
    @test _hive_same(read(joinpath(root, "a=1"); hive_partitioning = true), select(a1, col("x"), col("b")))
    @test _hive_same(read(joinpath(root, "a=1"); hive_partitioning = false), select(a1, col("x")))
    a1b1 = rows(col("x") == 1)
    @test _hive_same(read(file; hive_partitioning = true), a1b1)
    @test _hive_same(read(file; hive_partitioning = false), select(a1b1, col("x")))

    # without `hive_partitioning`, only a single directory turns it on
    @test _hive_same(read(root), df)
    @test Polars.names(read(file)) == ["x"]
    if glob
        @test Polars.names(collect(scan(joinpath(root, "a=1", "**", "*.bin")))) == ["x"]
        pattern = joinpath(root, "**", "*.bin")
        @test _hive_same(collect(scan(pattern; hive_partitioning = true)), df)
        @test _hive_same(collect(scan(pattern; hive_partitioning = false)), x)
    end
end

# py-polars: io/test_hive.py::test_hive_partition_columns_contained_in_file
@testset "hive columns that are also in the file" begin
    permutations(v) = isempty(v) ? [String[]] :
        [[first_; rest] for first_ in v for rest in permutations(filter(!=(first_), v))]
    prefixes(cols) = (p for i in 1:length(cols) for p in permutations(cols[1:i]))
    function check(lf, df; cols = ["a", "b", "x", "y"])
        @test _hive_same(collect(lf), df)
        for projection in prefixes(cols)
            out = collect(select(lf, col.(projection)...))
            @test _hive_same(out, select(df, col.(projection)...))
        end
    end

    root = mktempdir()
    df = select(
        DataFrame((; x = [1], a = [1], b = [2], y = [1])),
        cast(col("x"), Int32), cast(col("a"), Int8), cast(col("b"), Int16), cast(col("y"), Int32),
    )
    path = _hive_put(root, df, "a=1", "b=2", "data.bin")
    partial = _hive_put(root, select(df, col("x"), col("b"), col("y")), "a=1", "b=2", "partial_data.bin")
    rhs = select(df, col("x"), col("b"), col("y"), cast(col("a"), Int64))
    index_last = col.(["x", "b", "y", "a", "index"])
    for parallel in (:row_groups, :columns)
        check(scan_parquet(path; hive_partitioning = true, parallel), df)
        lf = scan_parquet(partial; hive_partitioning = true, parallel)
        check(lf, rhs)
        indexed = with_row_index(lf)
        expected = with_row_index(rhs)
        @test _hive_same(collect(indexed), expected)
        @test _hive_same(collect(select(indexed, index_last...)), select(expected, index_last...))
    end
    lf = scan_parquet(partial; hive_partitioning = true)
    check(with_row_index(lf), with_row_index(rhs); cols = ["a", "b", "x", "y", "index"])
    check(
        select(with_row_index(lf), index_last...), select(with_row_index(rhs), index_last...);
        cols = ["a", "b", "x", "y", "index"],
    )
end

# The dates frame of the two tests below; `datetime` is in microseconds since 1970.
function _hive_dates(last_datetime)
    us(args...) = Dates.value(DateTime(args...) - DateTime(1970)) * 1000
    df = DataFrame(
        (;
            date1 = [Date(2024, 1, 1), Date(2024, 2, 1), Date(2024, 3, 1), missing],
            date2 = [us(2023, 1, 1), us(2023, 2, 1), missing, last_datetime],
            x = Int32[1, 2, 3, 4],
        )
    )
    return with_columns(df, cast_datetime(col("date2")))
end

# py-polars: io/test_hive.py::test_hive_partition_dates, ::test_hive_write_dates,
# ::test_hive_partition_filter_null_23005
@testset "hive partitions by date and datetime" begin
    march = Dates.value(DateTime(2023, 3, 1) - DateTime(1970)) * 1000
    df = _hive_dates(march)
    keys_last = col.(["x", "date1", "date2"])
    for include_key in (false, true)
        root = mktempdir()
        sink_parquet(df, PartitionByKey(root; by = ["date1", "date2"], include_key))
        expected = include_key ? df : select(df, keys_last...)
        @test _hive_same(collect(scan_parquet(root)), expected)
    end

    # directory names written by hand, not percent encoded
    if !Sys.iswindows()
        root = mktempdir()
        null = "__HIVE_DEFAULT_PARTITION__"
        for (i, (date1, date2)) in enumerate(
                (
                    ("2024-01-01", "2023-01-01 00:00:00.000000"), ("2024-02-01", "2023-02-01 00:00:00.000000"),
                    ("2024-03-01", null), (null, "2023-03-01 00:00:00.000000"),
                )
            )
            _hive_put(root, Polars.slice(df, i - 1, 1), "date1=$date1", "date2=$date2", "data.bin")
        end
        @test _hive_same(collect(scan_parquet(root)), df)
    end

    root = mktempdir()
    df = _hive_dates(Dates.value(DateTime(2023, 3, 1, 1, 1, 1) - DateTime(1970)) * 1000 + 1)
    sink_parquet(df, PartitionByKey(root; by = ["date1", "date2"]))
    out = collect(scan_parquet(root))
    @test _hive_same(out, df)
    @test native_repr(out) == native_repr(df) && occursin("01:01:01.000001", native_repr(out))

    full = collect(scan_parquet(root; include_file_paths = "path"))
    default_dir = Strings.contains(col("path"), "__HIVE_DEFAULT_PARTITION__")
    missing_key = any_horizontal(is_null(col("date1")), is_null(col("date2")))
    n = select(full, alias(sum(missing_key & default_dir), "n"))
    @test n[:n] == [2]
    out = collect(filter(scan_parquet(root), col("date1") == Date(2024, 1, 1)))
    @test _hive_same(out, head(df, 1))
end

# py-polars: io/test_hive.py::test_hive_write, ::test_hive_write_multiple_files,
# ::test_hive_decode_reserved_ascii_23241, ::test_hive_decode_utf8_23241
@testset "hive partitioned writes" begin
    small = DataFrame((; a = Int8[1, 2, 3, 4], b = Int8[1, 2, 3, 4], x = [1, 2, 3, 4]))
    floats = DataFrame(
        (;
            a = [1.2981275, 2.385974035, 3.123189274918571839751, 4.129387128949156],
            b = ["a", "b", " / c = : ", "d"], x = [1, 2, 3, 4],
        )
    )
    for df in (small, floats)
        root = mktempdir()
        sink_parquet(df, PartitionByKey(root; by = ["a", "b"]))
        out = collect(sort(scan_parquet(root), "x"))
        @test _hive_same(out, df)
    end

    n = 500_000
    df = DataFrame((; a = fill(0, n), b = 0:(n - 1)))
    root = mktempdir()
    sink_parquet(df, PartitionByKey(root; by = "a", approximate_bytes_per_file = 1))
    @test length(readdir(joinpath(root, "a=0"))) == 5
    out = collect(scan_parquet(root))
    @test collect(out[:a]) == fill(0, n) && collect(out[:b]) == 0:(n - 1)

    function roundtrips(values, ids)
        root = mktempdir()
        sink_parquet(DataFrame((; a = ids, strings = values)), PartitionByKey(root; by = "strings"))
        out = collect(sort(scan_parquet(root; hive_partitioning = true), "a"))
        return collect(out[:strings]) == values
    end
    # upstream writes these with deltalake; here our own writer encodes the directory names
    ascii = string.(Char.(32:126))
    codes = collect(32:126)
    keep = ascii .!= "*"
    @test roundtrips(ascii[keep], codes[keep])
    @test roundtrips(["*"], [42])
    # polars 0.55 doesn't encode `*`, and reads the directory "strings=*" as a pattern when another one
    # sorts before it, as that of "=" (written as %3D) does: the scan fails on the lengths
    @test_broken try
        roundtrips(["*", "="], [42, 61])
    catch e
        e isa PolarsError ? false : rethrow()
    end
    @test roundtrips(["Türkiye And Egpyt", "résumé père forêt Noël", "😊", "北极熊"], [10, 20, 30, 40])
end

# py-polars: io/test_hive.py::test_hive_file_as_uri_with_hive_start_idx_23830,
# ::test_hive_parquet_prefiltered_20894_21327
@testset "hive: file URIs, filtering a file under a date directory" begin
    root = mktempdir()
    _hive_put(root, DataFrame((; x = [1])), "a=1", "1")
    if !Sys.iswindows()
        for uri in ("file://$root/", "file:$root/")
            out = collect(scan_parquet(uri))
            @test Polars.names(out) == ["x", "a"] && collect(out[:x]) == [1] && collect(out[:a]) == [1]
        end
    end

    data = DataFrame((; date = fill(Date(2025, 1, 1), 2), value = ["1", "2"]))
    path = _hive_put(mktempdir(), data, "date=2025-01-01", "00000000.parquet")
    out = collect(filter(scan_parquet(path; hive_partitioning = true), col("value") == "1"))
    @test _hive_same(out, head(data, 1))
end

# py-polars: io/test_parquet.py::test_prefilter_with_hive_19766
@testset "hive: predicates on partition and file columns" begin
    one = DataFrame((; x = [1], y = [1]))
    with_hive_column = DataFrame((; x = [1], b = [1], y = [1]))
    for df in (one, with_hive_column), parallel in (:auto, :row_groups)
        root = mktempdir()
        _hive_put(root, df, "a=1", "b=1", "1")
        expected = with_columns(df, alias(lit(1), "a"), alias(lit(1), "b"))
        lf = scan_parquet(root; parallel)
        for predicate in (
                col("a") == 1, col("x") == 1, (col("a") == 1) & (col("x") == 1), col("b") == 1,
                col("y") == 1, (col("a") == 1) & (col("b") == 1),
            )
            @test _hive_same(collect(filter(lf, predicate)), expected)
        end
    end
end

# py-polars: io/test_parquet.py::test_write_parquet_using_pyarrow_write_to_dataset_with_partitioning
@testset "hive partitioned write with every compression" begin
    df = DataFrame((; a = [1, 2, 3], partition_col = ["one", "two", "two"]))
    for compression in (:lz4_raw, :uncompressed, :snappy, :gzip, :brotli, :zstd)
        root = mktempdir()
        sink_parquet(
            df, PartitionByKey(root; by = "partition_col", include_key = false);
            compression, statistics = true, row_group_size = 128,
        )
        @test _hive_same(read_parquet(root), df)
    end
end
