# `Enum` columns, ported from py-polars' datatypes/test_enum.py.

@enum _Size small medium large
@enum _Fruit apple = 3 banana = 1

_enum(values, categories; strict = true) = select(DataFrame((; x = values)), cast_enum(col("x"), categories; strict))

@testset "cast_enum" begin
    # py-polars: ::test_casting_to_an_enum_from_utf
    df = _enum(["a", "b", missing, "b"], ["a", "b"])
    @test isequal(collect(df["x"]), ["a", "b", missing, "b"])
    @test names(select(df, Selectors.categorical())) == [] && names(select(df, Selectors.string())) == []
    @test Categoricals.categories(df["x"]) == ["a", "b"]

    # py-polars: ::test_enum_non_existent, ::test_enum_non_existent_non_strict
    @test_throws PolarsError _enum([missing, "a", "b", "c"], ["a", "b"])
    @test isequal(collect(_enum([missing, "a", "b", "c"], ["a", "b"]; strict = false)["x"]), [missing, "a", "b", missing])

    # py-polars: ::test_enum_categories_unique, ::test_enum_init_empty
    @test_throws PolarsError cast_enum(col("x"), ["a", "a", "b"])
    @test isequal(collect(_enum(Union{Missing, String}[missing], String[])["x"]), [missing])
    @test_throws PolarsError _enum(["a"], String[])

    # py-polars: ::test_enum_init_from_python
    @test collect(_enum(["large", "small"], _Size)["x"]) == ["large", "small"]
    @test_throws PolarsError _enum(["huge"], _Size)
    # in the order of Julia, which isn't the one of the declaration here
    @test banana < apple && collect(sort(_enum(["apple", "banana"], _Fruit), "x")["x"]) == ["banana", "apple"]
    @test collect(select(DataFrame((; x = ["b", "a"])), col("x") |> cast_enum(["b", "a"]) |> sort)["x"]) == ["b", "a"]
    @test_throws MethodError cast_enum(col("x"), "a")
end

@testset "cast_enum of other types" begin
    # py-polars: ::test_casting_to_an_enum_from_categorical, ::test_casting_to_an_enum_from_categorical_nonstrict
    cats = select(DataFrame((; x = [missing, "a", "b", "c"])), cast_categorical(col("x")))
    @test isequal(collect(select(cats, cast_enum(col("x"), ["a", "b", "c"]))["x"]), [missing, "a", "b", "c"])
    @test isequal(collect(select(cats, cast_enum(col("x"), ["a", "b"]; strict = false))["x"]), [missing, "a", "b", missing])
    @test_throws PolarsError select(cats, cast_enum(col("x"), ["a", "b"]))
    # py-polars: ::test_casting_to_an_enum_from_enum_nonstrict
    df = _enum([missing, "a", "b", "c"], ["a", "b", "c"])
    @test isequal(collect(select(df, cast_enum(col("x"), ["b", "a"]; strict = false))["x"]), [missing, "a", "b", missing])
    # py-polars: ::test_casting_to_an_enum_from_integer, ::test_casting_to_an_enum_oob_from_integer
    numbers = DataFrame((; x = UInt32[1, 0, 2]))
    @test values_of(numbers, col("x") |> Categoricals.to(["a", "b", "c"])) == ["b", "a", "c"]
    @test_throws PolarsError select(numbers, col("x") |> Categoricals.to(["a", "b"]))
    @test isequal(values_of(numbers, col("x") |> Categoricals.to(["a", "b"]; strict = false)), ["b", "a", missing])
    @test_throws "use `Categoricals.to([...])`" _enum(UInt32[1, 0, 2], ["a", "b", "c"])
    # py-polars: ::test_casting_from_an_enum_to_global
    @test isequal(collect(select(df, cast(col("x"), String))["x"]), [missing, "a", "b", "c"])
    @test isequal(collect(select(df, to_physical(col("x")))["x"]), [missing, 0, 1, 2])
end

@testset "the order of an Enum" begin
    levels = ["LOW", "MEDIUM", "HIGH"]
    df = _enum(["HIGH", "MEDIUM", missing, "LOW"], levels)
    @test isequal(collect(sort(df, "x")["x"]), [missing, "LOW", "MEDIUM", "HIGH"])
    @test collect(select(df, max(col("x")))["x"]) == ["HIGH"] && collect(select(df, min(col("x")))["x"]) == ["LOW"]
    # py-polars: ::test_compare_enum_str_single
    df = _enum([missing, "HIGH", "MEDIUM", "LOW"], levels)
    for (op, expected) in (
            (<=, [missing, false, true, true]), (<, [missing, false, false, true]), (>=, [missing, true, true, false]),
            (>, [missing, true, false, false]), (==, [missing, false, true, false]), (!=, [missing, true, false, true]),
            (ne_missing, [true, true, false, true]), (eq_missing, [false, false, true, false]),
        )
        @test isequal(collect(select(df, op(col("x"), "MEDIUM"))["x"]), expected)
    end
    # py-polars: ::test_compare_enum_str_single_raise
    for op in (<=, <, >=, >)
        @test_throws PolarsError select(df, op(col("x"), "NOTEXIST"))
    end
    # py-polars: ::test_equality_enum
    abc = ["a", "b", "c"]
    df = select(DataFrame((; a = [missing, "a", "b", "c"], b = [missing, "c", "b", "c"])), cast_enum(col("a"), abc), cast_enum(col("b"), abc))
    for (op, expected) in (
            (<=, [missing, true, true, true]), (<, [missing, true, false, false]), (>=, [missing, false, true, true]),
            (==, [missing, false, true, true]), (ne_missing, [false, true, false, false]),
        )
        @test isequal(collect(select(df, op(col("a"), col("b")))["a"]), expected)
        @test isequal(collect(select(df, op(col("a"), cast(col("b"), String)))["a"]), expected)
    end
    # py-polars: ::test_different_enum_comparison_order
    df = select(DataFrame((; a = ["c", "a"], b = ["F", "G"])), cast_enum(col("a"), abc), cast_enum(col("b"), ["F", "G", "E"]))
    for op in (>, >=, <, <=)
        @test_throws PolarsError filter(df, op(col("a"), col("b")))
    end
end

@testset "Enum columns in files and nested columns" begin
    levels = ["foo", "bar", "ham"]
    df = _enum(["foo", "bar", missing], levels)
    # py-polars: ::test_roundtrip_enum_parquet
    for (write, read) in ((write_parquet, read_parquet), (write_ipc, read_ipc))
        path = tempname()
        write(path, df)
        # still in the order of the categories
        @test isequal(collect(sort(read(path), "x")["x"]), [missing, "foo", "bar"])
    end
    # py-polars: ::test_nested_enum_agg_sort_18026
    df = select(DataFrame((; a = [1, 1, 2, 2], b = ["Y", "Z", "Z", "Y"])), "a", cast_enum(col("b"), ["Z", "Y"]))
    df = with_columns(df, c = as_struct("b", "a"))
    out = sort(agg(group_by(df, "a"), col("c")), "a")
    @test [[row.b for row in rows] for rows in out["c"]] == [["Y", "Z"], ["Z", "Y"]]
    # py-polars: ::test_enum_struct_slice_25821
    df = select(DataFrame((; i = [1])), x = concat_list(as_struct(alias(cast_enum(lit("a"), ["a", "b", "c"]), "y"))))
    @test select(df, Lists.head(col("x"), 1))["x"][1][1].y == "a"
    # the names of the categories are cut at bytes, not at characters
    @test collect(_enum(["é", "ß"], ["ß", "é"])["x"]) == ["é", "ß"]
end
