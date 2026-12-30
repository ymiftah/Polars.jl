@testset "head" begin
    df = DataFrame((; x = collect(1:5), y = ["a", "b", "c", "d", "e"]))

    h = head(df, 2)
    @test size(h) == (2, 2)
    @test h[:x] == [1, 2]

    h = head(lazy(df), 3) |> collect
    @test size(h) == (3, 2)
    @test h[:x] == [1, 2, 3]

    # n=0 and n larger than the row count are both plain, non-error edge cases
    @test size(head(df, 0)) == (0, 2)
    @test size(head(df, 100)) == (5, 2)

    # `typemax(Int)` is all rows. After a sort, that once ended the process for lack of memory.
    r = collect(head(sort(lazy(df), :x; rev = true), typemax(Int)); engine = :streaming)
    @test r[:x] == 5:-1:1
    @test collect(slice(sort(lazy(df), :x; rev = true), 0, typemax(Int)); engine = :streaming)[:x] == 5:-1:1

    # A LazyFrame doesn't know its number of rows, so it can't leave out the last two.
    @test head(df, -2) == head(df, size(df, 1) - 2)
    @test_throws ArgumentError head(lazy(df), -2)
end
