@testset "fill_null / fill_nan" begin
    df = DataFrame((; x = [1.0, missing, 3.0, NaN]))

    r = select(df, fill_null(col("x"), lit(0.0)) |> alias("filled"))
    @test r[:filled][1] == 1.0
    @test r[:filled][2] == 0.0
    @test r[:filled][3] == 3.0
    @test isnan(r[:filled][4])

    df2 = DataFrame((; x = [1.0, NaN, missing, 4.0]))
    r2 = select(df2, fill_nan(col("x"), lit(-1.0)) |> alias("filled"))
    @test r2[:filled][1] == 1.0
    @test r2[:filled][2] == -1.0
    @test ismissing(r2[:filled][3])
    @test r2[:filled][4] == 4.0
end

@testset "has_nulls (py-polars test_has_nulls_expr / test_has_nulls_group_by) -- pure Julia composition over null_count, no FFI needed" begin
    df = DataFrame((; a = Union{Missing, Int}[1, 2, missing], b = ["x", "y", "z"]))
    r = select(df, alias(has_nulls(col("a")), "a"), alias(has_nulls(col("b")), "b"))
    @test only(r[:a]) == true
    @test only(r[:b]) == false

    df_grouped = DataFrame(
        (;
            g = ["a", "a", "b", "b", "c", "c", "d"],
            x = Union{Missing, Int}[1, missing, 2, 3, missing, missing, 4],
        )
    )
    r_grouped = collect(agg(group_by(lazy(df_grouped), "g"), alias(has_nulls(col("x")), "x")))
    by_group = Dict(r_grouped[:g][i] => r_grouped[:x][i] for i in 1:size(r_grouped, 1))
    @test by_group["a"] == true
    @test by_group["b"] == false
    @test by_group["c"] == true
    @test by_group["d"] == false
end

@testset "fill_null with strategy" begin
    df = DataFrame((; x = [1, missing, missing, 4, missing]))

    fwd = select(df, alias(fill_null(col("x"); strategy = :forward), "f"))
    @test isequal(collect(fwd[:f]), [1, 1, 1, 4, 4])

    bwd = select(df, alias(fill_null(col("x"); strategy = :backward), "f"))
    @test isequal(collect(bwd[:f]), [1, 4, 4, 4, missing])

    bwd_limited = select(df, alias(fill_null(col("x"); strategy = :backward, limit = 1), "f"))
    @test isequal(collect(bwd_limited[:f]), [1, missing, 4, 4, missing])

    r_mean = select(df, alias(fill_null(col("x"); strategy = :mean), "f"))
    @test collect(r_mean[:f]) == [1, 2, 2, 4, 2] # mean(1, 4) = 2.5, truncated back to the Int64 dtype

    r_min = select(df, alias(fill_null(col("x"); strategy = :min), "f"))
    @test isequal(collect(r_min[:f]), [1, 1, 1, 4, 1])

    r_max = select(df, alias(fill_null(col("x"); strategy = :max), "f"))
    @test isequal(collect(r_max[:f]), [1, 4, 4, 4, 4])

    r_zero = select(df, alias(fill_null(col("x"); strategy = :zero), "f"))
    @test collect(r_zero[:f]) == [1, 0, 0, 4, 0]

    r_one = select(df, alias(fill_null(col("x"); strategy = :one), "f"))
    @test collect(r_one[:f]) == [1, 1, 1, 4, 1]

    # curried form for |> pipelines
    r_curried = select(df, alias(col("x") |> fill_null(strategy = :zero), "f"))
    @test collect(r_curried[:f]) == [1, 0, 0, 4, 0]

    @test_throws ErrorException fill_null(col("x"); strategy = :bogus)
end

@testset "forward_fill / backward_fill (shorthand for fill_null with a :forward/:backward strategy)" begin
    df = DataFrame((; x = [1, missing, missing, 4, missing]))

    r_fwd = select(df, alias(forward_fill(col("x")), "f"))
    @test isequal(collect(r_fwd[:f]), [1, 1, 1, 4, 4])

    r_bwd = select(df, alias(backward_fill(col("x")), "f"))
    @test isequal(collect(r_bwd[:f]), [1, 4, 4, 4, missing])

    r_fwd_limited = select(df, alias(forward_fill(col("x"); limit = 1), "f"))
    @test isequal(collect(r_fwd_limited[:f]), [1, 1, missing, 4, 4])

    # curried forms for |> pipelines
    r_curried_fwd = select(df, alias(col("x") |> forward_fill(), "f"))
    @test isequal(collect(r_curried_fwd[:f]), [1, 1, 1, 4, 4])

    r_curried_bwd = select(df, alias(col("x") |> backward_fill(limit = 1), "f"))
    @test isequal(collect(r_curried_bwd[:f]), [1, missing, 4, 4, missing])
