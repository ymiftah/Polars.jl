# Multi-file scans, scan options and row counts, ported from py-polars' io tests. Where upstream
# scans a list of paths or buffers, these scan a directory or glob whose sorted order is the same.

const _MS_FORMATS = (
    ("parquet", scan_parquet, write_parquet), ("ipc", scan_ipc, write_ipc),
    ("csv", scan_csv, write_csv), ("ndjson", scan_ndjson, write_ndjson),
)

_ms_values(lf, name; kw...) = collect(collect(lf; kw...)[name])

"""Writes each frame to its own file of a new directory, named so that they sort in order."""
function _ms_dir(write_, frames; ext = "bin")
    dir = mktempdir()
    for (i, df) in enumerate(frames)
        write_(joinpath(dir, "f$(lpad(i, 4, '0')).$ext"), df)
    end
    return dir
end

# py-polars: io/test_multiscan.py::test_include_file_paths
@testset "scan include_file_paths over several files" begin
    for (_, scan, write_) in _MS_FORMATS
        dir = mktempdir()
        a, b = joinpath(dir, "a"), joinpath(dir, "b")
        write_(a, DataFrame((; a = [5, 10])))
        write_(b, DataFrame((; a = [1996])))
        out = collect(scan(joinpath(dir, "*"); include_file_paths = "f"))
        @test out == DataFrame((; a = [5, 10, 1996], f = [a, a, b]))
    end
end

# py-polars: io/test_multiscan.py::test_multiscan_projection
@testset "multi-file scan projection pushdown" begin
    for (ext, scan, write_) in _MS_FORMATS, missing_column in (false, true), row_index in (false, true),
            include_paths in (false, true), hive in (false, true), col_ in (false, true)

        supports_missing = ext == "parquet"
        supports_hive = ext in ("parquet", "ipc")
        a = DataFrame((; col = [5, 10, 1996]))
        b = DataFrame((; col = [13, 37]))
        if missing_column && supports_missing
            a = DataFrame((; col = [5, 10, 1996], missing = [420, 2000, 9]))
        end
        dir = mktempdir()
        if hive && supports_hive
            a_path = joinpath(mkpath(joinpath(dir, "hive_col=0")), "a.$ext")
            b_path = joinpath(mkpath(joinpath(dir, "hive_col=1")), "b.$ext")
            path = dir
        else
            a_path, b_path = joinpath(dir, "a.$ext"), joinpath(dir, "b.$ext")
            path = joinpath(dir, "*.$ext")
        end
        write_(a_path, a)
        write_(b_path, b)

        projection = String[]
        missing_column && supports_missing && push!(projection, "missing")
        row_index && push!(projection, "row_index")
        include_paths && push!(projection, "file_path")
        hive && supports_hive && push!(projection, "hive_col")
        col_ && push!(projection, "col")

        kw = Dict{Symbol, Any}()
        include_paths && (kw[:include_file_paths] = "file_path")
        row_index && (kw[:row_index_name] = "row_index")
        supports_missing && (kw[:allow_missing_columns] = missing_column)
        supports_hive && (kw[:hive_partitioning] = hive)

        full = collect(scan(path; kw...); engine = :streaming)
        @test collect(full[:col]) == [5, 10, 1996, 13, 37]
        projections = [projection, [filter(!=(p), projection) for p in projection]...]
        for p in projections, q in (p, reverse(p))
            isempty(q) && continue
            pushed = collect(select(scan(path; kw...), map(col, q)...); engine = :streaming)
            @test pushed == select(full, map(col, q)...)
        end
    end
end

# py-polars: io/test_multiscan.py::test_multiscan_hive_predicate
@testset "predicates on a multi-file hive scan" begin
    for (ext, scan, write_) in _MS_FORMATS[1:2]
        dir = mktempdir()
        for (i, v) in enumerate(([5, 10, 1996], [13, 37], [3, 5, 2024]))
            write_(joinpath(mkpath(joinpath(dir, "hive_col=$(i - 1)")), "0.$ext"), DataFrame((; col = v)))
        end
        full = collect(scan(dir); engine = :streaming)
        @test full == DataFrame((; col = [5, 10, 1996, 13, 37, 3, 5, 2024], hive_col = [0, 0, 0, 1, 1, 2, 2, 2]))
        full_ri = with_row_index(full, "ri"; offset = 42)
        h, c = col("hive_col"), col("col")
        for p in (
                h == 0, h == 1, h == 2, h < 2, h > 0, h != 1, h != 3, c == 13, c != 13,
                (c != 13) & (h == 1), (c != 13) & (h != 1),
            )
            @test collect(filter(scan(dir), p); engine = :streaming) == filter(full, p)
            @test collect(filter(with_row_index(scan(dir), "ri"; offset = 42), p); engine = :streaming) ==
                filter(full_ri, p)
        end
    end
end

# py-polars: io/test_multiscan.py::test_multiscan_row_index
@testset "row index over several files" begin
    for (_, scan, write_) in _MS_FORMATS
        dir = mktempdir()
        for (name, v) in (("a", [5, 10, 1996]), ("b", [42]), ("c", [13, 37]))
            write_(joinpath(dir, name), DataFrame((; col = v)))
        end
        g = joinpath(dir, "*")
        all_ = [5, 10, 1996, 42, 13, 37]
        out = collect(scan(g; row_index_name = "ri"))
        @test out == DataFrame((; ri = 0:5, col = all_))
        @test eltype(out[:ri]) == UInt32
        @test collect(scan(g; row_index_name = "ri", row_index_offset = 42)) == DataFrame((; ri = 42:47, col = all_))
        @test collect(slice(scan(g; row_index_name = "ri", row_index_offset = 42), 3, 3)) ==
            DataFrame((; ri = 45:47, col = [42, 13, 37]))
        @test collect(filter(scan(g; row_index_name = "ri", row_index_offset = 42), col("col") < 15)) ==
            DataFrame((; ri = [42, 43, 46], col = [5, 10, 13]))
        @test_throws PolarsError collect(with_row_index(with_row_index(scan(g))))
        lf = with_row_index(with_row_index(with_row_index(scan(g)), "index_1"; offset = 1), "index_2"; offset = 2)
        @test collect(lf) == DataFrame((; index_2 = 2:7, index_1 = 1:6, index = 0:5, col = all_))
    end
end

# py-polars: io/test_multiscan.py::test_schema_mismatch_type_mismatch, ::test_schema_mismatch_order_mismatch
@testset "multi-file scan schema mismatch" begin
    # upstream marks the CSV case of both tests as an expected failure (polars#21211)
    for (ext, scan, write_) in _MS_FORMATS
        ext == "csv" && continue
        dir = _ms_dir(write_, [DataFrame((; xyz_col = [5, 10, 1996])), DataFrame((; xyz_col = ["a", "b", "c"]))])
        @test_throws PolarsError collect(scan(dir); engine = :streaming)
    end
    dir = _ms_dir(
        write_csv,
        [DataFrame((; x = [5, 10, 1996], y = ["a", "b", "c"])), DataFrame((; y = ["x", "y"], x = [1, 2]))],
    )
    @test_throws PolarsError collect(scan_csv(dir); engine = :streaming)
end

