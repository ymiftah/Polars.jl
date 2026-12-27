@testset "replace" begin
    df = DataFrame((; x = ["a", "b", "c", "d"]))

    r = select(df, alias(Base.replace(col("x"), lit("a"), lit("A")), "r"))
    @test r[:r] == ["A", "b", "c", "d"]

    # values not found in `old` are left unchanged
    r2 = select(df, alias(Base.replace(col("x"), lit("z"), lit("Z")), "r"))
    @test r2[:r] == df[:x]

    # multi-value mapping via lit(::Vector) (see test/expr/lit_vector.jl)
    r3 = select(df, alias(Base.replace(col("x"), lit(["a", "c"]), lit(["A", "C"])), "r"))
    @test r3[:r] == ["A", "b", "C", "d"]
end

@testset "replace: many-to-one mapping, and mismatched-length raises (py-polars test_replace_old_new_many_to_one / test_replace_old_new_mismatched_lengths)" begin
    df = DataFrame((; x = [1, 2, 2, 3]))
    r = select(df, alias(Base.replace(col("x"), implode(lit([2, 3])), lit(9)), "r"))
    @test r[:r] == [1, 9, 9, 9]

    df2 = DataFrame((; x = [1, 2, 2, 3, 4]))
    @test_throws PolarsError select(df2, alias(Base.replace(col("x"), implode(lit([2, 3, 4])), implode(lit([8, 9]))), "r"))
end

@testset "replace_strict" begin
    df = DataFrame((; x = ["a", "b", "c", "d"]))

    # without a default, an incomplete mapping errors (matches upstream polars semantics)
    @test_throws PolarsError select(df, replace_strict(col("x"), lit("a"), lit("A")))

    # unmapped values fall back to `default`
    r = select(df, alias(replace_strict(col("x"), lit("a"), lit("A"); default = lit("?")), "r"))
    @test r[:r] == ["A", "?", "?", "?"]
end

@testset "replace_strict: null as a mapping key (py-polars test_replace_strict_mapping_null_*)" begin
    df = DataFrame((; a = Union{Missing, Int}[1, 2, 2, missing, missing]))

    # null not specified in the mapping -> passes through as null, not an error
    r_unspecified = select(df, alias(replace_strict(col("a"), implode(lit([1, 2])), implode(lit([10, 20]))), "r"))
    @test isequal(collect(r_unspecified[:r]), [10, 20, 20, missing, missing])

    # null specified as a mapping key -> mapped like any other value
    r_specified = select(
        df, alias(replace_strict(col("a"), implode(lit([1, 2, missing])), implode(lit([10, 20, 0]))), "r"),
    )
    @test collect(r_specified[:r]) == [10, 20, 20, 0, 0]

    # incomplete mapping + a null present in the input -> raises cleanly (Step 5)
    @test_throws PolarsError select(df, alias(replace_strict(col("a"), implode(lit([1])), implode(lit([10]))), "r"))
end

@testset "coalesce edge cases" begin
    # All-null row: coalesce should return null
    df_null = DataFrame(
        (;
            a = Union{Int64, Missing}[missing, 2, 3],
            b = Union{Int64, Missing}[missing, missing, 30],
            c = Union{Int64, Missing}[missing, missing, missing],
        )
    )
    r_null = select(df_null, alias(Base.coalesce(col("a"), col("b"), col("c")), "result"))
    @test ismissing(r_null[:result][1])  # all three missing
    @test r_null[:result][2] == 2        # a[2] non-missing, picked first
    @test r_null[:result][3] == 3        # a[3] non-missing, picked before b[3]=30

    # More than 3 arguments
    df_many = DataFrame(
        (;
            a = Union{Int64, Missing}[missing, missing, 3],
            b = Union{Int64, Missing}[missing, 2, missing],
            c = Union{Int64, Missing}[1, missing, missing],
        )
    )
    r_many = select(df_many, alias(Base.coalesce(col("a"), col("b"), col("c")), "result"))
    @test r_many[:result] == [1, 2, 3]

    # Single argument (coalesce of single col is identity for non-null, null for null)
    df_single = DataFrame((; x = Union{Int64, Missing}[1, missing, 3]))
    r_single = select(df_single, alias(Base.coalesce(col("x")), "result"))
    @test isequal(r_single[:result], df_single[:x])
end

