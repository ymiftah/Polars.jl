# Ports of py-polars' streaming tests: the streaming engine against expected values or the in-memory
# engine.

_st_stream(q) = collect(q; engine = :streaming)
_st_names(df) = String.(collect(names(df)))
_st_rows(df) = collect(zip((collect(df[n]) for n in _st_names(df))...))

function _st_reprs(df)
    columns = Any[collect(df[n]) for n in _st_names(df)]
    return String[repr(Any[c[i] for c in columns]) for i in 1:size(df, 1)]
end

# Same column names, dtypes and rows, as `assert_frame_equal` does.
function _streaming_same(a, b; ordered = true)
    _st_names(a) == _st_names(b) || return false
    all(eltype(collect(a[n])) == eltype(collect(b[n])) for n in _st_names(a)) || return false
    # Rows as text: sorting tuples would be compiled anew for every combination of column types.
    x, y = _st_reprs(a), _st_reprs(b)
    return ordered ? x == y : sort(x) == sort(y)
end

_st_engines(q; kw...) = _streaming_same(_st_stream(q), collect(q; engine = :in_memory); kw...)

_st_dict(df) = Dict(n => collect(df[n]) for n in _st_names(df))
_st_is(df, expected::Pair...) =
    _st_names(df) == [String(first(p)) for p in expected] &&
    all(isequal(collect(df[String(k)]), v) for (k, v) in expected)

# Stands in for py-polars' `io/files/foods*.csv`: ties in every column but the last.
_st_foods(offset = 0) = DataFrame(
    (;
        category = [("vegetables", "seafood", "meat", "fruit")[mod1(7i + offset, 4)] for i in 1:27],
        calories = [20 + 10 * mod(5i + offset, 11) for i in 1:27],
        fats_g = [Float64(mod(3i + offset, 5)) / 2 for i in 1:27],
        sugars_g = [mod(11i + offset, 13) for i in 1:27],
    )
)

function _st_foods_dir(write, ext)
    dir = mktempdir()
    frames = [_st_foods(k) for k in 0:1]
    for (k, df) in enumerate(frames)
        write(joinpath(dir, "foods$(k - 1).$ext"), df)
    end
    return dir, frames
end

# py-polars: streaming/test_streaming.py::test_streaming_categoricals_5921
@testset "streaming: group_by a categorical, then sort" begin
    df = DataFrame((; X = ["a", "a", "a", "b", "b"], Y = [2, 2, 2, 1, 1]))
    q = sort(
        agg(group_by(with_columns(lazy(df), cast_categorical(col("X"))), col("X")), min(col("Y"))),
        col("Y"); rev = true,
    )
    for out in (_st_stream(q), collect(q))
        @test nonmissingtype.(eltype.((out[:X], out[:Y]))) == (String, Int64)
        @test _st_is(out, :X => ["a", "b"], :Y => [2, 1])
    end
end

# py-polars: streaming/test_streaming.py::test_streaming_block_on_literals_6054
@testset "streaming: group_by after adding a literal column" begin
    df = DataFrame((; col_1 = repeat([0, 1]; inner = 5)))
    q = agg(
        group_by(with_columns(lazy(df), alias(lit(collect(0:9)), "col_2")), col("col_1")),
        first(col("col_2")),
    )
    @test _st_is(sort(_st_stream(q), "col_1"), :col_1 => [0, 1], :col_2 => [0, 5])
end

# py-polars: streaming/test_streaming.py::test_streaming_streamable_functions
@testset "streaming: an elementwise map_batches runs on several batches" begin
    n = 500_000
    calls = Threads.Atomic{Int}(0)
    f = s -> (Threads.atomic_add!(calls, 1); collect(s))
    q = with_columns(
        lazy(DataFrame((; a = collect(1:n)))),
        alias(map_batches(f, col("a"); return_type = Int64, elementwise = true), "b"),
    )
    out = _st_stream(q)
    @test collect(out[:a]) == 1:n
    @test collect(out[:b]) == 1:n
    @test calls[] > 1
end

# py-polars: streaming/test_streaming.py::test_cross_join_stack
@testset "streaming: head of a huge cross join stops early" begin
    a = lazy(DataFrame((; a = collect(0:99_999))))
    # 10^10 rows: it can only finish if the join stops after the head.
    out = _st_stream(head(crossjoin(a, a), 5))
    @test size(out) == (5, 2)
end

# py-polars: streaming/test_streaming.py::test_streaming_literal_expansion
@testset "streaming: literals are broadcast, also as group keys" begin
    q = select(
        lazy(DataFrame((; y = ["a", "b"], z = [1, 2]))),
        alias(lit("constant"), "x"), col("y"), col("z"),
    )
    @test _st_is(_st_stream(q), :x => ["constant", "constant"], :y => ["a", "b"], :z => [1, 2])
    r = sort(agg(group_by(q, col("x"), col("y")), mean(col("z"))), col("y"))
    @test _st_is(_st_stream(r), :x => ["constant", "constant"], :y => ["a", "b"], :z => [1.0, 2.0])
    @test _st_is(collect(agg(group_by(q, col("x")), mean(col("z")))), :x => ["constant"], :z => [1.5])
end

# py-polars: streaming/test_streaming.py::test_streaming_apply
@testset "streaming: map_elements" begin
    q = select(lazy(DataFrame((; a = [1, 2]))), map_elements(x -> 2x, col("a"); return_type = Int64))
    @test _st_is(_st_stream(q), :a => [2, 4])
end

# py-polars: streaming/test_streaming.py::test_streaming_sortedness_propagation_9494
@testset "streaming: group_by_dynamic after sort" begin
    df = DataFrame((; when = [Date(2023, 5, 10), Date(2023, 5, 20), Date(2023, 6, 10)], what = [1, 2, 3]))
    q = agg(group_by_dynamic(sort(lazy(df), col("when")), col("when"); every = "1mo"), sum(col("what")))
    @test _st_is(_st_stream(q), :when => [Date(2023, 5, 1), Date(2023, 6, 1)], :what => [3, 3])
end

# py-polars: streaming/test_streaming.py::test_streaming_generic_left_and_inner_join_from_disk
@testset "streaming: left and inner joins of parquet files" begin
    n = 200_000
    columns = (; (Symbol(:x, i) => [mod(j * (2i + 1), 1009) / 1009 for j in 0:(n - 1)] for i in 0:9)..., id = collect(0:(n - 1)))
    df0 = DataFrame(columns)
    order = [mod(j * 7919, n) + 1 for j in 0:(n - 1)]
    df1 = DataFrame(map(v -> v[order], columns))
    p0, p1 = write_temp_parquet(df0), write_temp_parquet(df1)
    lf0 = scan_parquet(p0)
    lf1 = select(scan_parquet(p1), suffix(col("*"), "_r"))
    for join in (leftjoin, innerjoin)
        q = join(lf0, lf1, col("id"), col("id_r"))
        out, expected = sort(_st_stream(q), "id"), sort(collect(q), "id")
        @test _streaming_same(out, expected)
        @test collect(out["x3_r"]) == collect(out["x3"])
    end
end

# py-polars: streaming/test_streaming.py::test_streaming_9776
@testset "streaming: group_by keys with a missing value" begin
    df = DataFrame((; col_1 = fill("a", 1000), ID = [missing; fill("a", 999)]))
    for maintain_order in (true, false)
        q = filter(
            agg(group_by(lazy(df), col("col_1"), col("ID"); maintain_order), alias(len(), "len")),
            col("col_1") == "a",
        )
        for out in (collect(q), _st_stream(q))
            rows = _st_rows(out)
            maintain_order || sort!(rows; by = r -> (r[1], !ismissing(r[2])))
            @test isequal(rows, [("a", missing, 1), ("a", "a", 999)])
        end
    end
end

# py-polars: streaming/test_streaming.py::test_stream_empty_file
@testset "streaming: empty parquet file keeps its schema" begin
    path = write_temp_parquet(DataFrame((; KLN_NR = String[])))
    out = _st_stream(scan_parquet(path))
    @test _st_names(out) == ["KLN_NR"]
    @test nonmissingtype(eltype(out[:KLN_NR])) == String
    @test size(out) == (0, 1)
