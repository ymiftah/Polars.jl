@testset "Structs namespace" begin
    # Struct column construction from Vector{<:NamedTuple} (Milestone E3b) and value_counts
    # (Tier 1) both provide genuine struct-typed columns from pure Julia -- field_by_name
    # is already covered via the write path in datatypes/list_struct_write.jl; this covers the
    # remaining field_by_index/rename_fields.
    df = DataFrame((; s = [(a = 1, b = "x"), (a = 2, b = "y"), (a = 3, b = "z")]))
    r = read_parquet(write_temp_parquet(df))

    fa = select(r, Structs.field_by_index(col("s"), 0))
    fb = select(r, Structs.field_by_index(col("s"), 1))
    @test fa[:a] == [1, 2, 3]
    @test fb[:b] == ["x", "y", "z"]

    renamed = select(r, Structs.rename_fields(col("s"), ["first", "second"]))
    @test Set(propertynames(renamed[:s][1])) == Set([:first, :second])
    @test renamed[:s][1].first == 1
    @test renamed[:s][1].second == "x"

    # Fix2 curried forms compose via |>
    fa2 = select(r, col("s") |> Structs.field_by_index(0))
    @test fa2[:a] == [1, 2, 3]
end

@testset "Structs namespace edge cases" begin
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

    # Renaming two fields to the same name errors at collect/select time
    @test_throws PolarsError select(r, Structs.rename_fields(col("s"), ["same", "same", "c"]))
end

@testset "prefix_fields / suffix_fields (py-polars test_prefix_suffix_fields, Group 4 gap closure)" begin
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

@testset "Structs.field_by_index: negative index and out-of-range (py-polars test_field_by_index_18732)" begin
    df = DataFrame((; s = [(a = 1, b = 2), (a = 2, b = 1)]))
    r = read_parquet(write_temp_parquet(df))

    # negative index counts from the end, matching Python's struct[-1]
    r_neg = select(r, Structs.field_by_index(col("s"), -1))
    @test r_neg[:b] == [2, 1]

    # out-of-range index -- a clean PolarsError (not found), not a process abort
    @test_throws PolarsError select(r, Structs.field_by_index(col("s"), 5))
end

@testset "Structs.with_fields: overwrite in place, or append a genuinely new field (see plans/parity/gap_closure_scope.md)" begin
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

@testset "Structs.json_encode (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; s = [(a = 1, b = 2), (a = 2, b = 1)]))
    r = read_parquet(write_temp_parquet(df))
    out = collect(select(r, alias(Structs.json_encode(col("s")), "j"))[:j])
    @test out == ["{\"a\":1,\"b\":2}", "{\"a\":2,\"b\":1}"]
end

@testset "Struct field holding a null temporal value (Julia-side P0.9)" begin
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

