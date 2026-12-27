# `write_parquet`/`read_parquet` round trips and reads with predicates and slices.

"""Writes `df` to a temporary parquet file and returns its path."""
function _pq_file(df; kwargs...)
    path = joinpath(mktempdir(), "f.parquet")
    write_parquet(path, df; kwargs...)
    return path
end

"""Same names, dtypes and values. `native_repr` distinguishes dtypes that read as the same Julia type."""
_pq_same(a, b) = Polars.names(a) == Polars.names(b) && size(a) == size(b) &&
    native_repr(a) == native_repr(b) &&
    all(n -> isequal(collect(a[n]), collect(b[n])), Polars.names(a))

_pq_roundtrips(df; kwargs...) = _pq_same(read_parquet(_pq_file(df; kwargs...)), df)

_pq_json(df) = (io = IOBuffer(); write_json(io, df); String(take!(io)))

# Array columns can't be read into Julia, so they are compared as polars writes them to JSON.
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

_pq_contains(haystack, needle) = findfirst(Vector{UInt8}(needle), haystack) !== nothing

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

const _PQ_COMPRESSIONS = (:lz4_raw, :uncompressed, :snappy, :gzip, :brotli, :zstd)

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
# ::test_to_from_file, ::test_glob_parquet, ::test_lazy_self_join_file_cache_prop_3979
@testset "parquet round trip of the fixture frame" begin
    df = _pq_fixture()
    path = _pq_file(df)
    @test _pq_same(read_parquet(path), df)
    @test _pq_same(collect(scan_parquet(path)), df)
    @test _pq_same(collect(head(scan_parquet(path))), head(df, 5))

    lists = select(df, col("list_str"))
    for compression in _PQ_COMPRESSIONS
        @test _pq_roundtrips(df; compression)
        # through an IO, as upstream's `BytesIO`
        io = IOBuffer()
        write_parquet(io, lists; compression)
        copy_path = joinpath(mktempdir(), "buffer.parquet")
        write(copy_path, take!(io))
        @test _pq_same(read_parquet(copy_path), lists)
    end

    glob_path = joinpath(mktempdir(), "small.parquet")
    write_parquet(glob_path, df)
    pattern = joinpath(dirname(glob_path), "small*.parquet")
    @test size(read_parquet(pattern)) == (3, size(df, 2))
    @test _pq_same(collect(scan_parquet(pattern)), df)

    other = lazy(DataFrame((; a = [1])))
    for joined in (crossjoin(scan_parquet(path), other), crossjoin(other, scan_parquet(path)))
        @test size(collect(joined)) == (3, size(df, 2) + 1)
    end
end

# py-polars: io/test_parquet.py::test_select_columns, ::test_select_projection
@testset "parquet column selection" begin
    df = DataFrame((; a = [1, 2, 3], b = [true, false, true], c = ["a", "b", "c"]))
    path = _pq_file(df)
    expected = select(df, col("b"), col("c"))
    @test _pq_same(collect(select(scan_parquet(path), col("b"), col("c"))), expected)
    @test _pq_same(collect(select(scan_parquet(path), nth(2), nth(3))), expected)
end

# py-polars: io/test_parquet.py::test_parquet_datetime, ::test_tz_aware_parquet_9586,
# ::test_parquet_nano_second_schema, ::test_filter_on_logical_dtype_22252
@testset "parquet temporal columns" begin
    df = DataFrame(
        (;
            datetime = [1618354800000, 1618354740000, 1618354680000, 1618354620000, 1618354560000],
            value1 = [73.1999969482, 71.0999984741, 74.5, 69.5999984741, 69.6999969482],
            value2 = [59.5999984741, 61.0, 62.2999992371, 56.9000015259, 60.0],
        )
    )
    df = with_columns(df, cast_datetime(col("datetime")))
    for compression in _PQ_COMPRESSIONS
        @test _pq_roundtrips(df; compression)
    end

    tz = select(
        DataFrame((; UTC_DATETIME_ID = [DateTime(2023, 6, 26, 14, 15)])),
        cast_datetime(col("UTC_DATETIME_ID"); time_unit = :ns, time_zone = "UTC"),
    )
    back = read_parquet(_pq_file(tz))
    @test native_repr(back) == native_repr(tz)
    @test occursin("datetime[ns, UTC]", native_repr(back))
    @test occursin("2023-06-26 14:15:00 UTC", native_repr(back))

    times = DataFrame((; Time = [Time(9)]))
    @test read_parquet(_pq_file(times))[:Time] == [Time(9)]

    path = _pq_file(DataFrame((; a = [DateTime(1996, 10, 5)])))
    result = collect(filter(scan_parquet(path), Dt.weekday(col("a")) == 6))
    @test collect(result[:a]) == [DateTime(1996, 10, 5)]
end

# py-polars: io/test_parquet.py::test_row_group_size_saturation, ::test_chunked_round_trip,
# ::test_null_parquet, ::test_write_parquet_with_null_col, ::test_empty_parquet,
# ::test_write_binary_open_file, ::test_parquet_5795, ::test_parquet_rle_14333,
# ::test_parquet_rle_null_binary_read_14638, ::test_parquet_12831,
# ::test_read_parquet_duplicate_range_start_fetch_23139, ::test_empty_rg_no_dict_page_18146,
# ::test_null_array_dict_pages_18085, ::test_invalid_utf8_binary, ::test_parquet_rle_non_nullable_12814
@testset "parquet round trip of flat columns" begin
    @test _pq_roundtrips(DataFrame((; a = [1, 2, 3])); row_group_size = 1024)

    part(x, n) = DataFrame((; a = fill(x, n), l = fill([x], n)))
    @test _pq_roundtrips(vstack(part(1, 2), part(2, 3)))

    @test _pq_roundtrips(DataFrame((; foo = Int8[])))

    nulls(n) = DataFrame((; nulls = fill(missing, n), ints = fill(1, n)))
    @test _pq_roundtrips(vstack(vstack(nulls(2), nulls(2)), nulls(3)); row_group_size = 3)

    @test size(read_parquet(_pq_file(DataFrame((;))))) == (0, 0)

    path = joinpath(mktempdir(), "open.parquet")
    open(io -> write_parquet(io, DataFrame((; a = [1, 2, 3]))), path, "w")
    @test read_parquet(path)[:a] == [1, 2, 3]

    @test _pq_roundtrips(DataFrame((; a = [fill("V", 14); fill(missing, 6)])))
    @test _pq_roundtrips(DataFrame((; a = [true, false, true, false, true, false, true, false, true, false])))
    @test _pq_roundtrips(DataFrame((; x = Union{Missing, String}[missing])))

    x = DataFrame((; x = fill("aaaaaa", 70_000)))
    back = read_parquet(_pq_file(x; row_group_size = 10^8, data_page_size = 512))
    @test collect(back[:x]) == fill("aaaaaa", 70_000)

    @test _pq_roundtrips(DataFrame((; a = Bool[], b = Bool[])))
    @test _pq_roundtrips(DataFrame((; a = String[])); compression = :uncompressed)
    @test _pq_roundtrips(DataFrame((; A = [NaN, NaN], B = [3, missing], C = [missing, missing])))
    @test _pq_roundtrips(DataFrame((; a = [UInt8[0x80]])))

    foo = DataFrame((; foo = (0:1024) .÷ 10))
    back = read_parquet(_pq_file(foo; data_page_size = 1))
    @test collect(tail(back, 10)[:foo]) == collect(tail(foo, 10)[:foo])
end