end

# py-polars: streaming/test_streaming.py::test_streaming_empty_df
@testset "streaming: join of categoricals filtered to nothing" begin
    df = select(
        DataFrame((; a = ["a", "b", "c", "b", "a", "a"], b = ["b", "c", "c", "b", "a", "c"])),
        cast_categorical(col("a")), cast_categorical(col("b")),
    )
    out = _st_stream(filter(innerjoin(lazy(df), lazy(df), col("a")), lit(false)))
    @test _st_names(out) == ["a", "b", "b_right"]
    @test size(out) == (0, 3)
end

# py-polars: streaming/test_streaming.py::test_streaming_duplicate_cols_5537
@testset "streaming: with_columns overwriting and adding columns" begin
    df = DataFrame((; a = [1, 2, 3], b = [1, 2, 3]))
    q = with_columns(lazy(df), alias(col("a") * 2, "foo"), col("a") * 3)
    @test _st_is(_st_stream(q), :a => [3, 6, 9], :b => [1, 2, 3], :foo => [2, 4, 6])
end

# py-polars: streaming/test_streaming.py::test_null_sum_streaming_10455
@testset "streaming: sum of an all-missing column per group is zero" begin
    df = DataFrame((; x = fill(1, 10), y = Vector{Union{Missing, Float32}}(missing, 10)))
    out = _st_stream(agg(group_by(lazy(df), col("x")), sum(col("y"))))
    @test nonmissingtype(eltype(out[:y])) == Float32
    @test _st_is(out, :x => [1], :y => [0.0f0])
end

# py-polars: streaming/test_streaming.py::test_boolean_agg_schema
@testset "streaming: the max of booleans is a Bool" begin
    df = DataFrame((; x = [1, 1, 1], y = [false, true, false]))
    q = agg(group_by(lazy(df), col("x")), alias(max(col("y")), "max_y"))
    sch = collect_schema(q)
    @test sch.names == (:x, :max_y)
    @test nonmissingtype.(sch.types) == (Int64, Bool)
    for engine in (:streaming, :in_memory)
        out = collect(q; engine)
        @test Tables.schema(out).names == sch.names
        @test nonmissingtype.(Tables.schema(out).types) == nonmissingtype.(sch.types)
    end
end

# py-polars: streaming/test_streaming.py::test_streaming_csv_headers_but_no_data_13770
@testset "streaming: CSV with a header and no rows" begin
    path = joinpath(mktempdir(), "header_no_data.csv")
    write(path, "name,age\n")
    out = _st_stream(head(scan_csv(path; schema_overrides = Dict("name" => String, "age" => Int32))))
    @test size(out) == (0, 2)
    @test _st_names(out) == ["name", "age"]
    @test nonmissingtype.(Tables.schema(out).types) == (String, Int32)
end

# py-polars: streaming/test_streaming.py::test_streaming_with_hconcat
@testset "streaming: group_by over a horizontal concat of scans" begin
    p1 = write_temp_parquet(DataFrame((; id = [0, 0, 1, 1, 2, 2], x = [0.0, 1, 2, 3, 4, 5])))
    p2 = write_temp_parquet(DataFrame((; y = [6.0, 7, 8, 9, 10, 11])))
    lf = concat([scan_parquet(p1), scan_parquet(p2)]; how = :horizontal)
    q = sort(agg(group_by(lf, col("id")), mean(col("x")), mean(col("y"))), col("id"))
    @test _st_is(_st_stream(q), :id => [0, 1, 2], :x => [0.5, 2.5, 4.5], :y => [6.5, 8.5, 10.5])
end

# py-polars: streaming/test_streaming.py::test_elementwise_identification_in_ternary_15767
@testset "streaming: is_in inside when/then sinks" begin
    lf = lazy(DataFrame((; a = [1])))
    path = joinpath(mktempdir(), "1")
    sink_parquet(with_columns(lf, alias(is_in(col("a"), [1, 2, 3]), "b")), path)
    @test _st_is(read_parquet(path), :a => [1], :b => [true])
    sink_parquet(with_columns(lf, alias(when(is_in(col("a"), [1, 2, 3]), col("a"), lit(missing)), "b")), path)
    @test _st_is(read_parquet(path), :a => [1], :b => [1])
end

# py-polars: streaming/test_streaming.py::test_streaming_temporal_17669
@testset "streaming: dtypes of Dt.date and Dt.time" begin
    lf = select(lazy(DataFrame((; a = [1, 2, 3]))), cast(col("a"), DateTime; time_unit = :us))
    out = _st_stream(with_columns(lf, alias(Dt.date(col("a")), "b"), alias(Dt.time(col("a")), "c")))
    @test _st_names(out) == ["a", "b", "c"]
    @test nonmissingtype.(Tables.schema(out).types) == (DateTime, Date, Dates.Time)
end

# py-polars: streaming/test_streaming.py::test_i128_sum_reduction
@testset "streaming: sum of an Int128 column" begin
    # An Int128 column can't be made from Julia values (limitations.md): a CSV file with a number too
    # large for an Int64 gives one.
    path = joinpath(mktempdir(), "i128.csv")
    write(path, "a\n1\n2\n3\n10000000000000000000\n")
    lf = filter(scan_csv(path), col("a") < 100)
    @test nonmissingtype(only(collect_schema(lf).types)) == Int128
    out = _st_stream(select(lf, sum(col("a"))))
    @test nonmissingtype(eltype(out[:a])) == Int128
    @test collect(out[:a]) == [6]
end

# py-polars: streaming/test_streaming.py::test_streaming_boolean_multiply_unique_24609, ::test_streaming_boolean_multiply_dtype_24609
@testset "streaming: a Bool times a number" begin
    lf = with_columns(lazy(DataFrame((; a = [true]))), alias(col("a") * 2, "x"))
    @test _st_engines(unique(lf, ["a"]); ordered = false)
    @test Tables.schema(_st_stream(lf)).types == Tables.schema(collect(lf)).types
    @test _st_is(_st_stream(lf), :a => [true], :x => [2])
end

# py-polars: streaming/test_streaming.py::test_streaming_str_replace_scalar_pattern_26789
@testset "streaming: Strings.replace with a column's first value as the pattern" begin
    df = DataFrame((; foo = ["123 bla 45 asd", "xyz 678 910t"], value = ["A", "B"]))
    q = select(lazy(df), Strings.replace(col("foo"), first(col("foo")), col("value")))
    @test _st_is(_st_stream(q), :foo => ["A", "xyz 678 910t"])
end

# py-polars: streaming/test_streaming.py::test_streaming_strptime_infer_datetime, ::test_streaming_strptime_infer_date
# py-polars: streaming/test_streaming.py::test_streaming_strptime_infer_all_null, ::test_streaming_strptime_infer_leading_nulls
@testset "streaming: str to date and datetime without a format" begin
    # Long enough to be split into several parts, each of which guesses the format.
    n = 250_000
    for (values, parse, first_value) in (
            (["2020-01-01 00:00:00", "2021-06-15 12:30:00"], Strings.to_datetime, DateTime(2020)),
            (["2020-01-01", "2021-06-15", "2022-12-31"], Strings.to_date, Date(2020)),
            ([missing, missing, "2020-01-01", "2021-06-15"], Strings.to_date, missing),
        )
        for repeated in (values, repeat(values; inner = n))
            q = select(lazy(DataFrame((; s = repeated))), parse(col("s")))
            out = _st_stream(q)
            @test _streaming_same(out, collect(q))
            @test isequal(first(collect(out[:s])), first_value)
        end
    end
    q = select(lazy(DataFrame((; s = Union{Missing, String}[missing, missing, missing]))), Strings.to_date(col("s")))
    out = _st_stream(q)
    @test all(ismissing, collect(out[:s]))
    @test nonmissingtype(eltype(out[:s])) == Date
end

# py-polars: streaming/test_streaming.py::test_streaming_hconcat_strict_27372
@testset "streaming: horizontal concat of a computed and a plain column" begin
    data = select(lazy(DataFrame((; ct = [1, 2, 3]))), cast(col("ct"), UInt8))
    zero_ = Lists.get(implode(lit(UInt8(0))), 0)
    lf = concat([select(data, alias(xor(col("ct"), zero_), "x")), data]; how = :horizontal)
    @test _st_engines(lf)
    @test _st_is(_st_stream(lf), :x => UInt8[1, 2, 3], :ct => UInt8[1, 2, 3])