end

@testset "interpolate" begin
    df = DataFrame((; x = [missing, 1.0, missing, missing, 4.0, missing]))

    r_linear = select(df, alias(interpolate(col("x")), "i"))
    linear = [r_linear[:i][i] for i in 1:6]
    @test ismissing(linear[1])
    @test linear[2:5] ≈ [1.0, 2.0, 3.0, 4.0]
    @test ismissing(linear[6])

    r_nearest = select(df, alias(interpolate(col("x"); method = :nearest), "i"))
    nearest = [r_nearest[:i][i] for i in 1:6]
    @test ismissing(nearest[1])
    @test nearest[2:5] ≈ [1.0, 1.0, 4.0, 4.0]
    @test ismissing(nearest[6])

    @test_throws ErrorException interpolate(col("x"); method = :bogus)
end

@testset "coalesce with plain values and column names" begin
    df = DataFrame((; a = [1, missing, missing], b = [9, 8, missing], s = ["x", missing, "z"]))
    vals(e) = collect(select(df, alias(e, "r"))[:r])
    # used to fall through to Base's `coalesce`, which returned `col("a")` unchanged
    @test vals(coalesce(col("a"), 0)) == [1, 0, 0]
    @test vals(coalesce(col("a"), col("b"), 0)) == [1, 8, 0]
    @test vals(coalesce(col("a"), "b", 0)) == [1, 8, 0]
    @test vals(coalesce(col("a"), :b, missing, 0)) == [1, 8, 0]
    @test vals(coalesce(col("s"), lit("none"))) == ["x", "none", "z"]
    @test_throws PolarsError vals(coalesce(col("s"), "none")) # a column name
    @test isequal(vals(coalesce(col("a"))), [1, missing, missing])
end

@testset "!expr and ~expr negate" begin
    df = DataFrame((; x = [1, 2, missing], ok = [true, false, missing]))
    negated = [false, true, missing]
    for f in (!, ~, Polars.not)
        @test isequal(collect(select(df, f(col("ok")))[:ok]), negated)
        @test isequal(collect(select(df, f(f(col("ok"))))[:ok]), collect(df[:ok]))
    end
    @test isequal(collect(select(df, .!col("ok"))[:ok]), negated)
    @test collect(filter(df, !is_in(col("x"), [1]))[:x]) == [2]
    @test collect(filter(df, !is_null(col("x")) & ~(col("x") > 1))[:x]) == [1]
end

# py-polars: operations/test_fill_null.py::test_fill_null_minimal_upcast_4056, ::test_fill_null_int_dtype_15546, ::test_fill_null_static_schema_4843
@testset "fill_null with an integer keeps the column's dtype if the value fits" begin
    df = with_columns(DataFrame((; a = [-1, 2, missing])), cast(col("a"), Int8))
    int8 = Selectors.as_expr(Selectors.by_dtype(Int8))
    negative = with_columns(df, fill_null(int8, -1))
    @test collect(negative[:a]) == [-1, 2, -1]
    @test eltype(select(df, fill_null(int8, -3_000_000_000))[1]) == Int64
    wide = with_columns(df, fill_null(int8, -1000))
    @test collect(wide[:a]) == [-1, 2, -1000]
    @test eltype(negative[:a]) == Int8
    @test eltype(wide[:a]) == Int16

    out = collect(fill_null(lazy(df), 0))[:a]
    @test collect(out) == [-1, 2, 0] && eltype(out) == Int8

    lf = lazy(DataFrame((; a = [1, 2, missing], b = [1, missing, 4])))
    int64 = Selectors.as_expr(Selectors.by_dtype(Int64))
    filled = select(select(lf, fill_null(int64, 0)), int64)
    planned = collect_schema(filled)
    @test planned.names == (:a, :b) && nonmissingtype.(planned.types) == (Int64, Int64)
end