# py-polars: io/test_multiscan.py::test_multiscan_head, ::test_multiscan_tail
@testset "head and tail of a multi-file scan" begin
    for (_, scan, write_) in _MS_FORMATS
        dir = _ms_dir(write_, fill(DataFrame((; c1 = collect(0:9))), 2))
        @test _ms_values(head(scan(dir), 5), :c1; engine = :streaming) == 0:4
        @test _ms_values(tail(scan(dir), 5), :c1; engine = :streaming) == 5:9
    end
end

# py-polars: io/test_multiscan.py::test_multiscan_slice_middle, ::test_multiscan_slice_parametric
@testset "slice of a multi-file scan" begin
    for (_, scan, write_) in _MS_FORMATS
        dir = _ms_dir(write_, fill(DataFrame((; c1 = collect(0:6))), 13))
        expected = [2:6; 0:6; 0:4]
        for offset in (30, -61), engine in (:default, :streaming)
            @test _ms_values(slice(scan(dir), offset, 17), :c1; engine) == expected
            out = collect(slice(scan(dir; row_index_name = "ri"), offset, 17); engine)
            @test collect(out[:ri]) == 30:46
            @test collect(out[:c1]) == expected
        end

        # fixed examples of the hypothesis test: the same rows in one file and in thirteen
        ref = joinpath(mktempdir(), "ref")
        write_(ref, DataFrame((; c1 = [i % 7 for i in 0:90])))
        ri(path) = scan(path; row_index_name = "ri", row_index_offset = 42)
        for (o, l) in ((0, 0), (0, 101), (-100, 101), (100, 5), (-1, 1), (6, 2), (-91, 91), (-92, 3), (13, 70))
            @test collect(slice(scan(dir), o, l); engine = :streaming) == collect(slice(scan(ref), o, l))
            @test collect(slice(ri(dir), o, l); engine = :streaming) == collect(slice(ri(ref), o, l))
            @test collect(select(slice(ri(dir), o, l), col("ri")); engine = :streaming) ==
                collect(select(slice(ri(ref), o, l), col("ri")))
        end
    end
end

# py-polars: io/test_multiscan.py::test_many_files, ::test_deadlock_linearize
@testset "scan of many files" begin
    for (_, scan, write_) in _MS_FORMATS
        dir = _ms_dir(write_, fill(DataFrame((; a = [5, 10, 1996])), 1023))
        @test _ms_values(scan(dir), :a) == repeat([5, 10, 1996], 1023)

        ten = _ms_dir(write_, fill(DataFrame((; a = collect(1:10))), 10))
        @test _ms_values(head(scan(ten), 100), :a; engine = :streaming) == repeat(1:10, 10)
    end
end

# py-polars: io/test_multiscan.py::test_deadlock_stop_requested
@testset "streaming join of two multi-file scans" begin
    dir = mktempdir()
    for i in 0:9
        sink_parquet(DataFrame((; a = collect(1:10))), joinpath(dir, "$i.parquet"); row_group_size = 1)
    end
    out = collect(innerjoin(scan_parquet(dir), scan_parquet(dir), "a"); engine = :streaming)
    @test size(out, 1) == 1000
end

# py-polars: io/test_multiscan.py::test_row_index_filter_22612
@testset "filter on a row index of a scan" begin
    base = with_row_index(DataFrame((; a = collect(1:10))))
    for (ext, scan, write_) in _MS_FORMATS
        path = joinpath(mktempdir(), "f")
        if ext == "parquet"
            sink_parquet(DataFrame((; a = collect(1:10))), path; row_group_size = 5)
        else
            write_(path, DataFrame((; a = collect(1:10))))
        end
        for stop in 2:9
            expected = slice(base, stop - 2, 3)
            i = col("index")
            @test collect(filter(with_row_index(scan(path)), (i >= stop - 2) & (i <= stop))) == expected
            @test collect(filter(with_row_index(scan(path)), is_between(i, stop - 2, stop))) == expected
        end
    end
end

# py-polars: io/test_multiscan.py::test_row_index_name_in_file
@testset "row index name that is a column of the file" begin
    for (_, scan, write_) in _MS_FORMATS
        path = joinpath(mktempdir(), "f")
        write_(path, DataFrame((; index = [1])))
        @test_throws PolarsError collect(with_row_index(scan(path)))
        @test_throws PolarsError collect(scan(path; row_index_name = "index"))
    end
end

# py-polars: io/test_multiscan.py::test_extra_columns_not_ignored_22218
@testset "a later file with a column the first lacks" begin
    dir = _ms_dir(write_parquet, [DataFrame((; a = [1], b = [1])), DataFrame((; a = [2], c = [2]))])
    @test_throws PolarsError collect(scan_parquet(dir; allow_missing_columns = true))
    out = collect(scan_parquet(dir; allow_missing_columns = true, allow_extra_columns = true))
    @test out == DataFrame((; a = [1, 2], b = [1, missing]))
end

# py-polars: io/test_multiscan.py::test_scan_null_upcast, ::test_scan_null_upcast_to_nested
@testset "multi-file scan casts an all-null column" begin
    nulls = select(DataFrame((; z = [0])), lit(missing) |> alias("a"))
    for (ext, scan, write_) in _MS_FORMATS
        dir = _ms_dir(write_, [DataFrame((; a = [1, 2, 3])), nulls])
        kw = ext == "csv" ? (; schema_overrides = Dict("a" => Int64)) : (;)
        out = collect(scan(dir; kw...))
        @test out == DataFrame((; a = [1, 2, 3, missing]))
        @test eltype(out[:a]) == Union{Missing, Int64}

        ext == "csv" && continue
        lists = DataFrame((; a = [[(; field = 1)], [(; field = 2)], NamedTuple{(:field,), Tuple{Int}}[]]))
        dir = _ms_dir(write_, [lists, nulls])
        out = collect(scan(dir))
        @test isequal(collect(out[:a]), [[(; field = 1)], [(; field = 2)], [], missing])
        @test isequal(collect_schema(scan(dir)), collect_schema(lazy(lists)))
    end
end

# py-polars: io/test_multiscan.py::test_scan_ignore_hidden_files_21762
@testset "scan reads hidden files" begin
    root = mktempdir()
    names_ = ["a.ext", "_a.ext", ".a.ext", "a_.ext"]
    for folder in ("", "folder/", "_folder/")
        mkpath(joinpath(root, folder))
        for n in names_
            write_parquet(joinpath(root, folder * n), DataFrame((; rel_path = [folder * n])))
        end
    end
    everything = sort([folder * n for folder in ("", "folder/", "_folder/") for n in names_])
    for path in (root, "$root/**/*.ext", "file:$root/**/*.ext", "file://$root/**/*.ext", "file:$root/", "file://$root/")
        @test sort(_ms_values(scan_parquet(path), :rel_path)) == everything
    end
    @test sort(_ms_values(scan_parquet("$root/*.ext"), :rel_path)) == [".a.ext", "_a.ext", "a.ext", "a_.ext"]
end

# py-polars: io/test_multiscan.py::test_row_count_estimate_multifile
@testset "explain estimates the rows of all files" begin
    dir = _ms_dir(write_parquet, fill(DataFrame((; a = collect(1:27))), 2))
    @test occursin("ESTIMATED ROWS: 54", explain(scan_parquet(dir)))
