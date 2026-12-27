using TimeZones

@testset "get_column / Polars.item (API gap batch four, Phase 5)" begin
    df = DataFrame((; x = [1, 2, 3], y = ["a", "b", "c"]))

    # get_column matches plain getindex, same values and name
    gc = get_column(df, "x")
    @test collect(gc) == collect(df[:x])
    @test Polars.name(gc) == "x"
    @test collect(get_column(df, :y)) == collect(df[:y])

    # nonexistent column name -> clean PolarsError, not a panic, naming the missing column
    @test_throws PolarsError get_column(df, "nonexistent")
    try
        get_column(df, "nonexistent")
        @test false
    catch e
        @test e isa PolarsError
        @test occursin("nonexistent", e.message)
    end

    # `default` keyword (mirrors py-polars' `get_column(name, default=...)`, df_test.py:156-164):
    # a nonexistent column returns `default` instead of raising, including `default=nothing`
    # itself as a valid (non-raising) default -- distinct from the keyword being omitted entirely
    default_series = Series("x", ["?", "?", "?"])
    @test collect(get_column(df, "nonexistent"; default = default_series)) == ["?", "?", "?"]
    @test get_column(df, "nonexistent"; default = nothing) === nothing
    # a column that DOES exist ignores `default` and returns the real column
    @test collect(get_column(df, "x"; default = default_series)) == collect(df[:x])

    # Polars.item(series) on length-1/length-0/length-N
    @test Polars.item(Series("s", [42])) == 42
    @test_throws ErrorException Polars.item(Series("s", Int[]))
    @test_throws ErrorException Polars.item(Series("s", [1, 2]))

    # Polars.item(df) on a genuine 1x1 frame
    @test Polars.item(DataFrame((; x = [7]))) == 7

    # Polars.item(df) on 1xN / Nx1 / NxM frames should all error (strict (1,1)-only semantics)
    @test_throws ErrorException Polars.item(DataFrame((; x = [1], y = [2]))) # 1x2
    @test_throws ErrorException Polars.item(DataFrame((; x = [1, 2]))) # 2x1
    @test_throws ErrorException Polars.item(df) # 3x2

    # Polars.item(df, row, col) with both col forms (name and integer index)
    @test Polars.item(df, 2, "x") == 2
    @test Polars.item(df, 2, :x) == 2
    @test Polars.item(df, 2, 1) == 2
    @test Polars.item(df, 3, "y") == "c"
end

@testset "unique" begin
    df = DataFrame((; g = ["a", "a", "b", "b"], x = [1, 2, 3, 4]))

    r_first = Base.unique(df, ["g"]; keep = :first)
    @test size(r_first) == (2, 2)
    @test Set(r_first[:g]) == Set(["a", "b"])

    r_last = Base.unique(df, ["g"]; keep = :last)
    @test size(r_last) == (2, 2)

    # keep=:none drops ALL rows sharing a duplicate key (not just extras)
    r_none = Base.unique(df, ["g"]; keep = :none)
    @test size(r_none) == (0, 2)  # all rows are duplicates, so all are dropped

    # no subset -> unique across all columns
    df2 = DataFrame((; x = [1, 1, 2], y = [1, 1, 2]))
    r_all = Base.unique(df2)
    @test size(r_all) == (2, 2)

    @test_throws ErrorException Base.unique(df, ["g"]; keep = :bogus)

    # LazyFrame entry point agrees
    r_lazy = Base.unique(lazy(df), ["g"]; keep = :first) |> collect
    @test size(r_lazy) == size(r_first)
end

@testset "drop" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6]))

    r = drop(df, ["b"])
    @test Tables.columnnames(r) == (:a, :c)
    @test r[:a] == [1, 2]
    @test r[:c] == [5, 6]

    r2 = drop(df, ["a", "c"])
    @test Tables.columnnames(r2) == (:b,)

    # drop non-existent column should error
    @test_throws PolarsError drop(df, ["nonexistent"])
    # strict=true (the default) is equivalent to omitting it
    @test_throws PolarsError drop(df, ["nonexistent"]; strict = true)

    # strict=false: an unknown column is silently ignored rather than raising, matching
    # rename's own strict convention -- known columns in the same call are still dropped
    r_lenient = drop(df, ["a", "nonexistent"]; strict = false)
    @test Tables.columnnames(r_lenient) == (:b, :c)

    # drop all columns results in a fully empty DataFrame (0 rows, 0 cols) -- with no columns
    # to carry a row count, there's nothing to preserve it against (matches select() with zero
    # expressions, see test/operations/select_with_columns.jl)
    r_all = drop(df, ["a", "b", "c"])
    @test size(r_all) == (0, 0)

    # py-polars test_drop: "*" wildcard-drops every column (shape (3, 0)). Confirmed divergence,
    # live-verified: our `drop` calls the Rust `Selector::ByName` primitive directly with the
    # literal string "*", which has no glob meaning there (unlike `col("*")`'s expression-level
    # wildcard) -- it looks for an actual column named "*" and raises `ColumnNotFoundError`-
    # equivalent instead. See plans/parity/api_gap_audit.md Group 1.
    @test_broken size(drop(df, ["*"])) == (3, 0)
end

# py-polars: operations/test_drop.py::test_drop_nulls_empty_subset
@testset "drop_nulls: empty explicit subset does NOT no-op here (py-polars test_drop_nulls_empty_subset diverges)" begin
    # Upstream distinguishes subset=None (check all columns, the default) from subset=[]
    # (explicitly check zero columns -> nothing can be null -> unchanged). Our FFI layer collapses
    # both onto the same `None` (see `c-polars/src/ffi_util.rs::selector_by_name_opt`'s doc
    # comment), so an explicitly-empty `String[]` here means "check all columns", the same as
    # omitting the argument -- not upstream's no-op. Confirmed live: both give the same (smaller)
    # result on a frame where every row has a null somewhere.
    df = DataFrame((; a = [1, missing], b = [missing, 2]))
    r_explicit_empty = drop_nulls(df, String[])
    r_default = drop_nulls(df)
    @test size(r_explicit_empty) == size(r_default) == (0, 2)
    @test_broken size(drop_nulls(df, String[])) == (2, 2)  # upstream: explicit [] is a no-op
end

@testset "rename" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6]))

    r = Base.rename(df, ["a", "c"], ["A", "C"])
    @test Tables.columnnames(r) == (:A, :b, :C)
    @test r[:A] == [1, 2]
    @test r[:C] == [5, 6]

    @test_throws ErrorException Base.rename(df, ["a"], ["A", "B"])

    # strict=false: attempting to rename a column that doesn't exist should NOT error
    r_lenient = Base.rename(df, ["a", "nonexistent"], ["A", "X"]; strict = false)
    @test Tables.columnnames(r_lenient) == (:A, :b, :c)  # only 'a' was renamed; 'nonexistent' was ignored
    @test r_lenient[:A] == [1, 2]

    # rename creating a name collision should error
    @test_throws PolarsError Base.rename(df, ["a", "b"], ["X", "X"])

    # simultaneous swap (a<->b): both renames apply against the ORIGINAL names, not sequentially
    # -- a naive sequential rename would either collide or silently lose a column
    # (py-polars test_rename_swap)
    df_swap = DataFrame((; a = [1, 2, 3, 4, 5], b = [5, 4, 3, 2, 1]))
    r_swap = Base.rename(df_swap, ["a", "b"], ["b", "a"])
    @test Tables.columnnames(r_swap) == (:b, :a)
    @test r_swap[:a] == [5, 4, 3, 2, 1]
    @test r_swap[:b] == [1, 2, 3, 4, 5]

    # identity rename(s) -- renaming a column to its own current name is a no-op, not an error,
    # including when every column is renamed to itself at once (py-polars test_rename_same_name)
    df_id = DataFrame((; nrs = [1, 2, 3], groups = ["A", "B", "C"]))
    r_id_one = Base.rename(df_id, ["groups"], ["groups"])
    @test Tables.columnnames(r_id_one) == (:nrs, :groups)
    r_id_all = Base.rename(df_id, ["nrs", "groups"], ["nrs", "groups"])
    @test Tables.columnnames(r_id_all) == (:nrs, :groups)
    @test r_id_all[:groups] == df_id[:groups]
end

