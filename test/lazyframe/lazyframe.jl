# Ports of py-polars' lazyframe tests. Each testset cites the upstream tests it ports.

_lf_cols(lf) = Tables.columntable(collect(lf))
_lf_eq(lf, expected) = isequal(_lf_cols(lf), expected)
_lf_types(lf) = [nonmissingtype(T) for T in collect_schema(lf).types]

@testset "LazyFrame cache" begin
    counted(counter) = map_batches(s -> (Threads.atomic_add!(counter, 1); s), col("a"); return_type = Int64)
    one = lazy(DataFrame((; a = [1])))

    # py-polars: lazyframe/test_lazyframe.py::test_lazy_cache_nested_parallel
    inner, outer = Threads.Atomic{Int}(0), Threads.Atomic{Int}(0)
    lf_inner = cache(select(one, counted(inner)))
    lf_outer = cache(select(select(lf_inner, col("a") + 1), counted(outer)))
    q = concat([select(lf_outer, col("a") + 2), select(lf_outer, col("a") + 3)])
    @test inner[] == 0 && outer[] == 0
    @test _lf_cols(q).a == [4, 5]
    @test inner[] == 1 && outer[] == 1
end

@testset "LazyFrame: lazy of a LazyFrame" begin
    # py-polars: lazyframe/test_lazyframe.py::test_lazy_method
    df = DataFrame((; a = [1, 1, 2, 2, 3, 3], b = [1, 2, 3, 4, 5, 6]))
    @test _lf_eq(lazy(lazy(df)), Tables.columntable(df))
end

@testset "LazyFrame: gather_every" begin
    # py-polars: lazyframe/test_lazyframe.py::test_gather_every
    wxyz = lazy(DataFrame((; a = [1, 2, 3, 4], b = ["w", "x", "y", "z"])))
    @test _lf_eq(select(wxyz, gather_every(col("*"), 2)), (; a = [1, 3], b = ["w", "y"]))
    @test _lf_eq(select(wxyz, gather_every(col("*"), 2; offset = 1)), (; a = [2, 4], b = ["x", "z"]))
    @test _lf_eq(gather_every(wxyz, 2), (; a = [1, 3], b = ["w", "y"]))
    @test _lf_eq(gather_every(wxyz, 2; offset = 1), (; a = [2, 4], b = ["x", "z"]))
end

@testset "LazyFrame: from_epoch" begin
    one_column(lf) = only(values(_lf_cols(lf)))

    # py-polars: lazyframe/test_lazyframe.py::test_from_epoch
    seconds = 1147880044
    when_ = DateTime(2006, 5, 17, 15, 34, 4)
    # a column by its name
    for column in ("s", :s)
        @test collect(select(DataFrame((; s = [seconds])), from_epoch(column, :s))[:s]) == [when_]
    end

    # py-polars: lazyframe/test_lazyframe.py::test_from_epoch_27107
    # The physical value shows the unit, and keeps the microseconds that a `DateTime` can't hold.
    for (T, value, unit, physical) in [
            (Int8, -100, :s, -100_000_000), (UInt32, 1_721_068_200, :s, 1_721_068_200_000_000),
            (Int32, 2_000_456, :ms, 2_000_456_000), (Int64, 1_721_068_200_456_789_000, :ns, 1_721_068_200_456_789_000),
        ]
        input = select(lazy(DataFrame((; ts = [value]))), cast(col("ts"), T))
        @test _lf_types(input) == [T]
        q = select(input, from_epoch(col("ts"), unit))
        @test _lf_types(q) == [DateTime]
        @test one_column(select(q, cast(col("ts"), Int64))) == [physical]
    end
end

@testset "LazyFrame: casting a comparison to Bool" begin
    # py-polars: lazyframe/test_lazyframe.py::test_type_coercion_cast_boolean_after_comparison
    ab = lazy(DataFrame((; a = [1], b = [2])))
    casts(expr) = occursin("cast", explain(with_columns(ab, alias(expr, "o"))))
    # `!=`, `<=` and `>=` are built here as `not` of another comparison. With two casts, the plan keeps
    # one of them, where upstream drops both.
    for op in (!=, <=, >=)
        @test !casts(cast(op(col("a"), col("b")), Bool))
        @test_broken !casts(cast(cast(op(col("a"), col("b")), Bool), Bool))
    end
end

# py-polars: lazyframe/test_collect_all.py::test_collect_all, ::test_collect_all_type_coercion_21805
@testset "collect_all" begin
    df = DataFrame((; int = [1, 2, 3], floats = [1.0, 2.0, 3.0]))
    lf = lazy(df)

    out = collect_all([select(lf, sum(col("int"))), select(lf, sum(col("floats") * 2)), filter(lf, col("int") > 1)])
    @test out isa Vector{DataFrame}
    @test collect(out[1][:int]) == [6]
    @test collect(out[2][:floats]) == [12.0]
    @test collect(out[3][:int]) == [2, 3]
    @test collect(collect_all([sort(lf, "int"; rev = true)]; engine = :streaming)[1][:int]) == [3, 2, 1]
    @test collect_all(Polars.LazyFrame[]) == DataFrame[]

    @test_throws PolarsError collect_all([lf, select(lf, col("nope"))])
    @test_throws ArgumentError collect_all([df])
    @test_throws ErrorException collect_all([lf]; engine = :nope)
end