# py-polars takes a `dict` or a list for `old`/`new`; here they are vectors. `return_dtype` is a
# `cast` of the result, and `Enum` doesn't exist.

# py-polars: operations/test_replace.py::test_replace_str_to_str, ::test_replace_cat_to_cat
# py-polars: operations/test_replace.py::test_replace_str_to_str_replace_all
@testset "replace: strings and categoricals" begin
    old = ["CA", "DE", "FR", missing]
    new = ["Canada", "Germany", "France", "Not specified"]
    df = DataFrame((; c = ["FR", missing, "ES", "DE"]))
    expected = ["France", "Not specified", "ES", "Germany"]
    @test collect(select(df, replace(col("c"), lit(old), lit(new)))[:c]) == expected

    cats = select(df, cast_categorical(col("c")))
    r = select(cats, replace(col("c"), cast_categorical(lit(old)), cast_categorical(lit(new))))
    @test collect(select(r, Polars.Selectors.categorical())[:c]) == expected

    text = DataFrame((; text = ["abc"]))
    r = select(text, Strings.replace_all(replace(col("text"), lit(["abc"]), lit(["123"])), "1", "-"))
    @test collect(r[:text]) == ["-23"]
end

# py-polars: operations/test_replace.py::test_replace_invalid_old_dtype, ::test_replace_int_to_int
# py-polars: operations/test_replace.py::test_replace_int_to_int_keep_dtype, ::test_replace_int_to_str
# py-polars: operations/test_replace.py::test_replace_int_to_str_with_null, ::test_replace_empty_mapping
# py-polars: operations/test_replace.py::test_replace_int_to_int1, ::test_replace_int_to_int4
@testset "replace: integer columns keep their dtype" begin
    @test_throws PolarsError collect(
        select(lazy(DataFrame((; a = [1, 2, 3]))), replace(col("a"), lit(["a", "b"]), lit([10, 20])))
    )

    df = with_columns(DataFrame((; int = [missing, 1, missing, 3])), cast(col("int"), Int16))
    for new in ([5, 7], Int16[5, 7])
        r = select(df, replace(col("int"), lit([1, 3]), lit(new)))
        @test isequal(collect(r[:int]), [missing, 5, missing, 7])
        @test eltype(r[:int]) == Union{Missing, Int16}
    end
    @test_throws PolarsError select(df, replace(col("int"), lit([1, 3]), lit(["b", "d"])))
    @test_throws PolarsError select(
        df, replace(col("int"), lit([1, 3, missing]), lit(["b", "d", "e"]))
    )
    for empty in (Int[], Missing[])
        r = select(df, replace(col("int"), lit(empty), lit(empty)))
        @test isequal(collect(r[:int]), [missing, 1, missing, 3])
        @test eltype(r[:int]) == Union{Missing, Int16}
    end

    s = DataFrame((; s = [-1, 22, missing, 44, -5]))
    r = select(s, replace(col("s"), lit([1, 2, 3, 4, 5]), lit([11, 22, 33, 44, 55])))
    @test isequal(collect(r[:s]), [-1, 22, missing, 44, -5])
    @test eltype(r[:s]) == Union{Missing, Int64}
end

# py-polars: operations/test_replace.py::test_replace_mapping_different_dtype_str_int
# py-polars: operations/test_replace.py::test_replace_mapping_different_dtype_map_none
# py-polars: operations/test_replace.py::test_replace_mapping_different_dtype_str_float
# py-polars: operations/test_replace.py::test_replace_str_to_int2
# py-polars: operations/test_replace.py::test_replace_str_to_bool_without_default
@testset "replace: old/new of another dtype are cast to the column's" begin
    df = DataFrame((; int = [missing, "1", missing, "3"]))
    r = select(df, replace(col("int"), lit([1, 3]), lit(["b", "d"])))
    @test isequal(collect(r[:int]), [missing, "b", missing, "d"])
    r = select(df, replace(col("int"), lit([1, 3, missing]), lit(["b", "d", "e"])))
    @test collect(r[:int]) == ["e", "b", "e", "d"]
    r = select(df, replace(col("int"), lit([1.0, 3.0]), lit(["b", "d"])))
    @test isequal(collect(r[:int]), [missing, "1", missing, "3"])

    r = select(DataFrame((; s = ["a", "b"])), replace(col("s"), lit(["a", "b"]), lit([1, 2])))
    @test collect(r[:s]) == ["1", "2"]
    b = DataFrame((; s = ["True", "False", "False", missing]))
    r = select(b, replace(col("s"), lit(["True", "False"]), lit([true, false])))
    @test isequal(collect(r[:s]), ["true", "false", "false", missing])