# py-polars: operations/test_fill_null.py::test_fill_null_non_lit, ::test_fill_null_lit_, ::test_fill_null_f32_with_lit, ::test_fill_null_decimal_with_int_14331
@testset "fill_null of a whole frame, and of Float32 and Decimal columns" begin
    base = DataFrame(
        (;
            a = Union{Missing, Int32}[1, missing], b = Union{Missing, UInt32}[missing, 2],
            c = Union{Missing, Int}[missing, 2], d = Union{Missing, Int}[missing, 2],
        )
    )
    df = with_columns(base, cast_decimal(col("d"), 10, 2))
    nulls(df) = [only(collect(null_count(df)[name])) for name in Tables.columnnames(df)]
    out = fill_null(df, 0)
    @test nulls(out) == [0, 0, 0, 0]
    @test collect(select(out, cast(col("d"), String))[:d]) == ["0.00", "2.00"]
    @test nulls(fill_null(select(base, "a", "b", "c"), lit(0))) == [0, 0, 0]

    f32 = fill_null(DataFrame((; a = Float32[1.1, 1.2])), 0)[:a]
    @test eltype(f32) == Float32 && collect(f32) == Float32[1.1, 1.2]

    decimals = select(DataFrame((; a = ["1.1", missing])), cast_decimal(col("a"), 38, 5))
    filled = select(decimals, cast(fill_null(col("a"), 0), String))
    @test collect(filled[:a]) == ["1.10000", "0.00000"]
end

# py-polars: operations/test_fill_null.py::test_fill_null_date_with_int_11362, ::test_fill_null_with_list_10869, ::test_unequal_lengths_22018, ::test_self_broadcast, ::test_fill_null_null_dtype_24451
@testset "fill_null with values of another shape or dtype" begin
    dates = DataFrame((; a = [Date(2000, 1, 1)]))
    @test_throws PolarsError select(dates, fill_null(col("a"), 0))
    all_null = with_columns(DataFrame((; a = [missing])), cast(col("a"), Date))
    @test_throws PolarsError select(all_null, fill_null(col("a"), 1))

    lists = DataFrame((; a = Union{Missing, Vector{Int}}[[1], missing]))
    @test collect(select(lists, fill_null(col("a"), implode(lit([2]))))[:a]) == [[1], [2]]
    ints = DataFrame((; a = [1, missing]))
    @test_throws PolarsError select(ints, fill_null(col("a"), implode(lit([2]))))

    @test_throws PolarsError select(ints, fill_null(col("a"), lit([1, 1, 1])))
    @test_throws PolarsError select(DataFrame((; a = [1, 2])), fill_null(col("a"), lit([1, 1, 1])))

    fill_range(a) = collect(select(DataFrame((; a)), fill_null(col("a"), int_range(0, 3)))[:a])
    @test fill_range([1]) == [1, 1, 1]
    @test fill_range([missing]) == [0, 1, 2]

    nulls = DataFrame((; col1 = [missing, missing, missing], col2 = [missing, missing, missing]))
    out = fill_null(nulls, "rabbit")
    for name in (:col1, :col2)
        @test isequal(collect(out[name]), ["rabbit", "rabbit", "rabbit"])
    end
end

# py-polars: operations/test_fill_null.py::test_forward_fill_chunking_25273, ::test_forward_fill_is_length_preserving, ::test_fill_streaming_matches_in_memory
@testset "forward_fill and backward_fill: chunks, list aggregation, streaming" begin
    df = DataFrame((; key = [0, 1, 1], a = [missing, missing, 0]))
    chunked = concat([head(df, 1), tail(df, 2)])
    out = with_columns(select(chunked, filter(col("a"), col("key") == 1)), alias(forward_fill(col("a")), "ff"))
    @test isequal(collect(out[:a]), [missing, 0])
    @test isequal(collect(out[:ff]), [missing, 0])

    nested = DataFrame((; a = [[1]]))
    @test collect(select(nested, Lists.agg(col("a"), forward_fill(first(element()))))[:a]) == [1]

    lf = lazy(DataFrame((; a = [missing, 1, missing, missing, 2, missing])))
    for fill in (forward_fill, backward_fill)
        query = select(lf, fill(col("a"); limit = 1))
        @test isequal(collect(collect(query; engine = :streaming)[:a]), collect(collect(query)[:a]))
    end
end

