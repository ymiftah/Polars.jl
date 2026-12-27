# py-polars: operations/test_is_first_last_distinct.py::test_is_first_distinct_various,
# ::test_is_last_distinct, ::test_is_first_last_distinct_all_null
@testset "is_first_distinct / is_last_distinct with missing values" begin
    m = missing
    flags(a) = select(DataFrame((; a)), alias(is_first_distinct(col("a")), "f"), alias(is_last_distinct(col("a")), "l"))
    usual_first = [true, false, true, true, false, true, false]
    usual_last = [false, true, false, true, true, false, true]
    r = flags([1, 1, m, 2, m, 3, 3])
    @test collect(r[:f]) == usual_first
    @test collect(r[:l]) == usual_last
    r = flags(Union{Missing, Int32}[m, m, m])
    @test collect(r[:f]) == [true, false, false]
    @test collect(r[:l]) == [false, false, true]
end

_flags(a, f) = collect(select(DataFrame((; a)), f(col("a")))[:a])

# py-polars: operations/unique/test_is_unique.py::test_is_unique_series, ::test_is_duplicated_series
@testset "is_unique / is_duplicated" begin
    @test _flags([1, 2, 2, 3], is_unique) == [true, false, false, true]
    @test _flags([1, 2, 2, 3], is_duplicated) == [false, true, true, false]
end

# py-polars: operations/unique/test_n_unique.py::test_n_unique, ::test_n_unique_null
@testset "n_unique" begin
    m = missing
    count_of(a) = only(select(DataFrame((; a)), n_unique(col("a")))[:a])
    @test count_of([11, 11, 11, 22, 22, 33, m, m, m]) == 4
    @test [count_of(a) for a in (Missing[], [m], [m, m])] == [0, 1, 1]
end
