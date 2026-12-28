# Queries that upstream's predicate pushdown rewrites.

@testset "predicates: a negated is_in of an empty haystack" begin
    # py-polars: lazyframe/test_predicates.py::test_filter_range_tightening
    nulls = lazy(DataFrame((; a = [missing, 1])))
    # Upstream bug: in a filter, `is_in` of an empty haystack is folded to `false`, so negated it
    # keeps the null row, although the mask itself is `missing` there. A Julia vector haystack is
    # such a literal; upstream's test uses a list literal, which is not folded.
    @test isequal(collect(collect(select(nulls, !is_in(col("a"), Int[])))["a"]), [missing, true])
    @test_broken isequal(collect(collect(filter(nulls, !is_in(col("a"), Int[])))["a"]), [1])
end