end

# py-polars: streaming/test_streaming_categoricals.py::test_streaming_nested_categorical
@testset "streaming: group_by first of a list of categoricals" begin
    df = DataFrame((; numbers = [1, 1, 2], cat = [["str"], ["foo"], ["bar"]]))
    lf = with_columns(lazy(df), Lists.apply(col("cat"), cast_categorical(Polars.element())))
    q = sort(agg(group_by(lf, col("numbers")), first(col("cat"))), col("numbers"))
    out = _st_stream(q)
    @test collect(out[:numbers]) == [1, 2]
    @test collect.(collect(out[:cat])) == [["str"], ["bar"]]
end

# py-polars: streaming/test_streaming_categoricals.py::test_streaming_cat_14933
@testset "streaming: left join bringing in an all-missing categorical" begin
    df1 = lazy(DataFrame((; a = UInt32[0])))
    df2 = select(
        lazy(DataFrame((; a = UInt32[0, 1], l = Union{Missing, String}[missing, missing]))),
        col("a"), cast_categorical(col("l")),
    )
    out = _st_stream(leftjoin(df1, df2, col("a")))
    @test _st_is(out, :a => UInt32[0], :l => [missing])
end

# py-polars: streaming/test_streaming_cse.py::test_cse_expr_selection_streaming
@testset "streaming: common subexpressions in select and with_columns" begin
    v = [1, 2, 3, 4]
    q = lazy(DataFrame((; a = v, b = v, c = v)))
    derived = col("a") * col("b")
    derived2 = derived * derived
    exprs = [alias(derived, "d1"), alias(derived2, "d2"), alias(derived2 * 10, "d3")]
    d = (:d1 => [1, 4, 9, 16], :d2 => [1, 16, 81, 256], :d3 => [10, 160, 810, 2560])
    @test _st_is(_st_stream(select(q, exprs...)), d...)
    @test _st_is(_st_stream(with_columns(q, exprs...)), :a => v, :b => v, :c => v, d...)
end

# py-polars: streaming/test_streaming_cse.py::test_cse_expr_group_by
@testset "streaming: common subexpressions in agg" begin
    v = [1, 2, 3, 4]
    derived = col("a") * col("b")
    q = sort(
        agg(
            group_by(lazy(DataFrame((; a = v, b = v, c = v))), col("a")),
            alias(sum(derived), "sum"), alias(min(derived), "min"),
        ),
        col("min"),
    )
    @test occursin("__POLARS_CSER", Polars.explain(q))
    for engine in (:streaming, :in_memory)
        @test _st_is(collect(q; engine), :a => v, :sum => [1, 4, 9, 16], :min => [1, 4, 9, 16])
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_sorted_fast_path_nulls_10273
@testset "streaming: group_by a sorted key that ends in missing values" begin
    df = DataFrame((; x = [repeat(0:3; inner = 100); fill(missing, 100)]))
    q = agg(group_by(sort(lazy(df), col("x"); nulls_last = true), col("x")), alias(len(), "len"))
    out = sort(_st_stream(q), "x")
    @test _st_is(out, :x => [missing, 0, 1, 2, 3], :len => fill(100, 5))
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_types
@testset "streaming: first, last, min, max, mean and sum per dtype" begin
    df = DataFrame(
        (;
            person_id = [1, 1], year = [1995, 1995], person_name = ["bob", "foo"],
            bool = [true, false], date = [Date(2022, 1, 1), Date(2022, 1, 1)],
        )
    )
    aggs = [
        alias(first(col("person_name")), "str_first"), alias(last(col("person_name")), "str_last"),
        alias(first(col("bool")), "bool_first"), alias(last(col("bool")), "bool_last"),
        alias(mean(col("bool")), "bool_mean"), alias(sum(col("bool")), "bool_sum"),
        alias(first(col("date")), "date_first"), alias(last(col("date")), "date_last"),
        alias(min(col("date")), "date_min"), alias(max(col("date")), "date_max"),
    ]
    d = Date(2022, 1, 1)
    out_names = [
        "str_first", "str_last", "bool_first", "bool_last", "bool_mean", "bool_sum",
        "date_first", "date_last", "date_min", "date_max",
    ]
    for by in (["person_id"], ["year"], ["date"], ["person_id", "year"])
        q = select(agg(group_by(lazy(df), map(col, by)...), aggs...), map(col, out_names)...)
        out = _st_stream(q)
        @test _st_names(out) == out_names
        @test nonmissingtype.(Tables.schema(out).types) ==
            (String, String, Bool, Bool, Float64, UInt32, Date, Date, Date, Date)
        @test isequal(_st_rows(out), [("bob", "foo", true, false, 0.5, UInt32(1), d, d, d, d)])
    end
    duplicated = agg(
        group_by(lazy(df), col("person_id")),
        alias(first(col("person_name")), "str_first"), alias(last(col("person_name")), "str_last"),
        alias(mean(col("person_name")), "str_mean"), alias(first(col("bool")), "bool_first"),
        alias(last(col("bool")), "bool_first"),
    )
    @test_throws PolarsError _st_stream(duplicated)
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_min_max
@testset "streaming: group_by min and max" begin
    df = DataFrame((; person_id = 1:6 |> collect, year = [1995, 1995, 1995, 2, 2, 2]))
    q = agg(
        group_by(lazy(df), col("year")),
        alias(min(col("person_id")), "min"), alias(max(col("person_id")), "max"),
    )
    for out in (collect(q), _st_stream(q))
        out = sort(out, "year")
        @test collect(out[:min]) == [4, 1]
        @test collect(out[:max]) == [6, 3]
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_non_streaming_gb
@testset "streaming: group_by agrees with the in-memory engine" begin
    df = DataFrame((; a = [mod(7i + div(i, 3), 20) for i in 1:100]))
    q = sort(agg(group_by(lazy(df), col("a")), alias(len(), "len")), col("a"))
    @test _st_engines(q)
    s = with_columns(lazy(df), cast(col("a"), String))
    @test _st_engines(sort(agg(group_by(s, col("a")), alias(len(), "len")), col("a")))
    b = with_columns(lazy(df), alias(col("a"), "b"))
    q = agg(group_by(b, col("a"), col("b")), alias(len(), "len"), alias(sum(col("a")), "sum_a"))
    @test _st_engines(sort(q, col("a")))
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_sorted_fast_path
@testset "streaming: group_by a sorted Int8 key" begin
    a = Int8.(sort([mod(13i + div(i, 7), 20) for i in 1:80]))
    df = with_row_index(lazy(DataFrame((; a))), "index")
    for engine in (:streaming, :in_memory)
        results = map((df, sort(df, col("a")))) do lf
            q = agg(
                group_by(lf, col("a")),
                alias(first(col("a")), "first"), alias(last(col("a")), "last"),
                alias(sum(col("a")), "sum"), alias(mean(col("a")), "mean"),
                alias(Base.count(col("a")), "count"), alias(min(col("a")), "min"),
                alias(max(col("a")), "max"),
            )
            collect(sort(q, col("a")); engine)
        end
        @test _streaming_same(results[1], results[2])
        keys = sort(unique(a))
        @test collect(results[1][:sum]) == [sum(Int64, a[a .== k]) for k in keys]
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_slice_out_of_bounds_28554
@testset "streaming: a slice past the groups is empty" begin
    q = agg(group_by(lazy(DataFrame((; k = [1], a = [1]))), col("k")), alias(sum(col("a")), "s"))
    q = slice(q, 2, 1)
    @test size(_st_stream(q)) == (0, 2)
    @test _st_engines(q)
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_ooc_q1, ::test_streaming_group_by_ooc_q2
# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_ooc_q3
@testset "streaming: first and last per group" begin
    a = [mod(3i + div(i, 10), 10) for i in 0:99]
    aggs = [alias(first(col("a")), "a_first"), alias(last(col("a")), "a_last")]
    for (values, expected) in ((a, collect(0:9)), (string.(a), string.(0:9)))
        q = sort(agg(group_by(lazy(DataFrame((; a = values))), col("a")), aggs...), col("a"))
        @test _st_is(_st_stream(q), :a => expected, :a_first => expected, :a_last => expected)
    end
    q = sort(agg(group_by(lazy(DataFrame((; a, b = a))), col("a"), col("b")), aggs...), col("a"))
    e = collect(0:9)
    @test _st_is(_st_stream(q), :a => e, :b => e, :a_first => e, :a_last => e)
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_struct_key
@testset "streaming: group_by a struct key" begin
    df = DataFrame((; A = [1, 2, 3, 2], B = ["google", "ms", "apple", "ms"], C = [2, 3, 4, 3]))
    lf = with_columns(lazy(df), alias(as_struct(col("A"), col("C")), "tuples"))
    q = sort(agg(group_by(lf, col("tuples")), alias(len(), "len"), first(col("B"))), col("B"))
    out = _st_stream(q)
    @test _st_names(out) == ["tuples", "len", "B"]
    @test [(t.A, t.C) for t in collect(out[:tuples])] == [(3, 4), (1, 2), (2, 3)]
    @test collect(out[:len]) == [1, 1, 2]
    @test collect(out[:B]) == ["apple", "google", "ms"]
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_all_numeric_types_stability_8570
@testset "streaming: sum per group keeps the total for every integer type" begin
    m = n = 1000
    y = [mod(7i + div(i, 11), 10) for i in 1:m]
    z = [mod(div(i, 3), 2) for i in 1:m]
    dfc = crossjoin(DataFrame((; x = collect(0:(n - 1)))), DataFrame((; y, z)))
    total = n * sum(z)
    for keys in (["x", "y"], ["z"])
        for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Bool)
            q = agg(
                group_by(with_columns(lazy(dfc), cast(col("z"), T)), map(col, keys)...),
                alias(sum(col("z")), "z_sum"),
            )
            @test sum(Int128, collect(_st_stream(q)[:z_sum])) == total
        end
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_categorical_aggregate
@testset "streaming: first of a categorical key per group" begin
    a = ["a", "a", "b", "b", "c", "c", missing, missing]
    b = collect(Date(2023, 4, 28):Day(1):Date(2023, 5, 5))
    lf = with_columns(lazy(DataFrame((; a, b))), cast_categorical(col("a")))
    q = agg(group_by(lf, col("a"), col("b")), alias(first(col("a")), "sum"))
    out = sort(_st_stream(q), "b")
    @test _st_is(out, :a => a, :b => b, :sum => a)
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_list_9758
@testset "streaming: group_by a list key" begin
    q = agg(group_by(lazy(DataFrame((; a = [[1, 2]]))), col("a")))
    out = _st_stream(q)
    @test _st_names(out) == ["a"]
    @test collect.(collect(out[:a])) == [[1, 2]]