@testset "drop_nulls (frame-level)" begin
    df = DataFrame((; a = [1, missing, 3], b = [missing, 2, 3]))

    r_all = drop_nulls(df)
    @test size(r_all) == (1, 2) # only row 3 has no nulls at all

    r_subset = drop_nulls(df, ["a"])
    @test size(r_subset) == (2, 2) # drops only the row where `a` is null

    # drop_nulls on subset: row with null in non-subset column is retained
    df2 = DataFrame((; a = [1, 2, 3], b = [missing, missing, 3], c = [10, 20, 30]))
    r_subset_b = drop_nulls(df2, ["b"])
    @test size(r_subset_b) == (1, 3)  # only row 3 has non-null b
    @test r_subset_b[:a] == [3]
    @test r_subset_b[:c] == [30]

    # drop_nulls on all columns vs on subset ["a", "b"] (c has no nulls)
    r_abc = drop_nulls(df2, ["a", "b", "c"])
    r_ab = drop_nulls(df2, ["a", "b"])
    @test size(r_abc) == (1, 3)  # rows 1 and 2 have nulls in b
    @test size(r_ab) == (1, 3)   # same result since we're only checking a and b
end

@testset "tail" begin
    df = DataFrame((; x = collect(1:10)))

    r = Base.tail(df, 3)
    @test r[:x] == [8, 9, 10]

    r_default = Base.tail(df)
    @test size(r_default) == (5, 1) # default n=5, matching head's default

    # a negative n must raise a clear ArgumentError, not the bare `InexactError` that leaked
    # through before this was fixed alongside test/lazyframe/head.jl's identical `head` case (the
    # underlying FFI takes an unsigned `usize`, so there's no `height + n` convenience here)
    @test_throws ArgumentError Base.tail(df, -2)
end

@testset "upsample" begin
    df = DataFrame(
        (;
            time = [DateTime(2024, 1, 1, 0), DateTime(2024, 1, 1, 2), DateTime(2024, 1, 1, 3)],
            v = [1, 2, 3],
        )
    )

    r = upsample(df, "time"; every = "1h")
    @test r[:time] == DateTime(2024, 1, 1, 0) .+ Hour.(0:3)
    @test r[:v][1] == 1
    @test ismissing(r[:v][2])
    @test r[:v][3] == 2
    @test r[:v][4] == 3

    # grouped by an extra key
    df2 = DataFrame(
        (;
            g = ["a", "a", "b", "b"],
            time = [
                DateTime(2024, 1, 1, 0), DateTime(2024, 1, 1, 2),
                DateTime(2024, 1, 1, 0), DateTime(2024, 1, 1, 1),
            ],
            v = [10, 20, 30, 40],
        )
    )
    r2 = upsample(df2, "time"; by = ["g"], every = "1h")
    @test size(r2) == (5, 3) # a: 0,1,2 (3 rows) + b: 0,1 (2 rows)

    # stable=false: allow unstable ordering among upsampled rows
    r_unstable = upsample(df, "time"; every = "1h", stable = false)
    @test size(r_unstable) == (4, 2)
    @test r_unstable[:time] |> collect |> sort == r[:time] |> collect |> sort

    # `Date` (not just `DateTime`) works too (py-polars test_upsample_date)
    df_date = DataFrame((; date = [Date(2025, 1, 1), Date(2026, 1, 1)]))
    r_date = upsample(df_date, "date"; every = "3mo")
    @test collect(r_date[:date]) ==
        [Date(2025, 1, 1), Date(2025, 4, 1), Date(2025, 7, 1), Date(2025, 10, 1), Date(2026, 1, 1)]

    # a calendar duration ("1h") against a plain integer time column is a Step-5 abort-safety
    # check: upstream needs its own index-duration syntax ("2i") there, and raises cleanly rather
    # than misinterpreting the unit (py-polars test_upsample_index_invalid)
    df_int = DataFrame((; index = Int64[1, 2, 4, 5, 7]))
    @test_throws PolarsError upsample(df_int, "index"; every = "1h")

    # `by` naming the same column as `time_column` is a legal (if unusual) degenerate case: every
    # group has exactly one row, so nothing is inserted (py-polars test_upsample_with_group_by_15530)
    df_grp = DataFrame(
        (;
            time = [
                DateTime(2025, 1, 1, 9, 0), DateTime(2025, 1, 1, 9, 0),
                DateTime(2025, 1, 1, 9, 2), DateTime(2025, 1, 1, 9, 2),
            ],
            symbol = ["AAPL", "MSFT", "AAPL", "MSFT"],
        )
    )
    r_self_group = upsample(df_grp, "time"; by = ["time"], every = "1d")
    @test size(r_self_group) == size(df_grp)

    # duplicate `by` names -- clean PolarsError (py-polars raises DuplicateError), not a crash
    @test_throws PolarsError upsample(df_grp, "time"; by = ["time", "time"], every = "1d")

    # an empty (0-row) frame has no time values to infer upsample boundaries from -- clean
    # PolarsError, not a crash (py-polars test_upsample_empty_dataframe_with_group_by_26342)
    df_empty = DataFrame((; time = DateTime[], my_group = Int32[]))
    @test_throws PolarsError upsample(df_empty, "time"; by = ["my_group"], every = "15m")
end

@testset "with_row_index" begin
    df = DataFrame((; x = [10, 20, 30]))

    r = with_row_index(df)
    @test Tables.columnnames(r) == (:index, :x)
    @test r[:index] == UInt32[0, 1, 2]

    r_named = with_row_index(df, "idx"; offset = 10)
    @test Tables.columnnames(r_named) == (:idx, :x)
    @test r_named[:idx] == UInt32[10, 11, 12]
end

@testset "Symbol column identifiers (verbs.jl/reshape.jl)" begin
    # Every verb here accepts a `Symbol` wherever it accepts a column name. The verbs taking a
    # list of names route through `_name_ptrs`, which converts to `String` first; a single-name
    # verb like `with_row_index` has to do the same conversion itself before `ncodeunits`, which
    # has no `Symbol` method.
    df = DataFrame((; g = ["a", "a", "b", "b"], x = [1, 2, 3, 4]))

    r_idx = with_row_index(df, :idx)
    @test Tables.columnnames(r_idx) == (:idx, :g, :x)

    r_unique_vec = Base.unique(df, [:g]; keep = :first)
    @test size(r_unique_vec) == (2, 2)
    r_unique_vararg = Base.unique(df, :g; keep = :first)
    @test size(r_unique_vararg) == (2, 2)

    r_drop = drop(df, [:x])
    @test Tables.columnnames(r_drop) == (:g,)

    r_rename_vec = Base.rename(df, [:g], [:group])
    @test Tables.columnnames(r_rename_vec) == (:group, :x)
    r_rename_pair = Base.rename(df, :g => :group)
    @test Tables.columnnames(r_rename_pair) == (:group, :x)
    # mixed String/Symbol pair also works
    r_rename_mixed = Base.rename(df, "g" => :group)
    @test Tables.columnnames(r_rename_mixed) == (:group, :x)

    df_nulls = DataFrame((; a = [1, missing, 3], b = [1, 2, 3]))
    r_drop_nulls = drop_nulls(df_nulls, [:a])
    @test size(r_drop_nulls) == (2, 2)

    df_time = DataFrame((; time = [DateTime(2024, 1, 1, 0), DateTime(2024, 1, 1, 2)], v = [1, 2]))
    r_upsample = upsample(df_time, :time; every = "1h")
    @test size(r_upsample) == (3, 2)
end

@testset "hstack" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))

    # single Series attached
    c = Series("c", [7, 8, 9])
    r = hstack(df, [c])
    @test Tables.columnnames(r) == (:a, :b, :c)
    @test collect(r[:c]) == [7, 8, 9]

    # multiple Series attached at once, mixed dtypes
    d = Series("d", [10, 11, 12])
    e = Series("e", ["x", "y", "z"])
    r2 = hstack(df, Polars.Series[c, d, e])
    @test Tables.columnnames(r2) == (:a, :b, :c, :d, :e)
    @test collect(r2[:e]) == ["x", "y", "z"]

    # length mismatch -- clean PolarsError, not a crash (live-verified: this is a real
    # DataFrame::new validation path, see plans/definitive_guide_gap_closure.md)
    short = Series("short", [1, 2])
    @test_throws PolarsError hstack(df, [short])
    long = Series("long", [1, 2, 3, 4, 5])
    @test_throws PolarsError hstack(df, [long])

    # duplicate name between df and an attached Series -- errors, does not silently overwrite
    dup_existing = Series("a", [100, 200, 300])
    @test_throws PolarsError hstack(df, [dup_existing])

    # duplicate name between two attached Series
    x1 = Series("x", [1, 2, 3])
    x2 = Series("x", [4, 5, 6])
    @test_throws PolarsError hstack(df, Polars.Series[x1, x2])

    # attaching to an empty (0-row, non-zero-width) DataFrame: a matching (0-length) Series
    # attaches cleanly; a non-empty one is a length mismatch like any other height mismatch
    empty_df = filter(df, col("a") .> 999)
    @test size(empty_df) == (0, 2)
    r_empty = hstack(empty_df, [Series("c", Int[])])
    @test size(r_empty) == (0, 3)
    @test_throws PolarsError hstack(empty_df, [Series("c", [1, 2, 3])])

    # attaching to a truly empty (0 rows, 0 columns) DataFrame: still a height mismatch --
    # `hstack`'s height comes from `df`'s own stored height (0 here), it is not inferred from
    # the incoming Series (verified live)
    truly_empty = DataFrame(NamedTuple())
    @test size(truly_empty) == (0, 0)
    @test_throws PolarsError hstack(truly_empty, [Series("z", [1, 2, 3])])
