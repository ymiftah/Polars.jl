@testset "concat" begin
    a = DataFrame((; id = [1, 2], name = ["x", "y"]))
    b = DataFrame((; id = [3, 4], name = ["z", "w"]))

    r = concat([a, b])
    @test size(r) == (4, 2)
    @test r[:id] == [1, 2, 3, 4]
    @test r[:name] == ["x", "y", "z", "w"]

    # LazyFrame entry point agrees, and stacks every frame in the list including the first
    r_lazy = concat([lazy(a), lazy(b)]) |> collect
    @test r_lazy[:id] == r[:id]
    @test r_lazy[:name] == r[:name]

    # concatenating a frame with itself doubles it, including the first occurrence
    r_self = concat([a, a])
    @test size(r_self) == (4, 2)
    @test r_self[:id] == [1, 2, 1, 2]

    # single-frame concat is a no-op
    r_single = concat([a])
    @test size(r_single) == (2, 2)
    @test r_single[:id] == [1, 2]

    # explicit how=:vertical agrees with the default
    r_explicit = concat([a, b]; how = :vertical)
    @test r_explicit[:id] == r[:id]
end

@testset "concat how modes" begin
    a = DataFrame((; id = [1, 2], name = ["x", "y"]))

    # :diagonal -- frames with different columns, missing filled with `missing`
    c = DataFrame((; id = [3, 4], extra = [true, false]))
    r_diag = concat([a, c]; how = :diagonal)
    @test size(r_diag) == (4, 3)
    @test Set(names(r_diag)) == Set(["id", "name", "extra"])
    @test r_diag[:id] == [1, 2, 3, 4]
    @test isequal(collect(r_diag[:name]), ["x", "y", missing, missing])
    @test isequal(collect(r_diag[:extra]), [missing, missing, true, false])

    # :vertical_relaxed -- differing-but-compatible dtypes cast to their common supertype
    d_int = DataFrame((; v = [1, 2]))
    d_float = DataFrame((; v = [3.5, 4.5]))
    r_relaxed = concat([d_int, d_float]; how = :vertical_relaxed)
    @test eltype(r_relaxed[:v]) == Float64
    @test collect(r_relaxed[:v]) == [1.0, 2.0, 3.5, 4.5]

    # :diagonal_relaxed combines both behaviors
    r_diag_relaxed = concat([d_int, DataFrame((; v = [5.5], w = [true]))]; how = :diagonal_relaxed)
    @test size(r_diag_relaxed) == (3, 2)
    @test eltype(r_diag_relaxed[:v]) == Float64

    # :horizontal -- stack columns side by side (same row count required)
    e = DataFrame((; extra = [10, 20]))
    r_horiz = concat([a, e]; how = :horizontal)
    @test size(r_horiz) == (2, 3)
    @test Set(names(r_horiz)) == Set(["id", "name", "extra"])
    @test r_horiz[:extra] == [10, 20]

    @test_throws ErrorException concat([a, e]; how = :bogus)
end

# py-polars: functions/test_concat.py::test_concat_with_empty_dataframes, ::test_concat_to_empty
@testset "concat with empty (0-row) frames" begin
    # a 0-row frame with a real (non-empty) schema concatenates cleanly with data on either side
    # (py-polars test_concat_with_empty_dataframes)
    empty_typed = DataFrame((; a = Int64[], b = String[]))
    data = DataFrame((; a = [1, 2], b = ["x", "y"]))
    for out in (concat([empty_typed, data]), concat([data, empty_typed]))
        @test collect(out[:a]) == [1, 2]
        @test collect(out[:b]) == ["x", "y"]
    end

    # a genuinely SCHEMA-LESS frame (0 rows, 0 columns -- distinct from a 0-row frame that still
    # has a real column schema, above) fails to concat here even though py-polars' `pl.concat`
    # treats it as vacuously compatible with anything (py-polars test_concat_to_empty). Confirmed
    # live divergence: eager concat goes through the lazy union, not `vstack` as upstream's does.
    schemaless = DataFrame(NamedTuple())
    @test_broken collect(concat([schemaless, DataFrame((; a = [1]))])[:a]) == [1]
