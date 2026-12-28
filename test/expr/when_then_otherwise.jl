@testset "native chained when(pairs...; otherwise)" begin
    # the direct equivalent of py-polars' when(c1).then(v1).when(c2).then(v2)....otherwise(...)
    df = DataFrame((; x = [1, 2, 3, 4, 5]))

    r = select(
        df, alias(
            when(col("x") == 1 => "one", col("x") == 2 => "two", col("x") == 3 => "three"; otherwise = "other"),
            "label"
        )
    )
    @test r[:label] == ["one", "two", "three", "other", "other"]

    # zero pairs degenerates to `otherwise` unchanged (a sibling column keeps this from being a
    # bare unbroadcast literal select -- see the "lit" testset in literals_cast.jl)
    r_empty = select(df, col("x"), alias(when(; otherwise = "always"), "label"))
    @test r_empty[:label] == fill("always", 5)
end

# A `when` without `.otherwise` is `missing` as the third argument or as `otherwise`, and py-polars'
# `when(a).then(x).when(b)...` is `when(a => x, b => y; otherwise)`.

# py-polars: functions/test_when_then.py::test_when_then, ::test_when_then_chained
# py-polars: functions/test_when_then.py::test_when_then_implicit_none
@testset "when: missing otherwise and chains" begin
    df = DataFrame((; a = [1, 2, 3, 4, 5]))
    r = select(
        df, alias(when(col("a") < 3, lit("x"), lit("y")), "a"),
        alias(when(col("a") < 3, lit("x"), missing), "b"),
    )
    @test collect(r[:a]) == ["x", "x", "y", "y", "y"]
    @test isequal(collect(r[:b]), ["x", "x", missing, missing, missing])
    pairs = (col("a") < 3 => lit("x"), col("a") > 4 => lit("z"))
    r = select(df, alias(when(pairs...; otherwise = lit("y")), "a"), alias(when(pairs...; otherwise = missing), "b"))
    @test collect(r[:a]) == ["x", "x", "y", "y", "z"]
    @test isequal(collect(r[:b]), ["x", "x", missing, missing, "z"])
end

# py-polars: functions/test_when_then.py::test_type_coercion_when_then_otherwise_2806, ::test_when_then_supertype_15975
# py-polars: functions/test_when_then.py::test_when_then_supertype_15975_comment
@testset "when: supertype of the branches" begin
    f = DataFrame((; a = Float32[1, 2, 3]))
    # `0.0` is a Float64 here, where py-polars' untyped float keeps the column a Float32.
    @test_broken eltype(select(f, when(col("a") > 2.0, col("a"), 0.0))[:a]) == Float32
end