end

@testset "fill_null (frame-level)" begin
    df = DataFrame((; a = [1, missing, 3], b = [missing, "y", "z"]))

    # `fill_value` is cast to each column's own dtype rather than requiring an exact match --
    # the Int literal `0` becomes the string `"0"` in `b` (verified live), same as upstream.
    r = fill_null(df, lit(0))
    @test collect(r[:a]) == [1, 0, 3]
    @test collect(r[:b]) == ["0", "y", "z"]

    # LazyFrame form agrees
    r_lazy = fill_null(lazy(df), lit(0)) |> collect
    @test isequal(collect(r_lazy[:a]), collect(r[:a]))
    @test isequal(collect(r_lazy[:b]), collect(r[:b]))

    # distinct from the `Expr`-level `fill_null`, which only touches the column it's called on
    r_expr = select(df, alias(fill_null(col("a"), lit(0)), "a"))
    @test collect(r_expr[:a]) == [1, 0, 3]

    # the LazyFrame form returns a new frame and leaves its input untouched
    lf = lazy(df)
    lf2 = fill_null(lf, lit(0))
    @test lf2 !== lf
    @test isequal(collect(collect(lf)[:a]), [1, missing, 3])
    @test collect(collect(lf2)[:a]) == [1, 0, 3]

    # a plain scalar is a literal, as the docstring says -- including a string, which is not read
    # as a column name
    @test collect(fill_null(df, 0)[:a]) == [1, 0, 3]
    @test collect(fill_null(DataFrame((; b = [missing, "y"])), "unknown")[:b]) == ["unknown", "y"]
    # a `Symbol` still names a column to fill from
    df2 = DataFrame((; a = [1, missing, 3], c = [10, 20, 30]))
    @test collect(fill_null(df2, :c)[:a]) == [1, 20, 3]
end

@testset "cast (frame-level)" begin
    df = DataFrame((; a = [1, 2, missing], b = ["x", "y", "z"]))

    # AbstractDict form: only the named column(s) change, everything else is untouched
    r = cast(df, Dict("a" => Float64))
    @test eltype(collect(r[:a])) == Union{Missing, Float64}
    @test isequal(collect(r[:a]), [1.0, 2.0, missing])
    @test collect(r[:b]) == ["x", "y", "z"]

    # strict=false (default): overflow becomes `missing` rather than raising
    df_overflow = DataFrame((; a = [300]))
    r_nonstrict = cast(df_overflow, Dict("a" => UInt8))
    @test ismissing(r_nonstrict[:a][1])
    # strict=true raises instead
    @test_throws PolarsError cast(df_overflow, Dict("a" => UInt8); strict = true)

    # single-`Type` form: every column is cast, including numeric ones together
    df_num = DataFrame((; a = [1, 2, 3], b = [4.0, 5.0, 6.0]))
    r_all = cast(df_num, Float32)
    @test eltype(collect(r_all[:a])) == Float32
    @test eltype(collect(r_all[:b])) == Float32

    # non-strict (default): a non-numeric String column casts to `missing` per row rather than
    # raising -- matches the single-`Expr` `cast`'s own non-strict convention
    r_str = cast(df, Float64)
    @test isequal(collect(r_str[:a]), [1.0, 2.0, missing])
    @test all(ismissing, collect(r_str[:b]))
    # strict=true does raise on that same non-numeric column
    @test_throws PolarsError cast(df, Float64; strict = true)

    # LazyFrame form agrees, for both call shapes
    r_lazy_dict = cast(lazy(df), Dict("a" => Float64)) |> collect
    @test isequal(collect(r_lazy_dict[:a]), collect(r[:a]))
    r_lazy_all = cast(lazy(df_num), Float32) |> collect
    @test eltype(collect(r_lazy_all[:a])) == Float32

    # a dtype the plain FFI type code can't carry (needs a time unit/zone) is a clean Julia-side
    # error, not a silent misconversion -- the scope cut documented on `Polars.cast`(df, dtype)
    @test_throws ErrorException cast(df_num, DateTime)
end

@testset "frame-level aggregations (sum/mean/min/max/median/std/var/quantile/prod)" begin
    df = DataFrame((; a = [1, 2, 3, 4], b = [4.0, 5.0, 6.0, 7.0]))

    r_sum = Base.sum(df)
    @test names(r_sum) == ["a", "b"]
    @test size(r_sum) == (1, 2)
    @test collect(r_sum[:a]) == [10]
    @test collect(r_sum[:b]) == [22.0]

    @test collect(mean(df)[:a]) == [2.5]
    @test collect(Base.min(df)[:a]) == [1]
    @test collect(Base.max(df)[:a]) == [4]
    @test collect(median(df)[:a]) == [2.5]
    @test collect(std(df)[:a]) ≈ [1.2909944487358056]
    @test collect(var(df)[:a]) ≈ [1.6666666666666667]
    @test collect(std(df; ddof = 0)[:a]) ≈ [std(collect(df[:a]); corrected = false)]
    @test collect(quantile(df, 0.5)[:a]) == [3.0]

    # LazyFrame form agrees, for every one of the above
    @test isequal(collect((Base.sum(lazy(df)) |> collect)[:a]), collect(r_sum[:a]))
    @test isequal(collect((mean(lazy(df)) |> collect)[:a]), collect(mean(df)[:a]))
    @test isequal(collect((quantile(lazy(df), 0.5) |> collect)[:a]), collect(quantile(df, 0.5)[:a]))

    # non-numeric (String) column: `missing` in the result rather than a whole-frame `PolarsError`
    # -- these delegate to upstream's own null-tolerant `LazyFrame::sum`/etc, not a naive
    # `select(df, sum(col("*")))` composition (verified live: the latter does raise)
    df_str = DataFrame((; a = [1, 2, 3], s = ["x", "y", "z"]))
    @test isequal(collect(Base.sum(df_str)[:s]), [missing])
    @test isequal(collect(mean(df_str)[:s]), [missing])
    @test isequal(collect(median(df_str)[:s]), [missing])

    # a `Bool` column sums to a `UInt32` count of `true`s, matching upstream (including on an
    # empty column, per py-polars' own `test_sum_empty_column_names`)
    df_bool_empty = DataFrame((; x = Bool[], y = Bool[]))
    r_bool = Base.sum(df_bool_empty)
    @test collect(r_bool[:x]) == [0]
    @test collect(r_bool[:y]) == [0]
    @test eltype(collect(r_bool[:x])) == UInt32

    # nulls are skipped within a column (matching the per-`Expr` aggregation), but an all-null
    # column has nothing to aggregate and stays `missing`
    df_null = DataFrame((; a = [1, missing, 3], allnull = [missing, missing, missing]))
    @test collect(Base.sum(df_null)[:a]) == [4]
    @test isequal(collect(Base.sum(df_null)[:allnull]), [missing])

    # `prod`: unlike the others, upstream has no `LazyFrame::product` at all -- py-polars'
    # `DataFrame.product()` is pure-Python, branching per column dtype (numeric or `Bool` computes
    # a product, anything else becomes `null`), which is what this composes instead. Matches
    # py-polars' own `test_product` fixture exactly (int/float/two bool columns, one string).
    df_prod = DataFrame(
        (;
            int = [1, 2, 3], flt = [-1.0, 12.0, 9.0],
            bool_0 = [true, false, true], bool_1 = [true, true, true], str = ["a", "b", "c"],
        )
    )
    r_prod = Base.prod(df_prod)
    @test names(r_prod) == ["int", "flt", "bool_0", "bool_1", "str"]
    @test collect(r_prod[:int]) == [6]
    @test collect(r_prod[:flt]) == [-108.0]
    @test collect(r_prod[:bool_0]) == [0]
    @test collect(r_prod[:bool_1]) == [1]
    @test isequal(collect(r_prod[:str]), [missing])

    # LazyFrame form agrees
    r_prod_lazy = Base.prod(lazy(df_prod)) |> collect
    @test collect(r_prod_lazy[:int]) == [6]
    @test isequal(collect(r_prod_lazy[:str]), [missing])