# py-polars: io/test_parquet.py::test_parquet_string_rle_encoding
@testset "parquet strings are dictionary encoded" begin
    path = _pq_file(DataFrame((; id = fill("abcdefgh", 3))))
    # the first page header of the file: thrift field 1 (page type) = DICTIONARY_PAGE
    @test read(path)[5:6] == [0x15, 0x04]
end

# py-polars: io/test_parquet.py::test_nested_parquet, ::test_recursive_logical_type,
# ::test_nested_dictionary, ::test_nested_sliced, ::test_parquet_nesting_structs_list,
# ::test_parquet_nested_dictionaries_6217, ::test_nested_null_roundtrip,
# ::test_parquet_nested_list_pandas, ::test_nested_struct_read_12610, ::test_parquet_struct_categorical,
# ::test_parquet_nested_null_array_17795, ::test_nested_decimal, ::test_nested_non_uniform_primitive,
# ::test_parquet_nested_struct_17933, ::test_struct_plain_encoded_statistics,
# ::test_write_sliced_lists_18069, ::test_write_nested_categoricals, ::test_nested_nonnullable_19158,
# ::test_nested_dicts, ::test_sliced_dict_with_nulls_14904, ::test_struct_pyarrow_dataset_5796
@testset "parquet round trip of nested columns" begin
    S = Union{Missing, String}
    I = Union{Missing, Int}

    ab = DataFrame((; a = [[(b = 0,)], [(b = 1,), (b = 2,)]]))
    @test _pq_roundtrips(ab)
    @test occursin("list[struct[1]]", native_repr(read_parquet(_pq_file(ab))))

    groups = DataFrame((; str = ["A", "B", "A", "B", "C"], group = [1, 1, 2, 1, 2]))
    groups = with_columns(groups, cast_categorical(col("str")))
    cat_lists = collect(agg(group_by(lazy(groups), col("group")), alias(col("str"), "cat_list")))
    @test occursin("list[cat]", native_repr(cat_lists))
    @test _pq_roundtrips(cat_lists)

    for (values, offset) in (
            ([[1, 2], [3, 4], [5, 6]], 2),
            ([[missing, 2], [3, 4], [5, 6]], 0),
            ([[missing, 2], [3, 4], [5, 6]], 2),
            ([["a", "a"], ["", "a"], ["c", "de"]], 3),
            ([[missing, true], [false, false], [true, true]], 2),
        )
        df = DataFrame((; x = values))
        offset > 0 && (df = Polars.slice(df, offset, 2))
        @test _pq_roundtrips(df)
    end

    structs = DataFrame(
        (;
            id = [1, 2],
            list_of_structs_col = [
                [(a = 10, b = [10, 11, 12]), (a = 11, b = [13, 14, 15])], [(a = 44, b = [12])],
            ],
        )
    )
    @test _pq_roundtrips(structs)

    dictionary = select(DataFrame((; a_type = ["A", "A", "B"])), as_struct(cast_categorical(col("a_type"))))
    @test _pq_roundtrips(dictionary)

    experiences = [[(company = "Google", years = missing), (company = "Facebook", years = missing)]]
    @test _pq_roundtrips(DataFrame((; experiences)))

    listcol = DataFrame((; listcol = [Missing[]]))
    back = read_parquet(_pq_file(listcol))
    @test occursin("list[null]", native_repr(back))
    @test isequal(collect(back[:listcol]), [Missing[]])

    n = 1025
    expected = select(
        DataFrame((; a = 0:(n - 1), b = fill(1, n))),
        col("a"), col("b"), alias(as_struct(col("a"), col("b")), "struct"),
    )
    @test _pq_roundtrips(expected)

    cats = select(
        DataFrame((; a = ["bob"], b = ["foo"])), cast_categorical(col("a")), cast_categorical(col("b"))
    )
    back = read_parquet(_pq_file(cats))
    counts = collect(select(back, value_counts(col("b")))[:b])
    @test isequal(counts, [(b = "foo", count = UInt32(1))])

    @test _pq_roundtrips(DataFrame((; struct_ = [(field = missing,)])))

    decimal = select(
        DataFrame((; f0 = [missing, missing], valid = [true, false])),
        alias(when(col("valid"), as_struct(cast_decimal(col("f0"), 38, 8)), lit(missing)), "a"),
    )
    @test _pq_roundtrips_as_json(decimal)

    xy = select(
        DataFrame((; x = Int16[0], y = [missing])),
        alias(as_struct(col("x"), cast(col("y"), Int64)), "a"),
    )
    @test _pq_roundtrips(xy)
    @test _pq_roundtrips(DataFrame((; a = [(x = (u = S[missing][1],), y = true)])))
    Point = @NamedTuple{x::Union{Missing, Int8}, y::Union{Missing, Int8}}
    plain = Union{Missing, Point}[missing, missing, missing, missing, Point((missing, 0))]
    @test _pq_roundtrips(DataFrame((; a = plain)))

    lists = DataFrame((; a = repeat([missing, fill("\$", 3)], 3)))
    @test _pq_roundtrips(Polars.slice(lists, 4, 2))

    nested_cat = collect(
        select(
            lazy(DataFrame((; col = ["a", "b"]))), implode(implode(cast_categorical(col("col"))))
        )
    )
    path = joinpath(mktempdir(), "sunk.parquet")
    sink_parquet(lazy(nested_cat), path)
    @test _pq_same(read_parquet(path), nested_cat)

    # a nullable struct whose list field is never missing where the struct isn't
    X = @NamedTuple{x::Vector{Int8}}
    nonnull = Union{Missing, X}[X((Int8[1],)), missing, X((Int8[1, 2],)), missing]
    @test _pq_roundtrips(DataFrame((; a = nonnull)))

    F = Union{Missing, Float64}
    for content in (F[], F[missing], F[missing, 0.0])
        @test _pq_roundtrips(DataFrame((; a = [content])))
    end

    sliced = select(
        DataFrame((; x = Union{Missing, String}[missing, missing])), cast_categorical(col("x"))
    )
    sliced = with_columns(sliced, alias(concat_list(implode(col("x"))), "y"))
    @test _pq_roundtrips(Polars.slice(sliced, 0, 1))

    n = 2^17 + 1
    big = select(
        DataFrame((; id = 0:(n - 1))), col("id"), alias(as_struct(alias(col("id"), "a")), "nested")
    )
    back = read_parquet(_pq_file(big))
    @test collect(back[:id]) == 0:(n - 1)
    @test collect(select(back, alias(Structs.field_by_name(col("nested"), "a"), "a"))[:a]) == 0:(n - 1)
end