end

# py-polars: functions/test_concat.py::test_concat_horizontally_strict
@testset "concat :horizontal pads shorter frames with nulls" begin
    d1 = DataFrame((; c = [11], d = [42]))
    d2 = DataFrame((; c = [11, 12], d = [42, 24]))
    d3 = DataFrame((; a = [0, 1, 2], b = [1, 2, 3]))
    for (left, c, d) in [(d1, [11, missing, missing], [42, missing, missing]), (d2, [11, 12, missing], [42, 24, missing])]
        for out in (concat([left, d3]; how = :horizontal), collect(concat([lazy(left), lazy(d3)]; how = :horizontal)))
            @test names(out) == ["c", "d", "a", "b"]
            @test isequal(collect(out[:c]), c)
            @test isequal(collect(out[:d]), d)
            @test collect(out[:a]) == [0, 1, 2]
            @test collect(out[:b]) == [1, 2, 3]
        end
    end
end

# py-polars: functions/test_concat.py::test_concat_horizontal, ::test_concat_horizontal_extend, ::test_concat_lazyframe_horizontal, ::test_concat_lazyframe_horizontal_extend, ::test_concat_with_empty_dataframes_nonstrict_25727, ::test_concat_with_empty_dataframes_strict_25725
@testset "concat :horizontal with unequal and empty inputs" begin
    h1 = DataFrame((; a = [1, 2, 3]))
    h2 = DataFrame((; b = [4, 5]))
    h3 = DataFrame((; c = [6, 7, 8]))
    h4 = DataFrame((; c = [6, 7, 8, 9]))
    for f in (identity, lazy)
        hcat_(frames...) = collect(lazy(concat([f(x) for x in frames]; how = :horizontal)))
        r = hcat_(h1, h2)
        @test collect(r[:a]) == [1, 2, 3]
        @test isequal(collect(r[:b]), [4, 5, missing])
        r = hcat_(h1, h3)
        @test (collect(r[:a]), collect(r[:c])) == ([1, 2, 3], [6, 7, 8])
        r = hcat_(h1, h2, h4)
        @test isequal(collect(r[:a]), [1, 2, 3, missing])
        @test isequal(collect(r[:b]), [4, 5, missing, missing])
        @test collect(r[:c]) == [6, 7, 8, 9]
        r = hcat_(DataFrame((; a = [1, 2])), DataFrame((; b = [3, 4, 5])))
        @test isequal(collect(r[:a]), [1, 2, missing])
        @test collect(r[:b]) == [3, 4, 5]
    end

    lf = lazy(DataFrame((; a = [1, 2], b = ["x", "y"])))
    r = concat([lf, select(lf)]; how = :horizontal) |> collect
    @test names(r) == ["a", "b"]
    @test (collect(r[:a]), collect(r[:b])) == ([1, 2], ["x", "y"])
    r = concat([lazy(DataFrame((; c = Int[]))), lf]; how = :horizontal) |> collect
    @test names(r) == ["c", "a", "b"]
    @test isequal(collect(r[:c]), [missing, missing])
    @test (collect(r[:a]), collect(r[:b])) == ([1, 2], ["x", "y"])
    @test eltype(r[:c]) == Union{Missing, Int64}
end

# py-polars: functions/test_concat.py::test_concat_horizontal_lazy_strict_raises_shape_error_27415
@testset "concat :horizontal followed by a projection" begin
    q = concat(
        [lazy(DataFrame((; x = [0, 1]))), lazy(DataFrame((; y = [0, 1, 2]))), lazy(DataFrame((; z = [0, -1, -2])))];
        how = :horizontal,
    )
    @test collect(collect(select(q, "y"))[:y]) == [0, 1, 2]
    r = collect(select(q, "z", "y"))
    @test names(r) == ["z", "y"]
    @test (collect(r[:z]), collect(r[:y])) == ([0, -1, -2], [0, 1, 2])
end

