@testset "Structs.field_by_index, curried" begin
    df = DataFrame((; s = [(a = 1, b = "x"), (a = 2, b = "y"), (a = 3, b = "z")]))
    r = read_parquet(write_temp_parquet(df))

    # Fix2 curried forms compose via |>
    fa2 = select(r, col("s") |> Structs.field_by_index(0))
    @test fa2[:a] == [1, 2, 3]
end

@testset "Structs: fields by index and rename_fields" begin
    # Struct with multiple fields
    df = DataFrame((; s = [(x = 10, y = 20, z = 30), (x = 11, y = 21, z = 31)]))
    r = read_parquet(write_temp_parquet(df))

    # Access each field by index
    fx = select(r, Structs.field_by_index(col("s"), 0))
    fy = select(r, Structs.field_by_index(col("s"), 1))
    fz = select(r, Structs.field_by_index(col("s"), 2))
    @test fx[:x] == [10, 11]
    @test fy[:y] == [20, 21]
    @test fz[:z] == [30, 31]

    # Rename multiple fields
    renamed_multi = select(r, Structs.rename_fields(col("s"), ["a", "b", "c"]))
    @test Set(propertynames(renamed_multi[:s][1])) == Set([:a, :b, :c])
    @test renamed_multi[:s][1].a == 10
    @test renamed_multi[:s][1].b == 20
    @test renamed_multi[:s][1].c == 30
    for names in ([:a, :b, :c], Any["a", :b, "c"], split("a b c")) # any vector of names
        @test isequal(select(r, Structs.rename_fields(col("s"), names))[:s], renamed_multi[:s])
    end

    # Renaming two fields to the same name errors at collect/select time
    @test_throws PolarsError select(r, Structs.rename_fields(col("s"), ["same", "same", "c"]))
end

@testset "prefix_fields / suffix_fields (py-polars test_prefix_suffix_fields)" begin
    # `.name.prefix_fields`/`.name.suffix_fields` upstream -- top-level here (not under `Structs`),
    # mirroring how `prefix`/`suffix` (the non-Struct, whole-expression renamers) already are.
    df = DataFrame((; x = [(a = 1, b = 2)]))

    prefixed = select(df, prefix_fields(col("x"), "p_"))
    @test Set(propertynames(prefixed[:x][1])) == Set([:p_a, :p_b])
    @test prefixed[:x][1].p_a == 1
    @test prefixed[:x][1].p_b == 2

    suffixed = select(df, suffix_fields(col("x"), "_f"))
    @test Set(propertynames(suffixed[:x][1])) == Set([:a_f, :b_f])
    @test suffixed[:x][1].a_f == 1
    @test suffixed[:x][1].b_f == 2

    # curried forms
    prefixed_curried = select(df, col("x") |> prefix_fields("p_"))
    @test Set(propertynames(prefixed_curried[:x][1])) == Set([:p_a, :p_b])
    suffixed_curried = select(df, col("x") |> suffix_fields("_f"))
    @test Set(propertynames(suffixed_curried[:x][1])) == Set([:a_f, :b_f])

    # non-Struct dtype raises cleanly rather than crashing (no upstream equivalent test; added
    # since a wrong-dtype path here is a process-abort risk, not just input validation)
    df_int = DataFrame((; y = Int32[1, 2, 3]))
    @test_throws PolarsError collect(select(df_int, prefix_fields(col("y"), "p_")))
    @test_throws PolarsError collect(select(df_int, suffix_fields(col("y"), "_f")))
end

@testset "Structs.with_fields: overwrite in place, or append a genuinely new field" begin
    df = DataFrame((; s = [(a = 1, b = 2), (a = 2, b = 1)]))
    r = read_parquet(write_temp_parquet(df))

    # overwriting an existing field (by matching alias name) keeps the same field count/order
    r_overwrite = select(r, Structs.with_fields(col("s"), alias(Structs.field_by_name(col("s"), "a") + 100, "a")))
    out = collect(r_overwrite[:s])
    @test propertynames(out[1]) == (:a, :b)
    @test out[1] == (a = 101, b = 2)
    @test out[2] == (a = 102, b = 1)

    # an alias with no matching existing field is appended as a new field instead
    r_add = select(r, Structs.with_fields(col("s"), alias(Structs.field_by_name(col("s"), "a") + Structs.field_by_name(col("s"), "b"), "sum")))
    out_add = collect(r_add[:s])
    @test propertynames(out_add[1]) == (:a, :b, :sum)
    @test out_add[1] == (a = 1, b = 2, sum = 3)
    @test out_add[2] == (a = 2, b = 1, sum = 3)
end