# py-polars: io/test_parquet.py::test_nested_list_page_reads_to_end_11548,
# ::test_parquet_list_element_field_name, ::test_nested_string_slice_utf8_21202,
# ::test_utf8_verification_with_slice_20174, ::test_encode_utf8_check_22467,
# ::test_boolean_slice_pushdown_20314, ::test_different_page_validity_across_pages,
# ::test_categorical_sliced_20017, ::test_from_parquet_20271, ::test_parquet_roundtrip_lex_cat_20288,
# ::test_parquet_cat_roundtrip, ::test_roundtrip_int128,
# ::test_parquet_data_page_size_dictionary_encoding_20141, ::test_parquet_nested_dictionary_multipage
@testset "parquet pages, slices, categoricals" begin
    x = collect(UInt64(0):UInt64(2047))
    pages = DataFrame((; x = [x, x]))
    back = read_parquet(_pq_file(pages; data_page_size = 1))
    @test collect(select(back, Lists.lengths(col("x")))[:x]) == [2048, 2048]

    path = _pq_file(DataFrame((; a = [[1, 2], [1, 1, 1]])))
    @test _pq_contains(_pq_footer(path), "element")

    path = _pq_file(DataFrame((; a = [["A"^128], ["A"]])))
    @test collect(collect(Polars.slice(scan_parquet(path), 1, 1))[:a]) == [["A"]]

    path = _pq_file(DataFrame((; s = ["a", "a"^128])))
    @test collect(collect(head(scan_parquet(path), 1))[:s]) == ["a"]

    path = _pq_file(DataFrame((; s = ["😀"^129, "😀"])))
    @test collect(collect(Polars.slice(scan_parquet(path), 1, 1))[:s]) == ["😀"]

    path = _pq_file(DataFrame((; a = [missing, false, true])))
    @test collect(collect(Polars.slice(scan_parquet(path), 2, 1))[:a]) == [true]

    for value in ("abcd", 0, 0.0, false)
        @test _pq_roundtrips(DataFrame((; a = [missing; fill(value, 4000)])); data_page_size = 1024)
    end

    cats(values) = select(DataFrame((; a = values)), cast_categorical(col("a")))
    sliced = read_parquet(_pq_file(cats(["a", missing])); n_rows = 1)
    @test _pq_same(sliced, head(cats(["a", missing]), 1))

    de = cats(["D", "E"])
    @test _pq_roundtrips(de)
    @test occursin("cat", native_repr(collect(scan_parquet(_pq_file(cats(["A", "B"]))))))

    four = cats(["a", "b", "c", "d"])
    back = read_parquet(_pq_file(four; row_group_size = 2))
    @test occursin("cat", native_repr(back))
    @test collect(back[:a]) == ["a", "b", "c", "d"]

    big = joinpath(mktempdir(), "big.csv")
    write(big, "a\n170141183460469231731687303715884105727\n2\n3\n")
    int128 = read_csv(big)
    @test Polars.schema(int128).types == (Int128,)
    @test _pq_roundtrips(int128)
    @test collect(read_parquet(_pq_file(int128))[:a]) == [typemax(Int128), 2, 3]

    repeated = cats(fill("A", 10_000))
    back = read_parquet(_pq_file(repeated; data_page_size = 1))
    @test collect(back[:a]) == fill("A", 10_000)

    nested = select(
        DataFrame((; a = [["A", "B"], ["C"], ["A", "C", "B"], String[], ["B"]])),
        Lists.apply(col("a"), cast_categorical(element())),
    )
    @test occursin("list[cat]", native_repr(nested))
    @test _pq_roundtrips(nested; data_page_size = 20)
end

# py-polars: io/test_parquet.py::test_parquet_array_dtype, ::test_parquet_array_dtype_nulls,
# ::test_complex_types, ::test_nested_nulls, ::test_parquet_high_nested_null_17805,
# ::test_nested_span_multiple_pages_18400, ::test_parquet_record_batches_pyarrow_fixed_size_list_16614,
# ::test_load_pred_pushdown_fsl_19241, ::test_parquet_array_statistics, ::test_nested_skip_18303
@testset "parquet Array columns" begin
    arr(x, width) = Lists.to_array(x, width)
    of(values, expr = col("x")) = select(DataFrame((; x = values)), expr)

    empty = of(Vector{Int}[], arr(col("x"), 3))
    @test _pq_roundtrips_as_json(empty)
    @test size(read_parquet(_pq_file(empty))) == (0, 1)

    @test _pq_roundtrips_as_json(of([[1, 2], missing, [missing, 3]], arr(col("x"), 2)))

    # test_complex_types: the List and Struct cases
    I = Union{Missing, Int}
    A = @NamedTuple{a::Union{Missing, Vector{I}}}
    for values in (
            [[1, 2, 3]],
            [[1, missing, 3]],
            [(a = Int[],), (a = [1],), (a = [1, 2, 3],)],
            Union{Missing, A}[A((missing,)), missing, A((I[1, 2, missing],))],
            [[(a = Int[],), (a = [1],), (a = [1, 2, 3],)], missing, [(a = Int[],), (a = [42],)]],
            [[1, missing, 3], missing, [1, 3, 4], missing, [9, missing, 4], [missing, 42, 13], [37, 511, missing]],
        )
        @test _pq_roundtrips(DataFrame((; x = values)))
    end
    # and the Array cases
    int8(x) = Lists.apply(x, cast(element(), Int8))
    matrix(x) = arr(Lists.apply(x, arr(element(), 3)), 2)
    for df in (
            of([[1, 2, 3]], arr(col("x"), 3)),
            of([[1, missing, 3], missing, [1, 2, missing]], arr(col("x"), 3)),
            of([Int[], Int[], Int[]], arr(col("x"), 0)),
            of([Int[], missing, Int[]], arr(col("x"), 0)),
            of([[[1, 5, 2], [42, 13, 37]], [[1, 2, 3], [5, 2, 3]], [[1, 2, 1], [3, 1, 3]]], matrix(col("x"))),
            of([[[1, 5, 2], [42, 13, 37]], missing, [missing, [3, 1, 3]]], matrix(col("x"))),
            of(
                [[[[2, 1], missing, [4, 1], missing], Vector{Int}[]], missing, [missing, [[4, 4], missing, [1, 2]]]],
                arr(Lists.apply(col("x"), Lists.apply(element(), arr(int8(element()), 2))), 2),
            ),
            of([[Vector{Int}[], Vector{Int}[]]], arr(Lists.apply(col("x"), Lists.apply(element(), arr(element(), 2))), 2)),
        )
        @test _pq_roundtrips_as_json(df)
    end

    nulls = of([[missing, missing], missing, [missing, 1], [missing, missing], [2, missing]], arr(col("x"), 2))
    @test _pq_roundtrips_as_json(nulls)

    # test_parquet_high_nested_null_17805
    for (values, is_elem) in (
            (["", "hello", "hi", ""], col("a") == ""),
            ([0, 1, 2, 0], col("a") == 0),
            ([[0], [1], [2], [0]], col("a") == arr(implode(lit([0])), 1)),
            ([[0, 1], [1, 2], [2, 3], [0, 1]], col("a") == arr(implode(lit([0, 1])), 2)),
        )
        df = DataFrame((; a = values))
        eltype(values) <: Vector && (df = select(df, arr(col("a"), length(first(values)))))
        out = select(df, alias(when(is_elem, lit(missing), concat_list(alias(col("a"), "b"))), "c"))
        @test collect(select(out, is_null(col("c")))[:c]) == [true, false, false, true]
        @test eltype(values) <: Vector ? _pq_roundtrips_as_json(out) : _pq_roundtrips(out)
    end

    width = 4100
    wide = of([collect(0:(width - 1)), collect(0:(width - 1))], arr(col("x"), width))
    back = read_parquet(_pq_file(wide; data_page_size = 1024); n_rows = 1)
    @test size(back) == (1, 1)
    @test collect(explode(back, "x")[:x]) == 0:(width - 1)

    n = 150_000
    points = select(
        DataFrame((; x = [Float32[i, 2i] for i in 1:n])), arr(col("x"), 2)
    )
    back = read_parquet(_pq_file(points))
    @test size(back) == (n, 1)
    @test collect(explode(back, "x")[:x]) == vec([Float32(k * i) for k in 1:2, i in 1:n])

    fsl = select(
        DataFrame((; a = [[[1, 2]]], f = [1])),
        arr(Lists.apply(col("a"), arr(int8(element()), 2)), 1), col("f"),
    )
    out = collect(filter(scan_parquet(_pq_file(fsl)), col("f") != 4))
    @test native_repr(out) == native_repr(fsl) && _pq_json(out) == _pq_json(fsl)

    stats = select(
        DataFrame((; a = [[1, 2, 3], [4, 5, 6], [7, 8, 9]], b = [1, 2, 3])), arr(col("a"), 3), col("b")
    )
    path = joinpath(mktempdir(), "arr.parquet")
    sink_parquet(lazy(stats), path)
    out = collect(filter(scan_parquet(path), col("a") != arr(implode(lit([1, 2, 3])), 3)))
    @test _pq_json(out) == """[{"a":[4,5,6],"b":2},{"a":[7,8,9],"b":3}]"""

    # test_nested_skip_18303, with our writer; the second row of two is read on its own
    X = @NamedTuple{x::Union{Missing, String}}
    for df in (
            DataFrame((; a = [(x = "",), (x = "0",)])),
            DataFrame((; a = Union{Missing, X}[X(("",)), X(("0",))])),
            DataFrame((; a = [[""], ["0"]])),
            of([[""], ["0"]], alias(arr(col("x"), 1), "a")),
            of([["", "1"], ["0", "2"]], alias(arr(col("x"), 2), "a")),
        )
        out = collect(Polars.slice(scan_parquet(_pq_file(df)), 1, 1))
        @test _pq_json(out) == _pq_json(Polars.slice(df, 1, 1))
    end