end

# py-polars: io/test_multiscan.py::test_hive_predicate_filtering_edge_case_25630
@testset "hive columns filtered out of the projection" begin
    for (ext, scan, write_) in _MS_FORMATS[1:2]
        dir = mktempdir()
        write_(joinpath(mkpath(joinpath(dir, "y=0")), "data.$ext"), DataFrame((; index = UInt32[0], x = [1])))
        write_(joinpath(mkpath(joinpath(dir, "y=1")), "data.$ext"), DataFrame((; index = UInt32[1, 2], x = [2, 3])))
        for p in ((col("x") == 1) & true, true & (col("x") == 1))
            out = collect(select(filter(scan(dir), p), col("index")); engine = :streaming)
            @test out == DataFrame((; index = UInt32[0]))
        end
    end
end

function _ms_hive(df, by)
    dir = mktempdir()
    sink_parquet(df, PartitionByKey(dir; by, include_key = false))
    return scan_parquet(dir; hive_partitioning = true)
end

# py-polars: io/test_multiscan.py::test_hive_join_rewrite_to_partitioned_union, ::test_hive_join_rewrite_pre_partition_hive_flag, ::test_hive_join_rewrite_left_join, ::test_hive_join_rewrite_right_join, ::test_hive_join_rewrite_semi_join, ::test_hive_join_rewrite_repeated_partition_values_28617, ::test_hive_join_rewrite_null_partition
@testset "joins of hive scans on the partition column" begin
    joins(plan, kind) = count("$kind JOIN:", plan)
    is_union(plan) = startswith(plan, "UNION[maintain_order: false]")
    left = _ms_hive(DataFrame((; foo = [1, 2, 3], x = [10, 20, 30])), "foo")
    right = _ms_hive(DataFrame((; bar = [1, 2], y = [100, 200])), "bar")

    q = innerjoin(left, right, col("foo"), col("bar"))
    plan = explain(q)
    @test is_union(plan) && joins(plan, "INNER") == 2 && count("is_in", plan) == 4
    @test all(occursin(plan), ["foo=1", "foo=2", "bar=1", "bar=2"]) && !occursin("foo=3", plan)
    @test sort(collect(q), "foo") == DataFrame((; x = [10, 20], foo = [1, 2], y = [100, 200]))

    q = leftjoin(left, right, col("foo"), col("bar"))
    plan = explain(q)
    @test is_union(plan) && joins(plan, "LEFT") == 3
    @test all(occursin(plan), ["foo=1", "foo=2", "foo=3", "bar=1", "bar=2"])
    @test sort(collect(q), "foo") == DataFrame((; x = [10, 20, 30], foo = [1, 2, 3], y = [100, 200, missing]))

    right4 = _ms_hive(DataFrame((; bar = [1, 2, 4], y = [100, 200, 400])), "bar")
    q = rightjoin(left, right4, col("foo"), col("bar"))
    plan = explain(q)
    @test is_union(plan) && joins(plan, "RIGHT") == 3 && !occursin("foo=3", plan)
    @test all(occursin(plan), ["foo=1", "foo=2", "bar=1", "bar=2", "bar=4"])
    @test sort(collect(q), "bar") == DataFrame((; x = [10, 20, missing], y = [100, 200, 400], bar = [1, 2, 4]))

    semi_left = _ms_hive(DataFrame((; foo = [1, 11, 21], x = [10, 20, 30])), "foo")
    semi_right = _ms_hive(DataFrame((; bar = [1, 11], y = [100, 200])), "bar")
    q = slice(semijoin(semi_left, semi_right, col("foo"), col("bar")), 0, 1)
    q = with_columns(q, (col("foo") % 10) |> alias("foo"), (col("x") % 10) |> alias("x"))
    plan = explain(q)
    @test occursin("UNION[maintain_order: false]", plan) && joins(plan, "SEMI") == 2
    @test occursin("foo=1", plan) && occursin("foo=11", plan) && !occursin("foo=21", plan)
    @test collect(q) == DataFrame((; x = [0], foo = [1]))

    nested_left = _ms_hive(
        DataFrame((; cohort_index = [0, 0], chunk_index = [1, 2], index = [1, 1], value = [1, 1])),
        ["cohort_index", "chunk_index"],
    )
    nested_right = _ms_hive(
        DataFrame((; cohort_index = fill(0, 6), chunk_index = [1, 1, 1, 2, 2, 2], index = fill(1, 6), raster_index = [1, 2, 3, 1, 2, 3])),
        ["cohort_index", "chunk_index"],
    )
    q = innerjoin(nested_right, nested_left, ["chunk_index", "cohort_index", "index"])
    out = collect(sort(q, ["chunk_index", "raster_index"]))
    @test size(out, 1) == 6
    @test collect(out[:chunk_index]) == [1, 1, 1, 2, 2, 2]
    @test collect(out[:raster_index]) == [1, 2, 3, 1, 2, 3]
    @test collect(out[:value]) == fill(1, 6)

    nl = _ms_hive(DataFrame((; foo = [1, 2, missing], x = [10, 20, 0])), "foo")
    nr = _ms_hive(DataFrame((; foo = [1, missing], y = [100, 0])), "foo")
    for (nulls_equal, inner_x, left_y) in ((false, [10], [100, missing, missing]), (true, [10, 0], [100, missing, 0]))
        by(q) = collect(sort(q, ["foo", "x"]; nulls_last = true))
        @test collect(by(innerjoin(nl, nr, "foo"; nulls_equal))[:x]) == inner_x
        out = by(leftjoin(nl, nr, "foo"; nulls_equal))
        @test isequal(collect(out[:foo]), [1, 2, missing])
        @test isequal(collect(out[:y]), left_y)
    end
end

# py-polars: io/test_multiscan.py::test_hive_group_by_rewrite_to_partitioned_union, ::test_hive_group_by_rewrite_pre_partition_hive_flag, ::test_hive_group_by_rewrite_maintain_order_disables_rewrite, ::test_hive_group_by_rewrite_repeated_partition_values, ::test_hive_group_by_rewrite_null_partition
@testset "group_by of a hive scan by the partition column" begin
    lf = _ms_hive(DataFrame((; foo = [1, 1, 2, 3], x = [10, 1, 20, 30])), "foo")
    q = agg(group_by(lf, "foo"), sum(col("x")) |> alias("x_sum"), len())
    plan = explain(q)
    @test startswith(plan, "UNION[maintain_order: false]")
    @test count("AGGREGATE", plan) == 3 && count("is_in", plan) == 3
    @test all(occursin(plan), ["foo=1", "foo=2", "foo=3"])
    @test sort(collect(q), "foo") == DataFrame((; foo = [1, 2, 3], x_sum = [11, 20, 30], len = [2, 1, 1]))

    q = agg(group_by(lf, "foo"; maintain_order = true), sum(col("x")))
    @test !occursin("UNION", explain(q))
    @test collect(q) == DataFrame((; foo = [1, 2, 3], x = [11, 20, 30]))

    lf = _ms_hive(DataFrame((; foo = [1, 1, 2, 2], bar = [1, 2, 1, 2], x = [1, 2, 3, 4])), ["foo", "bar"])
    q = agg(group_by(lf, "foo"), sum(col("x")))
    plan = explain(q)
    @test startswith(plan, "UNION[maintain_order: false]") && count("AGGREGATE", plan) == 2
    @test sort(collect(q), "foo") == DataFrame((; foo = [1, 2], x = [3, 7]))

    lf = _ms_hive(DataFrame((; foo = [1, 1, missing], x = [10, 20, 5])), "foo")
    q = sort(agg(group_by(lf, "foo"), sum(col("x"))), "foo"; nulls_last = true)
    @test collect(q) == DataFrame((; foo = [1, missing], x = [30, 5]))