end

# py-polars: operations/test_replace.py::test_replace_old_new, ::test_replace_old_new_many_to_one
# py-polars: operations/test_replace.py::test_replace_old_new_mismatched_lengths
# py-polars: operations/test_replace.py::test_replace_fast_path_one_to_one
# py-polars: operations/test_replace.py::test_replace_fast_path_one_null_to_one
# py-polars: operations/test_replace.py::test_replace_fast_path_many_with_null_to_one
# py-polars: operations/test_replace.py::test_replace_fast_path_many_to_one
# py-polars: operations/test_replace.py::test_replace_duplicates_old, ::test_replace_duplicates_new
@testset "replace: one value, many to one, duplicates" begin
    run(values, old, new) = collect(collect(select(lazy(DataFrame((; a = values))), replace(col("a"), old, new)))[:a])
    @test run([1, 2, 2, 3], 2, 9) == [1, 9, 9, 3]
    @test run([1, 2, 2, 3], [2, 3], 9) == [1, 9, 9, 9]
    @test run([1, 2, 2, 3], 2, 100) == [1, 100, 100, 3]
    @test run([1, 2, 2, 3], [2, 3], 100) == [1, 100, 100, 100]
    @test run([1, missing], missing, 100) == [1, 100]
    @test run([1, 2, missing], [1, missing], 100) == [100, 2, 100]
    @test_throws PolarsError run([1, 2, 2, 3, 4], [2, 3, 4], [8, 9])
    for new in (100, [100, 200], [100, 100])
        @test_throws PolarsError run([1, 2, 3, 2, 3], [2, 2], new)
    end
    @test run([1, 2, 3, 2, 3], [1, 2], [100, 100]) == [100, 100, 3, 100, 3]
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_incomplete_mapping
# py-polars: operations/test_replace_strict.py::test_replace_strict_incomplete_mapping_null_raises
# py-polars: operations/test_replace_strict.py::test_replace_strict_mapping_null_not_specified
# py-polars: operations/test_replace_strict.py::test_replace_strict_mapping_null_specified
# py-polars: operations/test_replace_strict.py::test_replace_strict_mapping_null_replace_by_null
# py-polars: operations/test_replace_strict.py::test_replace_strict_mapping_null_with_default
# py-polars: operations/test_replace_strict.py::test_replace_strict_empty
@testset "replace_strict: nulls and empty mappings" begin
    run(values, args...; kw...) = collect(
        collect(select(lazy(DataFrame((; a = values))), replace_strict(col("a"), args...; kw...)))[:a]
    )
    @test_throws PolarsError run([1, 2, 2, 3], [2, 3], [200, 300])
    a = [1, 2, 2, missing, missing]
    @test_throws PolarsError run(a, 1, 10)
    @test isequal(run(a, [1, 2], [10, 20]), [10, 20, 20, missing, missing])
    @test run(a, [1, 2, missing], [10, 20, 0]) == [10, 20, 20, 0, 0]
    @test isequal(run([1, 2, 2, missing], [1, 2, missing], [10, missing, 0]), [10, missing, missing, 0])
    @test run(a, 1, 10; default = 0) == [10, 0, 0, 0, 0]
    for empty in (Int[], lit(Missing[]))
        r = run([missing, missing], empty, empty)
        @test eltype(r) == Missing
        @test length(r) == 2
    end
end