end

@testset "vstack" begin
    df1 = DataFrame((; a = [1, 2], b = [10, 20]))
    df2 = DataFrame((; a = [3, 4], b = [30, 40]))

    # matching schema
    r = vstack(df1, df2)
    @test size(r) == (4, 2)
    @test collect(r[:a]) == [1, 2, 3, 4]
    @test collect(r[:b]) == [10, 20, 30, 40]

    # 0-row other
    empty_other = filter(df2, col("a") .> 999)
    @test size(empty_other) == (0, 2)
    r_empty = vstack(df1, empty_other)
    @test size(r_empty) == (2, 2)
    @test collect(r_empty[:a]) == [1, 2]

    # schema mismatch: different column count -- clean PolarsError, not a crash (vstack does no
    # supertype casting, unlike concat's :vertical_relaxed mode -- verified live)
    df_narrow = DataFrame((; a = [1, 2]))
    @test_throws PolarsError vstack(df1, df_narrow)

    # schema mismatch: same column count, different column name
    df_renamed = DataFrame((; a = [1, 2], c = [10, 20]))
    @test_throws PolarsError vstack(df1, df_renamed)

    # schema mismatch: same names, incompatible dtype
    df_wrong_dtype = DataFrame((; a = ["x", "y"], b = [10, 20]))
    @test_throws PolarsError vstack(df1, df_wrong_dtype)

    # a `Null`-dtype column (an all-`missing` column built with no other type hint) is compatible
    # with any concrete dtype in one direction only: it can be appended onto a typed column
    # (upcasting), but a typed column cannot be appended onto a `Null` one -- asymmetric on
    # purpose (py-polars test_vstack_with_null_column)
    typed = DataFrame((; x = [3.5]))
    null_col = DataFrame((; x = [missing]))
    r_null = vstack(typed, null_col)
    @test isequal(collect(r_null[:x]), [3.5, missing])
    @test_throws PolarsError vstack(null_col, typed)
end

@testset "limit/reverse/null_count/count/fill_nan/explain/cache (frame-level)" begin
    df = DataFrame((; a = [1.0, NaN, 3.0, missing], b = [10, 20, 30, 40]))

    # limit is a plain alias for head
    r_limit = limit(df, 2)
    @test size(r_limit) == (2, 2)
    @test collect(r_limit[:b]) == [10, 20]
    @test isequal(collect(limit(df, 2)[:a]), collect(head(df, 2)[:a]))

    # limit(df, n) with n > row count returns everything, same as head
    r_limit_over = limit(df, 100)
    @test size(r_limit_over) == (4, 2)

    # LazyFrame form agrees
    r_limit_lazy = limit(lazy(df), 2) |> collect
    @test size(r_limit_lazy) == (2, 2)

    # upstream test_limit (py-polars lazyframe/test_lazyframe.py): limit(1) on a LazyFrame
    # equals the first row of the collected frame, fixture from the `fruits_cars` conftest fixture
    fruits_cars = DataFrame(
        (;
            A = [1, 2, 3, 4, 5],
            fruits = ["banana", "banana", "apple", "apple", "banana"],
            B = [5, 4, 3, 2, 1],
            cars = ["beetle", "audi", "beetle", "beetle", "beetle"],
        )
    )
    r_limit_fc = limit(lazy(fruits_cars), 1) |> collect
    @test collect(r_limit_fc[:A]) == [1]
    @test collect(r_limit_fc[:fruits]) == ["banana"]
    @test collect(r_limit_fc[:cars]) == ["beetle"]

    # reverse: row order flips; round-trips back to the original
    r_rev = Base.reverse(df)
    @test collect(r_rev[:b]) == [40, 30, 20, 10]
    @test isequal(Base.reverse(Base.reverse(df)), df)

    r_rev_lazy = Base.reverse(lazy(df)) |> collect
    @test collect(r_rev_lazy[:b]) == [40, 30, 20, 10]

    # upstream test_reverse_df (py-polars operations/test_reverse.py)
    r_rev_upstream = Base.reverse(lazy(DataFrame((; a = [1, 2], b = [3, 4])))) |> collect
    @test collect(r_rev_upstream[:a]) == [2, 1]
    @test collect(r_rev_upstream[:b]) == [4, 3]

    # reverse preserves schema on a 0-row frame (upstream test_reverse_list_22829, minus the
    # List(Binary) dtype which is out of scope for this sweep -- schema preservation on a plain
    # numeric 0-row frame is the part that's portable)
    r_rev_empty = Base.reverse(DataFrame((; x = Int[], y = Int[])))
    @test size(r_rev_empty) == (0, 2)

    # null_count and count disagree on a column with a `missing`: null_count counts nulls,
    # count counts non-nulls -- the whole point of having both. Live-verified: `a` has one
    # `missing` (NaN is not null), `b` has none.
    r_nc = null_count(df)
    @test collect(r_nc[:a]) == [1]
    @test collect(r_nc[:b]) == [0]

    r_cnt = count(df)
    @test collect(r_cnt[:a]) == [3]
    @test collect(r_cnt[:b]) == [4]

    # LazyFrame forms agree
    r_nc_lazy = null_count(lazy(df)) |> collect
    @test collect(r_nc_lazy[:a]) == [1]
    r_cnt_lazy = count(lazy(df)) |> collect
    @test collect(r_cnt_lazy[:a]) == [3]

    # a fully-null column counts to 0 (not the row count), confirming `count` really is
    # non-null-count, not row-count
    df_allnull = DataFrame((; a = [missing, missing, missing], b = [1, 2, 3]))
    @test collect(count(df_allnull)[:a]) == [0]
    @test collect(count(df_allnull)[:b]) == [3]
    @test collect(null_count(df_allnull)[:a]) == [3]

    # upstream test_null_count (py-polars lazyframe/test_lazyframe.py): a=[1,2,None,2] (1 null),
    # b=[None,3,None,3] (2 nulls)
    lf_nc = lazy(DataFrame((; a = [1, 2, missing, 2], b = [missing, 3, missing, 3])))
    r_nc_upstream = null_count(lf_nc) |> collect
    @test collect(r_nc_upstream[:a]) == [1]
    @test collect(r_nc_upstream[:b]) == [2]

    # upstream test_count (py-polars operations/test_statistics.py): non-null counts per column,
    # cast to the index dtype (UInt32 here); verifies dtype, not just value
    df_count = DataFrame(
        (;
            nulls = [missing, missing, missing],
            one_null_str = ["one", missing, "three"],
            one_null_float = [1.0, 2.0, missing],
            no_nulls_int = [1, 2, 3],
        )
    )
    r_count_upstream = count(df_count)
    @test collect(r_count_upstream[:nulls]) == [0]
    @test collect(r_count_upstream[:one_null_str]) == [2]
    @test collect(r_count_upstream[:one_null_float]) == [2]
    @test collect(r_count_upstream[:no_nulls_int]) == [3]
    @test eltype(collect(r_count_upstream[:nulls])) == UInt32

    # upstream's hypothesis test_null_count carries two explicit (non-generated) @example cases:
    # a schema-only 0-row frame (null_count.shape == (1, ncols)) and a fully empty 0x0 frame
    # (shape == (1, 0)). The 0-row/N-col case matches for both null_count and count; the 0x0 case
    # does not -- see the note below and plans/parity/tier12-sweep-frame-verbs.md.
    df_schema_only = DataFrame((; x = Int[], y = Int[], z = Int[]))
    @test size(null_count(df_schema_only)) == (1, 3)
    @test size(count(df_schema_only)) == (1, 3)

    # a genuinely 0-column DataFrame: upstream's own hypothesis @example asserts shape (1, 0) for
    # null_count on `pl.DataFrame()`. Our implementation is `collect ∘ null_count ∘ lazy`, and
    # LazyFrame::null_count()/count() on a 0-column input never emits a row to begin with, giving
    # (0, 0) instead -- upstream's eager `DataFrame.null_count()` goes through a *different* Rust
    # binding (`PyDataFrame.null_count`, not the lazy planner) that apparently special-cases this.
    # This is a Rust/FFI-path divergence, not a Julia-side marshalling bug (no Rust changes in
    # this task) -- @test_broken per the parity skill, recorded in the plan note.
    df_zero_cols = DataFrame(NamedTuple())
    @test size(df_zero_cols) == (0, 0)
    @test_broken size(null_count(df_zero_cols)) == (1, 0)
    @test size(null_count(df_zero_cols)) == (0, 0) # documents actual current behavior
    @test_broken size(count(df_zero_cols)) == (1, 0)
    @test size(count(df_zero_cols)) == (0, 0)

    # fill_nan replaces only NaN, leaves `missing` untouched -- distinct concepts
    r_fn = fill_nan(df, 0.0)
    @test isequal(collect(r_fn[:a]), [1.0, 0.0, 3.0, missing])
    @test collect(r_fn[:b]) == [10, 20, 30, 40] # untouched, no NaN/missing here

    r_fn_lazy = fill_nan(lazy(df), 0.0) |> collect
    @test isequal(collect(r_fn_lazy[:a]), [1.0, 0.0, 3.0, missing])

    # fill_nan accepts an Expr, not just a plain scalar
    r_fn_expr = fill_nan(df, lit(-1.0))
    @test isequal(collect(r_fn_expr[:a]), [1.0, -1.0, 3.0, missing])

    # upstream test_fill_nan (py-polars dataframe/test_df.py + lazyframe/test_lazyframe.py):
    # fill_nan(None) turns NaN into a genuine null, not a no-op -- distinct from the default-value
    # case above (verified live: `convert(Expr, missing)` already exists, see src/expr/expr.jl)
    df_fn = DataFrame((; a = [1.0, NaN, 3.0]))
    r_fn_none = fill_nan(df_fn, missing)
    @test isequal(collect(r_fn_none[:a]), [1.0, missing, 3.0])
    r_fn_none_lazy = fill_nan(lazy(df_fn), missing) |> collect
    @test isequal(collect(r_fn_none_lazy[:a]), [1.0, missing, 3.0])

    # fill_nan only touches float columns -- a Datetime column (and its dtype) passes through
    # unchanged even though the frame also has a NaN-bearing float column (upstream test_fill_nan,
    # dataframe/test_df.py: `df.fill_nan(2.0).dtypes == [pl.Float64, pl.Datetime]`)
    df_fn_dt = DataFrame(
        (; a = [1.0, NaN, 3.0], b = [DateTime(2001, 2, 2), DateTime(2002, 2, 2), DateTime(2003, 2, 2)])
    )
    r_fn_dt = fill_nan(df_fn_dt, 2.0)
    @test isequal(collect(r_fn_dt[:a]), [1.0, 2.0, 3.0])
    @test collect(r_fn_dt[:b]) == [DateTime(2001, 2, 2), DateTime(2002, 2, 2), DateTime(2003, 2, 2)]

    # explain: optimized plan contains the DF scan node
    plan = explain(lazy(df))
    @test occursin("DF [\"a\", \"b\"]", plan)

    # explain(optimized=false) differs from the optimized plan once there's something for the
    # optimizer to do (projection pushdown trims the unused column here)
    df3 = DataFrame((; a = [1, 2, 3, 4], b = [10, 20, 30, 40], c = [100, 200, 300, 400]))
    lf3 = select(filter(lazy(df3), col("a") > 1), col("a"))
    @test explain(lf3; optimized = true) != explain(lf3; optimized = false)
    @test occursin("PROJECT[\"a\"]", explain(lf3; optimized = true))
    @test occursin("SELECT", explain(lf3; optimized = false))

    # upstream test_describe_plan (py-polars lazyframe/test_lazyframe.py): explain returns a
    # String for both optimized values
    @test explain(lazy(DataFrame((; a = [1]))); optimized = true) isa String
    @test explain(lazy(DataFrame((; a = [1]))); optimized = false) isa String

    # cache is result-preserving: collecting a cached plan agrees with collecting the plain one
    r_cache = collect(cache(lazy(df)))
    @test isequal(collect(r_cache[:a]), collect(df[:a]))
    @test collect(r_cache[:b]) == collect(df[:b])

    # upstream test_cache_hit_with_proj_and_pred_pushdown (py-polars lazyframe/test_lazyframe.py):
    # concatenating a cached LazyFrame with itself dedups to a single CACHE node id in the
    # optimized plan, and collecting still returns each branch's rows
    lf_cache = lazy(DataFrame((; a = [1, 2, 3], b = [3, 4, 5], c = ["x", "y", "z"])))
    cached = cache(lf_cache)
    q = select(Polars.concat(Polars.LazyFrame[cached, cached]), "a", "b")
    r_q = collect(q)
    @test collect(r_q[:a]) == [1, 2, 3, 1, 2, 3]
    q_plan = explain(q)
    cache_ids = [m.match for m in eachmatch(r"CACHE\[id: [^\]]+\]", q_plan)]
    @test length(cache_ids) == 2
    @test cache_ids[1] == cache_ids[2] # both branches share the same cache id