# py-polars: functions/test_concat.py::test_concat_vertically_relaxed
@testset "concat :vertical_relaxed finds the supertype in either order" begin
    a = DataFrame((; a = Int8[1, 2, 3], b = [true, false, missing]))
    b = DataFrame((; a = Int16[43, 2, 3], b = [32, 1, missing]))
    c = DataFrame((; a = [1, 2], b = [2, 1]))
    d = DataFrame((; a = [1.0, 0.2], b = [missing, 0.1]))
    for (frames, T, U, av, bv) in [
            ([a, b], Int16, Int64, [1, 2, 3, 43, 2, 3], [1, 0, missing, 32, 1, missing]),
            ([b, a], Int16, Int64, [43, 2, 3, 1, 2, 3], [32, 1, missing, 1, 0, missing]),
            ([c, d], Float64, Float64, [1.0, 2.0, 1.0, 0.2], [2.0, 1.0, missing, 0.1]),
            ([d, c], Float64, Float64, [1.0, 0.2, 1.0, 2.0], [missing, 0.1, 2.0, 1.0]),
        ]
        out = concat(frames; how = :vertical_relaxed)
        @test eltype(out[:a]) == T
        @test nonmissingtype(eltype(out[:b])) == U
        @test collect(out[:a]) == av
        @test isequal(collect(out[:b]), bv)
    end
end

# py-polars: functions/test_concat.py::test_concat_diagonal, ::test_concat_diagonal_relaxed, ::test_concat_lazyframe_diagonal, ::test_concat_null_20501
@testset "concat :diagonal values, supertypes and nulls" begin
    r = concat(
        [DataFrame((; a = [1, 2], b = [3, 4])), DataFrame((; a = [5, 6], c = [7, 8])), DataFrame((; b = [9, 10], c = [11, 12]))];
        how = :diagonal,
    )
    @test names(r) == ["a", "b", "c"]
    @test isequal(collect(r[:a]), [1, 2, 5, 6, missing, missing])
    @test isequal(collect(r[:b]), [3, 4, missing, missing, 9, 10])
    @test isequal(collect(r[:c]), [missing, missing, 7, 8, 11, 12])

    lazy_r = concat([lazy(DataFrame((; a = [1, 2], b = [3, 4]))), lazy(DataFrame((; a = [5, 6], c = [7, 8])))]; how = :diagonal) |> collect
    @test names(lazy_r) == ["a", "b", "c"]
    @test collect(lazy_r[:a]) == [1, 2, 5, 6]
    @test isequal(collect(lazy_r[:b]), [3, 4, missing, missing])
    @test isequal(collect(lazy_r[:c]), [missing, missing, 7, 8])

    e1 = DataFrame((; a = Int32[1, 2], c = [10, 20]))
    e2 = DataFrame((; a = [3.5, 4.5], b = Float32[30.1, 40.2]))
    e3 = DataFrame((; b = [5, 6], c = [50, 60]))
    r = concat([e1, e2, e3]; how = :diagonal_relaxed)
    @test names(r) == ["a", "c", "b"]
    @test nonmissingtype.(eltype.([r[:a], r[:b], r[:c]])) == [Float64, Float64, Int64]
    @test isequal(collect(r[:a]), [1.0, 2.0, 3.5, 4.5, missing, missing])
    @test isequal(collect(r[:c]), [10, 20, missing, missing, 50, 60])
    @test approx_or_missing(collect(r[:b]), [missing, missing, 30.1, 40.2, 5.0, 6.0]; rtol = 1.0e-5)

    r = concat([lazy(DataFrame((; id = [1], value = ["foo"]))), lazy(DataFrame((; id = [2], value = [missing])))]) |> collect
    @test collect(r[:id]) == [1, 2]
    @test isequal(collect(r[:value]), ["foo", missing])
end