end

# py-polars: io/test_parquet.py::test_decimal_parquet, ::test_decimal_precision_nested_roundtrip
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

    # py-polars' `pl.Decimal(precision=p)` has scale 0
    V = Union{Missing, Float64}
    X = @NamedTuple{x::V}
    for precision in 1:2:36
        t(x) = cast_decimal(x, precision, 0)
        for values in (
                Union{Missing, X}[X((missing,)), missing],
                Union{Missing, X}[missing, X((missing,))],
                Union{Missing, X}[X((1.5,)), missing],
                Union{Missing, X}[X((1.5,)), X((4.8,))],
            )
            df = select(
                DataFrame((; a = values)),
                alias(
                    when(
                        is_null(col("a")), lit(missing),
                        as_struct(alias(t(Structs.field_by_name(col("a"), "x")), "x")),
                    ), "a"
                ),
            )
            @test _pq_roundtrips_as_json(df)
        end
        lists = (
            [V[missing, missing, 8.2], missing],
            [missing, V[missing, 8.9, missing]],
            [V[1.5, 3.7, 4.1], missing],
            [V[1.5, 3.7, 4.1], V[2.8, 5.2, 8.9]],
        )
        for values in lists
            df = select(DataFrame((; a = values)), Lists.apply(col("a"), t(element())))
            @test _pq_roundtrips_as_json(df)
            @test _pq_roundtrips_as_json(select(df, Lists.to_array(col("a"), 3)))
        end
    end
end

# py-polars: io/test_parquet.py::test_decode_f16
@testset "parquet Float16" begin
    values = Float16[NaN, 0.0, 0.5, 1.0, 1.5]
    path = _pq_file(DataFrame((; x = values)))
    back = read_parquet(path)
    @test Polars.schema(back).types == (Float16,)
    @test isequal(collect(back[:x]), values)
    @test isequal(collect(collect(filter(scan_parquet(path), col("x") > 0.5))[:x]), Float16[NaN, 1.0, 1.5])
    @test isequal(collect(collect(Polars.slice(scan_parquet(path), 1, 3))[:x]), Float16[0.0, 0.5, 1.0])
end

# py-polars: io/test_parquet.py::test_hybrid_rle, ::test_roundtrip_parametric,
# ::test_scan_round_trip_parametric, ::test_parquet_schema_correctness
@testset "parquet round trip of many dtypes" begin
    n = 10_007
    two = [isodd(count_ones(i)) ? 2 : 1 for i in 1:n]
    runs(long) = reduce(vcat, ([fill(i, 5); fill(i + 2, long)] for i in 0:499))
    fitted(v) = [v; mod.(7 .* (1:(n - length(v))), 10)]
    hybrid = DataFrame(
        (;
            i64 = Int64.(two), u64 = UInt64.(two), i8 = Int8.(two), u8 = UInt8.(two),
            string = ["abc", "def"][two], categorical = ["aaa", "bbb"][two],
            large_bit_pack = fitted(repeat(0:1999, inner = 5)),
            literal_literal = fitted(runs(11)), literal_rle = fitted(runs(15)),
            final_literal = [mod.(37 .* (1:10_000), 100); fill(-1, 7)],
            final_rle = [mod.(37 .* (1:9_998), 100); fill(-1, 9)],
            large_bit_pack_validity = [
                repeat([0, missing], 4092); fill(0, 9); fill(1, 9); fill(2, 10); fill(0, 1795)
            ],
        )
    )
    hybrid = with_columns(hybrid, cast_categorical(col("categorical")))
    back = read_parquet(_pq_file(hybrid))
    for name in Polars.names(hybrid)
        @test isequal(collect(back[name]), collect(hybrid[name]))
    end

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
    @test _pq_same(read_parquet(path), every)
    @test _pq_same(collect(scan_parquet(path)), every)
    @test _pq_same(collect(head(scan_parquet(path), 5)), every)

    # empty frames of each dtype, on their own and as the field of a struct
    empty = Polars.slice(every, 0, 0)
    @test _pq_roundtrips(empty)
    for name in Polars.names(empty)
        @test _pq_roundtrips(select(empty, alias(as_struct(alias(col(name), "f0")), "a")))
    end
    decimal = select(
        DataFrame((; a = Float64[], l = Vector{Int32}[])),
        cast_decimal(col("a"), 38, 10), alias(Lists.to_array(col("l"), 3), "array"),
        alias(implode(cast_datetime(col("a"); time_unit = :ms, time_zone = "CET")), "tz"),
        alias(cast_categorical(cast(col("a"), String)), "cat"),
    )
    @test _pq_roundtrips_as_json(decimal)
end

# py-polars: io/test_parquet.py::test_parquet_binary_statistics_truncation_file_size_23498,
# ::test_parquet_binary_statistics_truncation_utf8_23498,
# ::test_parquet_binary_statistics_truncation_parametric_23498,
# ::test_parquet_float_zero_normalization_26733, ::test_parquet_statistics_uint64_16683
@testset "parquet statistics as written" begin
    for value in ("A"^1_000_000, Vector{UInt8}("A"^1_000_000))
        @test filesize(_pq_file(DataFrame((; col = [value])))) < 5_000
    end

    footer(value) = _pq_footer(_pq_file(DataFrame((; col = [value])); compression = :uncompressed))
    for (value, lo, hi) in (
            ("short", "short", "short"),
            ("A"^100, "A"^64, "A"^63 * "B"),
            ("A"^63 * "é" * "zzz", "A"^63, "A"^62 * "B"),
            ("é"^50, "é"^32, "é"^31 * "ê"),
            ("A"^63 * "€" * "zzz", "A"^63, "A"^62 * "B"),
            ("A"^62 * "𐍈" * "zzz", "A"^62, "A"^61 * "B"),
        )
        stats = footer(value)
        @test _pq_contains(stats, lo) && _pq_contains(stats, hi)
        sizeof(value) > 64 && @test !_pq_contains(stats, value)
    end
    for (value, hi) in (
            (Vector{UInt8}("A"^100), Vector{UInt8}("A"^63 * "B")),
            (Vector{UInt8}("A"^63 * "é" * "zzz"), [Vector{UInt8}("A"^63); 0xc4]),
        )
        stats = footer(value)
        @test _pq_contains(stats, value[1:64]) && _pq_contains(stats, hi)
        @test !_pq_contains(stats, value)
    end

    # a zero minimum is written as -0.0, a zero maximum as +0.0
    negzero = reinterpret(UInt8, [-0.0])
    for values in ([0.0, 1.0], [-0.0, 1.0], [0.0, -0.0, 1.0], [-0.0, 0.0, 1.0])
        @test _pq_contains(_pq_footer(_pq_file(DataFrame((; x = values)))), negzero)
    end
    for values in ([-1.0, 0.0], [-1.0, -0.0], [-1.0, 0.0, -0.0], [-1.0, -0.0, 0.0])
        @test !_pq_contains(_pq_footer(_pq_file(DataFrame((; x = values)))), negzero)
    end

    path = _pq_file(DataFrame((; a = [typemax(UInt64), UInt64(0)])); statistics = true)
    @test _pq_contains(_pq_footer(path), fill(0xff, 8))
    for value in (typemax(UInt64), UInt64(0))
        @test collect(collect(filter(scan_parquet(path), col("a") == value))[:a]) == [value]
    end