@testset "Struct field holding a null temporal value" begin
    # The temporal `load_value` methods
    # (`::Value{<:Period}`/`::Value{DateTime}`/`::Value{Date}`/`::Value{Time}`) need the same
    # `PolarsValueTypeNull` guard every other `load_value` method has. A *bare* untyped null (e.g.
    # `lit(missing)`) is caught one level up by the NamedTuple loader's `PolarsValueTypeUnknown`
    # check -- but a null value in a schema-typed struct field reports its real dtype even while
    # null, bypassing that check and reaching these methods directly, so only their own guard makes
    # it return `missing` rather than erroring with "expected a datetime value, got Null".
    dt_nt = NamedTuple{(:a, :b), Tuple{Union{DateTime, Missing}, Int}}
    df = DataFrame((; s = dt_nt[(a = DateTime(2024, 1, 1), b = 1), (a = missing, b = 2)]))
    r = collect(df[:s])
    @test r[1].a == DateTime(2024, 1, 1)
    @test ismissing(r[2].a)

    date_nt = NamedTuple{(:a, :b), Tuple{Union{Date, Missing}, Int}}
    df2 = DataFrame((; s = date_nt[(a = Date(2024, 1, 1), b = 1), (a = missing, b = 2)]))
    r2 = collect(df2[:s])
    @test r2[1].a == Date(2024, 1, 1)
    @test ismissing(r2[2].a)

    # the same guard for bytes
    df = DataFrame((; b = [UInt8[1, 2], missing], i = [1, 2]))
    @test isequal(collect(select(df, as_struct("b", "i"))[1]), [(b = UInt8[1, 2], i = 1), (b = missing, i = 2)])

    time_nt = NamedTuple{(:a, :b), Tuple{Union{Dates.Time, Missing}, Int}}
    df3 = DataFrame((; s = time_nt[(a = Dates.Time(1, 2, 3), b = 1), (a = missing, b = 2)]))
    r3 = collect(df3[:s])
    @test r3[1].a == Dates.Time(1, 2, 3)
    @test ismissing(r3[2].a)
end

@testset "rows whose fields don't share one type across rows" begin
    # Row literals mixing a concrete value and a bare `missing` give the column a non-concrete
    # element type (a `NamedTuple` without field types, or `Any`): the values decide the dtype.
    df = DataFrame((; s = [(a = DateTime(2024, 1, 1), b = 1), (a = missing, b = 2)]))
    @test isequal(collect(df[:s]), [(a = DateTime(2024, 1, 1), b = 1), (a = missing, b = 2)])
end

_sn_fields(df, name) = fieldnames(nonmissingtype(Tables.schema(df).types[findfirst(==(name), names(df))]))
_sn_various() =
    DataFrame((; int = [1, 2], str = ["a", "b"], bool = [true, missing], list = [[1, 2], [3]]))

@testset "Structs: fields, unnest and json_encode" begin
    df = _sn_various()
    # py-polars: operations/namespaces/test_struct.py::test_struct_various
    s = select(df, alias(as_struct(col("*")), "my_struct"))
    @test _sn_fields(s, "my_struct") == (:int, :str, :bool, :list)
    @test isequal(
        collect(s["my_struct"]),
        [
            (int = 1, str = "a", bool = true, list = [1, 2]),
            (int = 2, str = "b", bool = missing, list = [3]),
        ]
    )
    @test values_of(s, Structs.field_by_name(col("my_struct"), "list")) == [[1, 2], [3]]
    @test values_of(s, Structs.field_by_name(col("my_struct"), "int")) == [1, 2]
    for name in ("my_struct", "")
        out = unnest(select(df, alias(as_struct(col("*")), name)), name)
        @test names(out) == names(df)
        @test all(isequal(collect(out[n]), collect(df[n])) for n in names(df))
    end

    # py-polars: operations/namespaces/test_struct.py::test_rename_fields
    three = select(df, alias(as_struct(col("int"), col("str"), col("bool")), "s"))
    out = select(three, Structs.rename_fields(col("s"), ["a", "b", "c"]))
    @test _sn_fields(out, "s") == (:a, :b, :c)
    @test_throws "(2 vs 3)" select(three, Structs.rename_fields(col("s"), ["a", "b"]))

    # py-polars: operations/namespaces/test_struct.py::test_struct_json_encode
    data = [(a = [1, 2], b = [45]), (a = [9, 1, 3], b = missing)]
    out = with_columns(DataFrame((; a = data)), alias(Structs.json_encode(col("a")), "encoded"))
    @test isequal(collect(out["a"]), data)
    @test collect(out["encoded"]) == ["{\"a\":[1,2],\"b\":[45]}", "{\"a\":[9,1,3],\"b\":null}"]

    # py-polars: operations/namespaces/test_struct.py::test_struct_json_encode_logical_type
    row = (a = [Date(1997, 1, 1)], b = [DateTime(2000, 1, 29, 10, 30)], c = [Millisecond(86425000)])
    @test values_of(DataFrame((; a = [row])), Structs.json_encode(col("a"))) ==
        ["{\"a\":[\"1997-01-01\"],\"b\":[\"2000-01-29 10:30:00\"],\"c\":[\"PT86425S\"]}"]

    # py-polars: operations/namespaces/test_struct.py::test_json_encode_decimal_25881
    decimals = select(
        DataFrame((; a = [1.23, 4.56, missing, 30.13])),
        alias(as_struct(alias(cast_decimal(col("a"), 4, 2), "a")), "s"),
    )
    @test values_of(decimals, Structs.json_encode(col("s"))) ==
        ["{\"a\":\"1.23\"}", "{\"a\":\"4.56\"}", "{\"a\":null}", "{\"a\":\"30.13\"}"]

    # py-polars: operations/namespaces/test_struct.py::test_field_by_index_18732
    foo = DataFrame((; foo = [(a = 1, b = 2), (a = 2, b = 1)]))
    pick(i) = filter(foo, Structs.field_by_index(col("foo"), i) == 1)
    @test_throws PolarsError pick(2)
    @test collect(pick(0)["foo"]) == [(a = 1, b = 2)]
    @test collect(pick(-1)["foo"]) == [(a = 2, b = 1)]

    # py-polars: operations/namespaces/test_struct.py::test_unnest_raises_on_non_struct_23654
    @test_throws PolarsError unnest(DataFrame((; a = [1])), "a")