end

# py-polars: streaming/test_streaming_group_by.py::test_group_by_min_max_string_type
@testset "streaming: min and max of strings per group" begin
    df = DataFrame((; a = [1, 1, 2, 2, 2], b = ["a", "b", "c", "d", missing]))
    q = agg(group_by(lazy(df), col("a")), alias(min(col("b")), "min"), alias(max(col("b")), "max"))
    for engine in (:streaming, :in_memory)
        @test _st_is(sort(collect(q; engine), "a"), :a => [1, 2], :min => ["a", "c"], :max => ["b", "d"])
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_literal
@testset "streaming: group_by a literal" begin
    df = lazy(DataFrame((; a = collect(0:19))))
    for literal in (true, "foo", 1)
        q = agg(group_by(df, lit(literal)), alias(Base.count(col("a")), "a_count"), alias(sum(col("a")), "a_sum"))
        @test _st_is(_st_stream(q), :literal => [literal], :a_count => [20], :a_sum => [190])
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_group_by_multiple_keys_one_literal
@testset "streaming: group_by a column and a literal" begin
    df = DataFrame((; a = [1, 1, 2], b = [4, 5, 6]))
    q = sort(agg(group_by(lazy(df), col("a"), lit(1)), max(col("b"))), col("a"), col("b"))
    for engine in (:streaming, :in_memory)
        @test _st_is(collect(q; engine), :a => [1, 2], :literal => [1, 1], :b => [5, 6])
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_null_count
@testset "streaming: count skips missing values" begin
    df = DataFrame((; g = fill(1, 6), a = repeat(["yes", missing], 3)))
    q = agg(group_by(lazy(df), col("g")), Base.count(col("a")))
    @test _st_is(_st_stream(q), :g => [1], :a => [3])
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_binary_15116
@testset "streaming: group_by a binary key" begin
    strs = ["A", "A", "BB", "BB", "CCCC", "CCCC", "DDDDDDDD", "DDDDDDDD", "EEEEEEEEEEEEEEEE", "A"]
    lf = select(lazy(DataFrame((; str = strs))), cast(col("str"), Vector{UInt8}))
    q = sort(agg(group_by(lf, col("str")), alias(len(), "count")), col("str"))
    out = _st_stream(q)
    @test collect.(collect(out[:str])) == codeunits.(["A", "BB", "CCCC", "DDDDDDDD", "EEEEEEEEEEEEEEEE"])
    @test collect(out[:count]) == [3, 2, 2, 2, 1]
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_convert_15380
@testset "streaming: a single group of as many rows as the partition limit" begin
    q = agg(group_by(lazy(DataFrame((; a = fill(1, 15)))), alias(col("a"), "b")), alias(len(), "len"))
    @test _st_is(_st_stream(q), :b => [1], :len => [15])
    @test _st_is(collect(q), :b => [1], :len => [15])
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_boolean_mean_15610
@testset "streaming: mean of booleans per group" begin
    for offset in (-1, 3), engine in (:streaming, :in_memory)
        k = (15 + offset) ÷ 3
        df = DataFrame((; a = repeat([true, false, true]; inner = k), b = repeat([true, false, false]; inner = k)))
        q = sort(agg(group_by(lazy(df), col("a")), alias(mean(col("b")), "c")), col("a"))
        @test _st_is(collect(q; engine), :a => [false, true], :c => [0.0, 0.5])
    end
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_all_null_21593
@testset "streaming: group_by all columns, some of them all missing" begin
    df = DataFrame((; col_1 = ["A", "B", "C", "D"], col_2 = ["test", missing, missing, missing]))
    out = _st_stream(agg(group_by(lazy(df), col("*"))))
    @test _streaming_same(out, df; ordered = false)
end

# py-polars: streaming/test_streaming_group_by.py::test_streaming_group_by_nested_agg_fallback
@testset "streaming: sum of len in agg" begin
    n = 1001
    df = DataFrame((; id = collect(0:(n - 1)), key = [i < n ÷ 3 ? "aaa" : "bbb" for i in 0:(n - 1)]))
    q = sort(agg(group_by(lazy(df), col("key")), sum(Base.count(col("id")))), col("key"))
    @test _st_is(_st_stream(q), :key => ["aaa", "bbb"], :id => [n ÷ 3, n - n ÷ 3])
end

# py-polars: streaming/test_streaming_io.py::test_streaming_parquet_glob_5900
@testset "streaming: first of every column of a parquet glob" begin
    df = kitchen_sink_df()
    path = write_temp_parquet(df; name = "small.parquet")
    pattern = joinpath(dirname(path), "small*.parquet")
    out = _st_stream(select(scan_parquet(pattern), first(col("*"))))
    @test size(out) == (1, size(df, 2))
    @test _streaming_same(out, head(df, 1))
end

# py-polars: streaming/test_streaming_io.py::test_scan_slice_streaming
@testset "streaming: head of a CSV file and of a glob" begin
    dir, frames = _st_foods_dir(write_csv, "csv")
    for path in (joinpath(dir, "foods0.csv"), joinpath(dir, "foods*.csv"))
        out = _st_stream(head(scan_csv(path), 5))
        @test _streaming_same(out, head(frames[1], 5))
    end
end

