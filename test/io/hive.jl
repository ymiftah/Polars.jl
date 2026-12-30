# Hive partitioned scans and partitioned writes.

"""Writes `df` to `dir/parts...`, creating the directories."""
function _hive_put(dir, df, parts...; write = write_parquet)
    path = joinpath(dir, parts...)
    mkpath(dirname(path))
    write(path, df)
    return path
end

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

# py-polars: io/test_hive.py::test_hive_partition_directory_scan
@testset "hive directory scan: $scan" for (scan, write) in ((scan_parquet, write_parquet), (scan_ipc, write_ipc))
    root = mktempdir()
    frames = map(((1, 1, 1), (2, 1, 2), (3, 22, 1), (4, 22, 2))) do (x, a, b)
        _hive_put(root, DataFrame((; x = fill(x, 5))), "a=$a", "b=$b", "data.bin"; write)
        DataFrame((; x = fill(x, 5), a = fill(a, 5), b = fill(b, 5)))
    end
    df = concat(collect(frames))
    read(path; kwargs...) = collect(scan(path; kwargs...))
    file = joinpath(root, "a=1", "b=1", "data.bin")

    @test _hive_same(read(root; hive_partitioning = false), select(df, col("x")))
    @test _hive_same(read(file; hive_partitioning = true), filter(df, col("x") == 1))
    # without `hive_partitioning`, a single directory turns it on
    @test _hive_same(read(root), df)
end

# py-polars: io/test_hive.py::test_hive_write, ::test_hive_write_multiple_files,
# ::test_hive_decode_reserved_ascii_23241, ::test_hive_decode_utf8_23241
@testset "hive partitioned writes" begin
    function roundtrips(values, ids)
        root = mktempdir()
        sink_parquet(DataFrame((; a = ids, strings = values)), PartitionByKey(root; by = "strings"))
        out = collect(sort(scan_parquet(root; hive_partitioning = true), "a"))
        return collect(out[:strings]) == values
    end
    # upstream writes these with deltalake; here our own writer encodes the directory names
    ascii = string.(Char.(32:126))
    codes = collect(32:126)
    # Windows has no directories with these characters in their name, nor with a `.` at its end. polars 0.55
    # encodes the others that it hasn't.
    keep = .!occursin.(only.(ascii), Sys.iswindows() ? raw"*\"<>?|\." : "*")
    # Separately, as "strings=a" and "strings=A" are the same directory on macOS and Windows.
    upper = 'A' .<= only.(ascii) .<= 'Z'
    @test roundtrips(ascii[keep .& upper], codes[keep .& upper])
    @test roundtrips(ascii[keep .& .!upper], codes[keep .& .!upper])
    Sys.iswindows() || @test roundtrips(["*"], [42])
    # polars 0.55 doesn't encode `*`, and reads the directory "strings=*" as a pattern when another one
    # sorts before it, as that of "=" (written as %3D) does: the scan fails on the lengths
    Sys.iswindows() || @test_broken try
        roundtrips(["*", "="], [42, 61])
    catch e
        e isa PolarsError ? false : rethrow()
    end
    @test roundtrips(["Türkiye And Egpyt", "résumé père forêt Noël", "😊", "北极熊"], [10, 20, 30, 40])
end

# py-polars: io/test_parquet.py::test_write_parquet_using_pyarrow_write_to_dataset_with_partitioning
@testset "hive partitioned write with compression options" begin
    df = DataFrame((; a = [1, 2, 3], partition_col = ["one", "two", "two"]))
    root = mktempdir()
    sink_parquet(
        df, PartitionByKey(root; by = "partition_col", include_key = false);
        compression = :snappy, statistics = true, row_group_size = 128,
    )
    @test _hive_same(read_parquet(root), df)
end

# The values are those of Python.
@testset "hive_schema and try_parse_hive_dates: $scan" for (scan, write) in ((scan_parquet, write_parquet), (scan_ipc, write_ipc))
    root = mktempdir()
    for (i, (code, day)) in enumerate(("001" => "2024-01-01", "010" => "2024-02-01"))
        _hive_put(root, DataFrame((; x = [i])), "code=$code", "day=$day", "data.bin"; write)
    end
    read(; options...) = sort(collect(scan(root; options...)), "x")
    inferred = read()
    @test collect(inferred["code"]) == [1, 10] && collect(inferred["day"]) == [Date(2024, 1, 1), Date(2024, 2, 1)]
    @test collect(read(try_parse_hive_dates = false)["day"]) == ["2024-01-01", "2024-02-01"]
    for schema in (Dict("code" => String, "day" => Date), ["code" => String, "day" => Date], Dict(:code => String, :day => Date))
        df = read(hive_schema = schema)
        @test collect(df["code"]) == ["001", "010"] && collect(df["day"]) == [Date(2024, 1, 1), Date(2024, 2, 1)]
    end
    @test collect(filter(scan(root; hive_schema = Dict("code" => String, "day" => String)), col("code") == "010"))["x"][1] == 2
end
