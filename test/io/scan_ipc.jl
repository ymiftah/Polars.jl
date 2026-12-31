@testset "read_ipc / write_ipc basic" begin
    df = DataFrame(
        (;
            id = [1, 2, 3, 4, 5],
            name = ["alice", "bob", "charlie", "diana", "eve"],
            value = [10.5, 20.0, 30.5, 40.0, 50.5],
        )
    )

    temp_file = mktempdir() * "/test.ipc"
    write_ipc(temp_file, df)

    df_read = read_ipc(temp_file)
    @test size(df_read) == size(df)
    @test Tables.columnnames(df_read) == Tables.columnnames(df)
    @test df_read[:id] == df[:id]
    @test df_read[:name] == df[:name]
    @test df_read[:value] == df[:value]
end

@testset "scan_ipc with n_rows option" begin
    df = DataFrame(
        (;
            id = collect(1:20),
            val = randn(20),
        )
    )

    temp_file = mktempdir() * "/test_nrows.ipc"
    write_ipc(temp_file, df)

    df_limited = scan_ipc(temp_file; n_rows = 5) |> collect
    @test size(df_limited) == (5, 2)
    @test df_limited[:id] == 1:5
end

@testset "scan_ipc with row_index option" begin
    df = DataFrame(
        (;
            a = [10, 20, 30],
            b = ["x", "y", "z"],
        )
    )

    temp_file = mktempdir() * "/test_rowindex.ipc"
    write_ipc(temp_file, df)

    df_indexed = scan_ipc(temp_file; row_index_name = "idx") |> collect
    @test Tables.columnnames(df_indexed) == (:idx, :a, :b)
    @test df_indexed[:idx] == UInt32[0, 1, 2]
    @test df_indexed[:a] == [10, 20, 30]
end

@testset "read_ipc / write_ipc round-trip with nulls" begin
    df = DataFrame(
        (;
            id = [1, 2, 3],
            data = Union{String, Missing}["hello", missing, "world"],
        )
    )

    temp_file = mktempdir() * "/test_nulls.ipc"
    write_ipc(temp_file, df)

    df_read = read_ipc(temp_file)
    @test size(df_read) == size(df)
    @test df_read[:id] == [1, 2, 3]
    data_read = collect(df_read[:data])
    @test data_read[1] == "hello"
    @test ismissing(data_read[2])
    @test data_read[3] == "world"
end

"""A directory with foods1.ipc and foods2.ipc."""
function _foods_ipc_dir()
    dir = mktempdir()
    write_ipc(joinpath(dir, "foods1.ipc"), foods1())
    write_ipc(joinpath(dir, "foods2.ipc"), foods2())
    return dir
end

# py-polars: io/test_lazy_ipc.py::test_row_index, ::test_row_index_schema
@testset "scan_ipc row index of the foods file" begin
    path = joinpath(_foods_ipc_dir(), "foods1.ipc")
    @test collect(read_ipc(path; row_index_name = "row_index")[:row_index]) == 0:26
    lf = scan_ipc(path; row_index_name = "row_index")
    veg = col("category") == lit("vegetables")
    @test collect(collect(filter(lf, veg))[:row_index]) == [0, 6, 11, 13, 14, 20, 25]
    out = collect(filter(with_row_index(lf, "foo"; offset = 10), veg))
    @test collect(out[:foo]) == [10, 16, 21, 23, 24, 30, 35]

    out = collect(select(scan_ipc(path; row_index_name = "id"), col("id"), col("category")))
    @test eltype(out[:id]) == UInt32
    @test eltype(out[:category]) <: Union{Missing, String}
end

# py-polars: io/test_lazy_ipc.py::test_is_in_type_coercion
@testset "scan_ipc filtered with is_in" begin
    path = joinpath(_foods_ipc_dir(), "foods1.ipc")
    isin(name, vals) = is_in(col(name), implode(lit(Series("", vals))))
    @test size(collect(filter(scan_ipc(path), isin("category", ["vegetables", "ice cream"])))) == (7, 4)
    q = filter(select(scan_ipc(path), col("category") |> alias("cat")), isin("cat", ["vegetables"]))
    @test size(collect(q)) == (7, 1)
end