end

@testset "rename: pairs of mixed name types, and a column renamed twice" begin
    df = DataFrame((; a = [1], b = [2]))
    @test names(rename(df, "a" => "A", :b => :B)) == ["A", "B"]
    @test names(rename(df, "a" => :A, :b => "B")) == ["A", "B"]
    # upstream panics on this one
    @test_throws "cannot rename a column twice" rename(df, ["a", "a"], ["x", "y"])
    @test_throws "cannot rename a column twice" rename(lazy(df), "a" => "x", :a => "y")
end

@testset "fill_null with a plain value leaves the columns of other types alone" begin
    df = DataFrame(
        (;
            i = [1, missing], f = [1.5, missing], small = Int8[1, 2], big = [typemax(UInt64), missing],
            s = ["a", missing], b = [true, missing], d = [Date(2020), missing],
            t = [DateTime(2020), missing], p = [Second(1), missing], tm = [Time(1), missing],
        )
    )
    before = Dict(n => collect(df[n]) for n in names(df))
    for (value, changed) in (
            0 => ["i", "f", "big"], 2.5 => ["f"], "z" => ["s"], false => ["b"], Date(1999) => ["d"],
            DateTime(1999) => ["t"], Second(9) => ["p"], Time(9) => ["tm"],
        )
        cols = value == 2.5 ? select(df, "f", "s", "b", "d", "t") : df
        for out in (fill_null(cols, value), collect(fill_null(lazy(cols), value)))
            @test names(out) == names(cols)
            for n in names(cols)
                filled = n in changed ? coalesce.(before[n], Ref(value)) : before[n]
                @test isequal(collect(out[n]), filled)
                @test nonmissingtype(eltype(out[n])) == nonmissingtype(eltype(cols[n]))
            end
        end
    end
    # An expression fills every column.
    @test collect(fill_null(select(df, "i", "s"), lit("z"))[:i]) == ["1", "z"]
    @test collect(fill_null(select(df, "i", "small"), :small)[:i]) == [1, 2]
    @test isequal(collect(fill_null(df, missing)[:i]), before["i"])
end

@testset "Column names that look like patterns are only names" begin
    df = DataFrame([Series("^a.*\$", [1, 2]), Series("*", [3, 4]), Series("ab", [5, 6])])
    d = describe(df)
    @test names(d) == ["statistic", "^a.*\$", "*", "ab"]
    @test collect(d["^a.*\$"])[3] == "1.5"
    p = prod(df)
    @test names(p) == names(df)
    @test [p[i][1] for i in 1:3] == [2, 12, 30]
    @test collect(cast(df, Dict("*" => Float64))["*"]) isa Vector{Float64}
    @test eltype(cast(df, Dict("*" => Float64))["ab"]) == Int64
end

@testset "describe of a Decimal column" begin
    df = select(DataFrame((; a = [1, 2, 6])), alias(cast_decimal(col("a"), 10, 2), "d"))
    stats = Dict(zip(collect(describe(df)[:statistic]), collect(describe(df)[:d])))
    @test parse(Float64, stats["mean"]) == 3
    @test parse(Float64, stats["min"]) == 1
    @test parse(Float64, stats["max"]) == 6
    @test parse(Float64, stats["std"]) ≈ sqrt(7)
