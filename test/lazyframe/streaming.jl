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

_st_is(df, expected::Pair...) =
    _st_names(df) == [String(first(p)) for p in expected] &&
    all(isequal(collect(df[String(k)]), v) for (k, v) in expected)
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

# py-polars: streaming/test_streaming_unique.py::test_streaming_unique
@testset "streaming: unique over a subset" begin
    df = DataFrame((; a = [1, 2, 2, 2], b = [3, 4, 4, 4], c = [5, 6, 7, 7]))
    for subset in (["a", "c"], ["b", "c"], String[])
        q = sort(unique(lazy(df), subset), col("a"), col("b"), col("c"))
        @test _st_engines(q)
        @test _st_is(_st_stream(q), :a => [1, 2, 2], :b => [3, 4, 4], :c => [5, 6, 7])
    end
end