_sn_values(df, expr) = collect(select(df, alias(expr, "r"))["r"])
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
    @test _sn_values(s, Structs.field_by_name(col("my_struct"), "list")) == [[1, 2], [3]]
    @test _sn_values(s, Structs.field_by_name(col("my_struct"), "int")) == [1, 2]
    for name in ("my_struct", "")
        out = unnest(select(df, alias(as_struct(col("*")), name)), name)
        @test names(out) == names(df)
        @test all(isequal(collect(out[n]), collect(df[n])) for n in names(df))
    end

    # py-polars: operations/namespaces/test_struct.py::test_rename_fields
    three = select(df, alias(as_struct(col("int"), col("str"), col("bool")), "s"))
    out = select(three, Structs.rename_fields(col("s"), ["a", "b"]))
    @test _sn_fields(out, "s") == (:a, :b)

    # py-polars: operations/namespaces/test_struct.py::test_struct_json_encode
    data = [(a = [1, 2], b = [45]), (a = [9, 1, 3], b = missing)]
    out = with_columns(DataFrame((; a = data)), alias(Structs.json_encode(col("a")), "encoded"))
    @test isequal(collect(out["a"]), data)
    @test collect(out["encoded"]) == ["{\"a\":[1,2],\"b\":[45]}", "{\"a\":[9,1,3],\"b\":null}"]

    # py-polars: operations/namespaces/test_struct.py::test_struct_json_encode_logical_type
    row = (a = [Date(1997, 1, 1)], b = [DateTime(2000, 1, 29, 10, 30)], c = [Millisecond(86425000)])
    @test _sn_values(DataFrame((; a = [row])), Structs.json_encode(col("a"))) ==
        ["{\"a\":[\"1997-01-01\"],\"b\":[\"2000-01-29 10:30:00\"],\"c\":[\"PT86425S\"]}"]

    # py-polars: operations/namespaces/test_struct.py::test_json_encode_decimal_25881
    decimals = select(
        DataFrame((; a = [1.23, 4.56, missing, 30.13])),
        alias(as_struct(alias(cast_decimal(col("a"), 4, 2), "a")), "s"),
    )
    @test _sn_values(decimals, Structs.json_encode(col("s"))) ==
        ["{\"a\":\"1.23\"}", "{\"a\":\"4.56\"}", "{\"a\":null}", "{\"a\":\"30.13\"}"]

    # py-polars: operations/namespaces/test_struct.py::test_json_encode_i128
    # An Int128 column can only be read from text; the blank field is the missing value.
    path = joinpath(mktempdir(), "i128.csv")
    write(
        path,
        "a,k\n170141183460469231731687303715884105723,1\n,2\n-170141183460469231731687303715759193239,3\n"
    )
    wide = read_csv(path)
    @test Tables.schema(wide).types[1] == Union{Missing, Int128}
    @test _sn_values(wide, Structs.json_encode(as_struct(col("a")))) == [
        "{\"a\":170141183460469231731687303715884105723}", "{\"a\":null}",
        "{\"a\":-170141183460469231731687303715759193239}",
    ]

    # py-polars: operations/namespaces/test_struct.py::test_json_encode_categorical
    cats = DataFrame((; a = ["foo", "bar"], i = [1, 0]))
    for expr in (
            cast_categorical(col("a")),
            alias(Polars.cut(col("i"), [0.5]; labels = ["bar", "foo"]), "a"),
        )
        @test _sn_values(select(cats, expr), Structs.json_encode(as_struct(col("a")))) ==
            ["{\"a\":\"foo\"}", "{\"a\":\"bar\"}"]
    end

    # py-polars: operations/namespaces/test_struct.py::test_struct_alias_prune_15401
    empty = DataFrame((; a = @NamedTuple{b::Int8}[]))
    out = select(empty, Structs.field_by_name(alias(col("a"), "c"), "b"))
    @test names(out) == ["b"]

    # py-polars: operations/namespaces/test_struct.py::test_empty_list_eval_schema_5734
    lists = DataFrame((; a = [[(b = 1, c = 2)]]))
    out = select(
        filter(lists, lit(false)), Lists.apply(col("a"), Structs.field_by_name(element(), "b"))
    )
    @test nonmissingtype(only(Tables.schema(out).types)) == Vector{Union{Missing, Int64}}

    # py-polars: operations/namespaces/test_struct.py::test_field_by_index_18732
    foo = DataFrame((; foo = [(a = 1, b = 2), (a = 2, b = 1)]))
    pick(i) = filter(foo, Structs.field_by_index(col("foo"), i) == 1)
    @test_throws PolarsError pick(2)
    @test collect(pick(0)["foo"]) == [(a = 1, b = 2)]
    @test collect(pick(-1)["foo"]) == [(a = 2, b = 1)]

    # py-polars: operations/namespaces/test_struct.py::test_unnest_raises_on_non_struct_23654
    flat = DataFrame(
        (;
            a = [1], b = [1.1], c = ["abc"], d = [true], e = [DateTime(2025, 1, 1)],
            f = [Date(2025, 1, 2)],
        )
    )
    for n in names(flat)
        @test_throws PolarsError unnest(flat, n)
    end
