# Expansion of one expression into several columns: regexes, wildcards, dtype selectors, struct fields.

expanded_names(df, exprs...) = names(select(df, exprs...))
column_pairs(df) = [n => collect(df[n]) for n in names(df)]
# py-polars: operations/test_expansion.py::test_struct_name_resolving_15430,
# ::test_struct_field_expand, ::test_struct_field_expand_star, ::test_struct_unnest,
# ::test_struct_field_expand_rewrite, ::test_struct_field_expansion_16410, ::test_field_and_column_expansion,
# ::test_struct_field_exclude_and_wildcard_expansion
@testset "struct field expansion" begin
    q = lazy(DataFrame((; a = [(; b = "c")])))
    # field_by_index counts from 0
    for field in (Structs.field_by_name(col("a"), "b"), Structs.field_by_index(col("a"), 0))
        r = collect(drop(with_columns(q, field), "a"))
        @test names(r) == ["b"] && collect(r[:b]) == ["c"]
    end

    base = DataFrame((; aaa = [1, 2], bbb = ["ab", "cd"], ccc = [true, missing], ddd = [[1, 2], [3]]))
    s = select(base, alias(as_struct(col("aaa"), col("bbb"), col("ccc"), col("ddd")), "struct_col"))
    field(name) = Structs.field_by_name(col("struct_col"), name)
    for exprs in ((field("aaa"), field("ccc")), (field("^aa.+|cc.+\$"),))
        r = select(s, exprs...)
        @test names(r) == ["aaa", "ccc"]
        @test collect(r[:aaa]) == [1, 2]
        @test isequal(collect(r[:ccc]), [true, missing])
    end
    # `struct.unnest()` is `field_by_name(_, "*")` or the frame's `unnest`
    for r in (select(s, field("*")), unnest(s, ["struct_col"]))
        @test names(r) == ["aaa", "bbb", "ccc", "ddd"]
        @test collect(r[:aaa]) == [1, 2]
        @test collect(r[:bbb]) == ["ab", "cd"]
        @test isequal(collect(r[:ccc]), [true, missing])
        @test collect(r[:ddd]) == [[1, 2], [3]]
    end

    r = select(
        DataFrame((; A = [1], B = [2])),
        prefix(Structs.field_by_name(as_struct(col("A"), col("B")), "*"), "foo_"),
    )
    @test column_pairs(r) == ["foo_A" => [1], "foo_B" => [2]]

    coords = lazy(DataFrame((; coords = [(x = 4, y = 4)])))
    root = alias(sqrt(Structs.field_by_name(col("coords"), "x")), "x")
    r = collect(with_columns(coords, Structs.field_by_name(Structs.with_fields(col("coords"), root), "*")))
    @test names(r) == ["coords", "x", "y"]
    @test collect(r[:coords]) == [(x = 4, y = 4)]
    @test collect(r[:x]) == [2.0] && collect(r[:y]) == [4]

    ab = DataFrame((; a = [(x = 1, y = 2)], b = [(i = 3, j = 4)]))
    for columns in (col("a", "b"), Selectors.as_expr(exclude("foo")), Selectors.as_expr(Selectors.all()))
        r = select(ab, Structs.field_by_name(columns, "*"))
        @test column_pairs(r) == ["x" => [1], "y" => [2], "i" => [3], "j" => [4]]
    end
end

# py-polars: functions/test_wildcard_expansion.py::test_all_horizontal_expansion, ::test_any_horizontal_expansion,
# ::test_coalesce_expansion, ::test_concat_list_expansion, ::test_concat_str_expansion,
# ::test_max_horizontal_expansion, ::test_mean_horizontal_expansion, ::test_min_horizontal_expansion,
# ::test_sum_horizontal_expansion
@testset "wildcard expansion into horizontal functions" begin
    wildcard = Selectors.as_expr(Selectors.all())
    z(df, expr) = select(df, alias(expr, "z"))[:z]

    flags = DataFrame((; x = [true], y = [false]))
    xy = DataFrame((; x = [1], y = [2]))
    null_one = select(DataFrame((; y = [1])), alias(cast(lit(missing), Int64), "x"), col("y"))
    words = DataFrame((; x = ["polar"], y = ["bear"]))
    lists = DataFrame((; x = [[1]], y = [[2]]))
    for (df, f, expected, T) in [
            (flags, all_horizontal, false, Bool), (flags, any_horizontal, true, Bool),
            (null_one, coalesce, 1, Int64), (xy, max_horizontal, 2, Int64),
            (xy, mean_horizontal, 1.5, Float64), (xy, min_horizontal, 1, Int64),
            (xy, sum_horizontal, 3, Int64),
        ]
        out = z(df, f(wildcard))
        @test collect(out) == [expected] && nonmissingtype(eltype(out)) == T
    end
    @test collect(z(lists, concat_list(wildcard))) == [[1, 2]]
    @test collect(z(words, concat_str(wildcard; separator = " "))) == ["polar bear"]
end

# py-polars: functions/test_col.py::test_col_select, ::test_col_series_selection
@testset "col by name, regex, list of names and dtype" begin
    df = DataFrame((; ham = [1, 2, 3], hamburger = [11, 22, 33], foo = [3, 2, 1], bar = ["a", "b", "c"]))
    @test expanded_names(df, col("foo")) == ["foo"]
    @test expanded_names(df, col("*")) == ["ham", "hamburger", "foo", "bar"]
    @test expanded_names(df, col("^ham.*\$")) == ["ham", "hamburger"]
    @test expanded_names(df, exclude("ham")) == ["hamburger", "foo", "bar"]
    @test expanded_names(df, col(["hamburger", "foo"])) == ["hamburger", "foo"]
    @test expanded_names(df, col("hamburger", "foo")) == ["hamburger", "foo"]
    picked = DataFrame((; s = ["ham", "foo"]))[:s]
    @test expanded_names(df, col(picked)) == ["ham", "foo"]
    # py-polars' `col(dtype)` is a selector here
    @test expanded_names(df, Selectors.string()) == ["bar"]
    @test expanded_names(df, Selectors.numeric()) == ["ham", "hamburger", "foo"]
    @test expanded_names(df, Selectors.by_dtype(Int64, Float64)) == ["ham", "hamburger", "foo"]

    lf = lazy(DataFrame((; a = [1], b = [1], c = [1])))
    bc = DataFrame((; s = ["b", "c"]))[:s]
    @test collect_schema(select(lf, col(bc))).names == (:b, :c)
end

# py-polars: functions/test_nth.py::test_nth, ::test_nth_duplicate
@testset "nth: parametrized cases (1-based) and duplicates" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6]))
    for (exprs, expected) in [
            ((nth(1),), ["a"]), ((nth(-1),), ["c"]), ((nth(3), nth(2)), ["c", "b"]),
            ((nth(3), nth(-2), nth(1)), ["c", "b", "a"]),
            ((Selectors.by_index(3, -2, 1),), ["c", "b", "a"]),
        ]
        r = select(df, exprs...)
        @test names(r) == expected
        @test all(collect(r[n]) == collect(df[n]) for n in expected)
    end
    one = DataFrame((; a = [1, 2]))
    @test_throws PolarsError select(one, nth(1), nth(1))
    @test_throws PolarsError select(one, Selectors.by_index(1, 1))
end