end

# py-polars: io/test_parquet.py::test_parquet_chunks_545, ::test_max_statistic_parquet_writer,
# ::test_parquet_is_in_pushdown_large_26007, ::test_scan_parquet_is_in_with_long_string_26332,
# ::test_head_union
@testset "parquet larger files" begin
    for n in (1_048_576, 1_048_577)
        df = DataFrame((; floats = fill(1.0, n), dates = fill(DateTime(2010, 10, 10), n)))
        back = read_parquet(_pq_file(df))
        @test collect(back[:floats]) == fill(1.0, n)
        @test collect(back[:dates]) == fill(DateTime(2010, 10, 10), n)
    end

    n = 150_000
    path = _pq_file(DataFrame((; int = 0:(n - 1))); statistics = true, row_group_size = n)
    @test collect(collect(filter(scan_parquet(path), col("int") > n - 3))[:int]) == [149998, 149999]

    n = 161_877
    sym(i) = "SYM$(lpad(i, 6, '0')) VALUE"
    df = DataFrame(
        (; id = 0:(n - 1), symbol = sym.(0:(n - 1)), val = sym.(0:(n - 1)), currency = fill("USD", n))
    )
    path = _pq_file(df; compression = :zstd)
    keys = repeat(sym.(0:100:(n - 1)), 10)
    out = collect(filter(scan_parquet(path), is_in(col("symbol"), keys)))
    @test collect(out[:id]) == 0:100:(n - 1)
    @test collect(out[:symbol]) == sym.(0:100:(n - 1))
    @test collect(out[:val]) == sym.(0:100:(n - 1))
    @test collect(out[:currency]) == fill("USD", 1 + n ÷ 100)

    short = ["s" * lpad(i, 4, '0') for i in 0:199]
    values = [short[1:100]; "L"^64; short[101:end]]
    path = _pq_file(DataFrame((; id = 0:(length(values) - 1), s = values)))
    out = collect(filter(scan_parquet(path), is_in(col("s"), ["s0001"])))
    @test collect(out[:id]) == [1] && collect(out[:s]) == ["s0001"]

    dir = mktempdir()
    write_parquet(joinpath(dir, "df_fetch_1.parquet"), DataFrame((; a = [0, 1, 2], b = [1, 2, 3])))
    write_parquet(joinpath(dir, "df_fetch_2.parquet"), DataFrame((; a = [3, 4, 5], b = [4, 5, 6])))
    for source in ("df_fetch_1.parquet", "df_fetch_*.parquet")
        out = collect(head(scan_parquet(joinpath(dir, source)), 1))
        @test collect(out[:a]) == [0] && collect(out[:b]) == [1]
    end
end

# py-polars: io/test_parquet.py::test_read_parquet_respects_rechunk_16416
@testset "parquet rechunk keeps the values" begin
    path = _pq_file(DataFrame((; a = [1, 1, 1])); row_group_size = 1)
    for rechunk in (true, false)
        @test read_parquet(path; rechunk)[:a] == [1, 1, 1]
    end
end

# py-polars: io/test_parquet.py::test_predicate_filtering, ::test_general_prefiltering,
# ::test_row_index_prefiltering, ::test_parametric_small_page_mask_filtering,
# ::test_categorical_parametric_masked, ::test_slice_roundtrip, ::test_pyarrow_slice_roundtrip,
# ::test_categorical_parametric_sliced, ::test_struct_prefiltered
@testset "parquet filters and slices agree with the frame" begin
    # fixed inputs in place of upstream's generated ones
    n = 100
    df = DataFrame((; a = mod.(7 .* (1:n), 11), b = mod.(5 .* (1:n), 13), c = mod.(1:n, 3)))
    path = _pq_file(df; row_group_size = 5)
    ops = (==, <, <=, >, >=)
    exprs = [op(col("a"), col("b")) for op in ops]
    append!(exprs, [join(op(col("b"), col("c")), inner(col("a"), col("c"))) for op in ops for inner in ops for join in (|, &)])
    for expr in exprs, parallel in (:auto, :row_groups)
        @test _pq_same(collect(filter(scan_parquet(path; parallel), expr)), filter(df, expr))
    end

    n = 3000
    masked = DataFrame(
        (;
            filter_col = [mod(i * i, 7) < 3 for i in 1:n],
            i = [mod(i, 5) == 0 ? missing : i for i in 1:n],
            s = [mod(i, 3) == 0 ? missing : "s$i"^mod(i, 4) for i in 1:n],
            l = [mod(i, 4) == 0 ? missing : collect(1:mod(i, 3)) for i in 1:n],
        )
    )
    masked = with_columns(masked, alias(cast_categorical(col("s")), "cat"))
    path = _pq_file(masked; data_page_size = 1024)
    @test _pq_same(collect(filter(scan_parquet(path), col("filter_col"))), filter(masked, col("filter_col")))
    indexed = collect(
        filter(scan_parquet(path; row_index_name = "ri", row_index_offset = 42), col("filter_col"))
    )
    expected = collect(filter(with_row_index(lazy(masked), "ri"; offset = 42), col("filter_col")))
    @test _pq_same(indexed, expected)

    small = Polars.slice(masked, 0, 10)
    path = _pq_file(small; data_page_size = 1)
    for offset in (0, 1, 3, 9, 10), len in (0, 1, 4, 10)
        out = collect(Polars.slice(scan_parquet(path), offset, len))
        @test _pq_same(out, Polars.slice(small, offset, len))
    end

    one = DataFrame((; a = [(x = 1, y = 2)]))
    out = collect(filter(scan_parquet(_pq_file(one)), Structs.field_by_name(col("a"), "x") == 1))
    @test _pq_same(out, one)
end

# py-polars: io/test_parquet.py::test_dict_slices, ::test_dict_masked
@testset "parquet dictionary pages: slices and masks" begin
    I = Union{Missing, Int}
    keep(i) = i % 7 < 3 && i % 5 > 3
    chunks(value) = (
        I[value for _ in 0:56], I[keep(i) ? value : missing for i in 0:56],
        I[i for i in 0:56], I[keep(i) ? i : missing for i in 0:56],
    )
    masks = (
        [i % 13 < 3 && i % 17 > 3 for i in 0:113],
        [fill(false, 23); fill(true, 68); fill(false, 23)],
        [fill(false, 23); fill(true, 24); fill(false, 20); fill(true, 24); fill(false, 23)],
        [true; fill(false, 22); fill(true, 24); fill(false, 20); fill(true, 24); fill(false, 23)],
        [fill(false, 23); fill(true, 24); fill(false, 20); fill(true, 24); fill(false, 22); true],
        [true; fill(false, 22); fill(true, 24); fill(false, 20); fill(true, 24); fill(false, 22); true],
        [fill(false, 56); fill(true, 58)], [fill(false, 57); fill(true, 57)],
        [fill(false, 58); fill(true, 56)], [fill(true, 56); fill(false, 58)],
        [fill(true, 57); fill(false, 57)], [fill(true, 58); fill(false, 56)],
    )
    path = joinpath(mktempdir(), "dict.parquet")
    sevens = fill(missing, 7)
    for first_chunk in chunks(1), second_chunk in chunks(2)
        for leading in (I[], sevens), trailing in (I[], sevens)
            values = I[leading; first_chunk; second_chunk; trailing]
            write_parquet(path, DataFrame((; a = values)))
            height = length(values)
            # a few of upstream's offset and length pairs
            for (offset, len) in ((0, height), (1, 2), (2, 1), (6, 60), (60, 3), (height - 3, 3))
                out = collect(Polars.slice(scan_parquet(path), offset, len))
                @test isequal(collect(out[:a]), values[(offset + 1):min(offset + len, height)])
            end
        end
        values = I[first_chunk; second_chunk]
        for mask in masks
            write_parquet(path, DataFrame((; a = values, f = mask)))
            out = collect(filter(scan_parquet(path), col("f")))
            @test isequal(collect(out[:a]), values[mask])
        end
    end