end

@testset "as_struct" begin
    df = DataFrame((; a = [1, 2], b = [3, 4], c = ["a", "b"]))
    # py-polars: functions/as_datatype/test_struct.py::test_struct_args_kwargs
    @test _sn_values(df, as_struct(alias(col("a") + col("b"), "p"))) == [(p = 4,), (p = 6,)]
    p, q = alias(col("a"), "p"), alias(col("b"), "q")
    for expr in (as_struct([p, q]), as_struct(p, q))
        @test _sn_values(df, expr) == [(p = 1, q = 3), (p = 2, q = 4)]
    end

    # py-polars: functions/as_datatype/test_struct.py::test_struct_with_lit
    expr = as_struct([col("a"), alias(lit(1), "b")])
    for a in (Int64[], [1], [1, 2])
        @test _sn_values(DataFrame((; a)), expr) == [(a = v, b = 1) for v in a]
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

    # py-polars: functions/as_datatype/test_struct.py::test_struct_broadcasting
    pairs = DataFrame((; col1 = [1, 2], col2 = [10, 20]))
    @test _sn_values(pairs, as_struct([alias(lit("a"), "a"), col("col1")])) ==
        [(a = "a", col1 = 1), (a = "a", col1 = 2)]

    # py-polars: functions/as_datatype/test_struct.py::test_struct_list_cat_8235
    lists = select(
        DataFrame((; values = [["a", "b", "c"]])),
        Lists.apply(col("values"), cast_categorical(element())),
    )
    out = select(lists, as_struct(col("values")))
    @test collect(out["values"]) == [(values = ["a", "b", "c"],)]
    inner = explode(unnest(out, "values"), "values")
    @test names(select(inner, Selectors.categorical())) == ["values"]

    # py-polars: functions/as_datatype/test_struct.py::test_suffix_in_struct_creation
    abc = DataFrame((; a = [1, 2], b = [3, 4], c = [5, 6]))
    out = unnest(
        select(abc, alias(as_struct(suffix(col("a"), "_foo"), suffix(col("c"), "_foo")), "bar")),
        "bar"
    )
    @test names(out) == ["a_foo", "c_foo"]
    @test (collect(out["a_foo"]), collect(out["c_foo"])) == ([1, 2], [5, 6])

    # py-polars: functions/as_datatype/test_struct.py::test_resolved_names_15442
    xy = DataFrame((; x = [206.0], y = [225.0]))
    fx = Structs.field_by_name(as_struct(col("x"), col("y")), "x")
    @test size(collect(filter(lazy(xy), Base.lt(lit(0), fx) & (fx <= lit(1000))))) == (1, 2)

    # py-polars: functions/as_datatype/test_struct.py::test_error_on_duplicate_field_name_22959
    @test_throws PolarsError select(DataFrame((;)), as_struct(lit(1), lit(2)))

    # py-polars: functions/as_datatype/test_struct.py::test_struct_nested_naming_in_group_by_23701
    source = lazy(DataFrame((; ID = [1], SOURCE_FIELD = ["some value"])))
    days_offset = concat_str(
        [cast(Lists.last(implode(int_range(lit(0), lit(3)))), String), lit("d")]
    )
    outer = as_struct(
        alias(Dt.offset_by(lit(Date(2026, 1, 1)), days_offset), "OUTER_FIELD"),
        alias(as_struct(alias(col("SOURCE_FIELD"), "INNER_FIELD")), "INNER_STRUCT"),
    )
    q = agg(group_by(source, col("ID")), alias(outer, "OUTER_STRUCT"))
    out = collect(q)
    @test collect_schema(q) == collect_schema(lazy(out))
    @test collect(out["OUTER_STRUCT"]) ==
        [[(OUTER_FIELD = Date(2026, 1, 3), INNER_STRUCT = (INNER_FIELD = "some value",))]]
end