# py-polars: streaming/test_streaming_io.py::test_scan_csv_overwrite_small_dtypes
@testset "streaming: CSV scan with a small integer override" begin
    foods = _st_foods()
    path = write_temp_csv(foods)
    for T in (Int8, UInt8, Int16, UInt16)
        out = _st_stream(scan_csv(path; schema_overrides = Dict("sugars_g" => T)))
        @test nonmissingtype.(Tables.schema(out).types) == (String, Int64, Float64, T)
        @test collect(out[:sugars_g]) == collect(foods[:sugars_g])
    end
end

# py-polars: streaming/test_streaming_io.py::test_sink_parquet, ::test_sink_ipc, ::test_sink_csv
@testset "streaming: sinking a parquet scan" begin
    df = DataFrame(
        (; id = [1, 2, 3], name = ["a", missing, "c"], value = [1.5, 2.5, missing], flag = [true, false, true])
    )
    source = write_temp_parquet(df)
    dir = mktempdir()
    for (sink, read, ext) in (
            (sink_parquet, read_parquet, "parquet"), (sink_ipc, read_ipc, "ipc"), (sink_csv, read_csv, "csv"),
        )
        target = joinpath(dir, "sink.$ext")
        sink(scan_parquet(source), target)
        @test _streaming_same(read(target), df)
    end
end

# py-polars: streaming/test_streaming_io.py::test_sink_parquet_10115
@testset "streaming: sink of a join with a projection" begin
    source = write_temp_parquet(DataFrame((; x = [1], y = ["foo"])))
    joiner = lazy(DataFrame((; y = ["foo"], z = ["_"])))
    target = joinpath(mktempdir(), "out.parquet")
    sink_parquet(select(leftjoin(scan_parquet(source), joiner, col("y")), col("x"), col("y"), col("z")), target)
    @test _st_is(read_parquet(target), :x => [1], :y => ["foo"], :z => ["_"])
end

# py-polars: streaming/test_streaming_io.py::test_sink_csv_14494
@testset "streaming: sink_csv of no rows writes the header" begin
    target = joinpath(mktempdir(), "sink.csv")
    sink_csv(filter(lazy(DataFrame((; c = [1, 2, 3]))), col("c") > 10), target)
    @test _st_names(read_csv(target)) == ["c"]
    @test size(read_csv(target)) == (0, 1)
end

# py-polars: streaming/test_streaming_io.py::test_sink_csv_exception_for_separator, ::test_sink_csv_exception_for_quote
@testset "streaming: sink_csv separator and quote_char are single characters" begin
    lf = lazy(DataFrame((; dummy = ["abc"])))
    path = joinpath(mktempdir(), "path")
    for value in ("abc", "")
        @test_throws TypeError sink_csv(lf, path; separator = value)
        @test_throws TypeError sink_csv(lf, path; quote_char = value)
    end
    @test_throws ArgumentError sink_csv(lf, path; separator = 'é')
    @test_throws ArgumentError sink_csv(lf, path; quote_char = 'é')
    @test !ispath(path)
end

# py-polars: streaming/test_streaming_io.py::test_sink_csv_nested_data
@testset "streaming: sink_csv refuses nested data" begin
    lf = lazy(DataFrame((; list = [[1, 2, 3, 4, 5]])))
    path = joinpath(mktempdir(), "data.csv")
    @test_throws PolarsError sink_csv(lf, path)
    @test !ispath(path)
end

# py-polars: streaming/test_streaming_io.py::test_scan_csv_only_header_10792
@testset "streaming: CSV of only a header" begin
    path = joinpath(mktempdir(), "only_header.csv")
    write(path, "Name,Address\n")
    out = _st_stream(scan_csv(path))
    @test _st_names(out) == ["Name", "Address"]
    @test size(out) == (0, 2)
end

# py-polars: streaming/test_streaming_io.py::test_streaming_cross_join_schema
@testset "streaming: sink of a cross join" begin
    path = joinpath(mktempdir(), "temp.parquet")
    sink_parquet(crossjoin(lazy(DataFrame((; a = [1, 2]))), lazy(DataFrame((; b = ["b"])))), path)
    @test _st_is(read_parquet(path; parallel = :none), :a => [1, 2], :b => ["b", "b"])
end

# py-polars: streaming/test_streaming_io.py::test_sink_ndjson_should_write_same_data
@testset "streaming: sink_ndjson of a CSV scan" begin
    source = write_temp_csv(_st_foods())
    target = joinpath(mktempdir(), "foods_test.ndjson")
    sink_ndjson(scan_csv(source), target)
    @test _streaming_same(read_ndjson(target), read_csv(source))
    @test _streaming_same(read_ndjson(target), _st_foods())
end

# py-polars: streaming/test_streaming_io.py::test_parquet_eq_statistics
@testset "streaming: equality filter over row groups" begin
    df = DataFrame((; idx = collect(100:199), part = collect(100:199) .÷ 25))
    path = joinpath(mktempdir(), "stats.parquet")
    write_parquet(path, df; statistics = true, row_group_size = 25)
    for engine in (:streaming, :in_memory), value in (50, 150, 210)
        out = collect(filter(scan_parquet(path), col("idx") == value); engine)
        @test _streaming_same(out, filter(df, col("idx") == value))
        @test collect(out[:idx]) == (value == 150 ? [150] : Int[])
    end
end

# py-polars: streaming/test_streaming_io.py::test_streaming_empty_parquet_16523
@testset "streaming: join with an empty parquet file" begin
    path = write_temp_parquet(DataFrame((; a = Int32[])))
    q = innerjoin(scan_parquet(path), lazy(DataFrame((; a = Int32[1]))), col("a"))
    @test size(_st_stream(q)) == (0, 1)
end

# py-polars: streaming/test_streaming_io.py::test_sink_phases
@testset "streaming: sink of a union of a hundred frames" begin
    df = DataFrame((; a = collect(1:7), b = ["some", "text", "over-here-is-very-long", "and", "some", "more", "text"]))
    ref = concat(fill(df, 100))
    lf = concat([lazy(df) for _ in 1:100])
    dir = mktempdir()
    for (sink, scan, ext) in (
            (sink_parquet, scan_parquet, "parquet"), (sink_csv, scan_csv, "csv"),
            (sink_ipc, scan_ipc, "ipc"), (sink_ndjson, scan_ndjson, "ndjson"),
        )
        path = joinpath(dir, "t.$ext")
        sink(lf, path)
        @test _streaming_same(collect(scan(path)), ref)
        sink(lf, path; maintain_order = false)
        @test _streaming_same(collect(scan(path)), ref; ordered = false)
    end
end

# py-polars: streaming/test_streaming_io.py::test_empty_sink_parquet_join_14863
@testset "streaming: join with a sunk empty parquet file" begin
    lf = lazy(DataFrame((; a = String[], b = String[], c = String[])))
    path = joinpath(mktempdir(), "empty.parquet")
    sink_parquet(lf, path)
    out = collect(innerjoin(lazy(DataFrame((; a = ["uno"]))), scan_parquet(path), col("a")))
    @test _st_names(out) == ["a", "b", "c"]
    @test size(out) == (0, 3)
    @test _streaming_same(out, collect(lf))
end

# py-polars: streaming/test_streaming_io.py::test_scan_non_existent_file_21527
@testset "streaming: sink of a file that does not exist" begin
    dir = mktempdir()
    target = joinpath(dir, "x.ipc")
    @test_throws PolarsError sink_ipc(scan_parquet(joinpath(dir, "a-file-that-does-not-exist")), target)
    @test !ispath(target)
end

# py-polars: streaming/test_streaming_join.py::test_streaming_full_outer_joins
@testset "streaming: full joins agree with the in-memory engine" begin
    frame(k) = lazy(DataFrame((; a = [mod(k * i + div(i, 7), 40) for i in 0:99], idx = collect(0:99))))
    for coalesce in (:keep_columns, :coalesce_columns)
        q = sort(outerjoin(frame(7), frame(11), col("a"); coalesce), col("idx"))
        @test _st_engines(q; ordered = false)
    end
end

