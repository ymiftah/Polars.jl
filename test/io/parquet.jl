# `write_parquet`/`read_parquet` round trips and reads with predicates.

"""Writes `df` to a temporary parquet file and returns its path."""
function _pq_file(df; kwargs...)
    path = joinpath(mktempdir(), "f.parquet")
    write_parquet(path, df; kwargs...)
    return path
end

_pq_roundtrips(df; kwargs...) = same_frame(read_parquet(_pq_file(df; kwargs...)), df)

_pq_json(df) = (io = IOBuffer(); write_json(io, df); String(take!(io)))

# Array columns are compared as polars writes them to JSON, as they have the same Julia type as List columns.
function _pq_roundtrips_as_json(df; kwargs...)
    back = read_parquet(_pq_file(df; kwargs...))
    return native_repr(back) == native_repr(df) && _pq_json(back) == _pq_json(df)
end

"""The footer of a parquet file, which holds the statistics of its row groups."""
function _pq_footer(path)
    bytes = read(path)
    len = Int(ltoh(reinterpret(UInt32, bytes[(end - 7):(end - 4)])[1]))
    return bytes[(end - 7 - len):(end - 8)]
end

"""
Writes `df` in row groups of `rows` rows, then destroys the pages of the row groups `skipped`: a
query on the file only succeeds if it reads none of them.
"""
function _pq_without_row_groups(df, rows, skipped; kwargs...)
    path = _pq_file(df; row_group_size = rows, kwargs...)
    bytes = read(path)
    data_end = length(bytes) - 8 - length(_pq_footer(path))
    header = bytes[5:7]
    chunks = [i for i in 5:data_end if bytes[i:(i + 2)] == header]
    columns, rest = divrem(length(chunks), cld(size(df, 1), rows))
    @assert rest == 0 && columns > 0
    for group in skipped, i in chunks[((group - 1) * columns + 1):(group * columns)]
        bytes[i:(i + 11)] .= 0xff
    end
    write(path, bytes)
    return path
end

# The `df` fixture of py-polars' conftest.py, without its Enum column (there is no Enum cast).
function _pq_fixture()
    S = Union{Missing, String}
    B = Union{Missing, Bool}
    I = Union{Missing, Int}
    F = Union{Missing, Float64}
    df = DataFrame(
        (;
            bools = [false, true, false], bools_nulls = [missing, true, false],
            int = [1, 2, 3], int_nulls = [1, missing, 3],
            floats = [1.0, 2.0, 3.0], floats_nulls = [1.0, missing, 3.0],
            strings = ["foo", "bar", "ham"], strings_nulls = ["foo", missing, "ham"],
            date = [1324, 123, 1234], datetime = [13241324, 12341256, 12341234],
            time = [13241324, 12341256, 12341234],
            list_str = [S["a", "b", missing], S["a"], S[]],
            list_bool = [B[true, false, missing], B[missing], B[]],
            list_int = [I[1, missing, 3], I[missing], I[]],
            list_flt = [F[1.0, missing, 3.0], F[missing], F[]],
        )
    )
    return with_columns(
        df, cast(col("date"), Date), cast_datetime(col("datetime")), cast(col("time"), Time),
        alias(cast_categorical(col("strings")), "cat"),
    )
end

# py-polars: io/test_parquet.py::test_round_trip, ::test_scan_round_trip, ::test_to_from_buffer,
# ::test_to_from_file
@testset "parquet round trip of the fixture frame" begin
    df = _pq_fixture()
    path = _pq_file(df)
    @test same_frame(read_parquet(path), df)
    @test same_frame(collect(scan_parquet(path)), df)
    @test same_frame(collect(head(scan_parquet(path))), head(df, 5))

    lists = select(df, col("list_str"))
    @test _pq_roundtrips(df; compression = :zstd)
    # through an IO, as upstream's `BytesIO`
    io = IOBuffer()
    write_parquet(io, lists; compression = :zstd)
    copy_path = joinpath(mktempdir(), "buffer.parquet")
    write(copy_path, take!(io))
    @test same_frame(read_parquet(copy_path), lists)
end