# Each case is (expression, is it a scalar in a group, its values over the whole frame).
@testset "as_struct in group_by over every aggregation state" begin
    df = DataFrame((; g = [10, 10, 20], n = [1, 2, 3]))
    cases = [
        (lit(7), true, [7, 7, 7]),
        (col("n"), false, [1, 2, 3]),
        (int_range(lit(0), Polars.len()), false, [0, 1, 0]),
        (Base.first(col("n")), true, [1, 1, 3]),
    ]
    # py-polars: functions/as_datatype/test_struct.py::test_struct_aggstates_in_apply_expr_24168
    for (l, lscalar, lvals) in cases, (r, rscalar, rvals) in cases,
            n in 0:3, maintain_order in (true, false)
        expr = alias(as_struct(alias(l, "lhs"), alias(r, "rhs")), "expr")
        q = agg(group_by(lazy(head(df, n)), col("g"); maintain_order), expr)
        out = collect(q)
        @test collect_schema(q) == collect_schema(lazy(out))
        n == 0 && continue
        maintain_order || (out = sort(out, "g"))
        keys = unique(df["g"][1:n])
        rows = [[(lhs = lvals[i], rhs = rvals[i]) for i in 1:n if df["g"][i] == k] for k in keys]
        scalar = lscalar && rscalar
        @test collect(out["g"]) == keys
        @test collect(out["expr"]) == (scalar ? first.(rows) : rows)
        # The same values as evaluating the expression on each group by itself.
        each = map(partition_by(head(df, n), "g")) do group
            scalar ? select(head(group, 1), col("g"), expr) :
                head(select(group, col("g"), alias(implode(expr), "expr")), 1)
        end
        ref = concat(each)
        maintain_order || (ref = sort(ref, "g"))
        @test out == ref
    end

    # py-polars: functions/as_datatype/test_struct.py::test_struct_aggstates_partial_sort_in_apply_expr_24499
    df = DataFrame((; g = [10, 10, 20], n = [2, 1, 3]))
    cases = [
        (col("n"), [2, 1, 3]),
        (int_range(lit(0), Polars.len()), [0, 1, 0]),
        (sort(col("n")), [1, 2, 3]),
        (reverse(int_range(lit(0), Polars.len())), [1, 0, 0]),
    ]
    for (l, lvals) in cases, (r, rvals) in cases, maintain_order in (true, false)
        expr = alias(as_struct(alias(l, "lhs"), alias(r, "rhs")), "expr")
        q = agg(group_by(lazy(df), col("g"); maintain_order), expr)
        out = collect(q)
        @test collect_schema(q) == collect_schema(lazy(out))
        maintain_order || (out = sort(out, "g"))
        rows = [[(lhs = lvals[i], rhs = rvals[i]) for i in 1:3 if df["g"][i] == k] for k in [10, 20]]
        @test (collect(out["g"]), collect(out["expr"])) == ([10, 20], rows)
        ref = concat(
            [
                head(select(group, col("g"), alias(implode(expr), "expr")), 1)
                    for group in partition_by(df, "g")
            ]
        )
        maintain_order || (ref = sort(ref, "g"))
        @test out == ref
    end
end

@testset "struct construction with mixed number types" begin
    # py-polars: constructors/test_structs.py::test_constructor_non_strict_schema_17956
    # There is no `schema=`/`strict=false`: the Julia literal promotes to Float64 by itself.
    values = [fill(431, 34); 430.5; fill(431, 3)]
    event = (completetask = (parameters = [(numericarray = (value = values,),)],),)
    out = collect(lazy(DataFrame((; logged_event = [event]))))
    row = only(collect(out["logged_event"]))
    value = only(row.completetask.parameters).numericarray.value
    @test value isa Vector{<:Union{Missing, Float64}}
    @test value == [fill(431.0, 34); 430.5; fill(431.0, 3)]
end

# py-polars: operations/namespaces/test_struct.py::test_prefix_suffix_fields
# is covered by the "prefix_fields / suffix_fields" testset above.