end

# py-polars: io/test_parquet.py::test_final_masked_optional_iteration_21378,
# ::test_delta_binary_packed_prefilter_multi_page_28536, ::test_unspecialized_decoding_prefiltering,
# ::test_prefilter_with_projection, ::test_prefilter_with_projection_column_order_20175,
# ::test_parquet_prefiltered_unordered_projection_20175, ::test_required_masked_skip_values_20809,
# ::test_row_index_projection_pushdown_18463, ::test_filtering_on_other_parallel_modes_with_statistics,
# ::test_filter_true_predicate_21204, ::test_predicate_empty_is_in_21450,
# ::test_literal_predicate_23901, ::test_str_plain_is_in_more_than_4_values_24167,
# ::test_parquet_is_in_multiple_pages_25312, ::test_filter_nan_22289
@testset "parquet predicates and projections" begin
    # upstream's bits, as the positions where its value is 1
    ones = Set(
        parse.(
            Int, split(
                "0 5 6 7 8 11 12 13 14 17 18 19 21 24 25 29 30 31 33 36 37 38 39 41 42 43 45 47 49 50 52 54 55 60 " *
                    "65 66 67 70 71 74 75 79 80 81 83 84 85 96 97 98 99 100 101 102 106 108 109 113 114 117 120 121 " *
                    "122 123 126 129 130 133 134 135 136 137 138 140 141 143 145 147 149 151 155 156 160 161 163 " *
                    "165 167 169 175 178 179 182 183 185 189 190 191 192 194 196 198 199 200 202 205 207 209 210 " *
                    "211 215 216 217 218 219 220 221 224 231 232 233 234 240 241 242 246 247 253 254 258 263 269 " *
                    "272 274 277 281 282 283 286 287 288 290 291 295 298 299 301 303 305 306 307 311 315 317 319 " *
                    "321 323 325 326 327 328 330 331 332 333 334 336 338 342 343 347 350 353 355 358 359 360 363 " *
                    "365 366 369 371 372 380 381 382 385 387 388 391 392 393 394 396 398 399 400 402 404 408 409 " *
                    "411 414 416 417 419 420 423 424 429 433 436 437 438 439 440 442 443 444 446 447 448 449 454 455"
            )
        )
    )
    x = [i in ones ? missing : 0.0f0 for i in 0:447]
    f = [fill(false, 164); fill(true, 10); fill(false, 264); fill(true, 10)]
    path = _pq_file(DataFrame((; x, f)))
    out = collect(filter(scan_parquet(path), col("f")))
    @test isequal(collect(out[:x]), x[f])

    ts = [i == 1 ? missing : i for i in 0:9]
    ticker = [i in (1, 6, 9) ? "WANTED" : "OTHER" for i in 0:9]
    path = _pq_file(DataFrame((; ts, ticker)); data_page_size = 1, compression = :uncompressed)
    out = collect(select(filter(scan_parquet(path), col("ticker") == "WANTED"), col("ts")))
    @test isequal(collect(out[:ts]), [missing, 6, 9])

    path = _pq_file(DataFrame((; a = [missing, missing, missing, "abc"], b = [false, true, false, true])))
    out = collect(filter(scan_parquet(path), col("b")); engine = :streaming)
    @test isequal(collect(out[:a]), [missing, "abc"]) && collect(out[:b]) == [true, true]

    path = _pq_file(DataFrame((; a = [1], b = [2])))
    out = collect(select(filter(scan_parquet(path), col("a") == 1), col("a")))
    @test Polars.names(out) == ["a"] && collect(out[:a]) == [1]

    path = _pq_file(DataFrame((; a = [1], b = [1], c = [1], d = [1], e = [1])))
    out = collect(select(filter(scan_parquet(path), col("a") == 1), col("a"), col("d"), col("c")))
    @test Polars.names(out) == ["a", "d", "c"] && size(out) == (1, 3)

    wide = DataFrame((; (Symbol("c", i) => [1, 1] for i in 0:10)...))
    out = collect(
        select(filter(scan_parquet(_pq_file(wide); rechunk = true), col("c0") == 1), col("c0"), col("c9"), col("c3"))
    )
    @test Polars.names(out) == ["c0", "c9", "c3"]
    @test all(n -> collect(out[n]) == [1, 1], Polars.names(out))

    path = _pq_file(DataFrame((; a = [0], b = [0])))
    for parallel in (:auto, :row_groups), order in (["a", "b"], ["b", "a"])
        out = collect(select(filter(scan_parquet(path; parallel), col("a") >= 0), col.(order)...))
        @test Polars.names(out) == order
        @test Polars.schema(out).types == (Int64, Int64)
    end

    df = DataFrame((; a = [0:19; fill(42, 15)], b = 0:34))
    path = _pq_file(df)
    needle = [16, 33]
    one = collect(filter(scan_parquet(path), is_in(col("b"), needle)))
    two = filter(read_parquet(path; parallel = :columns), is_in(col("b"), needle))
    @test collect(one[:a]) == [16, 42] && collect(one[:b]) == [16, 33]
    @test _pq_same(one, two)

    path = _pq_file(DataFrame((; A = [1, 4], B = [2, 5])))
    for parallel in (:columns, :row_groups, :auto)
        lf = with_row_index(scan_parquet(path; parallel))
        @test collect(collect(select(lf, col("index")))[:index]) == [0, 1]
        @test collect(collect(lf)[:index]) == [0, 1]
        named = with_row_index(scan_parquet(path; parallel), "other_idx_name")
        @test collect(collect(select(named, col("other_idx_name")))[:other_idx_name]) == [0, 1]
        offset = with_row_index(scan_parquet(path; parallel); offset = 42)
        @test collect(collect(select(offset, col("index")))[:index]) == [42, 43]
        @test collect(collect(Polars.slice(select(lf, col("index")), 1, 1))[:index]) == [1]
    end

    path = _pq_file(DataFrame((; a = [1, 4, 9, 2, 4, 8, 3, 4, 7])); row_group_size = 3)
    for parallel in (:columns, :row_groups)
        @test collect(collect(filter(scan_parquet(path; parallel), col("a") == 4))[:a]) == [4, 4, 4]
    end

    path = _pq_file(DataFrame((; a = [1], b = [2])))
    @test collect(collect(filter(scan_parquet(path), lit(true)))[:a]) == [1]
    empty = collect(filter(scan_parquet(path), is_in(col("a"), Int[])))
    @test size(empty) == (0, 2) && Polars.names(empty) == ["a", "b"]

    path = _pq_file(DataFrame((; x = 0:9)); row_group_size = 1)
    @test collect(collect(filter(scan_parquet(path), lit(1) == 1))[:x]) == 0:9

    path = _pq_file(DataFrame((; a = ["a"])))
    out = collect(filter(scan_parquet(path), is_in(col("a"), ["a", "y", "z", "w", "x"])))
    @test collect(out[:a]) == ["a"]

    # py-polars reads this file from pyarrow
    path = _pq_file(DataFrame((; a = [fill("a", 5000); missing])); data_page_size = 1)
    out = collect(filter(scan_parquet(path), is_in(col("a"), ["a"])))
    @test isequal(collect(out[:a]), fill("a", 5000))

    lf = scan_parquet(_pq_file(DataFrame((; a = [1.0, 2.0, NaN], b = [NaN, 5.0, 6.0]))))
    out = collect(filter(lf, !is_nan(col("a"))))
    @test isequal(collect(out[:a]), [1.0, 2.0]) && isequal(collect(out[:b]), [NaN, 5.0])
    out = collect(filter(lf, is_nan(col("a"))))
    @test isequal(collect(out[:a]), [NaN]) && collect(out[:b]) == [6.0]