# py-polars: io/test_parquet.py::test_tz_aware_parquet_9586
@testset "parquet time zones" begin
    tz = select(
        DataFrame((; UTC_DATETIME_ID = [DateTime(2023, 6, 26, 14, 15)])),
        cast_datetime(col("UTC_DATETIME_ID"); time_unit = :ns, time_zone = "UTC"),
    )
    back = read_parquet(_pq_file(tz))
    @test native_repr(back) == native_repr(tz)
    @test occursin("datetime[ns, UTC]", native_repr(back))
    @test occursin("2023-06-26 14:15:00 UTC", native_repr(back))
end

# py-polars: io/test_parquet.py::test_empty_parquet
@testset "parquet round trip of a frame without columns" begin
    @test size(read_parquet(_pq_file(DataFrame((;))))) == (0, 0)
end

# py-polars: io/test_parquet.py::test_nested_parquet, ::test_recursive_logical_type,
# ::test_write_nested_categoricals
@testset "parquet round trip of nested columns" begin
    ab = DataFrame((; a = [[(b = 0,)], [(b = 1,), (b = 2,)]]))
    @test _pq_roundtrips(ab)
    @test occursin("list[struct[1]]", native_repr(read_parquet(_pq_file(ab))))

    groups = DataFrame((; str = ["A", "B", "A", "B", "C"], group = [1, 1, 2, 1, 2]))
    groups = with_columns(groups, cast_categorical(col("str")))
    cat_lists = collect(agg(group_by(lazy(groups), col("group")), alias(col("str"), "cat_list")))
    @test occursin("list[cat]", native_repr(cat_lists))
    @test _pq_roundtrips(cat_lists)

    nested_cat = collect(
        select(
            lazy(DataFrame((; col = ["a", "b"]))), implode(implode(cast_categorical(col("col"))))
        )
    )
    path = joinpath(mktempdir(), "sunk.parquet")
    sink_parquet(lazy(nested_cat), path)
    @test same_frame(read_parquet(path), nested_cat)
end

# py-polars: io/test_parquet.py::test_roundtrip_int128
@testset "parquet Int128" begin
    big = joinpath(mktempdir(), "big.csv")
    write(big, "a\n170141183460469231731687303715884105727\n2\n3\n")
    int128 = read_csv(big)
    @test Polars.schema(int128).types == (Int128,)
    @test _pq_roundtrips(int128)
end

# py-polars: io/test_parquet.py::test_parquet_array_dtype_nulls
@testset "parquet Array columns" begin
    values = [[1, 2], missing, [missing, 3]]
    @test _pq_roundtrips_as_json(select(DataFrame((; x = values)), Lists.to_array(col("x"), 2)))
end

# py-polars: io/test_parquet.py::test_decimal_parquet
@testset "parquet Decimal columns" begin
    df = select(
        DataFrame((; foo = [1, 2, 3], bar = ["6", "7", "8"])),
        col("foo"), cast_decimal(col("bar"), 38, 3),
    )
    path = _pq_file(df; statistics = true)
    out = collect(filter(scan_parquet(path), col("foo") == 2))
    @test occursin("decimal[38,3]", native_repr(out))
    @test collect(out[:foo]) == [2]
    @test collect(select(out, cast(col("bar"), String))[:bar]) == ["7.000"]
end

# py-polars: io/test_parquet.py::test_decode_f16
@testset "parquet Float16" begin
    values = Float16[NaN, 0.0, 0.5, 1.0, 1.5]
    path = _pq_file(DataFrame((; x = values)))
    back = read_parquet(path)
    @test Polars.schema(back).types == (Float16,)
    @test isequal(collect(back[:x]), values)
end