# py-polars: streaming/test_streaming_join.py::test_streaming_joins
@testset "streaming: inner and left joins against a nested loop" begin
    key(k) = [mod(k * i + div(i, 7), 40) for i in 0:99]
    a1, a2, b = key(7), key(11), collect(0:99)
    left = sort(lazy(DataFrame((; a = a1, b))), col("a"))
    right = lazy(DataFrame((; a = a2, b)))
    # Upstream compares with pandas, without dtypes: the rows are what matters.
    function expected(how, matches)
        rows = Any[]
        for i in 1:100
            found = [j for j in 1:100 if matches(i, j)]
            for j in found
                push!(rows, (i, j))
            end
            how == :left && isempty(found) && push!(rows, (i, missing))
        end
        return rows
    end
    for (join, how) in ((innerjoin, :inner), (leftjoin, :left))
        out = _st_stream(sort(join(left, right, col("a")), col("a"), col("b"), col("b_right")))
        want = [(a1[i], b[i], ismissing(j) ? missing : b[j]) for (i, j) in expected(how, (i, j) -> a1[i] == a2[j])]
        @test _st_names(out) == ["a", "b", "b_right"]
        @test isequal(_st_rows(out), sort(want))

        out = _st_stream(sort(join(left, right, [col("a"), col("b")]), col("a"), col("b")))
        want = [(a1[i], b[i]) for (i, _) in expected(how, (i, j) -> a1[i] == a2[j] && b[i] == b[j])]
        @test _st_names(out) == ["a", "b"]
        @test isequal(_st_rows(out), sort(want))
    end
end

# py-polars: streaming/test_streaming_join.py::test_streaming_cross_join_empty
@testset "streaming: cross join with an empty frame" begin
    out = _st_stream(crossjoin(lazy(DataFrame((; col1 = ["a"]))), lazy(DataFrame((; col1 = String[])))))
    @test size(out) == (0, 2)
    @test _st_names(out) == ["col1", "col1_right"]
end

# py-polars: streaming/test_streaming_join.py::test_streaming_join_rechunk_12498
@testset "streaming: cross join of two ranges" begin
    q = crossjoin(lazy(DataFrame((; A = [0, 1]))), lazy(DataFrame((; B = [0, 1]))))
    @test _st_is(sort(_st_stream(q), ["B", "A"]), :A => [0, 1, 0, 1], :B => [0, 0, 1, 1])
end

# py-polars: streaming/test_streaming_join.py::test_join_null_matches
@testset "streaming: missing keys match only with nulls_equal" begin
    a = lazy(DataFrame((; idx_a = [0, 1, 2], a = [missing, 1, 2])))
    b = lazy(DataFrame((; idx_b = [0, 1, 2, 3], a = [missing, 2, 1, missing])))
    for ordered in (false, true), engine in (:in_memory, :streaming)
        run(q) = collect(q; engine)
        for (nulls_equal, ids) in ((true, [0, 1, 2]), (false, [1, 2]))
            out = collect(run(semijoin(a, b, col("a"); nulls_equal, maintain_order = ordered ? :left : :none))[:idx_a])
            @test (ordered ? out : sort(out)) == ids
        end
        out = run(innerjoin(a, b, col("a"); maintain_order = ordered ? :right : :none))
        @test _streaming_same(out, DataFrame((; idx_a = [2, 1], a = [2, 1], idx_b = [1, 2])); ordered)
        out = run(leftjoin(a, b, col("a"); maintain_order = ordered ? :left : :none))
        rows = [(0, missing, missing), (1, 1, 2), (2, 2, 1)]
        @test _st_names(out) == ["idx_a", "a", "idx_b"]
        @test isequal(ordered ? _st_rows(out) : sort(_st_rows(out)), rows)
        out = run(outerjoin(a, b, col("a"); maintain_order = ordered ? :right : :none))
        rows = [
            (missing, missing, 0, missing), (2, 2, 1, 2), (1, 1, 2, 1),
            (missing, missing, 3, missing), (0, missing, missing, missing),
        ]
        @test _st_names(out) == ["idx_a", "a", "idx_b", "a_right"]
        # The streaming engine puts the rows without a match in any order (limitations.md).
        if ordered && engine == :in_memory
            @test isequal(_st_rows(out), rows)
        else
            @test isequal(sort(_st_rows(out)), sort(rows))
        end
    end
end

# py-polars: streaming/test_streaming_join.py::test_join_null_matches_multiple_keys
@testset "streaming: joins on two keys with missing values" begin
    a = lazy(DataFrame((; a = [missing, 1, 2], idx = [0, 1, 2])))
    b = lazy(DataFrame((; a = [missing, 2, 1, missing, 1], idx = [0, 1, 2, 3, 1], c = [10, 20, 30, 40, 50])))
    on = [col("a"), col("idx")]
    for engine in (:streaming, :in_memory)
        out = collect(innerjoin(a, b, on); engine)
        @test _st_is(out, :a => [1], :idx => [1], :c => [50])
        out = collect(leftjoin(a, b, on); engine)
        @test _st_names(out) == ["a", "idx", "c"]
        @test isequal(sort(_st_rows(out)), sort([(missing, 0, missing), (1, 1, 50), (2, 2, missing)]))
    end
    out = collect(sort(outerjoin(a, b, on), col("a")))
    @test _st_names(out) == ["a", "idx", "a_right", "idx_right", "c"]
    rows = [
        (missing, missing, missing, 0, 10), (missing, missing, 2, 1, 20), (missing, missing, 1, 2, 30),
        (missing, missing, missing, 3, 40), (missing, 0, missing, missing, missing), (1, 1, 1, 1, 50),
        (2, 2, missing, missing, missing),
    ]
    @test isequal(sort(_st_rows(out)), sort(rows))
end

# py-polars: streaming/test_streaming_join.py::test_streaming_join_and_union
@testset "streaming: concat of two frames and their join" begin
    a = lazy(DataFrame((; a = [1, 2])))
    b = lazy(DataFrame((; a = [1, 2, 4, 8])))
    q = concat([a, b, innerjoin(a, b, col("a"); maintain_order = :left_right)])
    @test _st_engines(q)
    @test collect(_st_stream(q)[:a]) == [1, 2, 1, 2, 4, 8, 1, 2]
end

