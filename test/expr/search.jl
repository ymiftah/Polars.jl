# `search_sorted`, `index_of`, `arg_true`, `peak_min`/`peak_max`, `repeat_by` and `hash_values`.
# Expected values from py-polars 1.43.2. All positions are 0-based, as in polars.

@testset "search_sorted" begin
    df = DataFrame((; v = [missing, 1, 2, 2, 3, 5]))
    run(e) = collect(select(df, alias(e, "r"))[:r])
    v = col("v")

    # py-polars: operations/test_search_sorted.py::test_search_sorted
    @test run(search_sorted(v, 2; side = :left)) == [2]
    @test run(v |> search_sorted(2; side = :right)) == [4]
    @test only(run(search_sorted(v, 2))) in 2:4
    @test run(search_sorted(v, 0)) == [1]
    @test run(search_sorted(v, 9)) == [6]
    @test run(search_sorted(v, missing)) == [0]
    @test run(search_sorted(v, 2.5)) == [4]
    @test run(search_sorted(v, [0, 2, 4, missing]; side = :right)) == [1, 4, 5, 1]

    desc = DataFrame((; v = [5, 3, 2, 2, 1], w = [3, 0, 9, 2, 2]))
    @test select(desc, search_sorted(col("v"), 2; side = :left, descending = true))[:v] == [2]
    @test select(desc, search_sorted(col("v"), 2; side = :right, descending = true))[:v] == [4]
    @test select(desc, search_sorted(col("v"), col("w"); side = :left, descending = true))[:v] == [1, 5, 0, 2, 2]
    @test select(DataFrame((; s = ["a", "b", "d"])), search_sorted(col("s"), "c"))[:s] == [2]
    @test select(head(df, 0), search_sorted(v, 2))[:v] == [0]
    groups = DataFrame((; g = [1, 1, 2, 2, 2], v = [1, 3, 1, 2, 3]))
    @test agg(group_by(groups, "g"; maintain_order = true), search_sorted(col("v"), 2; side = :right))[:v] == [[1], [2]]

    @test_throws ErrorException search_sorted(v, 2; side = :middle)
    @test_throws PolarsError run(search_sorted(v, "c"))
end

@testset "index_of" begin
    df = DataFrame(
        (;
            a = [1, 2, 2, 3, 3, missing, missing], s = ["x", "y", "y", missing, "x", "z", "z"],
            f = [1.0, NaN, NaN, 2.0, missing, 2.0, 1.5], g = ["p", "p", "p", "q", "q", "q", "q"],
        )
    )
    run(e) = collect(select(df, alias(e, "r"))[:r])

    # py-polars: operations/test_index_of.py::test_index_of, ::test_null, ::test_empty
    @test run(index_of(col("a"), 3)) == [3]
    @test run(col("a") |> index_of(missing)) == [5]
    @test isequal(run(index_of(col("a"), 9)), [missing])
    @test run(index_of(col("s"), "z")) == [5]
    @test run(index_of(col("f"), NaN)) == [1]
    @test run(index_of(col("f"), 2)) == [3]
    @test run(index_of(col("a"), max(col("a")))) == [3]
    @test isequal(agg(group_by(df, "g"; maintain_order = true), index_of(col("a"), 3))[:a], [missing, 0])
    @test isequal(select(head(df, 0), index_of(col("a"), 3))[:a], [missing])

    # A plain value is found in a column of any type that holds it.
    typed = DataFrame(
        (;
            i32 = Int32[1, 2], u8 = UInt8[1, 2], f32 = Float32[1, 2], u64 = UInt64[1, typemax(UInt64)],
            b = [false, true], d = [Date(2020, 1, 1), Date(2020, 1, 2)], t = [Time(1), Time(2)],
            dt = [DateTime(2020, 1, 1), DateTime(2020, 1, 2, 1, 1, 1, 5)], dec = [dec"1.25", dec"2.50"],
            ms = [Millisecond(1), Millisecond(5)], us = [Microsecond(1), Microsecond(5)],
        )
    )
    found(e) = only(select(typed, alias(e, "r"))[:r])
    @test found(index_of(col("i32"), 2)) == 1
    @test found(index_of(col("u8"), 2)) == 1
    @test found(index_of(col("i32"), Int8(2))) == 1
    @test found(index_of(col("f32"), 2.0f0)) == 1
    @test found(index_of(col("u64"), typemax(UInt64))) == 1
    @test found(index_of(col("b"), true)) == 1
    @test found(index_of(col("d"), Date(2020, 1, 2))) == 1
    @test found(index_of(col("t"), Time(2))) == 1
    @test found(index_of(col("dec"), dec"2.5")) == 1
    @test found(index_of(col("ms"), Millisecond(5))) == 1
    @test found(index_of(col("us"), Microsecond(5))) == 1
    for time_unit in (:ms, :us, :ns)
        @test found(index_of(cast(col("dt"), DateTime; time_unit), DateTime(2020, 1, 2, 1, 1, 1, 5))) == 1
    end

    # py-polars: ::test_error_on_multiple_values, ::test_lossy_casting_error, and a value of another type
    @test_throws PolarsError run(index_of(col("a"), col("a")))
    @test_throws PolarsError run(index_of(col("a"), 2.5))
    @test_throws PolarsError run(index_of(col("a"), "x"))
    @test_throws PolarsError found(index_of(col("i32"), 2^40))
    @test_throws PolarsError found(index_of(col("dec"), dec"2.501"))