# py-polars: io/test_parquet.py::test_hybrid_rle, ::test_roundtrip_parametric,
# ::test_scan_round_trip_parametric, ::test_parquet_schema_correctness
@testset "parquet round trip of many dtypes" begin
    # one fixed frame in place of upstream's generated ones
    types = (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float16, Float32, Float64)
    numbers = [
        Symbol(lowercase(string(T))) =>
            Union{Missing, T}[typemin(T), missing, T(0), T(1), typemax(T)] for T in types
    ]
    every = DataFrame(
        (;
            numbers...,
            null = fill(missing, 5), bool = [true, missing, false, false, true],
            string = ["", missing, "a", "é", "a much longer string than the others"],
            binary = [UInt8[], missing, UInt8[0x00], UInt8[0xff], UInt8[1, 2, 3]],
            date = [Date(1, 1, 1), missing, Date(1970), Date(2024, 2, 29), Date(9999, 12, 31)],
            time = [Time(0), missing, Time(12), Time(23, 59, 59, 999), Time(1)],
            datetime = [DateTime(1600), missing, DateTime(1970), DateTime(2024), DateTime(9999)],
            duration = [Millisecond(-1), missing, Millisecond(0), Millisecond(1), Millisecond(10^12)],
            list = [Int[], missing, [1], [1, missing], [2, 3]],
            struct_ = [(x = 1, y = "a"), missing, (x = missing, y = "b"), (x = 2, y = missing), (x = 3, y = "")],
        )
    )
    path = _pq_file(every)
    @test same_frame(read_parquet(path), every)
end

# py-polars: io/test_parquet.py::test_parquet_is_in_multiple_pages_25312
@testset "parquet is_in over many pages" begin
    # py-polars reads this file from pyarrow
    path = _pq_file(DataFrame((; a = [fill("a", 5000); missing])); data_page_size = 1)
    out = collect(filter(scan_parquet(path), is_in(col("a"), ["a"])))
    @test isequal(collect(out[:a]), fill("a", 5000))
end

# py-polars: io/test_parquet.py::test_is_in_string_pushdown_27416
@testset "parquet row groups skipped by statistics" begin
    # the helper does destroy the row groups it is given
    @test_throws PolarsError read_parquet(_pq_without_row_groups(DataFrame((; x = 1:4)), 2, [2]))

    df = DataFrame((; sym = string.(0:9), val = 0:9))
    path = _pq_without_row_groups(df, 2, [2, 3, 4])
    out = collect(filter(scan_parquet(path), is_in(col("sym"), ["0", "9"])))
    @test collect(out[:sym]) == ["0", "9"] && collect(out[:val]) == [0, 9]
end

@testset "parquet metadata and schema" begin
    df = DataFrame((; a = Int32[1, 2], b = ["x", missing]))
    own(source) = delete!(read_parquet_metadata(source), "ARROW:schema")
    mktempdir() do dir
        path = joinpath(dir, "f.parquet")
        write_parquet(path, df; metadata = Dict("source" => "é", "empty" => ""))
        @test own(path) == own(read(path)) == Dict("source" => "é", "empty" => "")
        @test read_parquet_schema(path).types == (Union{Missing, Int32}, Union{Missing, String})
        io = IOBuffer()
        write_parquet(io, df; metadata = ["k" => "v"])
        @test own(seekstart(io)) == Dict("k" => "v")
        sink_parquet(df, PartitionByKey(joinpath(dir, "by"); by = "a"); metadata = (; k = "v"))
        @test own(joinpath(dir, "by", "a=1", "00000000.parquet")) == Dict("k" => "v")
        @test_throws PolarsError read_parquet_metadata(joinpath(dir, "none"))

        wide = ["a" => Int64, "b" => String]
        @test read_parquet(path; schema = ["a" => Int32, "b" => String]) |> names == ["a", "b"]
        @test_throws "allow_extra_columns = true" read_parquet(path; schema = ["a" => Int32])
        @test names(read_parquet(path; schema = ["a" => Int32], allow_extra_columns = true)) == ["a"]
        @test_throws "integer_upcast = true" read_parquet(path; schema = wide)
        @test eltype(read_parquet(path; schema = wide, cast_policy = CastPolicy(integer_upcast = true))["a"]) == Int64

        folder = mkdir(joinpath(dir, "folder"))
        foreach(name -> cp(path, joinpath(folder, name)), ("a.parquet", "_b.parquet", "tmp-c.parquet"))
        rows(; options...) = size(read_parquet(folder; options...), 1)
        @test rows() == 6
        @test rows(; hidden_file_prefix = "_") == 4
        @test rows(; hidden_file_prefix = ["_", "tmp"]) == 2
    end
end
