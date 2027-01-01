@testset "filter emptying the DataFrame" begin
    df = DataFrame(
        (;
            x = [1, 2, 3],
            y = ["a", "b", "c"],
        )
    )

    # Filter with impossible condition
    r_empty = filter(df, col("x") > 100)
    @test size(r_empty) == (0, 2)
    @test Tables.columnnames(r_empty) == (:x, :y)
end

@testset "filter with several expressions" begin
    df = DataFrame((; x = [1, 2, 3, 4, missing], y = ["a", "b", "a", "b", "a"], ok = [true, true, false, true, true]))
    for frame in (df, lazy(df))
        rows(args...) = collect(collect(lazy(filter(frame, args...)))[:x])
        @test isequal(rows(col("y") == "a"), [1, 3, missing])
        @test rows(col("x") > 1, col("y") == "b") == [2, 4]
        @test rows(col("x") > 1, "ok", :ok) == [2, 4]
        @test rows(col("x") > 1, col("x") < 4, col("y") == "b") == [2]
        @test rows([col("x") > 1, col("x") < 4]) == rows(col("x") > 1, col("x") < 4) == [2, 3]
        @test rows([col("x") > 3]) == [4]
        @test isequal(rows("ok", :ok), [1, 2, 4, missing])
        @test isequal(rows(["ok", :ok]), [1, 2, 4, missing])
        @test_throws ArgumentError filter(frame, [])
    end
end

@testset "filter with a mask" begin
    df = DataFrame((; x = [1, 2, 3]))
    mask = [true, false, true]
    for frame in (df, lazy(df))
        rows(args...) = collect(collect(lazy(filter(frame, args...)))["x"])
        for bad in (true, missing, mask, df["x"] .> 1)
            @test_throws "lit(mask)" filter(frame, bad)
            @test_throws "lit(mask)" filter(frame, col("x") > 1, bad)
            @test_throws "lit(mask)" filter(frame, bad, col("x") > 1)
            @test_throws "lit(mask)" filter(frame, [col("x") > 1, bad])
        end
        # what the message says works
        @test rows(lit(mask)) == [1, 3]
        @test rows(col("x") > 1, lit(mask)) == [3]
        @test rows(col("x") > 1, lit(true)) == [2, 3]
    end
end

@testset "is_in doesn't keep a filter from the scan of a file" begin
    mktempdir() do dir
        path = joinpath(dir, "t.parquet")
        write_parquet(path, DataFrame((; day = Int32.(0:9), x = 0:9, s = string.('a':'j'))))
        # The condition on the column that isn't in the file as it is has to stay behind.
        lf = with_columns(scan_parquet(path), cast(col("day"), Date))
        recent = col("day") >= Date(1970, 1, 3)
        for member in (is_in(col("x"), [1, 4, 7]), is_in(col("x"), Int8[1, 4, 7]), is_in(col("s"), ["b", "e", "h"]), col("x") |> is_in([1, 4, 7]))
            query = filter(lf, recent & member)
            @test occursin(r"SELECTION: .*is_in", explain(query))
            @test collect(collect(query)[:x]) == collect(collect(query; engine = :streaming)[:x]) == [4, 7]
        end
    end
end

@testset "is_in with a vector" begin
    df = DataFrame((; x = [1, 2, missing], s = ["a", "é", missing], g = [1, 1, 2]))
    found(expr) = collect(select(df, expr |> alias("found"))[:found])
    @test isequal(found(is_in(col("s"), ["é"])), [false, true, missing])
    @test isequal(found(over(is_in(col("x"), [2]), "g")), [false, true, missing])
    @test collect(sort(agg(group_by(lazy(df), "g"), sum(is_in(col("x"), [1, 2])) |> alias("n")), "g"))[:n] == [2, 0]
    @test_throws PolarsError found(is_in(col("s"), [1]))
end


# py-polars: operations/test_filter.py::test_group_by_filter_all_true
@testset "filter of an expression inside agg" begin
    df = DataFrame((; name = ["a", "a", "b", "b"], type = [missing, 1, 1, missing], order = [1, 2, 3, 4]))
    kept = filter(col("order"), (col("order") > 0) & (col("type") == 1))
    out = collect(sort(agg(group_by(lazy(df), "name"), alias(n_unique(kept), "n_unique")), "name"))
    @test collect(out[:n_unique]) == [1, 1]
end

@testset "remove" begin
    df = DataFrame((; g = ["a", "a", "b", "b", missing], x = [1, 3, missing, 2, 5], t = [true, missing, false, true, true]))
    left(result) = collect((result isa DataFrame ? result : collect(result))["x"])
    # Unlike in `filter`, a missing condition keeps the row.
    @test isequal(left(remove(df, col("x") > 2)), [1, missing, 2])
    @test isequal(left(filter(df, !(col("x") > 2))), [1, 2])
    @test isequal(left(df |> remove(col("t"))), [3, missing])
    @test isequal(left(remove(df, "t")), [3, missing])
    @test isequal(left(remove(lazy(df), is_null(col("x")))), [1, 3, 2, 5])
    # Only where all are true.
    for conditions in ((col("x") > 1, col("g") == "b"), ([col("x") > 1, col("g") == "b"],))
        @test isequal(left(remove(df, conditions...)), [1, 3, missing, 5])
    end
    @test isempty(remove(df, lit(true))) && remove(df, lit(missing)) == df
    @test isempty(remove(head(df, 0), col("x") > 2))
    @test_throws PolarsError remove(df, col("nope"))
    for piped in (remove("t"), remove(col("t")), remove(col("t"), "t"), remove(["t", col("t")]))
        @test isequal(left(piped(df)), [3, missing])
    end
    @test_throws "remove takes" remove(df, true)
end

@testset "no condition at all" begin
    df = DataFrame((; a = [1, missing]))
    for frame in (df, lazy(df))
        @test collect(lazy(filter(frame))) == df && collect(lazy(filter(frame, Any[]...))) == df
        @test size(collect(lazy(remove(frame)))) == (0, 1) # in Python too: no condition is false
    end
end