# `lit(100)` is an Int64 where py-polars' is an Int32 here (src/expr/expr.jl, comment above
# `convert(Expr, ::Int64)`).
# py-polars: operations/test_replace_strict.py::test_replace_strict_fast_path_many_to_one_default
# py-polars: operations/test_replace_strict.py::test_replace_strict_fast_path_many_to_one_null
@testset "replace_strict: many to one with a default" begin
    lf = lazy(DataFrame((; a = [1, 2, 2, 3])))
    r = collect(select(lf, replace_strict(col("a"), [2, 3], 100; default = -1)))
    @test collect(r[:a]) == [-1, 100, 100, 100]
    @test eltype(r[:a]) == Int64
    r = collect(select(lf, replace_strict(col("a"), [2, 3], missing; default = -1)))
    @test isequal(collect(r[:a]), [-1, missing, missing, missing])
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_str_default_self
# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_str_default_null
# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_str_default_other
# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_cat
# py-polars: operations/test_replace_strict.py::test_replace_strict_unique_22134
@testset "replace_strict: strings with a default" begin
    old = ["CA", "DE", "FR", missing]
    new = ["Canada", "Germany", "France", "Not specified"]
    df = DataFrame((; c = ["FR", missing, "ES", "DE"]))
    run(df, default) = collect(select(df, replace_strict(col("c"), old, new; default))[:c])
    @test run(df, col("c")) == ["France", "Not specified", "ES", "Germany"]
    @test isequal(run(df, missing), ["France", "Not specified", missing, "Germany"])
    @test run(with_row_index(df), col("index")) == ["France", "Not specified", "2", "Germany"]

    s = DataFrame((; s = ["a", "b", "c"]))
    r = select(s, cast_categorical(replace_strict(col("s"), ["a", "b"], ["c", "d"]; default = missing)))
    @test isequal(collect(select(r, Polars.Selectors.categorical())[:s]), ["c", "d", missing])

    lf = lazy(DataFrame((; m = ["Jelly", "Soap", "Jelly"])))
    lf = with_columns(
        lf, replace_strict(col("m"), ["Jelly", "Soap"], ["Jelly", "Soap"]; default = missing)
    )
    @test sort(collect(collect(unique(select(lf, "m")))[:m])) == ["Jelly", "Soap"]
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int_null
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int_null_default_null
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int_null_return_dtype
# py-polars: operations/test_replace_strict.py::test_replace_strict_empty_mapping_default
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int_df
# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_int_fill_null
@testset "replace_strict: result dtype" begin
    df = with_columns(DataFrame((; int = [missing, 1, missing, 3])), cast(col("int"), Int16))
    r = select(df, replace_strict(col("int"), 3, missing; default = cast(lit(6), Int16)))
    @test isequal(collect(r[:int]), [6, 6, 6, missing])
    @test eltype(r[:int]) == Union{Missing, Int16}
    lf = select(lazy(df), replace_strict(col("int"), 3, missing; default = missing))
    @test collect_schema(lf).types == (Missing,)
    @test isequal(collect(collect(lf)[:int]), fill(missing, 4))
    r = select(df, cast(replace_strict(col("int"), 3, missing; default = 6), Int32))
    @test isequal(collect(r[:int]), [6, 6, 6, missing])
    @test eltype(r[:int]) == Union{Missing, Int32}
    for empty in (Int[], Missing[])
        r = select(df, replace_strict(col("int"), empty, empty; default = lit("A")))
        @test collect(r[:int]) == fill("A", 4)
    end

    u = with_columns(lazy(DataFrame((; a = [1, 2, 3]))), cast(col("a"), UInt8))
    r = collect(select(u, replace_strict(col("a"), [1, 2], UInt8[11, 22]; default = cast(lit(99), UInt8))))
    @test collect(r[:a]) == [11, 22, 99]
    @test eltype(r[:a]) == UInt8

    s = lazy(DataFrame((; a = ["one", "two"])))
    e = fill_null(cast(replace_strict(col("a"), "one", 1; default = missing), UInt32), 999)
    r = collect(select(s, e))
    @test collect(r[:a]) == [1, 999]
    @test eltype(r[:a]) == UInt32
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_mix
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int2
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int3
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int4_return_dtype
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_int5_return_dtype
# py-polars: operations/test_replace_strict.py::test_replace_strict_bool_to_int
# py-polars: operations/test_replace_strict.py::test_replace_strict_bool_to_str
# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_bool
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_str
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_str2
# py-polars: operations/test_replace_strict.py::test_replace_strict_int_to_str_with_default
# py-polars: operations/test_replace_strict.py::test_replace_strict_str_to_int
@testset "replace_strict: between dtypes" begin
    mix = DataFrame((; f = [1.0, missing], bi = [true, false], bs = [true, false]))
    r = with_columns(
        mix, replace_strict(col("f"), [1.0], [true]),
        replace_strict(col("bi"), [true, false], [1, 0]),
        replace_strict(col("bs"), [true, false], ["1", "0"]),
    )
    @test isequal(collect(r[:f]), [true, missing])
    @test eltype(r[:f]) == Union{Missing, Bool}
    @test collect(r[:bi]) == [1, 0]
    @test eltype(r[:bi]) == Int64
    @test collect(r[:bs]) == ["1", "0"]

    run(values, args...; kw...) =
        collect(select(DataFrame((; s = values)), replace_strict(col("s"), args...; kw...))[:s])
    old, new = [1, 2, 3, 4, 5], [11, 22, 33, 44, 55]
    values = [1, 22, missing, 44, -5]
    @test isequal(run(values, old, new; default = missing), [11, missing, missing, missing, missing])
    int16(v) = with_columns(DataFrame((; s = v)), cast(col("s"), Int16))
    r = select(int16(values), replace_strict(col("s"), old, new; default = 9))
    @test collect(r[:s]) == [11, 9, 9, 9, 9]
    @test eltype(r[:s]) == Int64
    r = select(int16([-1, 22, missing, 44, -5]), cast(replace_strict(col("s"), old, new; default = col("s")), Float32))
    @test isequal(collect(r[:s]), [-1.0, 22.0, missing, 44.0, -5.0])
    @test eltype(r[:s]) == Union{Missing, Float32}
    r = select(int16(values), cast(replace_strict(col("s"), old, new; default = 9), Float32))
    @test collect(r[:s]) == [11, 9, 9, 9, 9]
    @test eltype(r[:s]) == Float32

    bools = [true, false, false, missing]
    @test isequal(run(bools, [true, false], [1, 0]), [1, 0, 0, missing])
    @test isequal(run(bools, [true, false], ["1", "0"]), ["1", "0", "0", missing])
    @test isequal(run(["True", "False", "False", missing], ["True", "False"], [true, false]), bools)
    @test run(["a", "b"], ["a", "b"], [1, 2]) == [1, 2]

    names = ["one", "two", "three", "four", "five"]
    @test_throws PolarsError run([-1, 2, missing, 4, -5], old, names)
    @test isequal(run([-1, 2, missing, 4, -5], old, names; default = missing), [missing, "two", missing, "four", missing])
    @test isequal(run([1, 2, missing, 4, 5], old, names), ["one", "two", missing, "four", "five"])
    @test run([1, 2, missing, 4, 5], old, names; default = "?") == ["one", "two", "?", "four", "five"]