end

# Ten thousand rows in one file, or split over 51 files as upstream's `data_file` fixture does.
# Its `force_async` parameter is an environment switch of polars' internals and isn't varied.
# py-polars: io/test_scan.py::test_scan, ::test_scan_with_limit, ::test_scan_with_filter, ::test_scan_with_filter_and_limit, ::test_scan_with_limit_and_filter, ::test_scan_with_row_index_and_limit, ::test_scan_with_row_index_and_filter, ::test_scan_with_row_index_limit_and_filter, ::test_scan_with_row_index_projected_out, ::test_scan_with_row_index_filter_and_limit
@testset "scan with limit, filter and row index" begin
    counts = [
        100, 186, 95, 185, 90, 84, 115, 81, 87, 217, 126, 85, 98, 122, 129, 122, 1089, 82,
        234, 86, 93, 90, 91, 263, 87, 126, 86, 161, 191, 1368, 403, 192, 102, 98, 115, 81,
        111, 305, 92, 534, 431, 150, 90, 128, 152, 118, 127, 124, 229, 368, 81,
    ]
    stops = cumsum(counts)
    seq = collect(0:9999)
    even = col("sequence") % 2 == 0
    for (ext, scan, write_) in _MS_FORMATS
        single = joinpath(mktempdir(), "data.$ext")
        write_(single, DataFrame((; sequence = seq)))
        many = _ms_dir(write_, [DataFrame((; sequence = seq[(s - c + 1):s])) for (s, c) in zip(stops, counts)]; ext)
        for path in (single, many)
            @test _ms_values(scan(path), :sequence) == seq
            @test _ms_values(limit(scan(path), 4483), :sequence) == 0:4482
            @test _ms_values(filter(scan(path), even), :sequence) == 0:2:9998
            @test _ms_values(limit(filter(scan(path), even), 4483), :sequence) == 0:2:8964
            @test _ms_values(filter(limit(scan(path), 4483), even), :sequence) == 0:2:4482

            ri = scan(path; row_index_name = "index")
            for (lf, expected) in (
                    (limit(ri, 4483), 0:4482), (filter(ri, even), 0:2:9998),
                    (filter(limit(ri, 4483), even), 0:2:4482), (limit(filter(ri, even), 4483), 0:2:8964),
                )
                out = collect(lf)
                @test out == DataFrame((; index = collect(expected), sequence = collect(expected)))
                @test eltype(out[:index]) == UInt32
            end
            @test collect(select(ri, col("sequence"))) == DataFrame((; sequence = seq))
        end
    end
end

# py-polars: io/test_scan.py::test_scan_limit_0_does_not_panic
@testset "head(0) of a scan" begin
    for (_, scan, write_) in _MS_FORMATS, engine in (:default, :streaming)
        path = joinpath(mktempdir(), "data.bin")
        write_(path, DataFrame((; x = [1])))
        out = collect(head(scan(path), 0); engine)
        @test size(out) == (0, 1)
        @test eltype(out[:x]) <: Union{Missing, Int64}
    end
end

# py-polars: io/test_scan.py::test_scan_directory
@testset "scan of a directory" begin
    for (ext, scan, write_) in _MS_FORMATS
        dir = mktempdir()
        mkdir(joinpath(dir, "dir"))
        for (i, p) in enumerate(["0.bin", "1.bin", "dir/data.bin"])
            write_(joinpath(dir, p), DataFrame((; a = fill(i - 1, 5))))
        end
        @test _ms_values(scan(dir), :a) == repeat([0, 1, 2]; inner = 5)
        ext == "ndjson" || @test _ms_values(scan(dir; glob = false), :a) == repeat([0, 1, 2]; inner = 5)
    end
end

# py-polars: io/test_scan.py::test_scan_glob_excludes_directories, ::test_scan_single_dir_differing_file_extensions_raises_17436
@testset "glob patterns and file extensions" begin
    dir = mktempdir()
    foreach(d -> mkdir(joinpath(dir, d)), ["dir1", "dir2", "dir3"])
    df = DataFrame((; a = [1, 2, 3]))
    for p in ("dir1/data.bin", "dir2/data.parquet", "data.parquet")
        write_parquet(joinpath(dir, p), df)
    end
    for (g, n) in (("**/*.bin", 1), ("**/data*.bin", 1), ("**/*", 3), ("*", 1))
        @test _ms_values(scan_parquet(joinpath(dir, g)), :a) == repeat([1, 2, 3], n)
    end

    dir = mktempdir()
    write_parquet(joinpath(dir, "data.parquet"), DataFrame((; x = [1])))
    write_ipc(joinpath(dir, "data.ipc"), DataFrame((; x = [1])))
    @test_throws PolarsError collect(scan_parquet(dir))
    @test _ms_values(scan_parquet(joinpath(dir, "*.parquet")), :x) == [1]
    @test _ms_values(scan_ipc(joinpath(dir, "*.ipc")), :x) == [1]
    @test_throws PolarsError collect(scan_parquet(joinpath(dir, "*")))
end

# py-polars: io/test_scan.py::test_scan_async_whitespace_in_path, ::test_async_path_expansion_bracket_17629, ::test_path_expansion_excludes_empty_files_17362
@testset "scan paths with spaces, brackets and empty files" begin
    for name in ("a b", "a %25 b")
        dir = mktempdir()
        path = joinpath(dir, "$name.parquet")
        write_parquet(path, DataFrame((; x = [1])))
        for p in (path, dir, joinpath(dir, "*"), joinpath(dir, "*.parquet"))
            @test _ms_values(scan_parquet(p), :x) == [1]
        end
    end
    dir = mktempdir()
    write_parquet(joinpath(dir, "data.parquet"), DataFrame((; x = [1])))
    @test _ms_values(scan_parquet(joinpath(dir, "[d]ata.parquet")), :x) == [1]
    touch(joinpath(dir, "empty"))
    @test _ms_values(scan_parquet(dir), :x) == [1]
    @test _ms_values(scan_parquet(joinpath(dir, "*")), :x) == [1]
end

# py-polars: io/test_scan.py::test_path_expansion_empty_directory_does_not_panic, ::test_scan_empty_paths_friendly_error, ::test_scan_nonexistent_path, ::test_scan_file_uri_hostname_component
@testset "scans of nothing raise on collect" begin
    for (ext, scan, _) in _MS_FORMATS
        dir = mktempdir()
        @test_throws PolarsError collect(scan(dir))
        @test_throws PolarsError collect(scan(joinpath(dir, "**/*")))
        ext == "ndjson" || @test_throws PolarsError collect(scan(dir; glob = false))
        lf = scan("my-nonexistent-data.$ext")
        @test lf isa Polars.LazyFrame
        @test_throws PolarsError collect(lf)
    end
    @test_throws PolarsError collect(scan_parquet("file://hostname:80/data.parquet"))
