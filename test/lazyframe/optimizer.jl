# Queries that upstream's optimizer rewrites: common subexpressions, joins, order observability and
# sort collapse.

columns_of(lf::Polars.LazyFrame) = columns_of(collect(lf))

# Without these options the rows can come out in the same order all the same, but the plan tells.
@testset "$name: the plan shows $option, by default $default" for (name, query, option, default) in (
        ("unique of names", (lf; options...) -> unique(lf, "a"; options...), :maintain_order, false),
        ("unique of a vector", (lf; options...) -> unique(lf, ["a"]; options...), :maintain_order, false),
        ("unique of all", (lf; options...) -> unique(lf; options...), :maintain_order, false),
        ("group_by", (lf; options...) -> agg(group_by(lf, "a"; options...), sum(col("b"))), :maintain_order, false),
        ("sort", (lf; options...) -> sort(lf, "a"; options...), :stable, false),
        ("top_k", (lf; options...) -> top_k(lf, 2, "a"; options...), :stable, false),
        ("bottom_k", (lf; options...) -> bottom_k(lf, 2, "a"; options...), :stable, false),
        ("sort_by", (lf; options...) -> select(lf, sort_by(col("a"), "b"; options...)), :maintain_order, false),
        ("curried sort_by", (lf; options...) -> select(lf, col("a") |> sort_by("b"; options...)), :maintain_order, false),
    )
    lf = lazy(DataFrame((; a = [1, 2, 1], b = [1, 2, 3])))
    shown(; options...) = occursin("maintain_order: true", explain(query(lf; options...)))
    @test shown() == default
    @test shown(; (option => true,)...) && !shown(; (option => false,)...)
end

@testset "unique of an expression: the plan shows maintain_order, by default false" begin
    shown(e) = occursin("unique_stable", explain(select(lazy(DataFrame((; a = [1]))), e)))
    @test !shown(unique(col("a"))) && shown(unique(col("a"); maintain_order = true))
end

@testset "common subexpressions of a map_elements" begin
    # py-polars: lazyframe/test_cse.py::test_csee_python_function
    expr = map_elements(x -> 2x + 1, col("a"); return_type = Int64)
    q = with_columns(lazy(DataFrame((; a = [10], b = [10]))), alias(expr * 10, "a"), alias(expr * 100, "b"))
    @test occursin("__POLARS_CSER", explain(q))
    @test columns_of(q) == (; a = [210], b = [2100])
end

@testset "joins made from cross joins and filters" begin
    a = lazy(DataFrame((; a = [1, 2, 3], b = [2, 2, 2])))
    cross = crossjoin(a, lazy(DataFrame((; x = [7, 1, 2]))))
    A, B, X = col("a"), col("b"), col("x")

    # py-polars: lazyframe/test_optimizations.py::test_collapse_joins
    for preds in ([X >= A], [X >= A, X <= B])
        @test occursin("IEJOIN", explain(foldl(filter, preds; init = cross)))
    end
end

@testset "slice of an expression with a missing length" begin
    # py-polars: lazyframe/test_optimizations.py::test_slice_pushdown_expr_create_ir_slice_offset_correction_26592
    lf = lazy(DataFrame((; a = [0, 1, 2, 3, 4])))
    @test columns_of(select(lf, slice(col("a"), 2, missing))) == (; a = [2, 3, 4])
end

@testset "order sensitivity of group_by keys and sort keys" begin
    c = col("a")
    udf(e; kwargs...) = map_batches(s -> s, e; return_type = Int64, kwargs...)
    listed(e) = flatten(
        map_batches(s -> s, concat_list(e); return_type = Vector{Int64}, elementwise = true);
        empty_as_null = false,
    )
    lf = lazy(DataFrame((; a = [2, 2, 1, 3], b = ["A", "B", "C", "D"])))

    # py-polars: lazyframe/test_order_observability.py::test_group_by_key_sensitivity_ordered_input
    for (expr, observing) in [
            (c, false), (udf(c), true), (udf(c; elementwise = true), false), (listed(c), true),
            (sort(c), true), (sort(c) + c, true), (min(c) + c, false), (first(c) + c, true),
        ]
        q = agg(group_by(unique(lf; maintain_order = true), alias(expr, "a")), max(col("b")))
        @test occursin("UNIQUE[maintain_order: true", explain(q)) == observing
    end

    # py-polars: lazyframe/test_order_observability.py::test_sort_key_sensitivity
    sorted = sort(lf, col("*"); stable = false)
    for expr in [cum_prod(c), cum_prod(c) + c]
        # Upstream bug: sort collapse drops the first sort although the key of the second one depends
        # on the order of the rows, so the key is computed on the unsorted frame. Upstream's test
        # switches the collapse off. Sorting the collected frame gives [1, 2, 2, 3].
        @test_broken collect(collect(sort(sorted, expr; stable = false))["a"]) == [1, 2, 2, 3]
        @test collect(sort(collect(sorted), expr; stable = false)["a"]) == [1, 2, 2, 3]
    end
end

@testset "set_engine_affinity" begin
    lf = unpivot(lazy(DataFrame((; a = 1:3, b = 4:6))), ["a", "b"])
    values(; options...) = collect(collect(lf; options...)["value"])
    withenv("POLARS_ENGINE_AFFINITY" => nothing) do
        set_engine_affinity("in-memory")
        @test ENV["POLARS_ENGINE_AFFINITY"] == "in-memory"
        @test values() == values(; engine = :auto) == 1:6
        @test sort(values(; engine = :streaming)) == 1:6
        @test sum(size(batch, 1) for batch in collect_batches(lf)) == 6
        @test_throws "unknown engine gpu" set_engine_affinity(:gpu)
        set_engine_affinity()
        @test !haskey(ENV, "POLARS_ENGINE_AFFINITY")
        @test sort(values()) == 1:6
    end
end