end

@testset "arg_true" begin
    df = DataFrame((; a = [1, 2, 2, 3, 3, missing, missing], g = ["p", "p", "p", "q", "q", "q", "q"]))
    # py-polars: functions/test_functions.py::test_arg_where, a null isn't `true`
    @test select(df, (col("a") > 1) |> arg_true)[:a] == [1, 2, 3, 4]
    @test select(df, arg_where(col("a") > 1))[:a] == [1, 2, 3, 4]
    @test agg(group_by(df, "g"; maintain_order = true), arg_true(col("a") > 1))[:a] == [[1, 2], [0, 1]]
    @test isempty(select(head(df, 0), arg_true(col("a") > 1))[:a])
    @test_throws PolarsError select(df, arg_true(col("a")))
end

@testset "peak_min and peak_max" begin
    df = DataFrame((; x = [1, 3, 2, 2, 5, missing, 4, 6, 1], f = [1.0, NaN, 0.5, 2.0, 2.0, 3.0, 1.0, missing, 0.0]))
    run(e) = collect(select(df, alias(e, "r"))[:r])
    # py-polars: operations/test_peak_min_max.py (in series/test_series.py::test_peak_max_peak_min), with
    # nulls, a NaN and a plateau
    @test isequal(run(col("x") |> peak_max), [false, true, false, false, missing, missing, false, true, false])
    @test isequal(run(peak_min(col("x"))), [false, false, false, false, false, missing, missing, false, false])
    @test isequal(run(peak_max(col("f"))), [false, true, false, false, false, true, false, missing, false])
    @test isequal(run(col("f") |> peak_min), [false, false, true, false, false, false, missing, missing, false])
    @test select(head(df, 1), peak_max(col("x")))[:x] == [true]
    @test isempty(select(head(df, 0), peak_max(col("x")))[:x])
    @test_throws PolarsError select(DataFrame((; s = ["a"])), peak_max(col("s")))
end

@testset "repeat_by" begin
    df = DataFrame((; v = ["a", "b", missing, "d"], n = [1, 0, 2, missing], x = [1.5, 2.5, 3.5, 4.5]))
    run(e) = collect(select(df, alias(e, "r"))[:r])

    # py-polars: operations/test_repeat_by.py::test_repeat_by, with a null on either side
    @test isequal(run(repeat_by(col("v"), "n")), [["a"], String[], [missing, missing], missing])
    @test isequal(run(col("x") |> repeat_by(:n)), [[1.5], Float64[], [3.5, 3.5], missing])
    @test isequal(run(repeat_by(col("x"), col("n") + 1)), [[1.5, 1.5], [2.5], [3.5, 3.5, 3.5], missing])
    @test run(col("x") |> repeat_by(2)) == [[1.5, 1.5], [2.5, 2.5], [3.5, 3.5], [4.5, 4.5]]
    @test isempty(select(head(df, 0), repeat_by(col("v"), "n"))[:v])

    @test_throws PolarsError run(repeat_by(col("v"), -1))
    @test_throws PolarsError run(repeat_by(col("x"), col("v")))
    @test_throws ArgumentError repeat_by(col("x"), [1, 2])
end

@testset "hash_values" begin
    df = DataFrame((; a = [1, 2, 2, missing], s = ["x", "y", "y", missing]))
    run(e) = collect(select(df, alias(e, "r"))[:r])

    # The values of py-polars 1.43.2: `pl.col("a").hash()`, `.hash(42)`, and `.hash(10, 20, 30, 40)`, where
    # no two seeds can be swapped unnoticed.
    @test run(col("a") |> hash_values) ==
        [0xc311fe65a45e3a60, 0xb0eb594d6c76ac49, 0xb0eb594d6c76ac49, 0x6a4b2cdc0533e2d6]
    @test run(col("a") |> hash_values(; seed = 42)) ==
        [0x0f39b84131de58aa, 0xd2149f7fa88fd52f, 0xd2149f7fa88fd52f, 0x0eb1997148da75bd]
    @test run(hash_values(col("a"); seed = 10, seed_1 = 20, seed_2 = 30, seed_3 = 40)) ==
        [0x1dd438ac56b8275f, 0x7c44d0f5f7c8b5d1, 0x7c44d0f5f7c8b5d1, 0x1b33d827d3286ef0]
    @test run(hash_values(col("s"); seed = 1, seed_1 = 2, seed_2 = 3, seed_3 = 4)) ==
        [0xcf2cf055c5f91b1d, 0xfb89ad38364685f4, 0xfb89ad38364685f4, 0xc81fac13d1809085]
    # A seed is any UInt64, and the others are `seed` unless given.
    @test run(hash_values(col("a"); seed = 42)) == run(hash_values(col("a"); seed = 42, seed_1 = 42, seed_2 = 42, seed_3 = 42))
    @test run(hash_values(col("a"); seed = typemax(UInt64))) isa Vector{UInt64}
    @test_throws InexactError hash_values(col("a"); seed = -1)
    # `Base.hash` of an expression stays what it is.
    @test hash(col("a")) isa UInt
end