end

@testset "Column names can be any AbstractString" begin
    df = DataFrame((; a = [1, 1], b = [2, missing], c = [3, 4]))
    some = split("a,b", ",") # a Vector{SubString{String}}
    @test names(select(df, some)) == ["a", "b"]
    @test names(drop(df, some)) == ["c"]
    @test size(drop_nulls(df, some)) == (1, 3)
    @test size(unique(df, some[1:1])) == (1, 3)
    @test names(rename(df, some, ["x", "y"])) == ["x", "y", "c"]
    @test size(sort(df, some)) == (2, 3)
end

# py-polars: dataframe/test_item.py::test_df_item, ::test_df_item_empty, ::test_df_item_incorrect_shape_rows, ::test_df_item_incorrect_shape_columns, ::test_df_item_with_indices, ::test_df_item_with_single_index, ::test_df_item_empty_struct_null, ::test_df_item_out_of_bounds
@testset "Polars.item: shapes, row/column pairs and bounds" begin
    @test Polars.item(DataFrame((; a = [1]))) == 1
    for bad in (DataFrame(NamedTuple()), DataFrame((; a = [1, 2])), DataFrame((; a = [1], b = [2])))
        @test_throws ErrorException Polars.item(bad)
    end

    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
    # Upstream's negative rows are counted from the end; Julia indices don't do that.
    for (row, column, expected) in [(1, 1, 1), (2, "a", 2), (3, 2, 6), (2, "b", 5)]
        @test Polars.item(df, row, column) == expected
    end
    @test_throws MethodError Polars.item(df, 1)
    @test_throws MethodError Polars.item(df; column = "b")
    @test_throws MethodError Polars.item(df, nothing, 1)
    for (row, column) in [(1, 11), (11, 1), (11, 11), (-9, 1), (-9, 11), (0, 1), (1, 0)]
        @test_throws BoundsError Polars.item(df, row, column)
    end

    nulled = DataFrame((; a = Union{Missing, @NamedTuple{x::Int}}[missing]))
    @test Polars.item(nulled) === missing
    @test Polars.item(nulled[:a]) === missing
end

# py-polars: dataframe/test_partition_by.py::test_partition_by, ::test_partition_by_include_key_false, ::test_partition_by_single
@testset "partition_by: values per part" begin
    df = DataFrame((; foo = ["A", "A", "B", "B", "C"], N = [1, 2, 2, 4, 2], bar = ["k", "l", "m", "m", "l"]))
    parts(v) = [map(collect, Tables.columntable(x)) for x in v]
    @test parts(partition_by(df, ["foo", "bar"])) == [
        (foo = ["A"], N = [1], bar = ["k"]),
        (foo = ["A"], N = [2], bar = ["l"]),
        (foo = ["B", "B"], N = [2, 4], bar = ["m", "m"]),
        (foo = ["C"], N = [2], bar = ["l"]),
    ]
    @test parts(partition_by(df, "foo", "bar"; include_key = false)) == [(N = [1],), (N = [2],), (N = [2, 4],), (N = [2],)]
    @test parts(partition_by(df, "foo")) == [
        (foo = ["A", "A"], N = [1, 2], bar = ["k", "l"]),
        (foo = ["B", "B"], N = [2, 4], bar = ["m", "m"]),
        (foo = ["C"], N = [2], bar = ["l"]),
    ]
end

# py-polars: dataframe/test_partition_by.py::test_partition_by_as_dict, ::test_partition_by_as_dict_include_keys_false, ::test_partition_by_as_dict_include_keys_false_large, ::test_partition_by_tuple_typing_24112
@testset "partition_by and group_by iteration by key" begin
    df = DataFrame((; a = ["one", "two", "one", "two"], b = [1, 2, 3, 4]))
    values_of(part) = map(collect, Tables.columntable(part))
    # There is no `as_dict`: iterating a `group_by` gives each part with its key.
    by_all = Dict(Tuple(key) => part for (key, part) in group_by(df, "a", "b"))
    @test values_of(by_all[("one", 1)]) == (a = ["one"], b = [1])
    by_a = Dict(Tuple(key) => part for (key, part) in group_by(df, "a"))
    @test values_of(by_a[("one",)]) == (a = ["one", "one"], b = [1, 3])
    @test values_of(partition_by(df, "a"; include_key = false)[1]) == (b = [1, 3],)

    values = UInt8.(rand(0:99, 100_000))
    big = DataFrame((; a = values, b = values, c = values, d = values))
    partitions = partition_by(big, ["a", "b"]; include_key = false)
    @test length(partitions) == length(Base.unique(values))
    @test sum(size(p, 1) for p in partitions) == 100_000
    @test all(names(p) == ["c", "d"] && allequal(collect(p[:c])) && collect(p[:c]) == collect(p[:d]) for p in partitions)

    ids = DataFrame((; id = ["a", "b", "a"], val = [1, 2, 3]))
    keys_ = [key.id for (key, _) in group_by(ids, "id"; maintain_order = true)]
    @test keys_ == ["a", "b"]
    @test eltype(keys_) == String
end

# py-polars: dataframe/test_upsample.py::test_upsample, ::test_upsample_crossing_dst, ::test_upsample_time_zones
@testset "upsample with groups and time zones" begin
    local_(tz, x) = tz === nothing ? x : ZonedDateTime.(x, TimeZone(tz))
    zoned(df, tz) = tz === nothing ? df : with_columns(df, Dt.replace_time_zone(col("time"), tz))
    df = DataFrame(
        (;
            time = DateTime.(2021, [2, 4, 5, 6], 1),
            admin = ["Åland", "Netherlands", "Åland", "Netherlands"],
            test2 = [0, 1, 2, 3],
        )
    )
    for tz in (nothing, "Europe/Warsaw")
        up = select(upsample(zoned(df, tz), "time"; every = "1mo", by = ["admin"]), forward_fill(col("*")))
        @test names(up) == ["time", "admin", "test2"]
        @test collect(up[:time]) == local_(tz, DateTime.(2021, [2, 3, 4, 5, 4, 5, 6], 1))
        @test collect(up[:admin]) == [fill("Åland", 4); fill("Netherlands", 3)]
        @test collect(up[:test2]) == [0, 0, 0, 2, 1, 1, 3]
    end

    days = DataFrame((; time = DateTime.(2021, 11, [6, 7, 8]), values = [1, 2, 3]))
    for tz in (nothing, "America/Chicago")
        out = upsample(zoned(days, tz), "time"; every = "1d")
        @test collect(out[:time]) == local_(tz, DateTime.(2021, 11, [6, 7, 8]))
        @test collect(out[:values]) == [1, 2, 3]
    end

    half_hours = DataFrame(
        (;
            time = collect(DateTime(2021, 12, 16):Minute(30):DateTime(2021, 12, 16, 3)),
            groups = ["a", "a", "a", "b", "b", "a", "a"],
            values = collect(1.0:7.0),
        )
    )
    for tz in (nothing, "Pacific/Rarotonga")
        out = select(upsample(zoned(half_hours, tz), "time"; every = "60m"), forward_fill(col("*")))
        @test collect(out[:time]) == local_(tz, DateTime(2021, 12, 16) .+ Hour.(0:3))
        @test collect(out[:groups]) == ["a", "a", "b", "a"]
        @test collect(out[:values]) == [1.0, 3.0, 5.0, 7.0]
    end
end

# py-polars: dataframe/test_upsample.py::test_upsample_index, ::test_upsample_index_invalid
@testset "upsample on an integer index" begin
    for T in (Int32, Int64, UInt32, UInt64), fill_ in (forward_fill, backward_fill)
        df = DataFrame((; index = T[1, 2, 4, 5, 7], groups = ["a", "a", "a", "b", "b"]))
        up = upsample(df, "index"; by = ["groups"], every = "1i")
        r = sort(select(up, fill_(col("*"))), ["groups", "index"])
        @test collect(r[:index]) == T.(1:7)
        @test eltype(r[:index]) == T
        @test collect(r[:groups]) == ["a", "a", "a", "a", "b", "b", "b"]
    end

    df = DataFrame((; index = [1, 2, 4, 5, 7], groups = ["a", "a", "a", "b", "b"]))
    for stable in (true, false)
        @test_throws PolarsError upsample(df, "index"; every = "1h", stable)
    end
end