# py-polars: functions/test_concat.py::test_concat_df, ::test_concat_series, ::test_concat_single_element, ::test_concat_invalid_how_parameter, ::test_concat_unsupported_type, ::test_concat_invalid_schema_err_20355
@testset "concat: repeated inputs and errors" begin
    df1 = DataFrame((; a = [2, 1, 3], b = [1, 2, 3], c = [1, 2, 3]))
    r = concat([df1, df1, df1])
    @test collect(r[:a]) == repeat([2, 1, 3], 3)
    @test collect(r[:c]) == repeat([1, 2, 3], 3)
    @test collect(df1[:a]) == [2, 1, 3]
    @test size(df1) == (3, 3)

    s = select(df1, "a")
    @test collect(concat([s, s])[:a]) == [2, 1, 3, 2, 1, 3]
    @test collect(s[:a]) == [2, 1, 3]
    @test collect(concat([s])[:a]) == [2, 1, 3]

    @test_throws PolarsError concat(DataFrame[])
    @test_throws PolarsError concat(Polars.LazyFrame[])
    @test_throws ErrorException concat([df1, df1]; how = :rubbish)
    @test_throws MethodError concat([1, 2, 3])

    lf1 = lazy(DataFrame((; x = [1], y = [missing])))
    lf2 = lazy(DataFrame((; y = [1])))
    @test_throws PolarsError collect(concat([lf1, lf2]); engine = :streaming)
end

# py-polars: functions/test_concat.py::test_concat_ordered_union_slice_done_28272, ::test_concat_lf_stack_overflow
@testset "concat: nested unions" begin
    lf = lazy(DataFrame((; x = [0, 1, 2, 3])))
    lf = concat([lf, lf])
    lf = concat([lf, lf])
    q = Polars.slice(unique(lf, "x"; keep = :first, maintain_order = true), 0, 2)
    @test collect(collect(q; engine = :streaming)[:x]) == [0, 1]

    bar = lazy(DataFrame((; a = [0])))
    for i in 0:999
        bar = concat([bar, lazy(DataFrame((; a = [i])))])
    end
    out = collect(bar)
    @test collect(out[:a]) == [0; 0:999]
end

# py-polars: functions/test_concat.py::test_concat_multiple_parquet_inmem
@testset "concat of parquet files" begin
    d1 = DataFrame((; a = [1, 2, 3], b = ["xyz", "abc", "wow"]))
    d2 = DataFrame((; a = [5, 6, 7], b = ["a", "few", "entries"]))
    r = concat([read_parquet(write_temp_parquet(d1)), read_parquet(write_temp_parquet(d2))])
    @test collect(r[:a]) == [1, 2, 3, 5, 6, 7]
    @test collect(r[:b]) == ["xyz", "abc", "wow", "a", "few", "entries"]
end

# py-polars: functions/test_concat.py::test_concat_expressions, ::test_concat_19877, ::test_concat_group_by, ::test_concat_zip_series_21980, ::test_concat_expressions_stack_overflow
@testset "concatenating expressions, through list concat" begin
    # There is no vertical `concat` of expressions; flattening a `concat_list` of the imploded
    # columns gives the same column.
    ab = flatten(concat_list([Polars.implode(col("a")), Polars.implode(col("b"))]))
    df = DataFrame((; a = [1, 2], b = [3, 4]))
    @test collect(select(df, alias(ab, "concatenated"))[:concatenated]) == [1, 2, 3, 4]
    r = select(df, ab)
    @test names(r) == ["a"]
    @test collect(r[:a]) == [1, 2, 3, 4]

    g = DataFrame((; g = [0, 0, 0, 0, 1, 1, 1, 1], a = collect(0:7), b = collect(8:15)))
    r = sort(agg(group_by(g, "g"), ab), "g")
    @test collect(r[:g]) == [0, 1]
    @test collect(r[:a]) == [[0, 1, 2, 3, 8, 9, 10, 11], [4, 5, 6, 7, 12, 13, 14, 15]]

    xy = flatten(concat_list([Polars.implode(col("x")), Polars.implode(col("y"))]))
    r = select(DataFrame((; x = [1], y = [2])), xy, alias(lit(Series("", [3, 4])), ""))
    @test names(r) == ["x", ""]
    @test (collect(r[1]), collect(r[2])) == ([1, 2], [3, 4])

    many = select(DataFrame((; z = [1])), flatten(concat_list([lit(x) for x in 0:9999])))
    @test collect(many[1]) == 0:9999
end