end

# py-polars: operations/test_replace_strict.py::test_replace_strict_cat_str
# py-polars: operations/test_replace_strict.py::test_replace_strict_cat_cat
@testset "replace_strict: categorical column" begin
    df = select(DataFrame((; s = ["a", "b"])), cast_categorical(col("s")))
    for (old, new, expected) in (
            ("a", "c", ["c", missing]),
            (["a", "b"], ["c", "d"], ["c", "d"]),
            (cast_categorical(lit("a")), "c", ["c", missing]),
            (cast_categorical(lit(["a", "b"])), ["c", "d"], ["c", "d"]),
        )
        r = select(df, replace_strict(col("s"), old, new; default = missing))
        @test isequal(collect(r[:s]), expected)
        r = select(df, replace_strict(col("s"), old, new; default = "OTHER"))
        @test collect(r[:s]) == coalesce.(expected, "OTHER")
    end
    for (old, new, expected) in (
            ("a", cast_categorical(lit("c")), ["c", missing]),
            (["a", "b"], cast_categorical(lit(["c", "d"])), ["c", "d"]),
        )
        for (default, want) in ((missing, expected), (cast_categorical(lit("OTHER")), coalesce.(expected, "OTHER")))
            r = select(df, replace_strict(col("s"), old, new; default))
            @test isequal(collect(select(r, Polars.Selectors.categorical())[:s]), want)
        end
    end
end

# A plain vector of vectors is not wrapped in a list by itself: `implode` does that.
# py-polars: operations/test_replace_strict.py::test_replace_strict_nested_mapping_22554
# py-polars: operations/test_replace_strict.py::test_replace_strict_incompatible_types_26329
@testset "replace_strict: nested values" begin
    df = DataFrame((; a = [1, 2, 3]))
    r = select(df, replace_strict(col("a"), implode(lit([1, 2, 3])), implode(lit([[42], [13], [37]]))))
    @test collect(r[:a]) == [[42], [13], [37]]
    x = DataFrame((; x = [(x = [missing],)]))
    @test_throws PolarsError with_columns(x, replace_strict(col("x"), "a", 1))
end