# py-polars: streaming/test_streaming_join.py::test_non_coalescing_streaming_left_join
@testset "streaming: left join keeping both key columns" begin
    a = lazy(DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"])))
    b = lazy(DataFrame((; a = [1, 2], c = ["j", "i"])))
    out = _st_stream(leftjoin(a, b, col("a"); coalesce = :keep_columns))
    expected = DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"], a_right = [1, 2, missing], c = ["j", "i", missing]))
    @test _streaming_same(out, expected; ordered = false)
end

# py-polars: streaming/test_streaming_join.py::test_streaming_outer_join_partial_flush
@testset "streaming: coalescing full join of two scans on every column" begin
    df = DataFrame((; value_at = [DateTime(2024, i, 1) for i in 1:6], value = collect(0:5)))
    p1, p2 = write_temp_parquet(df), write_temp_parquet(df)
    q = outerjoin(scan_parquet(p2), scan_parquet(p1), [col("value_at"), col("value")]; coalesce = :coalesce_columns)
    @test _streaming_same(_st_stream(q), df; ordered = false)
end

# py-polars: streaming/test_streaming_join.py::test_flush_join_and_operation_19040
@testset "streaming: two full joins in a row" begin
    a = lazy(DataFrame((; K = [true, false], A = [1, 1])))
    b = lazy(DataFrame((; K = [true], B = [1])))
    c = lazy(DataFrame((; K = [true], C = [1])))
    q = outerjoin(a, b, col("K"); coalesce = :coalesce_columns)
    q = outerjoin(q, c, col("K"); coalesce = :coalesce_columns)
    q = sort(with_columns(q, alias(col("B"), "B")), col("K"))
    @test _st_is(_st_stream(q), :K => [false, true], :A => [1, 1], :B => [missing, 1], :C => [missing, 1])
end

# py-polars: streaming/test_streaming_join.py::test_full_coalesce_join_and_rename_15583
@testset "streaming: rename after a coalescing full join" begin
    a = lazy(DataFrame((; a = [1, 2, 3])))
    b = lazy(DataFrame((; a = [3, 4, 5])))
    q = sort(select(outerjoin(a, b, col("a"); coalesce = :coalesce_columns), to_uppercase(col("*"))), col("A"))
    @test collect(_st_stream(q)[:A]) == [1, 2, 3, 4, 5]
end

# py-polars: streaming/test_streaming_join.py::test_invert_order_full_join_22295
@testset "streaming: full self join with the keys in another order" begin
    df = DataFrame((; value_at = [DateTime(2024, i, 1) for i in 1:6], value = collect(0:5)))
    q = outerjoin(lazy(df), lazy(df), [col("value"), col("value_at")]; coalesce = :coalesce_columns)
    @test _streaming_same(_st_stream(q), df; ordered = false)
end

# py-polars: streaming/test_streaming_join.py::test_cross_join_with_literal_column_25544
@testset "streaming: join on true with a literal column" begin
    a = lazy(DataFrame((; c0 = [0])))
    b = with_columns(select(lazy(DataFrame((; c0 = [1]))), col("c0")), lit(1))
    q = select(innerjoin(a, b, lit(true)), col("c0"))
    @test _st_engines(q)
    @test _st_is(_st_stream(q), :c0 => [0])
end

# py-polars: streaming/test_streaming_join.py::test_merge_join
@testset "streaming: joins of sorted frames, every option" begin
    keys(k, n) = Union{Missing, Int16}[mod(i, 5) == 0 ? missing : Int16(mod(k * i, 6) - 2) for i in 1:n]
    left = DataFrame((; key = keys(7, 17), key_ext = keys(3, 17)))
    right = DataFrame((; key = keys(5, 13), key_ext = keys(1, 13)))
    bad = []
    for names_ in (["key"], ["key", "key_ext"]), rev in (false, true), nulls_last in (false, true)
        on = map(col, names_)
        a, b = (sort(lazy(df), on...; rev, nulls_last) for df in (left, right))
        for join in (innerjoin, leftjoin, rightjoin, outerjoin), nulls_equal in (false, true),
                coalesce in (:join_specific, :coalesce_columns, :keep_columns),
                maintain_order in (:none, :left_right, :right_left)
            q = join(a, b, on; nulls_equal, coalesce, maintain_order)
            # Rows without a match come in any order in the streaming engine (limitations.md).
            ordered = maintain_order != :none && !(join in (rightjoin, outerjoin))
            _st_engines(q; ordered) || push!(bad, (names_, rev, nulls_last, join, nulls_equal, coalesce, maintain_order))
        end
    end
    @test isempty(bad)
end

# py-polars: streaming/test_streaming_join.py::test_join_dtypes
@testset "streaming: join keys of every dtype" begin
    to(T) = e -> cast(e, T)
    to_decimal(e) = cast_decimal(e, 38, 0)
    casts = Any[
        ([false, true, false], identity),
        ([[1, 3, 2] => to(T) for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)]...),
        ([[1.0, 3.0, 2.0] => to(T) for T in (Float32, Float64)]...),
        (["a", "b", "c"], identity),
        (["a", "b", "c"], to(Vector{UInt8})),
        ([Date(2024, 1, x) for x in (1, 3, 2)], identity),
        ([Dates.Time(x) for x in (1, 3, 2)], identity),
        ([DateTime(2024, 1, x, 12) for x in (1, 3, 2)], identity),
        ([Day(x) for x in (1, 3, 2)], to(Dates.Microsecond)),
        ([1, 3, 2], to_decimal),
        ([missing, missing, missing], identity),
        (["a", "c", "b"], cast_categorical),
    ]
    bad = []
    for (i, (keys, f)) in enumerate(casts)
        l = select(lazy(DataFrame((; key = keys[1:2]))), f(col("key")))
        r = select(lazy(DataFrame((; key = keys[3:end]))), f(col("key")))
        sorted_l, sorted_r = sort(l, col("key")), sort(r, col("key"))
        for (a, b) in ((l, r), (sorted_l, sorted_r)), join in (innerjoin, leftjoin, rightjoin, outerjoin),
                nulls_equal in (false, true)
            q = join(a, b, col("key"); nulls_equal)
            # A Decimal column can't be read, so compare it as text.
            f === to_decimal && (q = select(q, cast(col("*"), String)))
            _st_engines(q; ordered = false) || push!(bad, (i, join, nulls_equal))
        end
    end
    @test isempty(bad)
end

# py-polars: streaming/test_streaming_join.py::test_merge_join_exprs
@testset "streaming: full join on an expression of a sorted key" begin
    a = sort(lazy(DataFrame((; key = ["", "a", "c"], key_ext = [1, 2, 3], value = [1, 2, 3]))), col("key"), col("key_ext"))
    b = sort(lazy(DataFrame((; key = ["", "a", "b"], key_ext = [3, 2, 3], value = [4, 5, 6]))), col("key"), col("key_ext"))
    q = outerjoin(a, b, col("key"), concat_str(col("key"); ignore_nulls = false))
    @test _st_engines(q; ordered = false)
    out = _st_stream(q)
    @test isequal(
        sort(collect(zip(collect(out[:value]), collect(out[:value_right])))),
        sort([(1, 4), (2, 5), (3, missing), (missing, 6)]),
    )
end

# py-polars: streaming/test_streaming_join.py::test_merge_join_applicable
@testset "streaming: full join of frames sorted in different directions" begin
    lf = lazy(DataFrame((; key = [1])))
    for rev_l in (false, true), rev_r in (false, true), nl_l in (false, true), nl_r in (false, true)
        a = sort(lf, col("key"); rev = rev_l, nulls_last = nl_l)
        b = sort(lf, col("key"); rev = rev_r, nulls_last = nl_r)
        q = outerjoin(a, b, col("key"); maintain_order = :left_right)
        @test _st_engines(q)
        @test _st_is(_st_stream(q), :key => [1], :key_right => [1])
    end
end

# py-polars: streaming/test_streaming_join.py::test_streaming_asof_join
@testset "streaming: join_asof agrees with the in-memory engine" begin
    n = 60
    raw(k) = Union{Missing, Int}[mod(i, 9) == 0 ? missing : mod(k * i, 23) for i in 1:n]
    key_types = (
        (identity, identity), (e -> cast(e, UInt8), identity), (e -> cast(e, Float64), identity),
        (e -> cast(e, String), :no_nearest), (e -> cast(e, Date), identity),
        (e -> cast(e, DateTime), identity), (e -> cast(e, Dates.Time), identity),
        (e -> cast(e, Dates.Millisecond), identity),
    )
    bad = []
    for (i, (f, mode)) in enumerate(key_types), n_groups in (0, 1, 2)
        groups = ["group$g" for g in 0:(n_groups - 1)]
        function side(k)
            cols = (; key = raw(k), group0 = [mod(k * j, 3) for j in 1:n], group1 = [isodd(div(j, k)) for j in 1:n])
            lf = with_row_index(sort(select(lazy(DataFrame(cols)), f(col("key")), map(col, groups)...), col("key")), "index")
            return n_groups == 0 ? lf : sort(lf, map(col, groups)...; rev = isodd(i), nulls_last = isodd(k))
        end
        left, right = side(7), side(11)
        for strategy in (:backward, :forward, :nearest), allow_eq in (false, true)
            strategy == :nearest && mode == :no_nearest && continue
            q = join_asof(left, right, "key"; by = groups, strategy, allow_eq, check_sortedness = n_groups == 0)
            _st_engines(q) || push!(bad, (i, n_groups, strategy, allow_eq))
        end
    end
    @test isempty(bad)
end

# py-polars: streaming/test_streaming_join.py::test_streaming_merge_join_send_port_done_27547
@testset "streaming: head of a join of sorted frames" begin
    a = sort(lazy(DataFrame((; key = [1, 2, 3], left_payload = ["a", "b", "c"]))), col("key"))
    b = sort(lazy(DataFrame((; key = [1, 2, 3], right_payload = ["d", "e", "f"]))), col("key"))
    # Without `maintain_order` the streaming engine can return any two rows (limitations.md).
    q = head(innerjoin(a, b, col("key"); maintain_order = :left), 2)
    @test _st_engines(q)
    @test _st_is(_st_stream(q), :key => [1, 2], :left_payload => ["a", "b"], :right_payload => ["d", "e"])
end