# py-polars: dataframe/test_upsample.py::test_upsample_sorted_only_within_group, ::test_upsample_sorted_only_within_group_but_no_group_by_provided, ::test_upsample_date, ::test_upsample_with_group_by_15530, ::test_upsample_empty_dataframe_with_group_by_26342
@testset "upsample: sortedness, groups and empty input" begin
    df = DataFrame(
        (;
            time = DateTime.(2021, [4, 2, 5, 6], 1),
            admin = ["Netherlands", "Åland", "Åland", "Netherlands"],
            test2 = [1, 0, 2, 3],
        )
    )
    up = select(upsample(df, "time"; every = "1mo", by = ["admin"]), forward_fill(col("*")))
    @test collect(up[:time]) == DateTime.(2021, [4, 5, 6, 2, 3, 4, 5], 1)
    @test collect(up[:admin]) == [fill("Netherlands", 3); fill("Åland", 4)]
    @test collect(up[:test2]) == [1, 1, 3, 0, 0, 0, 2]
    @test_throws PolarsError upsample(df, "time"; every = "1mo")

    dates = upsample(DataFrame((; date = [Date(2025, 1, 1), Date(2026, 1, 1)])), "date"; every = "3mo")
    @test collect(dates[:date]) == [Date(2025, 1, 1), Date(2025, 4, 1), Date(2025, 7, 1), Date(2025, 10, 1), Date(2026, 1, 1)]

    times = DateTime(2025, 1, 1, 9) .+ Minute.([0, 0, 2, 2])
    g = DataFrame((; time = times, symbol = ["AAPL", "MSFT", "AAPL", "MSFT"], price = [100.0, 50.0, 102.0, 52.0]))
    r = upsample(g, "time"; every = "1m", by = ["symbol"])
    @test collect(r[:time]) == DateTime(2025, 1, 1, 9) .+ Minute.([0, 1, 2, 0, 1, 2])
    @test collect(r[:symbol]) == ["AAPL", "AAPL", "AAPL", "MSFT", "MSFT", "MSFT"]
    @test isequal(collect(r[:price]), [100.0, missing, 102.0, 50.0, missing, 52.0])
    r = upsample(g, "time"; every = "1d", by = ["time"])
    @test collect(r[:time]) == times
    @test collect(r[:symbol]) == ["AAPL", "MSFT", "AAPL", "MSFT"]
    @test collect(r[:price]) == [100.0, 50.0, 102.0, 52.0]
    r = upsample(select(g, "time"), "time"; every = "1d", by = ["time"])
    @test names(r) == ["time"]
    @test collect(r[:time]) == times
    @test_throws PolarsError upsample(g, "time"; every = "1d", by = ["time", "time"])

    empty_ = DataFrame((; time = DateTime[], my_group = Int32[], my_id = String[]))
    @test_throws PolarsError upsample(empty_, "time"; every = "15m", by = ["my_group"])
end

# py-polars: dataframe/test_vstack.py::test_vstack, ::test_vstack_in_place, ::test_vstack_self, ::test_vstack_self_in_place, ::test_vstack_column_number_mismatch, ::test_vstack_column_name_mismatch, ::test_vstack_with_null_column, ::test_vstack_with_nested_nulls, ::test_vstack_bad_input_type
@testset "vstack: self, mismatches, nulls and bad arguments" begin
    df1 = DataFrame((; foo = [1, 2], bar = [6, 7], ham = ["a", "b"]))
    df2 = DataFrame((; foo = [3, 4], bar = [8, 9], ham = ["c", "d"]))
    r = vstack(df1, df2)
    @test names(r) == ["foo", "bar", "ham"]
    @test collect(r[:foo]) == [1, 2, 3, 4]
    @test collect(r[:bar]) == [6, 7, 8, 9]
    @test collect(r[:ham]) == ["a", "b", "c", "d"]
    r = vstack(df1, df1)
    @test collect(r[:foo]) == [1, 2, 1, 2]
    @test collect(r[:ham]) == ["a", "b", "a", "b"]
    # `vstack` returns a new frame, there is no `in_place`
    @test size(df1) == (2, 3)

    @test_throws PolarsError vstack(df1, drop(df1, "ham"))
    @test_throws PolarsError vstack(df1, with_columns(df1, alias(col("foo"), "oof")))

    nested = vstack(DataFrame((; x = [[3.5f0]])), DataFrame((; x = [[missing]])))
    @test eltype(nested[:x]) <: AbstractVector{Union{Missing, Float32}}
    @test isequal(collect.(collect(nested[:x])), [[3.5f0], [missing]])

    @test_throws MethodError vstack(df1, df1[:foo])
    @test_throws MethodError vstack(df1, lazy(df2))
end

# py-polars: dataframe/test_extend.py::test_extend_various_dtypes, ::test_extend_slice_offset_8745, ::test_extend_self, ::test_extend_column_number_mismatch, ::test_extend_column_name_mismatch, ::test_extend_bad_input_type, ::test_extend_nested_mismatch, ::test_initialize_df_18736
@testset "appending rows (vstack in place of extend)" begin
    categorical(df) = with_columns(df, cast_categorical(col("cat")))
    df1 = DataFrame((; foo = [1, 2], bar = [true, false], ham = ["a", "b"], cat = ["A", "B"], dates = DateTime.(2021, [1, 2], 1)))
    df2 = DataFrame((; foo = [3, 4], bar = [true, missing], ham = ["c", "d"], cat = ["C", "B"], dates = DateTime.([2022, 2021], [9, 2], 1)))
    r = vstack(categorical(df1), categorical(df2))
    @test collect(r[:foo]) == [1, 2, 3, 4]
    @test isequal(collect(r[:bar]), [true, false, true, missing])
    @test collect(r[:ham]) == ["a", "b", "c", "d"]
    @test collect(r[:cat]) == ["A", "B", "C", "B"]
    @test collect(r[:dates]) == DateTime.([2021, 2021, 2022, 2021], [1, 2, 9, 2], 1)

    sliced = Polars.slice(DataFrame((; age = [1, 2, 3])), 0, 2)
    @test collect(vstack(sliced, DataFrame((; age = [8])))[:age]) == [1, 2, 8]

    df = DataFrame((; a = [1, 2], b = [true, false]))
    r = vstack(df, df)
    @test (collect(r[:a]), collect(r[:b])) == ([1, 2, 1, 2], [true, false, true, false])
    @test_throws PolarsError vstack(df, drop(df, "a"))
    @test_throws PolarsError vstack(df, with_columns(df, alias(col("a"), "c")))
    @test_throws MethodError vstack(df, df[:a])
    @test_throws MethodError vstack(df, lazy(df))

    floats = DataFrame((; s = [1.0]))
    @test collect(select(floats, extend_constant(col("s"), 1, 2))[:s]) == [1.0, 1.0, 1.0]
    @test_throws PolarsError select(floats, extend_constant(col("s"), [true], 2))

    nothing_ = DataFrame(NamedTuple())
    for n in 0:2
        @test size(with_columns(nothing_, lit(Series("", Vector{Missing}(missing, n))))) == (n, 1)
    end
end

# py-polars: operations/test_drop.py::test_drop, ::test_drop_columns, ::test_drop_without_parameters, ::test_drop_strict, ::test_drop_regex_14069
@testset "drop: names, nothing and unknown columns" begin
    r = drop(DataFrame((; a = [2, 1, 3], b = ["a", "b", "c"], c = [1, 2, 3])), "a")
    @test size(r) == (3, 2)
    @test collect(r[:b]) == ["a", "b", "c"]

    abc = DataFrame((; a = [1], b = [2], c = [3]))
    lf = lazy(abc)
    @test collect_schema(drop(lf, ["a", "b"])).names == (:c,)
    @test collect_schema(drop(lf, "a")).names == (:b, :c)
    @test names(drop(abc, "a", "b")) == ["c"]
    @test names(drop(abc, "a", "b", "c")) == String[]
    # `drop` takes names only; the complement of a selector does the same as dropping by it.
    not_c = Selectors.all() - Selectors.starts_with("c")
    @test collect_schema(select(lf, Selectors.all() - not_c)).names == (:c,)
    regex = DataFrame((; a = [1], a2 = [2], b = [3]))
    @test names(select(regex, Selectors.all() - Selectors.matches("^a.*\$"))) == ["b"]

    df = DataFrame((; a = [1, 2]))
    for out in (drop(df, String[]), collect(drop(lazy(df), String[])))
        @test names(out) == ["a"]
        @test collect(out[:a]) == [1, 2]
    end
    @test names(drop(df, "a")) == String[]
    @test_throws PolarsError drop(df, "b")
    @test names(drop(df, "a"; strict = false)) == String[]
    @test names(drop(df, "b"; strict = false)) == ["a"]