end

# py-polars: io/test_scan.py::test_scan_include_file_paths
@testset "scan include_file_paths" begin
    for (ext, scan, write_) in _MS_FORMATS, engine in (:default, :streaming)
        dir = mktempdir()
        for x in ("1", "2")
            write_(joinpath(dir, "$x.bin"), DataFrame((; x = fill(x, 10))))
        end
        kw = ext == "csv" ? (; schema_overrides = Dict("x" => String)) : (;)
        paths = [fill(joinpath(dir, "1.bin"), 10); fill(joinpath(dir, "2.bin"), 10)]
        xs = [fill("1", 10); fill("2", 10)]
        expected = DataFrame((; x = xs, path = paths))

        @test_throws PolarsError collect(scan(dir; include_file_paths = "x", kw...); engine)

        lf = scan(dir; include_file_paths = "path", kw...)
        @test collect(lf; engine) == expected
        q = select(lf, col("path"))
        @test collect_schema(q).names == (:path,)
        @test _ms_values(q, :path; engine) == paths
        @test _ms_values(head(q, 3), :path; engine) == paths[1:3]
        for p in (col("path") != col("x"), col("path") != "")
            @test collect(filter(lf, p); engine) == expected
        end
        @test collect(head(lf, 0); engine) == head(expected, 0)
    end
end

# py-polars: io/test_scan.py::test_scan_in_memory
@testset "slices of one and of two files" begin
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"]))
    twice = concat([df, df])
    for (_, scan, write_) in _MS_FORMATS
        dir = _ms_dir(write_, [df, df])
        for (path, expected) in ((joinpath(dir, "f0001.bin"), df), (dir, twice))
            @test collect(scan(path)) == expected
            @test collect(slice(scan(path), 1, 2)) == slice(expected, 1, 2)
            @test collect(slice(scan(path), -1, 1)) == slice(expected, -1, 1)
        end
    end
end

# py-polars: io/test_scan.py::test_scan_double_collect_row_index_invalidates_cached_ir_18892, ::test_scan_include_file_paths_respects_projection_pushdown, ::test_streaming_scan_csv_include_file_paths_18257, ::test_streaming_scan_csv_with_row_index_19172
@testset "scan_csv with row index and file paths" begin
    path = joinpath(mktempdir(), "data.csv")
    write(path, "a\n1\n2\n3")
    lf = scan_csv(path)
    collect(lf)
    @test collect(with_row_index(lf)) == DataFrame((; index = [0, 1, 2], a = [1, 2, 3]))

    write(path, "a,b,c\na1,b1,c1")
    q = select(scan_csv(path; include_file_paths = "path_name"), col("a"), col("b"))
    @test collect(q) == DataFrame((; a = ["a1"], b = ["b1"]))

    write(path, "category,calories\nvegetables,45\nseafood,150\n")
    q = select(scan_csv(path; include_file_paths = "path"), col("category"), col("path"))
    out = collect(q; engine = :streaming)
    @test Tables.columnnames(out) == (:category, :path)
    @test collect(out[:path]) == [path, path]

    q = head(select(with_row_index(scan_csv(path; infer_schema_length = 0)), col("calories"), col("index")), 1)
    @test collect(q; engine = :streaming) == DataFrame((; calories = ["45"], index = [0]))
end

# py-polars: io/test_scan.py::test_predicate_hive_pruning_with_cast, ::test_hive_pruning_str_contains_21706
@testset "hive partitions are pruned by the predicate" begin
    dir = mktempdir()
    write_parquet(joinpath(mkpath(joinpath(dir, "date=2024-01-01")), "1"), DataFrame((; x = [1])))
    # a file that can't be read: collecting fails unless the partition is skipped
    write(joinpath(mkpath(joinpath(dir, "date=2024-01-02")), "1"), "not a parquet file")
    lf = scan_parquet(dir)
    expected = DataFrame((; x = [1], date = [Date(2024, 1, 1)]))
    @test collect(filter(lf, col("date") < Date(2024, 1, 2))) == expected
    @test collect(filter(lf, col("date") < Strings.to_date(lit("2024-01-02"); format = "%Y-%m-%d"))) == expected

    df = DataFrame(
        (;
            pdate = [20250301, 20250301, 20250302, 20250302, 20250303, 20250303],
            prod_id = ["A1", "A2", "B1", "B2", "C1", "C2"], price = [11, 22, 33, 44, 55, 66],
        )
    )
    hive = _ms_hive(df, "pdate")
    day = col("pdate") == 20250303
    for (p, ids) in ((day, ["C1", "C2"]), (day & Strings.contains(col("prod_id"), "1"), ["C1"]))
        q = filter(hive, p)
        @test _ms_values(q, :prod_id) == ids
        @test occursin("pdate=20250303", explain(q))
        @test !occursin("pdate=20250301", explain(q)) && !occursin("pdate=20250302", explain(q))
    end
end

# py-polars: io/test_scan.py::test_predicate_stats_eval_nested_binary
@testset "predicate on the statistics of several files" begin
    dir = _ms_dir(write_parquet, [DataFrame((; x = [i])) for i in 0:9])
    @test _ms_values(filter(scan_parquet(dir), col("x") % 2 == 0), :x) == [0, 2, 4, 6, 8]
    two = cast(Strings.slice(lit("222"), lit(0), lit(1)), Int64)
    @test _ms_values(filter(scan_parquet(dir), col("x") == two), :x) == [2]
end

# py-polars: io/test_scan.py::test_scan_csv_bytesio_memory_usage
@testset "filter on a large CSV scan" begin
    path = joinpath(mktempdir(), "data.csv")
    write_csv(path, DataFrame((; mydata = collect(0:999_999))))
    for engine in (:default, :streaming)
        @test _ms_values(filter(scan_csv(path), col("mydata") == 999_999), :mydata; engine) == [999_999]
    end
end

# py-polars: io/test_scan.py::test_only_project_row_index, ::test_only_project_include_file_paths
@testset "only the row index or the file path of a scan" begin
    for (_, scan, write_) in _MS_FORMATS
        path = joinpath(mktempdir(), "f")
        write_(path, DataFrame((; a = UInt32[1, 2, 3])))
        out = collect(select(scan(path; row_index_name = "row_index", row_index_offset = 42), col("row_index")))
        @test out == DataFrame((; row_index = [42, 43, 44]))
        out = collect(select(scan(path; include_file_paths = "file_path"), col("file_path")))
        @test out == DataFrame((; file_path = fill(path, 3)))
    end
end

# py-polars: io/test_scan.py::test_only_project_missing
@testset "only a column that a later file lacks" begin
    empty_first = DataFrame((; a = UInt32[], missing = Int32[]))
    rest = DataFrame((; a = UInt32[1, 2, 3]))
    # upstream has no `missing_columns` for IPC; Polars.jl does. NDJSON has none in either.
    for (ext, scan, write_) in _MS_FORMATS[1:3]
        dir = _ms_dir(write_, [empty_first, rest])
        kw = ext == "csv" ? (; schema_overrides = Dict("a" => UInt32, "missing" => Int32)) : (;)
        out = collect(select(scan(dir; allow_missing_columns = true, kw...), col("missing")))
        @test isequal(collect(out[:missing]), [missing, missing, missing])
        @test eltype(out[:missing]) == Union{Missing, Int32}
    end
