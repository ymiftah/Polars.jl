# the struct values of value_counts, as (value, count) pairs
_counts(r, name, count = :count) = [(v[Symbol(name)], v[count]) for v in r[Symbol(name)]]

# py-polars: operations/test_value_counts.py::test_value_counts, ::test_value_counts_expr
@testset "value_counts: counts, proportions and sorting" begin
    r = select(DataFrame((; a = [1, 2, 2, 3])), value_counts(col("a")))
    @test sort(_counts(r, "a")) == [(1, 1), (2, 2), (3, 1)]
    @test nonmissingtype(fieldtype(nonmissingtype(eltype(r[:a])), :count)) == UInt32

    # python names the column "proportion" by itself when normalizing, here it stays "count"
    df = DataFrame((; a = [12, 3345, 12, 3, 4, 4, 1, 12]))
    r = select(df, value_counts(col("a"); normalize = true, sort = true, name = "proportion"))
    pairs = _counts(r, "a", :proportion)
    @test pairs == [(12, 0.375), (4, 0.25), (3345, 0.125), (3, 0.125), (1, 0.125)]
    @test sum(last, pairs) == 1.0

    df = DataFrame((; id = ["a", "b", "b", "c", "c", "c", "d", "d"]))
    r = select(df, value_counts(col("id"); sort = true))
    @test _counts(r, "id") == [("c", 3), ("b", 2), ("d", 2), ("a", 1)]

    df = DataFrame((; session = [1, 1, 1], id = [2, 2, 3]))
    r = collect(agg(group_by(lazy(df), "session"), Polars.first(value_counts(col("id"); sort = true))))
    @test collect(r[:session]) == [1]
    @test collect(r[:id]) == [(id = 2, count = 2)]
end

# py-polars: operations/test_value_counts.py::test_value_counts_logical_type
@testset "value_counts keeps the dtype of the values" begin
    df = with_columns(DataFrame((; a = ["b", "c"])), alias(cast_categorical(col("a")), "ac"))
    out = select(df, value_counts(col("*")))
    @test names(select(unnest(out, "ac"), Selectors.categorical())) == ["ac"]
    a = unnest(select(out, "a"), "a")
    @test names(select(a, Selectors.string())) == ["a"]
end

# py-polars: operations/test_value_counts.py::test_value_counts_duplicate_name
@testset "value_counts of a column called count needs another name" begin
    df = DataFrame((; count = [1, 0, 1]))
    q = select(lazy(df), value_counts(col("count")))
    @test_throws PolarsError collect(q)

    r = unnest(select(df, value_counts(col("count"); name = "n", sort = true)), "count")
    @test names(r) == ["count", "n"]
    @test collect(r[:count]) == [1, 0]
    @test collect(r[:n]) == [2, 1]
    @test nonmissingtype(eltype(r[:n])) == UInt32

    df = DataFrame((; a = [missing, 1, missing, 2, 3]))
    r = collect(agg(group_by(lazy(df), lit(Int32(1))), Polars.count(col("a"))))
    @test (only(r[:literal]), only(r[:a])) == (1, 3)
end

@testset "value_counts: parallel, empty and null input" begin
    for parallel in (false, true)
        e = value_counts(col("a"); sort = true, parallel)
        @test _counts(select(DataFrame((; a = [1, 2, 2, 2, 3, 3])), e), "a") == [(2, 3), (3, 2), (1, 1)]
        @test isempty(collect(select(DataFrame((; a = Int[])), e)["a"]))
        r = select(DataFrame((; a = [missing, missing])), e)
        @test isequal(_counts(r, "a"), [(missing, 2)])
    end
end
