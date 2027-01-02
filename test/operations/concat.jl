@testset "concat" begin
    a = DataFrame((; id = [1, 2], name = ["x", "y"]))
    b = DataFrame((; id = [3, 4], name = ["z", "w"]))

    r = concat([a, b])
    @test size(r) == (4, 2)
    @test r[:id] == [1, 2, 3, 4]
    @test r[:name] == ["x", "y", "z", "w"]

    # single-frame concat is a no-op
    r_single = concat([a])
    @test size(r_single) == (2, 2)
    @test r_single[:id] == [1, 2]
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
    # has a real column schema, above) can be followed by any other
    schemaless = DataFrame(NamedTuple())
    @test collect(concat([schemaless, DataFrame((; a = [1]))])[:a]) == [1]
    relaxed = concat([schemaless, DataFrame((; a = [1])), DataFrame((; a = [2.5]))]; how = :vertical_relaxed)
    @test collect(relaxed[:a]) == [1.0, 2.5]
    @test size(concat([schemaless, schemaless])) == (0, 0)
    @test_throws PolarsError concat([DataFrame((; a = [1])), schemaless])
end

# py-polars: functions/test_concat.py::test_concat_horizontally_strict
@testset "concat :horizontal needs the same height, :horizontal_extend pads with nulls" begin
    d1 = DataFrame((; c = [11], d = [42]))
    d2 = DataFrame((; c = [11, 12], d = [42, 24]))
    d3 = DataFrame((; a = [0, 1, 2], b = [1, 2, 3]))
    for (left, c, d) in [(d1, [11, missing, missing], [42, missing, missing]), (d2, [11, 12, missing], [42, 24, missing])]
        @test_throws PolarsError concat([left, d3]; how = :horizontal)
        for out in (concat([left, d3]; how = :horizontal_extend), collect(concat([lazy(left), lazy(d3)]; how = "horizontal_extend")))
            @test names(out) == ["c", "d", "a", "b"]
            @test isequal(collect(out[:c]), c)
            @test isequal(collect(out[:d]), d)
            @test collect(out[:a]) == [0, 1, 2]
            @test collect(out[:b]) == [1, 2, 3]
        end
    end
end

# py-polars: functions/test_concat.py::test_concat_df, ::test_concat_series, ::test_concat_single_element, ::test_concat_invalid_how_parameter, ::test_concat_unsupported_type, ::test_concat_invalid_schema_err_20355
@testset "concat: repeated inputs and errors" begin
    df1 = DataFrame((; a = [2, 1, 3], b = [1, 2, 3], c = [1, 2, 3]))
    r = concat([df1, df1, df1])
    @test collect(r[:a]) == repeat([2, 1, 3], 3)
    @test collect(r[:c]) == repeat([1, 2, 3], 3)
    @test collect(df1[:a]) == [2, 1, 3]
    @test size(df1) == (3, 3)

    @test_throws PolarsError concat(DataFrame[])
    @test_throws PolarsError concat(Polars.LazyFrame[])

    lf1 = lazy(DataFrame((; x = [1], y = [missing])))
    lf2 = lazy(DataFrame((; y = [1])))
    @test_throws PolarsError collect(concat([lf1, lf2]); engine = :streaming)
end

# py-polars: functions/test_concat.py::test_concat_ordered_union_slice_done_28272, ::test_concat_lf_stack_overflow
@testset "concat: nested unions" begin
    bar = lazy(DataFrame((; a = [0])))
    for i in 0:999
        bar = concat([bar, lazy(DataFrame((; a = [i])))])
    end
    out = collect(bar)
    @test collect(out[:a]) == [0; 0:999]
end

# py-polars: functions/test_functions.py::test_concat_align, ::test_concat_align_no_common_cols
@testset "concat: how = :align" begin
    a = DataFrame((; a = ["a", "b", "d", "e", "e"], b = [1, 2, 4, 5, 6]))
    b = DataFrame((; a = ["a", "b", "c"], c = [5.5, 6.0, 7.5]))
    c = DataFrame((; a = ["a", "b", "c", "d", "e"], d = ["w", "x", "y", "z", missing]))

    for how in (:align, :align_full)
        out = concat([a, b, c]; how)
        @test names(out) == ["a", "b", "c", "d"]
        @test collect(out[:a]) == ["a", "b", "c", "d", "e", "e"]
        @test isequal(collect(out[:b]), [1, 2, missing, 4, 5, 6])
        @test isequal(collect(out[:c]), [5.5, 6.0, 7.5, missing, missing, missing])
        @test isequal(collect(out[:d]), ["w", "x", "y", "z", missing, missing])
    end
    out = concat([a, b, c]; how = :align_left)
    @test collect(out[:a]) == ["a", "b", "d", "e", "e"]
    @test isequal(collect(out[:d]), ["w", "x", "z", missing, missing])
    out = concat([a, b, c]; how = :align_right)
    @test collect(out[:a]) == ["a", "b", "c", "d", "e"]
    @test isequal(collect(out[:b]), [1, 2, missing, missing, missing])
    out = concat([a, b, c]; how = :align_inner)
    @test collect(out[:a]) == ["a", "b"]
    @test collect(out[:c]) == [5.5, 6.0]

    # lazy frames stay lazy, and a single frame is returned as it is
    out = concat([lazy(a), lazy(b)]; how = :align_left)
    @test out isa Polars.LazyFrame
    @test isequal(collect(collect(out)[:c]), [5.5, 6.0, missing, missing, missing])
    @test collect(concat([b[[3, 1, 2], :]]; how = :align)[:a]) == ["c", "a", "b"]

    # several common columns are all keys, in the order of the first frame
    k1 = DataFrame((; k1 = [1, 1], k2 = ["b", "a"], x = [1, 2]))
    k2 = DataFrame((; k2 = ["b", "a"], k1 = [1, 1], y = [3, 4]))
    out = concat([k1, k2]; how = :align)
    @test names(out) == ["k1", "k2", "x", "y"]
    @test collect(out[:k2]) == ["a", "b"]
    @test collect(out[:y]) == [4, 3]

    @test_throws ArgumentError concat([a, DataFrame((; q = [1]))]; how = :align)
    @test_throws ArgumentError concat(DataFrame[]; how = :align)
    # a column that some frames share, but not all, would silently lose values
    @test_throws ArgumentError concat([a, b, DataFrame((; a = ["a"], c = [1.0], z = [1]))]; how = :align)
    @test_throws PolarsError concat([a, DataFrame((; a = [1], z = [1]))]; how = :align)
end

@testset "[df1; df2] and [df1 df2]" begin
    a, b = DataFrame((; x = [1, 2])), DataFrame((; x = [3]))
    @test [a; b; a] == vcat(a, b, a) == concat([a, b, a])
    @test vcat(a) == a && reduce(vcat, [a, b]) == concat([a, b])
    @test collect([lazy(a); lazy(b)]) == [a; b]
    @test [a rename(a, "x" => "y")] == DataFrame((; x = [1, 2], y = [1, 2]))
    @test_throws PolarsError [a; rename(b, "x" => "y")]
    @test [a, b] isa Vector{DataFrame}
end