end

# py-polars: io/test_scan.py::test_async_read_21945
@testset "include_file_paths keeps a file URI" begin
    path = joinpath(mktempdir(), "f1")
    write_parquet(path, DataFrame((; value = [1, 2])))
    uri = "file://" * path
    out = collect(filter(scan_parquet(uri; include_file_paths = "foo"), col("value") == 1))
    @test out == DataFrame((; value = [1], foo = [uri]))
end

# py-polars: io/test_scan.py::test_scan_no_glob_special_chars_23292
@testset "glob=false reads a path with glob characters" begin
    for (_, scan, write_) in _MS_FORMATS[1:3], name in ("%?", "[", "]")
        path = joinpath(mktempdir(), name)
        write_(path, DataFrame((; a = [1])))
        @test _ms_values(scan(path; glob = false), :a) == [1]
        @test _ms_values(scan("file://$path"; glob = false), :a) == [1]
    end
end

# py-polars: io/test_scan.py::test_scan_percent_encoded_file_uri_27840
@testset "percent-encoded file URI" begin
    for (scan, write_, subdir, raw, encoded) in (
            (scan_parquet, write_parquet, "foo=bar", "=", "%3D"),
            (scan_parquet, write_parquet, "foo?bar", "?", "%3F"),
            (scan_csv, write_csv, "foo=bar", "=", "%3D"),
        )
        path = joinpath(mkdir(joinpath(mktempdir(), subdir)), "data.bin")
        write_(path, DataFrame((; a = [1])))
        @test _ms_values(scan("file://" * replace(path, raw => encoded)), :a) == [1]
    end
end

# py-polars: io/test_scan.py::test_scan_path_expansion_sorting_24528
@testset "files of a directory are read in sorted order" begin
    dir = mktempdir()
    mkdir(joinpath(dir, "a"))
    names_ = ["a.parquet", "a/a.parquet", "ab.parquet"]
    for p in names_
        write_parquet(joinpath(dir, p), DataFrame((; relpath = [p])))
    end
    for root in (dir, "$dir/**/*", "file://$dir/", "file://$dir/**/*")
        @test _ms_values(scan_parquet(root), :relpath) == names_
    end
end

# py-polars: io/test_scan.py::test_scan_negative_slice_decompress
@testset "negative slice of a compressed file" begin
    for (scan, lines) in ((scan_csv, ["x"; string.(0:46)]), (scan_ndjson, ["{\"x\":$i}" for i in 0:46]))
        path = joinpath(mktempdir(), "data.gz")
        # the only way here to write compressed NDJSON is as the lines of a one-column CSV
        sink_csv(DataFrame((; v = lines)), path; compression = :gzip, include_header = false, quote_style = :never)
        @test _ms_values(slice(scan(path), -9, 5), :x; engine = :streaming) == 38:42
    end
end

# py-polars: io/test_scan.py::test_scan_csv_streaming_decompression, ::test_scan_ndjson_streaming_decompression
@testset "a head of a compressed file stops reading early" begin
    function corrupt_gzip(line, n)
        path = joinpath(mktempdir(), "data.gz")
        sink_csv(
            DataFrame((; v = fill(line, n))), path;
            compression = :gzip, compression_level = 0, include_header = false, quote_style = :never,
        )
        bytes = read(path)
        at = round(Int, length(bytes) * 0.9)
        write(path, vcat(bytes[1:at], 0x00, bytes[(at + 501):end]))
        return path
    end
    csv = corrupt_gzip("line_val", 222_222)
    for kw in ((; schema_overrides = Dict("line_val" => String)), (;))
        out = collect(slice(scan_csv(csv; kw...), 0, 11); engine = :streaming)
        @test out == DataFrame((; line_val = fill("line_val", 11)))
    end
    @test_throws PolarsError read_csv(csv)

    ndjson = corrupt_gzip("{\"line_val\": 45}", 2_000_000)
    @test _ms_values(slice(scan_ndjson(ndjson), 0, 11), :line_val; engine = :streaming) == fill(45, 11)
    @test_throws PolarsError read_ndjson(ndjson)
end

# py-polars: io/test_scan.py::test_scan_slice_filter_pushdown_22790
@testset "a filter after tail stays above the slice" begin
    path = joinpath(mktempdir(), "f.parquet")
    write_parquet(path, DataFrame((; a = collect(0:9))))
    q = filter(tail(scan_parquet(path), 5), is_between(col("a") % 5, 2, 3))
    plan = explain(q)
    @test !startswith(plan, "FILTER")
    @test first(findfirst("SELECTION", plan)) > first(findfirst("SCAN", plan))
    @test first(findfirst("SLICE", plan)) > first(findfirst("SCAN", plan))
    @test _ms_values(q, :a) == [7, 8]
end

# Cast options (`cast_policy`): the first file sets the schema, the second is cast to it.

function _ms_cast_scan(a, b; engine = :default, kw...)
    dir = _ms_dir(write_parquet, [a, b])
    return collect(scan_parquet(dir; kw...); engine)
end
_ms_literal(e) = select(DataFrame((; z = [0])), e |> alias("literal"))
_ms_datetime(v, unit; tz = nothing) = cast_datetime(cast(lit(v), Int64); time_unit = unit, time_zone = tz)
_ms_json(df) = sprint(io -> write_ndjson(io, df))