end

# py-polars: operations/test_drop.py::test_drop_explode_6641, ::test_drop_nulls, ::test_drop_nulls_lazy, ::test_drop_nulls_misc, ::test_drop_nan_ignore_null_3525
@testset "drop_nulls and dropping after an explode" begin
    e = DataFrame(
        (;
            chromosome = ["chr1", "chr1"],
            identifier = [["chr1:10426:10429:ACC>A"], ["chr1:10426:10429:ACC>*"]],
            alternate = [["A"], ["T"]],
            quality = Union{Missing, Float32}[missing, missing],
        )
    )
    lf = explode(lazy(e), ["identifier", "alternate"]; empty_as_null = false)
    lf = with_columns(lf, alias(as_struct(col("identifier"), col("alternate")), "test"))
    r = collect(select(drop(lf, ["identifier", "alternate"]), concat_list([col("test"), col("test")])))
    @test names(r) == ["test"]
    a = (identifier = "chr1:10426:10429:ACC>A", alternate = "A")
    t = (identifier = "chr1:10426:10429:ACC>*", alternate = "T")
    @test collect.(collect(r[:test])) == [[a, a], [t, t]]

    df = DataFrame((; foo = [1, 2, 3], bar = [6, missing, 8], ham = ["a", "b", "c"]))
    for out in (drop_nulls(df), collect(drop_nulls(lazy(df))), drop_nulls(df, names(select(df, Selectors.contains("a")))))
        @test collect(out[:foo]) == [1, 3]
        @test collect(out[:bar]) == [6, 8]
        @test collect(out[:ham]) == ["a", "c"]
    end
    for subset in ("foo", ["foo"])
        out = drop_nulls(df, subset)
        @test collect(out[:foo]) == [1, 2, 3]
        @test isequal(collect(out[:bar]), [6, missing, 8])
    end

    nrs = DataFrame((; nrs = [missing, 1, 2, 3, missing, 4, 5, missing]))
    @test collect(select(nrs, drop_nulls(col("nrs")))[:nrs]) == [1, 2, 3, 4, 5]
    floats = DataFrame((; a = [1.0, NaN, 2.0, missing, 3.0, 4.0]))
    @test isequal(collect(select(floats, drop_nans(col("a")))[:a]), [1.0, 2.0, missing, 3.0, 4.0])
end

# py-polars: operations/test_rename.py::test_rename_invalidate_cache_15884, ::test_rename_lf, ::test_with_column_renamed_lf, ::test_with_column_renamed, ::test_rename_df, ::test_rename_lf_lambda, ::test_rename_df_lambda, ::test_rename_swap, ::test_rename_same_name
@testset "rename on lazy frames, and by a function of the names" begin
    lf = rename(lazy(DataFrame((; a = [1], b = [1]))), "b" => "b1")
    lf = with_columns(lf, alias(Base.first(drop_nulls(col("b1"))), "c"), alias(Base.last(drop_nulls(col("b1"))), "d"))
    r = collect(select(lf, "c", "d"))
    @test (collect(r[:c]), collect(r[:d])) == ([1], [1])

    abc = DataFrame((; a = [1], b = [2], c = [3]))
    @test names(collect(rename(lazy(abc), "a" => "foo", "b" => "bar"))) == ["foo", "bar", "c"]
    # `rename` takes no function; applying it to the names first is the same.
    f(name) = name == "a" ? "foo" : name == "b" ? "bar" : name
    @test names(rename(abc, names(abc), map(f, names(abc)))) == ["foo", "bar", "c"]
    lazy_names = string.(collect(collect_schema(lazy(abc)).names))
    @test names(collect(rename(lazy(abc), lazy_names, map(f, lazy_names)))) == ["foo", "bar", "c"]

    @test names(collect(rename(lazy(fruits_cars_df()), "A" => "C")))[3] == "C"
    r = rename(DataFrame((; a = [1, 2], b = [3, 4])), "b" => "c")
    @test names(r) == ["a", "c"]
    @test (collect(r[:a]), collect(r[:c])) == ([1, 2], [3, 4])
    kitchen = rename(kitchen_sink_df(), "str" => "bars", "int" => "foos")
    @test names(select(kitchen, "foos", "bars")) == ["foos", "bars"]

    flags = lazy(DataFrame((; weekday = [1], priority = [2], roundNumber = [3], flag = [4])))
    flags = rename(flags, "weekday" => "priority", "priority" => "weekday", "roundNumber" => "round_number")
    r = collect(select(flags, "priority", "weekday", "round_number"))
    @test [collect(r[i])[1] for i in 1:3] == [1, 2, 3]

    nrs = lazy(DataFrame((; nrs = [1, 2, 3, 4, 5], groups = ["A", "A", "B", "C", "B"], test = [1, 2, 3, 4, 5])))
    for renamed in (rename(nrs, "groups" => "groups"), rename(nrs, "nrs" => "nrs", "groups" => "groups"))
        r = collect(select(renamed, "groups"))
        @test names(r) == ["groups"]
        @test collect(r[:groups]) == ["A", "A", "B", "C", "B"]
    end
end

# py-polars: operations/test_rename.py::test_rename_schema_order_6660, ::test_rename_schema_17427
@testset "rename: planned schema and pushdown" begin
    empty_ = DataFrame((; a = Missing[], b = Missing[], c = Missing[], d = Missing[]))
    renamed = rename(lazy(empty_), ["a", "b", "c", "d"], ["1", "2", "3", "4"])
    computed = select(renamed, col("*"), alias(col("4"), "computed"))
    for (lf, expected) in [(renamed, ["1", "2", "3", "4"]), (computed, ["1", "2", "3", "4", "computed"])]
        planned, got = collect_schema(lf), Tables.schema(collect(lf))
        @test string.(collect(planned.names)) == expected
        @test planned.names == got.names
        @test planned.types == got.types
    end

    lf = with_columns(lazy(DataFrame((; A = [1]))), alias(lit(2), "B"))
    r = collect(select(rename(select(lf, "A", "B"), "A" => "C", "B" => "A"), "C", "A"))
    @test names(r) == ["C", "A"]
    @test (collect(r[:C]), collect(r[:A])) == ([1], [2])
end

# py-polars: lazyframe/test_rename.py::test_lazy_rename, ::test_remove_redundant_mapping_4668, ::test_rename_mapping_19400, ::test_rename_non_strict_20407
@testset "lazy rename: strictness and mappings" begin
    lf = lazy(DataFrame((; x = [1], y = [2])))
    r = collect(select(rename(lf, "y" => "x", "x" => "y"), "x", "y"))
    @test (collect(r[:x]), collect(r[:y])) == ([2], [1])
    mapping = ("b" => "a", "y" => "x", "a" => "b", "x" => "y")
    @test_throws PolarsError collect(rename(lf, mapping...))
    r = collect(rename(lf, mapping...; strict = false))
    @test (collect(r[:x]), collect(r[:y])) == ([2], [1])

    spaced = lazy(DataFrame((; A = ["a"], var"B " = ["a"])))
    old = string.(collect(collect_schema(spaced).names))
    cleaned = rename(spaced, old, [join(split(s), " ") for s in old])
    @test collect_schema(cleaned).names == (:A, :B)

    out = collect(rename(lazy(DataFrame((; a = [1], b = [2]))), Dict("a" => "b", "b" => "c")...))
    @test names(out) == ["b", "c"]
    @test (collect(out[:b]), collect(out[:c])) == ([1], [2])

    out = collect(select(rename(lazy(DataFrame((; TEST = [1]))), "NOT FOUND" => "TEST"; strict = false), "TEST"))
    @test collect(out[:TEST]) == [1]
end

# py-polars: operations/test_chunks.py::test_chunks_align_16830
@testset "filtering a chunked frame, then adding a column" begin
    index = repeat(0:9, inner = 2)
    df = DataFrame((; index_1 = index, index_2 = index))
    df = concat([Polars.slice(df, 0, 10), Polars.slice(df, 10, 10)])
    df = filter(df, col("index_1") == 0)
    df = with_columns(df, alias(lit(Series("index_2", [0, 0])), "index_2"))
    @test names(df) == ["index_1", "index_2"]
    @test (collect(df[:index_1]), collect(df[:index_2])) == ([0, 0], [0, 0])
end