end

@testset "as_struct" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = ["a", "b"]))
    # py-polars: functions/as_datatype/test_struct.py::test_struct_args_kwargs
    @test values_of(df, as_struct(alias(col("a") + col("b"), "p"))) == [(p = 4,), (p = 6,)]
    p, q = alias(col("a"), "p"), alias(col("b"), "q")
    for expr in (as_struct([p, q]), as_struct(p, q))
        @test values_of(df, expr) == [(p = 1, q = 3), (p = 2, q = 4)]
    end

    # py-polars: functions/as_datatype/test_struct.py::test_struct_from_schema_only
    # There is no `schema=`, so the fields are cast one by one.
    days = [Date(2023, 1, i) for i in 1:5]
    raw = DataFrame(
        (;
            str = ["a", "b", "c", "d", "e"], u8 = collect(1:5), i32 = collect(1:5),
            f64 = collect(1:5), cat = ["a", "b", "c", "d", "e"], datetime = days,
            bool = [1, 0, 1, 1, 0], list = [[1], [2], [3], [4], [5]],
        )
    )
    s = select(
        raw,
        alias(
            as_struct(
                col("str"), cast(col("u8"), UInt8), cast(col("i32"), Int32),
                cast(col("f64"), Float64), cast_categorical(col("cat")),
                cast(col("datetime"), DateTime; time_unit = :ms), cast(col("bool"), Bool),
                Lists.apply(col("list"), cast(element(), UInt8)),
            ), "s"
        ),
    )
    fields = unnest(s, "s")
    @test names(fields) == names(raw)
    @test nonmissingtype.(Tables.schema(fields).types) ==
        (String, UInt8, Int32, Float64, String, DateTime, Bool, Vector{Union{Missing, UInt8}})
    @test names(select(fields, Selectors.categorical())) == ["cat"]
    @test collect(s["s"]) == [
        (
            str = raw["str"][i], u8 = i, i32 = i, f64 = Float64(i), cat = raw["cat"][i],
            datetime = DateTime(days[i]), bool = i in (1, 3, 4), list = [i],
        ) for i in 1:5
    ]
end

# py-polars: operations/namespaces/test_struct.py::test_prefix_suffix_fields
# is covered by the "prefix_fields / suffix_fields" testset above.

@testset "Structs: several fields, and fields in with_fields" begin
    df = DataFrame((; s = [(x = 1, y = "a"), (x = missing, y = "b")]))
    @test names(select(df, col("s") |> Structs.field("y", "x"))) == ["x", "y"]
    @test names(select(df, col("s") |> Structs.field("*"))) == ["x", "y"]
    @test names(select(df, col("s") |> Structs.field("^x.*\$"))) == ["x"]
    @test same_frame(select(df, col("s") |> Structs.unnest), unnest(df, "s"))
    @test_throws PolarsError select(df, col("s") |> Structs.field("nope"))
    @test isequal(values_of(df, col("s") |> Structs.with_fields(; z = field("x") + 1)), [(x = 1, y = "a", z = 2), (x = missing, y = "b", z = missing)])
    @test_throws PolarsError select(df, field("x"))
end

@testset "Structs.drop and Structs.apply, names without a prefix or suffix" begin
    df = DataFrame((; s = [(a = 1, b = 2), (a = 3, b = missing), missing]))
    f(expr) = values_of(df, expr)
    @test isequal(f(col("s") |> Structs.drop("a")), [(; b = 2), (; b = missing), missing])
    @test isequal(f(col("s") |> Structs.drop("x", "a"; strict = false)), [(; b = 2), (; b = missing), missing])
    @test_throws PolarsError f(col("s") |> Structs.drop("x"))
    @test isequal(f(col("s") |> Structs.apply(x = field("a") + 1)), [(; x = 2), (; x = 4), missing])
    @test isequal(f(Structs.apply(col("s"), field("a") + field("b"))), [(; a = 3), (; a = missing), missing])

    named(name, strip) = only(names(select(df, col("s") |> alias(name) |> strip)))
    @test named("pre_s", strip_name_prefix("pre_")) == "s"
    @test named("s_post", strip_name_suffix("_post")) == "s"
    @test named("s_post", strip_name_suffix("x")) == "s_post"
    @test named("s", strip_name_prefix("s")) == ""
end