# py-polars: io/test_scan_options.py::test_scan_cast_options
@testset "scan_parquet cast_policy" begin
    i32(v) = cast(lit(v), Int32)
    f32(v) = cast(lit(v), Float32)
    dt = _ms_datetime
    ams, syd = "Europe/Amsterdam", "Australia/Sydney"
    # 2025-01-01 and 2025-01-02 midnight in Amsterdam and Sydney, as UTC milliseconds and nanoseconds
    first_ms, second_ms = 1735689600000 - 3600000, 1735689600000 - 3600000 + 14 * 3600000
    second_ns = (1735776000000 - 11 * 3600000) * 1000000
    st(v, unit, tz) = as_struct(dt(v, unit; tz) |> alias("field"))
    arr(e) = Lists.to_array(implode(e), 1)
    null_of(e) = when(lit(false), e, lit(missing))
    tz_policy = CastPolicy(datetime_nanoseconds_downcast = true, datetime_convert_timezone = true)
    tz_json(wrap) = "{\"literal\":$(wrap("2025-01-01T00:00:00+01:00"))}\n{\"literal\":$(wrap("2025-01-01T14:00:00+01:00"))}\n"
    naive_json(a, b) = "{\"literal\":\"2025-01-01 $a\"}\n{\"literal\":\"2025-01-02 $b\"}\n"

    nested_i32 = as_struct(arr(arr(i32(1))) |> alias("a"), i32(1) |> alias("b"))
    cases = [
        (lit(1), i32(2), CastPolicy(integer_upcast = true), "{\"literal\":1}\n{\"literal\":2}\n"),
        (lit(1.0), f32(2), CastPolicy(float_upcast = true), "{\"literal\":1.0}\n{\"literal\":2.0}\n"),
        (f32(1), lit(2.0), CastPolicy(float_upcast = true, float_downcast = true), "{\"literal\":1.0}\n{\"literal\":2.0}\n"),
        (
            dt(1735689600111, :ms), dt(1735776000123456000, :ns),
            CastPolicy(datetime_nanoseconds_downcast = true), naive_json("00:00:00.111", "00:00:00.123"),
        ),
        (dt(first_ms, :ms; tz = ams), dt(second_ns, :ns; tz = syd), tz_policy, tz_json(s -> "\"$s\"")),
        (
            as_struct(arr(i32(1)) |> alias("a"), i32(1) |> alias("b")),
            as_struct(arr(cast(lit(2), Int8)) |> alias("a")),
            CastPolicy(integer_upcast = true, missing_struct_fields_raise = false),
            "{\"literal\":{\"a\":[1],\"b\":1}}\n{\"literal\":{\"a\":[2],\"b\":null}}\n",
        ),
        # the same struct fields in another order need no option
        (
            as_struct(arr(i32(1)) |> alias("a"), i32(1) |> alias("b")),
            as_struct(cast(lit(missing), Int32) |> alias("b"), arr(i32(2)) |> alias("a")),
            nothing, "{\"literal\":{\"a\":[1],\"b\":1}}\n{\"literal\":{\"a\":[2],\"b\":null}}\n",
        ),
        (
            implode(st(first_ms, :ms, ams)), implode(st(second_ns, :ns, syd)), tz_policy,
            tz_json(s -> "[{\"field\":\"$s\"}]"),
        ),
        (arr(st(first_ms, :ms, ams)), arr(st(second_ns, :ns, syd)), tz_policy, tz_json(s -> "[{\"field\":\"$s\"}]")),
        (
            null_of(implode(st(first_ms, :ms, ams))), implode(null_of(st(second_ns, :ns, syd))), tz_policy,
            "{\"literal\":null}\n{\"literal\":[null]}\n",
        ),
        (
            null_of(arr(st(first_ms, :ms, ams))), arr(null_of(st(second_ns, :ns, syd))), tz_policy,
            "{\"literal\":null}\n{\"literal\":[null]}\n",
        ),
        (
            dt(1735689600111, :ms), dt(1735776000123456, :us),
            CastPolicy(datetime_microseconds_downcast = true), naive_json("00:00:00.111", "00:00:00.123"),
        ),
        (
            dt(1735689600123456, :us), dt(1735776000789, :ms),
            CastPolicy(datetime_milliseconds_upcast = true), naive_json("00:00:00.123456", "00:00:00.789"),
        ),
        (
            dt(1735689600123456000, :ns), dt(1735776000789, :ms),
            CastPolicy(datetime_milliseconds_upcast = true), naive_json("00:00:00.123456", "00:00:00.789"),
        ),
        (
            dt(1735689600123456000, :ns), dt(1735776000654321, :us),
            CastPolicy(datetime_microseconds_upcast = true), naive_json("00:00:00.123456", "00:00:00.654321"),
        ),
        # upstream's "upcast", "downcast" and tuple forms are several flags here
        (
            dt(1735689600123456000, :ns), dt(1735776000789, :ms),
            CastPolicy(datetime_milliseconds_upcast = true, datetime_microseconds_upcast = true),
            naive_json("00:00:00.123456", "00:00:00.789"),
        ),
        (
            dt(1735689600111, :ms), dt(1735776000123456, :us),
            CastPolicy(datetime_nanoseconds_downcast = true, datetime_microseconds_downcast = true),
            naive_json("00:00:00.111", "00:00:00.123"),
        ),
        (
            dt(1735689600111, :ms), dt(1735776000123456, :us),
            CastPolicy(datetime_microseconds_downcast = true, datetime_milliseconds_upcast = true),
            naive_json("00:00:00.111", "00:00:00.123"),
        ),
    ]
    @testset "case $n" for (n, (a, b, policy, expected)) in enumerate(cases)
        a, b = _ms_literal(a), _ms_literal(b)
        for engine in (:default, :streaming)
            policy === nothing || @test_throws PolarsError _ms_cast_scan(a, b; engine)
            out = _ms_cast_scan(a, b; engine, cast_policy = policy)
            @test _ms_json(out) == expected
            @test isequal(collect_schema(lazy(out)), collect_schema(lazy(a)))
        end
    end
end

# py-polars: io/test_scan_options.py::test_scan_cast_options_datetime_physical_scaling
@testset "datetime cast_policy rescales the values" begin
    for (target, incoming, policy, phys, expected) in (
                (:ms, :us, CastPolicy(datetime_microseconds_downcast = true), 1_734_567_891_123_456, 1_734_567_891_123),
                (:us, :ms, CastPolicy(datetime_milliseconds_upcast = true), 1_734_567_891_789, 1_734_567_891_789_000),
                (:ns, :ms, CastPolicy(datetime_milliseconds_upcast = true), 1_734_567_891_789, 1_734_567_891_789_000_000),
                (:ns, :us, CastPolicy(datetime_microseconds_upcast = true), 1_734_567_891_123_456, 1_734_567_891_123_456_000),
                (:ms, :ns, CastPolicy(datetime_nanoseconds_downcast = true), 1_734_567_891_123_456_789, 1_734_567_891_123),
            ), engine in (:default, :streaming)
        out = _ms_cast_scan(
            _ms_literal(_ms_datetime(0, target)), _ms_literal(_ms_datetime(phys, incoming));
            engine, cast_policy = policy,
        )
        @test collect(select(out, cast(col("literal"), Int64))[:literal]) == [0, expected]
    end
end

# py-polars: io/test_scan_options.py::test_scan_cast_options_datetime_upcast_overflow_raises, ::test_scan_cast_options_datetime_wrong_direction, ::test_scan_cast_options_datetime_unknown_option
@testset "datetime cast_policy errors" begin
    for (target, incoming, policy, phys) in (
                (:ns, :ms, CastPolicy(datetime_milliseconds_upcast = true), 9_300_000_000_000),
                (:ns, :us, CastPolicy(datetime_microseconds_upcast = true), 900_000_000_000_000_000),
            ), nested in (false, true), engine in (:default, :streaming)
        wrap(e) = _ms_literal(nested ? implode(e) : e)
        a, b = wrap(_ms_datetime(0, target)), wrap(_ms_datetime(phys, incoming))
        @test_throws PolarsError _ms_cast_scan(a, b; engine, cast_policy = policy)
    end
    for (target, incoming, policy) in (
                (:ns, :us, CastPolicy(datetime_microseconds_downcast = true)),
                (:ms, :us, CastPolicy(datetime_microseconds_upcast = true)),
                (:ms, :us, CastPolicy(datetime_milliseconds_upcast = true)),
                (:ms, :us, CastPolicy(datetime_milliseconds_upcast = true, datetime_microseconds_upcast = true)),
                (:ns, :ms, CastPolicy(datetime_nanoseconds_downcast = true, datetime_microseconds_downcast = true)),
            ), engine in (:default, :streaming)
        a, b = _ms_literal(_ms_datetime(0, target)), _ms_literal(_ms_datetime(0, incoming))
        @test_throws PolarsError _ms_cast_scan(a, b; engine, cast_policy = policy)
    end
    @test_throws MethodError scan_parquet("x"; cast_policy = Dict("datetime_bogus" => true))