# py-polars: operations/test_is_null.py::test_is_null_parametric, ::test_is_null_struct, ::test_is_null_null
@testset "is_null / is_not_null on structs and on the Null dtype" begin
    S = @NamedTuple{a::Union{Missing, Int}, b::Union{Missing, Int}}
    df = DataFrame((; x = Union{Missing, S}[(a = 1, b = 2), (a = missing, b = missing), (a = missing, b = 2), missing]))
    out = select(df, alias(is_null(col("x")), "null"), alias(is_not_null(col("x")), "not_null"))
    @test collect(out[:null]) == [false, false, false, true]
    @test collect(out[:not_null]) == [true, true, true, false]

    nulls = select(DataFrame((; x = [missing, missing])), alias(is_null(col("x")), "n"), alias(is_not_null(col("x")), "nn"))
    @test collect(nulls[:n]) == [true, true] && collect(nulls[:nn]) == [false, false]

    mixed = DataFrame((; x = [1.0, missing, NaN, missing]))
    out = select(mixed, alias(is_null(col("x")), "n"), alias(!is_not_null(col("x")), "nn"))
    @test collect(out[:n]) == collect(out[:nn]) == [false, true, false, true]
end

# py-polars: operations/test_drop_nulls.py::test_drop_nulls_parametric, ::test_df_drop_nulls_struct
@testset "drop_nulls: dtypes and structs" begin
    for v in (Union{Missing, Int}[missing, 1, missing, 2], [missing, missing], Union{Missing, String}[])
        df = DataFrame((; a = v))
        dropped = collect(select(df, drop_nulls(col("a")))[:a])
        @test length(dropped) == length(v) - count(ismissing, v)
        @test dropped == collect(select(df, filter(col("a"), is_not_null(col("a"))))[:a]) == collect(skipmissing(v))
    end

    S = @NamedTuple{a::Union{Missing, Int}, b::Union{Missing, Int}}
    rows = Union{Missing, S}[(a = 1, b = 2), (a = 1, b = missing), (a = missing, b = 2), missing]
    @test isequal(collect(drop_nulls(DataFrame((; x = rows)))[:x]), rows[1:3])
end

# py-polars: datatypes/test_null.py::test_null_index, ::test_null_grouping_12950, ::test_null_comp_14118
@testset "the Null dtype: rows, unique, comparisons" begin
    df = DataFrame((; a = [[1, 2], [3, 4], [5, 6]], b = [[1, 2], [1, 2], [4, 5]]))
    last_row = tail(with_columns(df, alias(lit(missing), "null_col")), 1)
    @test collect(last_row[:a]) == [[5, 6]] && collect(last_row[:b]) == [[4, 5]]
    @test isequal(collect(last_row[:null_col]), [missing]) && eltype(last_row[:null_col]) == Missing

    @test isequal(collect(unique(DataFrame((; x = [missing])))[:x]), [missing])
    @test isequal(collect(unique(DataFrame((; x = [missing, missing])))[:x]), [missing])
    @test isempty(collect(unique(head(DataFrame((; x = [missing])), 0))[:x]))

    nulls = DataFrame((; a = [missing, missing], b = [missing, missing]))
    for op in (==, <=)
        out = select(
            nulls, alias(op(col("a"), col("b")), "cmp"),
            alias(op(lit(missing), col("b")), "broadcast_lhs"), alias(op(col("a"), lit(missing)), "broadcast_rhs"),
        )
        for name in (:cmp, :broadcast_lhs, :broadcast_rhs)
            @test isequal(collect(out[name]), [missing, missing])
            @test eltype(out[name]) == Union{Missing, Bool}
        end
    end
end

# py-polars: dataframe/test_null_count.py::test_null_count
@testset "null_count of a frame" begin
    df = DataFrame(
        (;
            i = [1, missing, 3], f = [missing, NaN, 1.0], b = [missing, missing, true],
            d = [Date(2020, 1, 1), missing, missing], n = [missing, missing, missing],
        )
    )
    for out in (null_count(df), collect(null_count(lazy(df))))
        @test size(out) == (1, 5)
        @test [only(collect(out[name])) for name in Tables.columnnames(out)] == [1, 1, 2, 2, 3]
    end
    empty = null_count(DataFrame((; x = Missing[], y = Missing[], z = Missing[])))
    @test size(empty) == (1, 3) && [only(collect(empty[name])) for name in (:x, :y, :z)] == [0, 0, 0]
    # broken: py-polars gives shape (1, 0), but a frame without columns has no rows here
    @test_broken size(null_count(DataFrame(NamedTuple()))) == (1, 0)