# py-polars: streaming/test_streaming_sort.py::test_streaming_sort_multiple_columns_logical_types
@testset "streaming: sort by an integer and a datetime" begin
    t = [DateTime(2023, 5, 1, h, 45) for h in (15, 13, 14)]
    df = DataFrame((; foo = [3, 2, 1], bar = ["a", "b", "c"], baz = t))
    out = _st_stream(sort(lazy(df), col("foo"), col("baz")))
    @test _st_is(out, :foo => [1, 2, 3], :bar => ["c", "b", "a"], :baz => t[[3, 2, 1]])
end

# py-polars: streaming/test_streaming_sort.py::test_streaming_sort, ::test_streaming_sort_multiple_columns
@testset "streaming: sort of many rows" begin
    n = 300_000
    s = [mod(7919i, 101) for i in 1:n]
    out = _st_stream(sort(lazy(DataFrame((; s))), col("s")))
    @test collect(out[:s]) == sort(s)

    letters = ['a':'z';]
    strs = Union{Missing, String}[
        (c = letters[mod1(7i + div(i, 26), 26)]; c == 'a' ? "" : c == 'b' ? missing : string(c)) for i in 1:1000
    ]
    vals = [mod(7919i, 1009) / 1009 for i in 1:1000]
    out = _st_stream(sort(lazy(DataFrame((; vals, strs))), col("strs"), col("vals")))
    expected = sort(collect(zip(strs, vals)); by = r -> (!ismissing(r[1]), coalesce(r[1], ""), r[2]))
    @test isequal(collect(zip(collect(out[:strs]), collect(out[:vals]))), expected)
end

# py-polars: streaming/test_streaming_sort.py::test_streaming_sort_sorted_flag
@testset "streaming: sort of an empty frame" begin
    lf = lazy(DataFrame((; store_id = UInt16[], item_id = UInt32[], timestamp = DateTime[])))
    out = _st_stream(sort(lf, col("timestamp")))
    @test size(out) == (0, 3)
    @test nonmissingtype.(Tables.schema(out).types) == (UInt16, UInt32, DateTime)
end

# py-polars: streaming/test_streaming_sort.py::test_streaming_sort_varying_order_and_dtypes
@testset "streaming: sort of parquet files by several keys" begin
    dir, frames = _st_foods_dir(write_parquet, "parquet")
    q = scan_parquet(joinpath(dir, "foods*.parquet"))
    all_rows = _st_rows(concat(frames))
    column = Dict("category" => 1, "calories" => 2, "fats_g" => 3, "sugars_g" => 4)
    for by in (["fats_g", "category"], ["fats_g", "category", "calories"], ["fats_g", "category", "calories", "sugars_g"])
        for engine in (:streaming, :in_memory)
            rows = _st_rows(collect(sort(q, map(col, by)...); engine))
            @test issorted(rows; by = r -> Tuple(r[column[k]] for k in by))
            @test sort(rows) == sort(all_rows)
        end
    end
end

# py-polars: streaming/test_streaming_sort.py::test_streaming_sort_fixed_reverse, ::test_reverse_variable_sort_13573
@testset "streaming: sort with one direction per key" begin
    a, b = [1, 1, 2, 1, 2, 4, 1, 7], [1, 2, 2, 1, 2, 4, 8, 7]
    q = sort(lazy(DataFrame((; a, b))), col("a"), col("b"); rev = [true, false])
    for engine in (:streaming, :in_memory)
        @test _st_rows(collect(q; engine)) == sort(collect(zip(a, b)); by = r -> (-r[1], r[2]))
    end
    df = DataFrame((; a = ["one", "two", "three"], b = ["four", "five", "six"]))
    out = _st_stream(sort(lazy(df), col("a"), col("b"); rev = [true, false]))
    @test _st_is(out, :a => ["two", "three", "one"], :b => ["five", "six", "four"])
end

# py-polars: streaming/test_streaming_sort.py::test_nulls_last_streaming_sort, ::test_sort_descending_nulls_last
@testset "streaming: sort direction and nulls_last" begin
    out = _st_stream(sort(lazy(DataFrame((; x = [1, missing]))), col("x"); nulls_last = true))
    @test _st_is(out, :x => [1, missing])
    df = DataFrame((; x = [1, 3, missing, 2, missing], y = [1, 3, 0, 2, 0]))
    for rev in (false, true), nulls_last in (false, true)
        values = rev ? [3, 2, 1] : [1, 2, 3]
        x = nulls_last ? [values; missing; missing] : [missing; missing; values]
        y = nulls_last ? [values; 0; 0] : [0; 0; values]
        for keys in ((col("x"),), (col("x"), col("y")))
            @test _st_is(_st_stream(sort(lazy(df), keys...; rev, nulls_last)), :x => x, :y => y)
        end
    end
end

# py-polars: streaming/test_streaming_unique.py::test_streaming_out_of_core_unique
@testset "streaming: unique of a large cross join" begin
    foods = concat([_st_foods(k) for k in 0:4])
    columns = map(col, _st_names(foods))
    q = head(select(crossjoin(lazy(foods), lazy(foods)), columns...), 2000)
    q2 = crossjoin(q, head(q, 100))
    streamed = _st_stream(unique(q2))
    in_memory = unique(_st_stream(q2))
    @test size(streamed) == size(in_memory)
    @test _streaming_same(streamed, in_memory; ordered = false)
end

# py-polars: streaming/test_streaming_unique.py::test_streaming_unique
@testset "streaming: unique over a subset" begin
    df = DataFrame((; a = [1, 2, 2, 2], b = [3, 4, 4, 4], c = [5, 6, 7, 7]))
    for subset in (["a", "c"], ["b", "c"], String[])
        q = sort(unique(lazy(df), subset), col("a"), col("b"), col("c"))
        @test _st_engines(q)
        @test _st_is(_st_stream(q), :a => [1, 2, 2], :b => [3, 4, 4], :c => [5, 6, 7])
    end
end

# py-polars: streaming/test_streaming_unique.py::test_streaming_unique_list_of_struct_with_decimal_26505
@testset "streaming: unique of a list of structs with a Decimal" begin
    s = as_struct(
        alias(cast_decimal(lit(missing), 10, 2), "f0"),
        alias(cast(lit("x"), Vector{UInt8}), "f1"),
    )
    lf = select(lazy(DataFrame((; i = [1]))), alias(implode(s), "a"))
    out = _st_stream(unique(lf; maintain_order = true))
    @test size(out) == (1, 1)
    fields = select(out, alias(Lists.get(col("a"), 0), "s"))
    fields = select(
        fields, alias(is_null(Structs.field_by_name(col("s"), "f0")), "f0_null"),
        alias(Structs.field_by_name(col("s"), "f1"), "f1"),
    )
    @test collect(fields[:f0_null]) == [true]
    @test collect.(collect(fields[:f1])) == [codeunits("x")]
    @test collect(select(out, Lists.lengths(col("a")))[:a]) == [1]
end

# py-polars: streaming/test_streaming_unique.py::test_sorted_streaming_unique_vs_in_memory, ::test_sorted_streaming_unique_vs_in_memory_multikey
@testset "streaming: unique of sorted keys" begin
    n = 200_000
    ints = Union{Missing, Int}[mod(i, 11) == 0 ? missing : div(mod(7919i, n), 1000) for i in 1:n]
    strs = [ismissing(v) ? missing : string(mod(v, 7)) for v in ints]
    frames = (
        DataFrame((; key1 = ints, key2 = strs, v = collect(1:n))),
        DataFrame((; key1 = [missing, 1, 1, missing, 2], key2 = [1.0, NaN, NaN, -1.0, missing], v = collect(1:5))),
        DataFrame((; key1 = Int[], key2 = Int[], v = Int[])),
    )
    for df in frames, rev in (false, true), nulls_last in (false, true), keys in (["key1"], ["key1", "key2"])
        sorted = sort(lazy(df), map(col, keys)...; rev, nulls_last)
        for keep in (:any, :first), maintain_order in (false, true)
            # `v` is whichever row is kept with `keep = :any`, so only the keys are compared then.
            q = select(unique(sorted, keys; keep, maintain_order), map(col, keep == :any ? keys : [keys; "v"])...)
            @test _st_engines(q; ordered = maintain_order)
        end
    end
end