end

# py-polars: io/test_scan_options.py::test_scan_cast_options_forbid_int_downcast, ::test_scan_cast_options_extra_struct_fields, ::test_cast_options_ignore_extra_columns, ::test_scan_cast_options_extra_columns, ::test_scan_cast_options_integer_to_float
@testset "cast_policy and extra columns" begin
    a, b = _ms_literal(cast(lit(1), Int8)), _ms_literal(cast(lit(2), Int32))
    @test_throws PolarsError _ms_cast_scan(a, b)
    @test_throws PolarsError _ms_cast_scan(a, b; cast_policy = CastPolicy(integer_upcast = true))

    a = _ms_literal(as_struct(cast(lit(1), Int32) |> alias("a")))
    b = _ms_literal(as_struct(cast(lit(2), Int32) |> alias("a"), cast(lit(1), Int32) |> alias("extra_field")))
    @test_throws PolarsError _ms_cast_scan(a, b)
    out = _ms_cast_scan(a, b; cast_policy = CastPolicy(extra_struct_fields_raise = false))
    @test collect(out[:literal]) == [(; a = 1), (; a = 2)]
    @test isequal(collect_schema(lazy(out)), collect_schema(lazy(a)))

    for (first_, second_, expected) in (
            (DataFrame((; a = [1])), DataFrame((; a = [2], b = [1])), DataFrame((; a = [1, 2]))),
            (DataFrame((; a = [1], b = [1])), DataFrame((; a = [2], b = [2], c = [2])), DataFrame((; a = [1, 2], b = [1, 2]))),
        )
        @test_throws PolarsError _ms_cast_scan(first_, second_)
        @test _ms_cast_scan(first_, second_; allow_extra_columns = true) == expected
    end

    # upstream passes the float `schema` to the scan; here the first file provides it
    for T in (Float32, Float64)
        a, b = _ms_literal(cast(lit(0.0), T)), _ms_literal(lit(1))
        @test_throws PolarsError _ms_cast_scan(a, b)
        out = _ms_cast_scan(a, b; cast_policy = CastPolicy(integer_to_float_cast = true))
        @test collect(out[:literal]) == [0, 1]
        @test eltype(out[:literal]) == T
    end
end

# `len()` of a scan. CSV has a row counter of its own, shown as FAST COUNT in the plan.
function _ms_check_len(lf, n; fast)
    q = select(lf, len())
    @test occursin("FAST COUNT", explain(q)) == fast
    out = collect(q)
    @test out == DataFrame((; len = [n]))
    @test eltype(out[:len]) == UInt32
    return nothing
end

# py-polars: io/test_lazy_count_star.py::test_count_csv, ::test_count_parquet, ::test_count_ipc, ::test_count_ndjson
@testset "len of a scan" begin
    for (ext, scan, write_) in _MS_FORMATS
        dir = _ms_dir(write_, fill(DataFrame((; a = collect(1:27))), 5))
        _ms_check_len(scan(joinpath(dir, "f0001.bin")), 27; fast = ext == "csv")
        _ms_check_len(scan(joinpath(dir, "*.bin")), 135; fast = ext == "csv")
    end
end

# py-polars: io/test_lazy_count_star.py::test_count_csv_comment_char, ::test_count_csv_no_newline_on_last_22564, ::test_commented_csv, ::test_count_projection_pd, ::test_csv_scan_skip_lines_len_22889
@testset "len of a CSV scan" begin
    path = joinpath(mktempdir(), "data.csv")
    write(path, "\na,b\n1,2\n\n#\n3,4\n")
    @test read_csv(path; comment_prefix = "#") == DataFrame((; a = [1, missing, 3], b = [2, missing, 4]))
    _ms_check_len(scan_csv(path; comment_prefix = "#"), 3; fast = true)

    write(path, "a,b\n1,2\n3,4\n5,6")
    for kw in ((;), (; comment_prefix = "#"))
        @test size(read_csv(path; kw...), 1) == 3
        _ms_check_len(scan_csv(path; kw...), 3; fast = true)
    end

    write(path, "A,B\nGr1,A\nGr1,B\n# comment line\n")
    _ms_check_len(scan_csv(path; comment_prefix = "#"), 2; fast = true)
    for (text, n) in (
            ("AAA", 1), ("AAA\nBBB", 2), ("AAA\n#comment\nBBB\n#comment", 2),
            ("AAA\n#comment\nBBB\n#comment\nCCC\n#comment", 3), ("AAA\n#comment\nBBB\n#comment\nCCC\n#comment\n", 3),
        )
        write(path, text)
        _ms_check_len(scan_csv(path; has_header = false, comment_prefix = "#"), n; fast = true)
    end

    write_csv(path, DataFrame((; a = [0, 1, 2], b = [0, 1, 2])))
    _ms_check_len(select(with_row_index(scan_csv(path)), Selectors.all()), 3; fast = true)

    # upstream's `skip_lines`; `skip_rows` is the same without quoted fields
    write(path, "col\n1\n2\n3")
    _ms_check_len(scan_csv(path; skip_rows = 2), 1; fast = true)
    @test size(read_csv(path; skip_rows = 2), 1) == 1
    write(path, "1\n2\n3\n4\n5\n6\n7\n8\n9\n0\n"^1000)
    _ms_check_len(scan_csv(path; skip_rows = 1000, has_header = false), 9000; fast = true)
end

# py-polars: io/test_lazy_count_star.py::test_count_compressed_csv_18057, ::test_count_compressed_ndjson
@testset "len of a gzipped scan" begin
    path = joinpath(mktempdir(), "data.gz")
    # gzip of "\na,b,c\n1,a,1.0\n2,b,2.0,\n3,c,3.0\n"
    write(
        path, UInt8[
            31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 227, 74, 212, 73, 210, 73, 230, 50, 212, 73, 212, 49, 212, 51,
            224, 50, 2, 242, 140, 244, 12, 116, 184, 140, 117, 146, 117, 140, 129, 2, 0, 208, 46, 116, 140, 32, 0, 0, 0,
        ]
    )
    @test read_csv(path; truncate_ragged_lines = true) ==
        DataFrame((; a = [1, 2, 3], b = ["a", "b", "c"], c = [1.0, 2.0, 3.0]))
    _ms_check_len(scan_csv(path; truncate_ragged_lines = true), 3; fast = true)

    # gzip of the NDJSON rows {"x":0} to {"x":4}
    write(
        path, UInt8[
            31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 171, 86, 170, 80, 178, 50, 168, 229, 170, 6, 209, 134, 80, 218,
            8, 74, 27, 67, 105, 147, 90, 46, 0, 59, 36, 130, 5, 40, 0, 0, 0,
        ]
    )
    @test read_ndjson(path) == DataFrame((; x = 0:4))
    _ms_check_len(scan_ndjson(path), 5; fast = false)
end