# py-polars: io/test_lazy_ipc.py::test_glob_n_rows, ::test_ipc_list_arg
@testset "scan_ipc of two foods files" begin
    dir = _foods_ipc_dir()
    out = collect(scan_ipc(joinpath(dir, "foods*.ipc"); n_rows = 40))
    @test size(out) == (40, 4)
    @test concat([slice(out, 0, 1), slice(out, 39, 1)]) == DataFrame(
        (; category = ["vegetables", "seafood"], calories = [45, 146], fats_g = [0.5, 6.0], sugars_g = [2, 2])
    )

    out = collect(scan_ipc(dir))
    @test size(out) == (54, 4)
    @test out == concat([foods1(), foods2()])
end

# `POLARS_FORCE_ASYNC`, which upstream sets, is an internal switch of polars and isn't varied.
# py-polars: io/test_lazy_ipc.py::test_scan_ipc_local_with_async, ::test_scan_ipc_file_async
@testset "scan_ipc verbs agree with the eager frame" begin
    dir = _foods_ipc_dir()
    path = joinpath(dir, "foods1.ipc")
    df = foods1()
    lf = scan_ipc(path)
    @test collect(head(lf, 1)) == DataFrame((; category = ["vegetables"], calories = [45], fats_g = [0.5], sugars_g = [2]))
    @test collect(select(lf, len())) == DataFrame((; len = [27]))
    @test collect(tail(lf, 1)) == tail(df, 1)
    @test collect(slice(lf, -1, 1)) == slice(df, -1, 1)
    @test collect(slice(lf, 7, 10)) == slice(df, 7, 10)
    for cols in (["calories"], ["calories", "category"])
        @test collect(select(lf, map(col, cols)...)) == select(df, map(col, cols)...)
    end
    @test collect(select(lf, sum(col("calories")))) == select(df, sum(col("calories")))
    ri = scan_ipc(path; row_index_name = "ri", row_index_offset = 42)
    @test collect(select(slice(ri, 0, 1), col("ri"))) == DataFrame((; ri = [42]))

    twice = mktempdir()
    foreach(n -> cp(path, joinpath(twice, n)), ["a.ipc", "b.ipc"])
    @test collect(scan_ipc(twice)) == concat([df, df])
end

# py-polars: io/test_lazy_ipc.py::test_scan_ipc_file_async_dict
@testset "sink_ipc / scan_ipc of a categorical" begin
    lf = with_row_index(
        with_columns(lazy(DataFrame((; cat = ["A", "B", "C", "A", "C", "B"]))), cast_categorical(col("cat")) |> alias("cat"))
    )
    path = joinpath(mktempdir(), "f.ipc")
    sink_ipc(lf, path)
    out = collect(scan_ipc(path))
    @test out == collect(lf)
    @test size(select(out, Selectors.categorical()), 2) == 1
end

# py-polars: io/test_lazy_ipc.py::test_scan_ipc_file_async_multiple_record_batches
@testset "scan_ipc of a file with several record batches" begin
    df = DataFrame((; a = collect(0:99)))
    dir = mktempdir()
    sink_ipc(df, joinpath(dir, "a.ipc"); record_batch_size = 10)
    path = joinpath(dir, "a.ipc")
    lf = scan_ipc(path)
    @test collect(lf) == df
    @test collect(head(lf, 15)) == head(df, 15)
    @test collect(tail(lf, 15)) == tail(df, 15)
    @test collect(slice(lf, 45, 20)) == slice(df, 45, 20)
    @test collect(select(lf, sum(col("a")))) == select(df, sum(col("a")))

    cp(path, joinpath(dir, "b.ipc"))
    @test collect(slice(scan_ipc(dir), 85, 30)) == concat([slice(df, 85, 15), slice(df, 0, 15)])
    q = select(tail(scan_ipc(dir; row_index_name = "ri"), 15), col("ri"))
    @test collect(q) == DataFrame((; ri = 185:199))
end

# py-polars: io/test_lazy_ipc.py::test_scan_ipc_slice_empty_file
@testset "slice over empty IPC files" begin
    dir = mktempdir()
    frames = [DataFrame((; a = Int[])), DataFrame((; a = collect(0:99))), DataFrame((; a = Int[])), DataFrame((; a = collect(100:199)))]
    for (i, df) in enumerate(frames)
        write_ipc(joinpath(dir, "$i.ipc"), df)
    end
    @test collect(slice(scan_ipc(dir), 50, 100)) == slice(concat(frames), 50, 100)
end

@testset "scan_ipc: cache and rechunk don't change the result" begin
    dir = _foods_ipc_dir()
    want = concat([foods1(), foods2()])
    for flag in (false, true), kw in ((; cache = flag), (; rechunk = flag))
        @test collect(scan_ipc(dir; kw...)) == want
    end
end
