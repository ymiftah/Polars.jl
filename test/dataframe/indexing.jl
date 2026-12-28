# Several rows or columns at once. One element and one column are in dataframe.jl.

@testset "rows and columns by their positions, names, or a mask" begin
    df = DataFrame((; a = [1, 2, 3, 4], b = ["w", "x", "y", missing], c = [0.5, 1.5, 2.5, 3.5]))
    table = map(collect, Tables.columntable(df))
    rows(df) = isempty(names(df)) ? NamedTuple() : map(collect, Tables.columntable(df))

    for r in (
            1:2, 2:4, 1:4, 1:0, 5:4, Base.OneTo(3), 1:2:4, 4:-1:1, [3, 1], [2, 2], UInt8[4], Int[], Int32(2):Int32(3),
            [true, false, true, false], falses(4), trues(4),
        )
        @test isequal(rows(df[r, :]), map(column -> column[r], table))
        @test isequal(rows(df[r, ["c", "a"]]), map(column -> column[r], table[(:c, :a)]))
        @test isempty(names(df[r, String[]]))
    end
    @test isequal(rows(df[df[:a] .> 2, :]), map(column -> column[3:4], table))
    @test isequal(rows(df[begin:2, :]), map(column -> column[1:2], table))
    @test isequal(rows(df[(end - 1):end, :]), map(column -> column[3:4], table))
    @test df[2:end, :a] == [2, 3, 4]
    @test (firstindex(df, 1), lastindex(df, 1), lastindex(df, 2), lastindex(df)) == (1, 4, 3, 3)
    @test axes(df) == (Base.OneTo(4), Base.OneTo(3)) && axes(df, 1) == Base.OneTo(4)

    for c in (["a", "c"], [:a, :c], [1, 3], 1:2:3, [true, false, true], Selectors.numeric())
        @test names(df[:, c]) == names(df[c]) == ["a", "c"]
        @test isequal(rows(df[:, c]), table[(:a, :c)])
    end
    @test names(df[:, :]) == names(df[:]) == ["a", "b", "c"]
    @test names(df[:, [3, 1]]) == ["c", "a"]
    @test size(df[:, String[]], 2) == 0

    @test isequal(df[4, :], (a = 4, b = missing, c = 3.5))
    @test df[end, ["c"]] === (c = 3.5,)
    @test df[1, Selectors.numeric()] === (a = 1, c = 0.5)
    @test df[4, String[]] === NamedTuple()

    for r in (0, 5, 0:2, 3:5, [1, 5], [0], [true], trues(5))
        @test_throws BoundsError df[r, :]
        @test_throws BoundsError df[r, String[]]
    end
    for row in (true, false), columns in (:, ["a"], "a")
        @test_throws ArgumentError df[row, columns]
    end
    @test_throws BoundsError df[:, [1, 4]]
    @test_throws PolarsError df[:, ["a", "nope"]]
    @test_throws "coalesce.(rows, false)" df[[true, missing, false, true], :]
    @test_throws "can't select rows by" df["a", :]

    # names that `col` would expand
    odd = DataFrame([Symbol("*") => [1], Symbol("^a") => [2], :ab => [3]] |> NamedTuple)
    @test names(odd[:, ["*", "^a"]]) == ["*", "^a"]
    @test names(odd[1:1, :]) == ["*", "^a", "ab"]
end