end

# py-polars: io/test_parquet.py::test_filter_only_invalid
@testset "parquet filters next to an all-missing column" begin
    nulls = [missing, missing, missing]
    X = @NamedTuple{x::Union{Missing, Int32}}
    columns = [
        col("a"), cast(col("a"), Int8), cast(col("a"), Int32), cast_datetime(col("a")),
        cast(col("a"), String), cast(col("a"), Vector{UInt8}), cast(col("a"), Bool),
    ]
    base = DataFrame((; a = nulls, f = Int32[0, 1, 2]))
    frames = [with_columns(base, expr) for expr in columns]
    push!(frames, DataFrame((; a = Union{Missing, X}[missing, missing, missing], f = Int32[0, 1, 2])))
    push!(frames, DataFrame((; a = Union{Missing, Vector{Int32}}[missing, missing, missing], f = Int32[0, 1, 2])))
    arrays = [with_columns(last(frames), Lists.to_array(col("a"), width)) for width in (0, 2)]
    for df in [frames; arrays]
        path = _pq_file(df)
        for value in 0:3, expr in (col("f") == value, col("f") != value)
            out = collect(filter(scan_parquet(path), expr))
            expected = filter(df, expr)
            @test native_repr(out) == native_repr(expected)
            @test collect(out[:f]) == collect(expected[:f])
        end
    end
end

# py-polars: io/test_parquet.py::test_equality_filter
@testset "parquet equality filter" begin
    dtypes = (
        x -> Int8(x % 256 - 128), x -> Int32(x % 256), x -> Date(1 + x, 10, 5), string,
        x -> "i"^x, x -> "long_strings_with_the_number_$x",
    )
    few = [0, 1, 5, 7, 101, 1023, 1336, 1337, 1338]
    path = joinpath(mktempdir(), "eq.parquet")
    for f in dtypes
        for (values, needles) in (
                (f.(0:9), f.(0:10)),
                (f.(0:1336), f.(few)),
                (reduce(vcat, (fill(f(i), i % 13) for i in 0:1336)), f.(few)),
                ([fill(f(5), 37); fill(f(10), 61); fill(f(1996), 21)], f.([1, 5, 10, 1996])),
            )
            # `"i"^x` makes columns of many megabytes
            sum(sizeof, values) > 10^7 && continue
            write_parquet(path, DataFrame((; a = values)))
            for needle in needles, parallel in (:columns, :auto)
                out = collect(filter(scan_parquet(path; parallel), col("a") == lit(needle)))
                @test collect(out[:a]) == filter(==(needle), values)
            end
        end
    end
end

# py-polars: io/test_parquet.py::test_filter_nulls_21538
@testset "parquet is_null / is_not_null filters" begin
    patterns = [
        [missing, missing, missing, missing, missing], [1, missing, missing, 2, missing],
        [missing, 1, 2, 3, 4], [1, 2, 3, 4, missing], [missing, 1, 2, 3, missing],
        [missing, 1, missing, 3, missing], [1, 2, 3, 4, 5],
    ]
    makers = (
        Int8, i -> DateTime(2025, 9, i), Float32, string, i -> string(i) * "make it a bit longer",
        i -> Int32[i, i + 7][1:min(end, 2 * (i % 3))], i -> (x = Int32(i),), i -> Int32[i, i + 3, i + 7],
    )
    for (k, f) in enumerate(makers)
        T = typeof(f(1))
        columns = (Symbol("p", i - 1) => Union{Missing, T}[ismissing(v) ? v : f(v) for v in p] for (i, p) in enumerate(patterns))
        df = DataFrame((; columns...))
        is_array = k == length(makers)
        is_array && (df = select(df, (Lists.to_array(col("p$i"), 3) for i in 0:6)...))
        path = _pq_file(df)
        for i in 0:6, predicate in (is_null, is_not_null)
            out = collect(filter(scan_parquet(path), predicate(col("p$i"))))
            expected = filter(df, predicate(col("p$i")))
            @test size(out) == size(expected)
            if is_array
                @test _pq_json(out) == _pq_json(expected)
            else
                @test all(n -> isequal(collect(out[n]), collect(expected[n])), Polars.names(df))
            end
        end
    end
end

# py-polars: io/test_parquet.py::test_struct_list_statistics_20510,
# ::test_scan_parquet_skip_row_groups_struct, ::test_is_in_string_pushdown_27416,
# ::test_is_in_string_pushdown_null_haystack
@testset "parquet row groups skipped by statistics" begin
    data = DataFrame((; name = ["a", "b"], data = fill((title = "Title", data = [0, 1, 3]), 2)))
    out = collect(filter(scan_parquet(_pq_file(data)), col("name") == "b"))
    @test _pq_same(out, filter(data, col("name") == "b"))

    # the helper does destroy the row groups it is given
    @test_throws PolarsError read_parquet(_pq_without_row_groups(DataFrame((; x = 1:4)), 2, [2]))

    V = Union{Missing, Int}
    P = @NamedTuple{x::V, y::V}
    s(values...) = DataFrame((; s = Union{Missing, P}[ismissing(v) ? v : P(v) for v in values]))
    field = DataFrame((; s = [(a = a, b = 100b) for (a, b) in zip([0, 0, 1, 1, 2, 2], 1:6)]))
    for (df, predicate, skipped) in (
            (field, Structs.field_by_name(col("s"), "a") == 1, [1, 3]),
            (s(missing, missing, (1, 1), (2, 2), (3, 3), (4, 4)), is_null(col("s")), [2, 3]),
            (
                s((1, missing), (2, 20), missing, missing, (3, 30), (4, 40), (missing, missing), (missing, missing)),
                is_null(col("s")), [1, 3],
            ),
        )
        path = _pq_without_row_groups(df, 2, skipped)
        out = collect(filter(scan_parquet(path), predicate))
        @test isequal(collect(out[:s]), collect(filter(df, predicate)[:s]))
    end

    df = DataFrame((; sym = string.(0:9), val = 0:9))
    path = _pq_without_row_groups(df, 2, [2, 3, 4])
    out = collect(filter(scan_parquet(path), is_in(col("sym"), ["0", "9"])))
    @test collect(out[:sym]) == ["0", "9"] && collect(out[:val]) == [0, 9]

    # `is_in` has no `nulls_equal`; the missing values are asked for on their own
    df = DataFrame((; sym = ["0", "1", "2", "3", missing, missing, "6", "7", "8", "9"], val = 0:9))
    path = _pq_file(df; row_group_size = 2)
    out = collect(filter(scan_parquet(path), is_in(col("sym"), [missing, "1", "9"]) | is_null(col("sym"))))
    @test collect(out[:val]) == [1, 4, 5, 9]
    @test isequal(collect(out[:sym]), ["1", missing, missing, "9"])