end

# py-polars: operations/test_row_encoding.py::test_nested_sorting_22557
@testset "sorting nested values with nulls inside and outside" begin
    S = Union{Missing, String}
    R = @NamedTuple{x::S}
    for (null_value, a, b, input) in (
            (S[missing], ["A"], ["B"], Vector{S}),
            (R((missing,)), (x = "A",), (x = "B",), R),
            ([missing, "Z"], ["A", "C"], ["B", "B"], Vector{S}),
        )
        df = DataFrame((; a = Union{Missing, input}[a, missing, null_value, b]))
        # every flag combination for the struct, the non-default one otherwise
        flags = input === R ? Iterators.product((false, true), (false, true)) : ((true, true),)
        for (descending, nulls_last) in flags
            values = descending ? [b, a, null_value] : [null_value, a, b]
            expected = nulls_last ? [values; missing] : [missing; values]
            @test isequal(collect(select(df, sort(col("a"); rev = descending, nulls_last))[:a]), expected)
            positions = descending ? [3, 0, 2] : [2, 0, 3]  # 0-based
            order = collect(select(df, arg_sort(col("a"); descending, nulls_last))[:a])
            @test order == (nulls_last ? [positions; 1] : [1; positions])
        end
    end
    # an Array column, exploded after sorting
    for (width, lists) in (
            (1, Union{Missing, Vector{S}}[["A"], missing, [missing], ["B"]]),
            (2, Union{Missing, Vector{S}}[["A", "C"], missing, [missing, "Z"], ["B", "B"]]),
        )
        df = DataFrame((; a = lists))
        for descending in (false, true), nulls_last in (false, true)
            sorted = select(df, sort(Lists.to_array(col("a"), width); rev = descending, nulls_last))
            rows = [lists[i] for i in (descending ? [4, 1, 3] : [3, 1, 4])]
            values = reduce(vcat, rows)
            expected = nulls_last ? [values; missing] : [missing; values]
            @test isequal(collect(explode(sorted, "a")[:a]), expected)
        end
    end
end

@testset "fill_null with another column, in a pipe" begin
    df = DataFrame((; a = [1, missing, 5], b = [7, 8, 9]))
    values(e) = collect(select(df, alias(e, "r"))["r"])
    @test values(col("a") |> fill_null(col("b"))) == [1, 8, 5]
    @test values(col("a") |> fill_null(mean(col("a")))) == [1.0, 3.0, 5.0]
    @test values(col("a") |> fill_null(; strategy = :forward)) == values(fill_null(col("a"); strategy = :forward)) == [1, 1, 5]
    @test_throws ArgumentError fill_null(col("a"); limit = 1)
end

@testset "interpolate_by" begin
    at(a, b) = collect(select(DataFrame((; a, b)), col("a") |> interpolate_by("b"))[1])
    @test at([1, missing, missing, 3], [1, 2, 7, 8]) ≈ [1, 9 / 7, 19 / 7, 3]
    @test approx_or_missing(at([missing, 1, missing, 3, missing], [1, 2, 7, 8, 9]), [missing, 1, 8 / 3, 3, missing])
    @test at([missing, 3, 1, missing], [3, 8, 2, 7]) ≈ [4 / 3, 3, 1, 8 / 3] # not sorted
    @test at([1.0, missing, 3.0], Date.(2024, 1, [1, 2, 5])) ≈ [1, 1.5, 3]
    @test eltype(at(Union{Missing, Float32}[1, missing, 3], Float32[1, 2, 8])) == Float32
    @test isempty(at(Int[], Int[]))

    df = DataFrame((; g = [1, 1, 1, 2, 2, 2], a = [1, missing, 3, 4, missing, 9], b = [1, 2, 7, 8, 9, 10]))
    @test select(df, interpolate_by(col("a"), "b") |> over("g"))[1] ≈ [1, 4 / 3, 3, 4, 6.5, 9]

    @test_throws PolarsError at([1, missing, 3], [1, missing, 8])
    @test_throws PolarsError at([1, missing, 3], ["a", "b", "c"])
end
