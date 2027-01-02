# Queries that upstream's predicate pushdown rewrites.

@testset "predicates: a negated is_in of an empty haystack" begin
    # py-polars: lazyframe/test_predicates.py::test_filter_range_tightening
    nulls = lazy(DataFrame((; a = [missing, 1])))
    @test isequal(collect(collect(select(nulls, !is_in(col("a"), Int[])))["a"]), [missing, true])
    @test isequal(collect(collect(filter(nulls, !is_in(col("a"), Int[])))["a"]), [1])
end