end

# py-polars: io/test_skip_batch_predicate.py::test_true_false_predicate, ::test_equality, ::test_not_bool,
# ::test_datetimes
# The batches upstream describes by their statistics are written here as row groups of two rows.
@testset "row groups skipped: literals, equality, not, datetime" begin
    function check(values, predicate, skipped)
        df = DataFrame((; a = values))
        path = _pq_without_row_groups(df, 2, skipped; compression = :uncompressed)
        out = collect(filter(scan_parquet(path), predicate))
        return isequal(collect(out[:a]), collect(filter(df, predicate)[:a]))
    end
    @test check([1, 2, 3, 4], convert(Polars.Expr, false), [1, 2])
    @test check([1, 2, 3, 4], lit(true), Int[])
    @test check([1, 2, 6, 7, 1, 7], col("a") == 5, [1, 2])
    @test check([0, 0, 0, missing], col("a") != 0, Int[])
    @test check([true, true, true, missing, false, false, false, true, false, missing], !col("a"), [1, 2])

    d = DateTime(2023, 4, 1)
    values = [d - Day(2), d - Day(1), d + Day(1), d + Day(2), d, d + Millisecond(1), d - Day(2), d + Day(2)]
    @test check(values, col("a") == d, [1, 2])

    # an all-missing batch: its pages are too short for the helper, so only the result is checked
    df = DataFrame((; a = [1, 2, missing, missing, 5, 6]))
    out = collect(filter(scan_parquet(_pq_file(df; row_group_size = 2)), col("a") == 5))
    @test collect(out[:a]) == [5]
end

# py-polars: io/test_skip_batch_predicate.py::test_float_skip_batch_predicate
@testset "row groups skipped: floats and NaN" begin
    df = DataFrame((; x = [1.0, NaN, 6.0, 7.0, 5.0, 5.0, 3.0, NaN]))
    path = _pq_file(df; row_group_size = 2)
    five, nan = lit(5.0), lit(NaN)
    x = col("x")
    for predicate in (
            x < 5.0, x < nan, x <= 5.0, x <= nan, x == 5.0, x == nan, x != 5.0, x != nan, x > 5.0, x > nan,
            x >= 5.0, x >= nan, five > x, five < x, is_between(x, 2.0, 4.0), is_between(x, nan, lit(4.0)),
            is_between(x, lit(1.0), nan),
        )
        out = collect(filter(scan_parquet(path), predicate))
        @test isequal(collect(out[:x]), collect(filter(df, predicate)[:x]))
    end

    # the statistics leave NaN out, so only these can rule a row group out
    df = DataFrame((; x = [6.0, 7.0, 1.0, 2.0]))
    path = _pq_without_row_groups(df, 2, [1])
    for predicate in (x < 5.0, x <= 5.0, five > x, is_between(x, 1.0, 4.0))
        @test collect(collect(filter(scan_parquet(path), predicate))[:x]) == [1.0, 2.0]
    end
    @test size(collect(filter(scan_parquet(path), x == 2.0))) == (1, 1)
end

# py-polars: io/test_skip_batch_predicate.py::test_skip_batch_predicate_parametric
@testset "filters on row groups agree with in-memory filters" begin
    for (values, a, b) in (
            ([1, missing, 3, 3, 5, 9], 3, 5),
            (["a", missing, "c", "c", "e", "z"], "c", "e"),
            ([1.5, missing, 3.5, 3.5, NaN, 9.5], 3.5, 5.5),
            ([false, missing, true, true, false, false], true, false),
            (Union{Missing, Int}[missing, missing, missing, missing, 3, 3], 3, 4),
        )
        df = DataFrame((; x = values))
        path = _pq_file(df; row_group_size = 2)
        x = col("x")
        predicates = [
            x == a, x != a, is_null(x), is_not_null(x),
            x > a, x >= a, x < a, x <= a, is_in(x, [a]), is_between(x, a, b), is_in(x, [a, b]),
        ]
        for predicate in predicates
            out = collect(filter(scan_parquet(path), predicate))
            @test isequal(collect(out[:x]), collect(filter(df, predicate)[:x]))
        end
    end
end

# py-polars: io/test_lazy_parquet.py::test_parquet_is_in_statistics, ::test_parquet_statistics,
# ::test_scan_parquet_temporal_lit_comparison_skip_batch_24095_25731
# upstream reads the number of row groups decoded from the log; here the others are destroyed
@testset "row groups skipped: is_in, comparisons, temporal literals" begin
    df = DataFrame((; idx = 0:99, part = fld.(0:99, 25)))
    idx = col("idx")
    path = _pq_without_row_groups(df, 100, [1])
    @test size(collect(filter(scan_parquet(path), is_in(idx, [150, 200, 300])))) == (0, 2)
    out = collect(filter(scan_parquet(_pq_file(df)), is_in(idx, [5, 250, 350])))
    @test _pq_same(out, filter(df, is_in(idx, [5, 250, 350])))

    out = collect(filter(scan_parquet(_pq_without_row_groups(df, 50, [2])), idx < 50))
    @test collect(out[:idx]) == 0:49
    out = collect(filter(scan_parquet(_pq_without_row_groups(df, 50, [1])), idx > 50))
    @test collect(out[:idx]) == 51:99
    lf = scan_parquet(_pq_file(df; row_group_size = 50))
    for predicate in (null_count(idx) != 0, null_count(idx) == 0, min(idx) == null_count(col("part")))
        @test _pq_same(collect(filter(lf, predicate)), filter(df, predicate))
    end

    # nanoseconds since 1970 around the start of 2026
    day = Dates.value(DateTime(2026) - DateTime(1970)) * 1_000_000
    offsets = [-1, -1, 0, 999, 1000, 1999, 2000, 999999, 1000000, 1000000]
    durations = [-1, -1, 0, 999, 1000, 1999, 2000, -1, -1, -1]
    raw = DataFrame((; datetime = day .+ offsets, duration = durations))
    df = with_columns(
        raw, cast_datetime(col("datetime"); time_unit = :ns), cast(col("duration"), Polars.Nanosecond)
    )
    # one file of one row group for each pair of rows, those of `skipped` without their pages
    function batches(skipped)
        dir = mktempdir()
        for i in 1:5
            path = joinpath(dir, "$i.parquet")
            write_parquet(path, Polars.slice(df, 2i - 2, 2))
            i in skipped || continue
            bytes = read(path)
            bytes[5:(end - 8 - length(_pq_footer(path)))] .= 0xff
            write(path, bytes)
        end
        return dir
    end
    path = batches([1, 3, 4, 5])
    nanos(out, column) = collect(select(out, cast(col(column), Int64))[column])
    # a `DateTime` literal is in nanoseconds here, py-polars' is in microseconds, and a comparison is
    # made in the coarser of the two units
    out = collect(filter(scan_parquet(path), col("datetime") == DateTime(2026)))
    @test nanos(out, "datetime") == [day]
    in_us(offset) = cast_datetime(lit(day ÷ 1000 + offset); time_unit = :us)
    out = collect(filter(scan_parquet(path), col("datetime") == in_us(0)))
    @test nanos(out, "datetime") == [day, day + 999]
    path = batches([1, 4, 5])
    out = collect(filter(scan_parquet(path), is_between(col("datetime"), in_us(0), in_us(1))))
    @test nanos(out, "datetime") == day .+ [0, 999, 1000, 1999]
    @test nanos(out, "duration") == [0, 999, 1000, 1999]
    @test_throws PolarsError collect(scan_parquet(path))
end
