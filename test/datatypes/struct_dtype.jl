# The Struct dtype. The `struct` expression namespace and `as_struct` are in structs.jl.

_st_eval(df, expr) = collect(select(df, alias(expr, "r"))["r"])
_st_field(name, s = col("s")) = Structs.field_by_name(s, name)
_st_with(s, exprs...) = Structs.with_fields(s, exprs...)
_st_columns(df) = [n => collect(df[n]) for n in names(df)]
_st_same(df, expected::NamedTuple) =
    names(df) == [String(k) for k in keys(expected)] &&
    all(isequal(collect(df[String(k)]), v) for (k, v) in pairs(expected))

@testset "struct columns: construction and values" begin
    # py-polars: datatypes/test_struct.py::test_struct_to_list
    df = DataFrame(
        (; int = [1, 2], str = ["a", "b"], bool = [true, missing], list = [[1, 2], [3]])
    )
    @test isequal(
        _st_eval(df, as_struct(col("*"))),
        [
            (int = 1, str = "a", bool = true, list = [1, 2]),
            (int = 2, str = "b", bool = missing, list = [3]),
        ]
    )

    # py-polars: datatypes/test_struct.py::test_apply_unnest
    s = select(
        DataFrame((; x = [missing, 2, 3, 4])),
        alias(map_elements(x -> (a = x, b = x * 2, c = true, d = [1, 2], e = "foo"), col("x")), "s"),
    )
    @test _st_same(
        unnest(s, "s"),
        (
            a = [missing, 2, 3, 4], b = [missing, 4, 6, 8], c = [missing, true, true, true],
            d = [missing, [1, 2], [1, 2], [1, 2]], e = [missing, "foo", "foo", "foo"],
        )
    )

    # py-polars: datatypes/test_struct.py::test_from_dicts_struct
    @test collect(DataFrame((; a = [1], b = [(a = 1, b = 2)]))["b"]) == [(a = 1, b = 2)]
    deep = (a_deep = 1, b_deep = (a_deeper = [1, 2, 4],))
    @test collect(DataFrame((; a = [1], b = [deep]))["b"]) == [deep]
    data = [[(b = 0, c = 1)], [(b = 1, c = 2)]]
    @test collect(DataFrame((; a = data))["a"]) == data

    # py-polars: datatypes/test_struct.py::test_struct_cols
    nested = (
        struct_col = (inner = 1,), nested_struct_col = (struct_col = (inner = 1,),),
        list_of_struct_col = [(inner = 1,)],
        struct_list_struct_col = (list_struct_col = [(inner = 1,)],),
    )
    df = DataFrame(map(v -> [v], nested))
    @test names(df) == [String(k) for k in keys(nested)]
    @test eltype(df["struct_col"]) <: Union{Missing, NamedTuple{(:inner,)}}
    for (name, value) in pairs(nested)
        @test collect(df[String(name)]) == [value]
    end
    @test _st_eval(df, _st_field("inner", col("struct_col"))) == [1]
    @test _st_eval(
        df, _st_field("inner", _st_field("struct_col", col("nested_struct_col")))
    ) == [1]

    # py-polars: datatypes/test_struct.py::test_struct_with_validity
    df = DataFrame((; a = [(b = 1,), missing]))
    @test isequal(collect(df["a"]), [(b = 1,), missing])

    # py-polars: datatypes/test_struct.py::test_struct_order
    for values in ([(a = 1, b = missing), (a = 2, b = 20)], [(a = 1, b = 10), (a = 2, b = missing)])
        @test isequal(collect(DataFrame((; col1 = values))["col1"]), values)
    end
    # Upstream matches the fields by name. Here `NamedTuple`s with another field order have no
    # common type, and the construction raises.
    @test_broken collect(DataFrame((; col1 = [(a = 1, b = 2), (b = 4, a = 3)]))["col1"]) ==
        [(a = 1, b = 2), (a = 3, b = 4)]

    # py-polars: datatypes/test_struct.py::test_empty_struct
    @test collect(DataFrame((; a = [[(;)]]))["a"]) == [[(;)]]
    @test collect(DataFrame((; a = [(;)]))["a"]) == [(;)]
    # Rows lacking a field are not filled with missing values as upstream's are.
    @test_broken isequal(
        collect(DataFrame((; a = [[(;), (a = 10,)]]))["a"]), [[(a = missing,), (a = 10,)]]
    )

    # py-polars: datatypes/test_struct.py::test_struct_supertype
    df = DataFrame((; vehicle = [(auto = "car",), (auto = missing,)]))
    @test isequal(collect(df["vehicle"]), [(auto = "car",), (auto = missing,)])

    # py-polars: datatypes/test_struct.py::test_from_dicts_mixed_struct_schema_raises_not_panics_27170
    records = vcat(
        [(id = "id_$i", vals = [(value = i,)]) for i in 0:199],
        [(id = "bad_$i", vals = [(value = (key = i,),)]) for i in 0:4],
    )
    @test_throws ArgumentError DataFrame(records)

    # py-polars: datatypes/test_struct.py::test_nested_struct_logicals
    for data in (
            [[(a = Time(10),)], [(a = Time(10),)]],
            [[[(a = Time(10),)]], [[(a = Time(10),)]]],
        )
        @test collect(DataFrame((; a = data))["a"]) == data
    end

    # py-polars: datatypes/test_struct.py::test_nested_struct_in_lists_cast
    T = NamedTuple{(:id, :is_started), Tuple{Int, Bool}}
    data = [[(nodes = [(id = 1, is_started = true)],)], [(nodes = T[],)]]
    @test collect(DataFrame((; node_groups = data))["node_groups"]) == data

    # py-polars: datatypes/test_struct.py::test_empty_series_nested_dtype
    # Inner values of a read type are always nullable.
    for (T, read) in [
            (Vector{Missing}, Vector{Missing}), (Vector{String}, Vector{Union{Missing, String}}),
            (NamedTuple{(Symbol(""),), Tuple{Missing}}, NamedTuple{(Symbol(""),), Tuple{Missing}}),
            (
                @NamedTuple{x::UInt32, y::Float64},
                @NamedTuple{x::Union{Missing, UInt32}, y::Union{Missing, Float64}},
            ),
        ]
        df = DataFrame((; nested = T[]))
        @test isempty(collect(df["nested"]))
        @test nonmissingtype(only(Tables.schema(df).types)) == read
    end

    # py-polars: datatypes/test_struct.py::test_empty_with_schema_struct
    T = @NamedTuple{a::Union{Missing, Date}, b::Union{Missing, Bool}, c::Union{Missing, Float64}}
    n = (a = missing, b = missing, c = missing)
    for data in ([n, n], [n, missing], [missing, n], [missing, missing])
        df = DataFrame((; x = Int8[10, 20], y = Union{Missing, T}[data...]))
        @test eltype(df["x"]) == Int8
        @test nonmissingtype(Tables.schema(df).types[2]) == T
        @test names(unnest(df, "y")) == ["x", "a", "b", "c"]
        @test collect(df["x"]) == [10, 20]
        @test isequal(collect(df["y"]), data)
    end

    # py-polars: datatypes/test_struct.py::test_struct_out_nullability_from_arrow
    T = @NamedTuple{a::Float64, b::Missing}
    df = DataFrame((; abc = Union{Missing, T}[(a = 1.0, b = missing), missing]))
    @test isequal(_st_eval(df, _st_field("a", col("abc"))), [1.0, missing])
end

@testset "struct columns: field access" begin
    df = DataFrame((; val = [(a = 1, b = 2)]))
    pick(expr) = _st_columns(select(df, expr))
    # py-polars: datatypes/test_struct.py::test_struct_getitem
    @test pick(Structs.field_by_name(col("val"), "b")) == ["b" => [2]]
    @test pick(Structs.field_by_index(col("val"), 0)) == ["a" => [1]]
    @test pick(Structs.field_by_index(col("val"), 1)) == ["b" => [2]]
    @test pick(Structs.field_by_index(col("val"), -1)) == ["b" => [2]]

    # py-polars: datatypes/test_struct.py::test_struct_get_field_by_index
    @test pick(Structs.field_by_index(col("*"), 1)) == ["b" => [2]]

    # py-polars: datatypes/test_struct.py::test_rename_fields_len_mismatch_deprecated
    renamed(names) = only(_st_eval(df, Structs.rename_fields(col("val"), names)))
    @test renamed(["x"]) == (x = 1,)
    @test renamed(["x", "y", "z"]) == (x = 1, y = 2)
end

@testset "struct columns: unnest" begin
    # py-polars: datatypes/test_struct.py::test_struct_unnesting
    df = select(
        DataFrame((; a = [1, 2])), alias(col("a"), "a_original"),
        alias(
            Structs.rename_fields(
                map_elements(x -> (a = x, b = x * 2, c = x % 2 == 0), col("a")),
                ["a", "a_squared", "mod2eq0"]
            ), "foo"
        ),
    )
    expected = (a_original = [1, 2], a = [1, 2], a_squared = [2, 4], mod2eq0 = [false, true])
    @test _st_same(unnest(df, "foo"), expected)
    @test _st_same(collect(unnest(lazy(df), "foo")), expected)

    # py-polars: datatypes/test_struct.py::test_struct_unnest_multiple
    df = DataFrame((; a = [1, 2], b = [3, 4], c = [1.0, 2.0], d = ["a", "b"]))
    structs = select(
        df, alias(as_struct(col("a"), col("b")), "s1"), alias(as_struct(col("c"), col("d")), "s2")
    )
    @test all(T -> nonmissingtype(T) <: NamedTuple, Tables.schema(structs).types)
    for out in (unnest(structs, ["s1", "s2"]), unnest(structs, "s1", "s2"))
        @test out == df
    end

    # py-polars: datatypes/test_struct.py::test_unnest_all_struct_columns
    df = DataFrame(
        (; a = [1, 2], b = [(x = 1, y = 2), (x = 3, y = 4)], c = ["foo", "bar"], d = [(z = 5,), (z = 6,)])
    )
    expected = (a = [1, 2], x = [1, 3], y = [2, 4], c = ["foo", "bar"], z = [5, 6])
    @test _st_same(unnest(df, "b", "d"), expected)
    @test _st_same(collect(unnest(lazy(df), "b", "d")), expected)

    # py-polars: datatypes/test_struct.py::test_zfs_construction, ::test_zfs_unnest
    for n in [0, 1, 2, 5, 9, 13, 42]
        df = DataFrame((; a = fill((;), n)))
        @test length(collect(df["a"])) == n
        @test size(unnest(df, "a")) == (n, 0)
    end

    # py-polars: datatypes/test_struct.py::test_unnest_zero_field_struct_preserves_height
    @test size(unnest(DataFrame((; a = fill((;), 5))), "a")) == (5, 0)

    # py-polars: datatypes/test_struct.py::test_zfs_struct_fns
    df = DataFrame((; a = [(;)]))
    @test nonmissingtype(only(collect_schema(lazy(df)).types)) == @NamedTuple{}
    @test size(unnest(select(df, Structs.rename_fields(col("a"), String[])), "a")) == (1, 0)
    @test _st_eval(df, Structs.json_encode(col("a"))) == ["{}"]
end

@testset "struct columns: comparison, is_in and cast" begin
    function eq_ne(a, b)
        df = DataFrame((; a, b))
        return _st_eval(df, col("a") == col("b")), _st_eval(df, col("a") != col("b"))
    end
    # py-polars: datatypes/test_struct.py::test_struct_equality
    s = [(x = "a", y = 0), (x = "b", y = 0)]
    @test eq_ne(s, s) == ([true, true], [false, false])
    @test eq_ne([(x = "a", y = 0), (x = "c", y = 2)], [(x = "b", y = 1), (x = "d", y = 3)]) ==
        ([false, false], [true, true])
    @test eq_ne(s, [(x = "a", y = 0, z = 0), (x = "b", y = 0, z = 0)]) ==
        ([false, false], [true, true])

    # py-polars: datatypes/test_struct.py::test_struct_comparison
    ints = [(a = 1, b = 2), (a = 3, b = 4)]
    for (col1, col2, expected) in [
            (ints, ints, ints),
            (ints, [(a = 1.0, b = 2), (a = 3.0, b = 4)], ints),
            (ints, [(a = 2, b = 2), (a = 3, b = 4)], ints[2:2]),
        ]
        out = filter(DataFrame((; col1, col2)), col("col1") == col("col2"))
        @test collect(out["col1"]) == expected
        @test collect(out["col2"]) == col2[(end - length(expected) + 1):end]
    end

    # py-polars: datatypes/test_struct.py::test_zfs_equality
    for n in [0, 1, 2, 13]
        @test DataFrame((; a = fill((;), n))) == DataFrame((; a = fill((;), n)))
    end

    # py-polars: datatypes/test_struct.py::test_struct_is_in
    s1 = select(DataFrame((; x = [4, 3, 4, 9], y = [0, 4, 6, 2])), as_struct(col("x"), col("y")))
    s2 = select(DataFrame((; x = [4, 3, 5, 9], y = [0, 7, 6, 2])), as_struct(col("x"), col("y")))
    both = hstack(s1, [get_column(rename(s2, "x" => "o"), "o")])
    @test _st_eval(both, is_in(col("x"), implode(col("o")))) == [true, false, false, true]

    # py-polars: datatypes/test_struct.py::test_leaf_list_eq_19613
    for (a, b) in [
            ([1], [[1]]), ([[1]], [[[1]]]), ([1], [(a = 1,)]), ([(a = 1,)], [[(a = 1,)]]),
        ]
        @test DataFrame((; a)) != DataFrame((; a = b))
    end

    # py-polars: datatypes/test_struct.py::test_zip_outer_validity_infinite_recursion_21267
    T = @NamedTuple{f::Missing}
    df = DataFrame((; x = Union{Missing, T}[missing, missing]))
    @test isequal(_st_eval(df, col("x") == lit(missing)), [missing, missing])

    # py-polars: datatypes/test_struct.py::test_struct_cast_string_multiple_chunks_21650
    df = DataFrame((; a = [(a = 1, b = 2)]))
    @test _st_eval(concat([df, df]), cast(col("a"), String)) == ["{1,2}", "{1,2}"]

    # py-polars: datatypes/test_struct.py::test_struct_nulls_in_equality_23527
    df = DataFrame((; a = [false, false, false, missing, true, true]))
    df = with_columns(df, alias(as_struct(col("a")), "a"))
    @test _st_eval(df, fill_null(col("a") == shift(col("a"), 1), lit(false))) ==
        [false, true, true, false, false, true]

    # py-polars: datatypes/test_struct.py::test_struct_equal_missing_null_25360
    lf = DataFrame((; a = [(x = 0,)]))
    q1 = select(lf, alias(Base.first(slice(col("a"), 1, 1)), "a1"))
    q2 = agg(group_by(lf, lit(1)), alias(Base.first(slice(col("a"), 1, 1)), "a2"))
    q = concat([q1, drop(q2, "literal")]; how = :horizontal)
    @test isequal(_st_eval(q, col("a1") == col("a2")), [missing])
    @test isequal(_st_eval(q, col("a1") != col("a2")), [missing])

    # py-polars: datatypes/test_struct.py::test_join_general_error
    @test_throws PolarsError innerjoin(
        DataFrame((; x = [1, 2, 3])), DataFrame((; x = ["a", "b", "c"])), "x"
    )

    # py-polars: datatypes/test_struct.py::test_join_struct_error_lazy_26276
    lhs = lazy(DataFrame((; x = [(a = 1, b = 2)])))
    rhs = lazy(DataFrame((; x = [(b = 2, a = 1)])))
    @test_throws PolarsError collect(innerjoin(lhs, rhs, "x"))
end

@testset "struct columns: nested in lists" begin
    T = @NamedTuple{a::Int, b::Int}
    s(a, b) = (a = a, b = b)
    # py-polars: datatypes/test_struct.py::test_sort_df_with_list_struct
    out = sort(DataFrame((; a = [1], b = [[(c = 1,)]])), "a")
    @test (collect(out["a"]), collect(out["b"])) == ([1], [[(c = 1,)]])

    # py-polars: datatypes/test_struct.py::test_struct_list_head_tail
    data = [[s(1, 4), s(3, 6)], [s(10, 40), s(20, 50), s(30, 60)]]
    out = with_columns(
        DataFrame((; l = data)), alias(Lists.head(col("l"), 1), "head"),
        alias(Lists.tail(col("l"), 1), "tail")
    )
    @test _st_same(
        out, (l = data, head = [[s(1, 4)], [s(10, 40)]], tail = [[s(3, 6)], [s(30, 60)]])
    )

    # py-polars: datatypes/test_struct.py::test_struct_agg_all
    xy = [(x = i, y = 100i) for i in 1:5]
    df = DataFrame((; group = ["a", "a", "b", "b", "b"], col1 = xy))
    out = agg(group_by(df, col("group"); maintain_order = true), col("col1"))
    @test _st_same(out, (group = ["a", "b"], col1 = [xy[1:2], xy[3:5]]))

    # py-polars: datatypes/test_struct.py::test_struct_empty_list_creation
    for payload in (
            Vector{T}[[], [s(1, 2), s(3, 4), s(5, 6)], []],
            Vector{T}[[s(1, 2), s(3, 4), s(5, 6)], []],
        )
        @test collect(DataFrame((; list_struct = payload))["list_struct"]) == payload
    end

    # py-polars: datatypes/test_struct.py::test_struct_arr_methods
    df = DataFrame((; l = [[s(1, 2), s(3, 4), s(5, 6)], [s(1, 2), s(3, 4)], [s(1, 2)]]))
    @test _st_eval(df, Lists.first(col("l"))) == [s(1, 2), s(1, 2), s(1, 2)]
    @test _st_eval(df, Lists.last(col("l"))) == [s(5, 6), s(3, 4), s(1, 2)]
    @test _st_eval(df, Lists.get(col("l"), 0)) == [s(1, 2), s(1, 2), s(1, 2)]

    # py-polars: datatypes/test_struct.py::test_struct_concat_list
    df = DataFrame(
        (; l1 = [[s(1, 2), s(3, 4)], [s(1, 2)]], l2 = [[s(6, 7), s(8, 9)], [s(6, 7)]])
    )
    @test _st_eval(df, concat_list([col("l1"), col("l2")])) ==
        [[s(1, 2), s(3, 4), s(6, 7), s(8, 9)], [s(1, 2), s(6, 7)]]

    # py-polars: datatypes/test_struct.py::test_struct_arr_reverse
    df = DataFrame((; l = [[s(1, 2), s(3, 4), s(5, 6)], [s(30, 40), s(10, 20), s(50, 60)]]))
    @test _st_eval(df, Lists.reverse(col("l"))) ==
        [[s(5, 6), s(3, 4), s(1, 2)], [s(50, 60), s(10, 20), s(30, 40)]]

    # py-polars: datatypes/test_struct.py::test_struct_arr_eval, ::test_list_of_struct_unique
    data = [[s(1, 11), s(2, 12), s(1, 11)]]
    df = DataFrame((; l = data))
    out = with_columns(df, alias(Lists.apply(col("l"), Base.first(element())), "first"))
    @test _st_same(out, (l = data, first = [[s(1, 11)]]))
    @test sort(only(_st_eval(df, Lists.unique(col("l"))))) == [s(1, 11), s(2, 12)]

    # py-polars: datatypes/test_struct.py::test_nested_explode_4026
    values = [(account_id = 10, values = [1, 2]), (account_id = 11, values = [10, 20])]
    df = DataFrame((; data = [values], day = ["monday"]))
    for empty_as_null in (false, true)
        out = explode(df, "data"; empty_as_null)
        @test _st_same(out, (data = values, day = ["monday", "monday"]))
    end

    # py-polars: datatypes/test_struct.py::test_list_to_struct
    to_struct(a, names) = _st_eval(DataFrame((; a)), Lists.to_struct(col("a"), names))
    fields = ["field_0", "field_1", "field_2"]
    @test isequal(
        to_struct([[1, 2, 3], [1, 2]], fields),
        [(field_0 = 1, field_1 = 2, field_2 = 3), (field_0 = 1, field_1 = 2, field_2 = missing)]
    )
    @test to_struct([[1, 2], [1, 2, 3]], ["col_name_0", "col_name_1"]) ==
        fill((col_name_0 = 1, col_name_1 = 2), 2)
    @test isequal(
        to_struct([[1, 2], [1, 2, 3]], fields),
        [(field_0 = 1, field_1 = 2, field_2 = missing), (field_0 = 1, field_1 = 2, field_2 = 3)]
    )
    lists = lazy(DataFrame((; lists = [[1, 1, 1], [0, 1, 0], [1, 0, 0]])))
    out = unnest(select(lists, Lists.to_struct(col("lists"), fields)), "lists")
    @test _st_same(collect(sum(out)), (field_0 = [2], field_1 = [2], field_2 = [1]))

    # py-polars: datatypes/test_struct.py::test_list_to_struct_19208
    df = DataFrame((; nested = Vector{@NamedTuple{a::Int}}[[(a = 1,)], [], [(a = 3,)]]))
    df = concat([slice(df, i, 1) for i in 0:2])
    @test isequal(
        _st_eval(df, Lists.to_struct(col("nested"), ["field_0"])),
        [(field_0 = (a = 1,),), (field_0 = missing,), (field_0 = (a = 3,),)]
    )

    # py-polars: datatypes/test_struct.py::test_struct_field_list_eval_17356
    # Upstream infers `car` as Null from the first row, which drops "Volvo" from the input.
    T = @NamedTuple{name::String, age::Int, car::Missing}
    df = DataFrame(
        (;
            items = [
                T[(name = "John", age = 30, car = missing)],
                T[(name = "Alice", age = 65, car = missing)],
            ],
        )
    )
    item = element()
    expr = _st_with(
        item, Strings.uppercase(_st_field("name", item)),
        fill_null(_st_field("car", item), lit("Mazda"))
    )
    @test _st_eval(df, Lists.apply(col("items"), expr)) ==
        [[(name = "JOHN", age = 30, car = "Mazda")], [(name = "ALICE", age = 65, car = "Mazda")]]
end

@testset "struct columns: group_by, over, sort and concat" begin
    # py-polars: datatypes/test_struct.py::test_struct_function_expansion
    df = DataFrame((; a = [1, 2, 3, 4], b = ["one", "two", "three", "four"], c = [9, 8, 7, 6]))
    out = with_columns(df, as_struct(cast(col("a"), UInt32), col("b")))
    @test nonmissingtype(Tables.schema(out).types[1]) <: NamedTuple{(:a, :b)}
    @test names(out) == ["a", "b", "c"]
    @test collect(out["a"]) == [(a = UInt32(i), b = df["b"][i]) for i in 1:4]
    @test eltype(_st_eval(out, _st_field("a", col("a")))) <: Union{Missing, UInt32}

    # py-polars: datatypes/test_struct.py::test_nested_struct
    l1 = select(
        DataFrame((; d = [1, 2, 3], e = ["foo", "bar", "biz"])), alias(as_struct(col("*")), "c")
    )
    l1 = with_columns(l1, alias(is_null(col("c")), "b"))
    l2 = select(l1, alias(as_struct(col("*")), "a"))
    T = nonmissingtype(only(Tables.schema(l2).types))
    @test fieldnames(T) == (:c, :b)
    @test nonmissingtype.(fieldtypes(T)) == nonmissingtype.(Tuple(Tables.schema(l1).types))

    # py-polars: datatypes/test_struct.py::test_nested_struct_sliced_append
    nest(id, code) = (_experience = (aaid = (id = id, namespace = (code = code,)),),)
    data = [nest("A", "alpha"), nest("B", "bravo"), nest("D", "delta")]
    df = DataFrame((; s = data))
    @test collect(concat([df, slice(df, 1, 2)])["s"]) == data[[1, 2, 3, 2, 3]]

    # py-polars: datatypes/test_struct.py::test_struct_group_by_field_agg_4216
    df = DataFrame((; a = [(b = 1,)], c = [0]))
    out = agg(group_by(df, col("c")), count(_st_field("b", col("a"))))
    @test _st_same(out, (c = [0], b = [1]))

    # py-polars: datatypes/test_struct.py::test_struct_any_value_get_after_append
    T = @NamedTuple{a::Int8, b::Int32}
    out = vstack(DataFrame((; s = T[(a = 1, b = 2)])), DataFrame((; s = T[(a = 2, b = 3)])))
    @test collect(out["s"]) == [(a = 1, b = 2), (a = 2, b = 3)]
    @test nonmissingtype.(Tables.schema(unnest(out, "s")).types) == (Int8, Int32)

    # py-polars: datatypes/test_struct.py::test_struct_categorical_5843
    df = with_columns(DataFrame((; foo = ["a", "b", "c", "a"])), cast_categorical(col("foo")))
    out = select(df, value_counts(col("foo"); sort = true))
    @test sort(collect(out["foo"])[2:3]) == [(foo = "b", count = 1), (foo = "c", count = 1)]
    @test collect(out["foo"])[1] == (foo = "a", count = 2)

    # py-polars: datatypes/test_struct.py::test_struct_null_count_strict_cast
    # (upstream casts to `Struct({"a": Categorical})`)
    out = select(
        DataFrame((; a = [missing])), alias(as_struct(cast_categorical(col("a"))), "s")
    )
    @test isequal(collect(out["s"]), [(a = missing,)])
    @test names(select(unnest(out, "s"), Selectors.categorical())) == ["a"]

    # py-polars: datatypes/test_struct.py::test_struct_concat_self_no_rechunk
    df = DataFrame((; A = [(a = 1,)]))
    out = concat([df, df])
    @test collect(out["A"]) == [(a = 1,), (a = 1,)]
    @test nonmissingtype(only(Tables.schema(out).types)) <: NamedTuple{(:a,)}

    # py-polars: datatypes/test_struct.py::test_sort_structs
    df = DataFrame((; sex = ["m", "f", "f", "f", "m", "m", "f"], age = [22, 38, 26, 24, 21, 46, 22]))
    out = unnest(select(df, sort(as_struct(col("sex"), col("age")))), "sex")
    @test out == sort(df, ["sex", "age"])
    @test _st_same(
        out, (sex = ["f", "f", "f", "f", "m", "m", "m"], age = [22, 24, 26, 38, 21, 22, 46])
    )

    # py-polars: datatypes/test_struct.py::test_struct_applies_as_map
    df = DataFrame((; id = [1, 1, 2], x = ["a", "b", "c"], y = ["d", "e", "f"]))
    @test _st_eval(df, over(as_struct(col("x"), col("y") + col("y")), col("id"))) ==
        [(x = "a", y = "dd"), (x = "b", y = "ee"), (x = "c", y = "ff")]

    # py-polars: datatypes/test_struct.py::test_struct_name_passed_in_agg_apply
    # (its first half needs `search_sorted`)
    df = DataFrame((; val = collect(-3:3), k = fill(0, 7)))
    counts = value_counts(col("val"); sort = true)
    out = agg(
        group_by(df, col("k")),
        alias(
            as_struct(
                alias(_st_field("val", counts), "val"), alias(_st_field("count", counts), "count")
            ), "val"
        ),
    )
    @test collect(out["k"]) == [0]
    @test sort(only(collect(out["val"]))) == [(val = v, count = 1) for v in -3:3]

    # py-polars: datatypes/test_struct.py::test_struct_filter_chunked_16498
    part(a) = DataFrame((; cat_a = fill(a, 5), cat_b = fill("b", 5)))
    df = concat([part("remove"), part("a")])
    df = with_columns(df, cast_categorical(col("cat_a")), cast_categorical(col("cat_b")))
    df = select(df, alias(as_struct(col("*")), "s"))
    out = filter(df, _st_field("cat_a") != lit("remove"))
    @test collect(out["s"]) == fill((cat_a = "a", cat_b = "b"), 5)

    # py-polars: datatypes/test_struct.py::test_struct_split_16536
    df = DataFrame((; s = [(a = (a = (a = 1,),),)], list = [[1]], int = [1]))
    out = filter(concat([df, df, df, df]), col("int") == 1)
    @test size(out) == (4, 3)
    @test collect(out["s"]) == fill((a = (a = (a = 1,),),), 4)

    # py-polars: datatypes/test_struct.py::test_struct_chunked_gather_17603
    df = select(
        DataFrame((; id = [0, 0, 1, 1], a = [0, 1, 2, 3])), col("id"),
        alias(as_struct(col("a")), "a")
    )
    df = concat([df, df])
    @test _st_eval(df, over(map_batches(identity, col("a")), col("id"))) ==
        [(a = i,) for i in [0, 1, 2, 3, 0, 1, 2, 3]]

    # py-polars: datatypes/test_struct.py::test_struct_outer_nullability_zip_18119
    b = when(col("int") >= 2, false, missing)
    result = when(
        col("int") >= 1,
        as_struct(alias(when(col("int") % 2 == 1, true, missing), "a"), alias(b, "b")), missing
    )
    out = collect(with_columns(lazy(DataFrame((; int = [0, 1, 2, 3]))), alias(result, "result")))
    @test isequal(
        collect(out["result"]),
        [missing, (a = true, b = missing), (a = missing, b = false), (a = true, b = false)]
    )
    @test collect(out["int"]) == [0, 1, 2, 3]

    # py-polars: datatypes/test_struct.py::test_struct_group_by_shift_18107
    p(lon) = (lon = lon, lat = lon - 10)
    df = DataFrame((; group = [1, 1, 1, 2, 2, 2], id = collect(1:6), value = p.(20:10:70)))
    out = agg(group_by(df, col("group"); maintain_order = true), shift(col("value"), -1))
    @test collect(out["group"]) == [1, 2]
    @test isequal(collect(out["value"]), [[p(30), p(40), missing], [p(60), p(70), missing]])

    # py-polars: datatypes/test_struct.py::test_struct_chunked_zip_18119
    T = Union{Missing, @NamedTuple{x::Missing}}
    nulls(name, n) = DataFrame(NamedTuple{(name,)}((T[missing for _ in 1:n],)))
    a = concat([nulls(:a, 2), nulls(:a, 2), nulls(:a, 1)])
    b = concat([nulls(:b, 4), nulls(:b, 1)])
    f = DataFrame((; f = Union{Missing, Bool}[missing for _ in 1:5]))
    df = hstack(a, [get_column(b, "b"), get_column(f, "f")])
    @test isequal(_st_eval(df, when(col("f"), col("a"), col("b"))), fill(missing, 5))

    # py-polars: datatypes/test_struct.py::test_struct_null_zip
    df = DataFrame((; int = @NamedTuple{x::Int}[]))
    out = select(df, when(lit(true), col("int"), col("int")))
    @test isempty(collect(out["int"]))
    @test Tables.schema(out).types == Tables.schema(df).types

    # py-polars: datatypes/test_struct.py::test_zfs_nullable_when_otherwise
    T = Union{Missing, @NamedTuple{}}
    o = (;)
    df = DataFrame(
        (; a = T[o, missing, o, o, missing], b = T[missing, o, missing, o, missing])
    )
    @test isequal(
        _st_eval(df, when(is_not_null(col("a")), col("a"), col("b"))), [o, o, o, o, missing]
    )
    @test isequal(
        _st_eval(df, when(is_null(col("a")), col("a"), col("b"))),
        [missing, missing, missing, o, missing]
    )

    # py-polars: datatypes/test_struct.py::test_zfs_row_encoding
    for n in [0, 1, 2, 13]
        df = DataFrame((; a = fill((;), n), x = Int8.(0:(n - 1))))
        out = collect(
            agg(group_by(lazy(df), col("a"), col("x")), min(col("*"))); engine = :streaming
        )
        @test names(out) == ["a", "x"]
        @test sort(collect(out["x"])) == collect(0:(n - 1))
        @test collect(out["a"]) == fill((;), n)
    end

    # py-polars: datatypes/test_struct.py::test_struct_reverse_outer_validity_19445
    df = DataFrame((; s = [(a = 1,), missing]))
    @test isequal(_st_eval(df, reverse(col("s"))), [missing, (a = 1,)])

    # py-polars: datatypes/test_struct.py::test_struct_reverse_chunked_25269
    T = Union{Missing, @NamedTuple{a::Missing}}
    df = DataFrame((; s = T[missing, (a = missing,)]))
    df = concat([slice(df, 0, 1), slice(df, 1, 1)])
    @test isequal(_st_eval(df, reverse(col("s"))), [(a = missing,), missing])

    # py-polars: datatypes/test_struct.py::test_struct_notagg_partial_sort_24499
    df = DataFrame((; g = [10, 10, 10], a = [2, 1, 3], b = [5, 4, 6]))
    s(a, b) = (a = a, b = b)
    for (l, r, expected) in [
            (sort(col("a")), col("b"), [s(1, 5), s(2, 4), s(3, 6)]),
            (col("a"), sort(col("b")), [s(2, 4), s(1, 5), s(3, 6)]),
            (sort(col("a")), sort(col("b")), [s(1, 4), s(2, 5), s(3, 6)]),
        ]
        out = agg(group_by(df, col("g")), alias(as_struct(l, r), "a"))
        @test (collect(out["g"]), collect(out["a"])) == ([10], [expected])
    end
end

@testset "struct columns: arithmetic and literals" begin
    # py-polars: datatypes/test_struct.py::test_struct_arithmetic_schema
    q = select(lazy(DataFrame((; A = [1], B = [2]))), as_struct(col("A")) - as_struct(col("B")))
    @test nonmissingtype(only(collect_schema(q).types)) <: NamedTuple{(:A,)}
    @test collect(collect(q)["A"]) == [(A = -1,)]

    # py-polars: datatypes/test_struct.py::test_struct_arithmetic_schema_match
    for T in (Int64, Float64)
        df = DataFrame((; a = T[10], b = T[20], c = T[30]))
        with_ab = with_columns(df, alias(as_struct(col("*")), "ab"))
        for rhs in (as_struct(col("c")), lit(7), lit(7.0)),
                op in (+, -, fld, /, mod, *),
                (d, lhs) in ((df, as_struct(col("a"))), (with_ab, col("ab")))
            q = select(lazy(d), op(lhs, rhs))
            @test collect_schema(q).types == collect_schema(lazy(collect(q))).types
        end
    end

    # py-polars: datatypes/test_struct.py::test_struct_field_dynint_nullable_16243
    out = select(DataFrame((;)), fill_null(lit(missing), as_struct(lit(42))))
    @test collect(out[1]) == [(literal = 42,)]

    # py-polars: datatypes/test_struct.py::test_empty_struct_raise
    @test_throws PolarsError select(DataFrame((;)), as_struct())

    # py-polars: datatypes/test_struct.py::test_named_exprs
    out = select(DataFrame((; a = [1])), as_struct(alias(col("a"), "b")))
    @test collect(out["b"]) == [(b = 1,)]

    # py-polars: datatypes/test_struct.py::test_struct_arithmetic_broadcast_21376
    low = (low = 1, mid = 2, up = 3)
    df = DataFrame((; struct1 = [low], list_struct = [[low, low]]))
    for empty_as_null in (false, true)
        out = select(
            explode(with_row_index(df, "index"), "list_struct"; empty_as_null),
            alias(col("struct1") + col("list_struct"), "add_struct"),
        )
        @test _st_same(out, (add_struct = fill((low = 2, mid = 4, up = 6), 2),))
    end
end

@testset "struct with_fields" begin
    # `pl.field(name)` is the field of the struct being modified, spelled here through that struct.
    # py-polars: datatypes/test_struct.py::test_struct_field
    T = @NamedTuple{name::String, age::Int, car::Union{Missing, String}}
    df = DataFrame(
        (; s = T[(name = "John", age = 30, car = missing), (name = "Alice", age = 65, car = "Volvo")])
    )
    @test _st_eval(
        df, _st_with(
            col("s"), Strings.uppercase(_st_field("name")),
            fill_null(_st_field("car"), lit("Mazda"))
        )
    ) == [(name = "JOHN", age = 30, car = "Mazda"), (name = "ALICE", age = 65, car = "Volvo")]

    # py-polars: datatypes/test_struct.py::test_struct_field_recognized_as_renaming_expr_16480
    q = select(
        lazy(DataFrame((; foo = ["bar"], my_struct = [(x = 1, y = 2)]))),
        _st_field("x", col("my_struct")),
    )
    @test _st_same(collect(select(q, "x")), (x = [1],))

    # py-polars: datatypes/test_struct.py::test_struct_wildcard_expansion_and_exclude
    # (its second half needs `pl.field("*")`)
    T = @NamedTuple{system_data::Union{Missing, String}, user_data::String}
    df = DataFrame(
        (;
            id = [1, 2],
            meta_data = T[(system_data = "to_remove", user_data = "keep"), (system_data = missing, user_data = "keep_")],
        )
    )
    q = select(lazy(df), _st_with(col("meta_data"), col("*")))
    S = nonmissingtype(only(collect_schema(q).types))
    @test fieldnames(S) == (:system_data, :user_data, :id, :meta_data)
    @test nonmissingtype.(fieldtypes(S)[1:3]) == (String, String, Int64)
    @test nonmissingtype(fieldtype(S, :meta_data)) <: NamedTuple{(:system_data, :user_data)}

    # py-polars: datatypes/test_struct.py::test_empty_struct_with_fields_21095
    df = DataFrame((; a = [(;), (;)]))
    @test _st_eval(df, _st_with(col("a"), alias(lit(42), "a"))) == fill((a = 42,), 2)
    @test isequal(_st_eval(df, _st_with(col("a"), alias(lit(missing), "a"))), fill((a = missing,), 2))

    # py-polars: datatypes/test_struct.py::test_struct_null_propagation_23955
    T = Union{Missing, @NamedTuple{b::Missing}}
    df = DataFrame((; a = T[(b = missing,), missing]))
    df = with_columns(df, alias(_st_with(col("a"), fill_null(_st_field("b", col("a")), lit(Int32(10)))), "c"))
    d = _st_eval(df, _st_field("b", col("c")))
    @test isequal(d, [10, missing])
    @test eltype(d) == Union{Missing, Int32}

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_col_and_field_alias
    x, a = _st_field("x"), col("a")
    plain = [1, 2, 3]
    cases = [
        (x, (x = [10, 20, 30],)),
        (a, (x = [10, 20, 30], a = plain)),
        (alias(a, "x"), (x = plain,)),
        (alias(a, "z"), (x = [10, 20, 30], z = plain)),
        (x + 1, (x = [11, 21, 31],)),
        (alias(x, "z") + 1, (x = [10, 20, 30], z = [11, 21, 31])),
        (a + x, (x = [10, 20, 30], a = [11, 22, 33])),
        (x + a, (x = [11, 22, 33],)),
        (alias(a, "z") + x, (x = [10, 20, 30], z = [11, 22, 33])),
        (alias(x, "z") + a, (x = [10, 20, 30], z = [11, 22, 33])),
    ]
    df = DataFrame((; a = plain, s = [(x = 10,), (x = 20,), (x = 30,)]))
    holed = select(
        df, [when(int_range(lit(0), Polars.len()) != 1, col(n), missing) for n in ("a", "s")]...
    )
    hole(v) = [v[1], missing, v[3]]
    for (expr, expected) in cases
        @test _st_same(unnest(select(df, _st_with(col("s"), expr)), "s"), expected)
        @test _st_same(unnest(select(holed, _st_with(col("s"), expr)), "s"), map(hole, expected))
    end

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_non_elementwise
    T = @NamedTuple{x::Int}
    df = DataFrame((; a = [1, 2, 3], s = Union{Missing, T}[(x = 10,), (x = 20,), missing]))
    for (expr, expected) in [
            (cum_sum(a), (x = [10, 20, missing], a = [1, 3, missing])),
            (cum_sum(x), (x = [10, 30, missing],)),
            (cum_sum(a) + x, (x = [10, 20, missing], a = [11, 23, missing])),
            (cum_sum(x) + a, (x = [11, 32, missing],)),
            (cum_sum(a) + Base.first(x), (x = [10, 20, missing], a = [11, 13, missing])),
            (cum_sum(x) + Base.first(a), (x = [11, 31, missing],)),
            (cum_sum(reverse(a)) + x, (x = [10, 20, missing], a = [13, 25, missing])),
            (cum_sum(reverse(x)) + a, (x = [missing, 22, missing],)),
        ]
        out = select(df, _st_with(col("s"), expr))
        @test ismissing(collect(out["s"])[3])
        @test _st_same(unnest(out, "s"), expected)
    end

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_multiple
    df = DataFrame(
        (; a = [1, 2, 3, missing], s = Union{Missing, T}[(x = 10,), (x = 20,), (x = 30,), missing])
    )
    out = select(
        df, _st_with(col("s"), a, x, alias(cum_sum(x), "y") + a, alias(reverse(x), "z") + a)
    )
    @test ismissing(collect(out["s"])[4])
    @test _st_same(
        unnest(out, "s"),
        (
            x = [10, 20, 30, missing], a = [1, 2, 3, missing], y = [11, 32, 63, missing],
            z = [missing, 32, 23, missing],
        )
    )

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_non_deterministic_24568
    # Naming `value_counts` again would evaluate it again, in another order, so it runs first.
    df = DataFrame((; x = [-1, -2, -2]))
    for _ in 1:10
        counted = select(df, value_counts(col("x")))
        out = unnest(select(counted, _st_with(col("x"), _st_field("count", col("x")) * 2)), "x")
        @test sort(collect(zip(collect(out["x"]), collect(out["count"])))) == [(-2, 4), (-1, 2)]
    end

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_group_by
    df = DataFrame((; g = [10, 10, 20], a = [1, 2, 5], s = [(x = 10,), (x = 20,), (x = 30,)]))
    xs(v) = [[(x = i,) for i in group] for group in v]
    for (expr, expected) in [
                (x, [[10, 20], [30]]),
                (alias(a, "x"), [[1, 2], [5]]),
                (x + lit(1), [[11, 21], [31]]),
                (x + a + lit(1), [[12, 23], [36]]),
                (x + cum_sum(a), [[11, 23], [35]]),
                (cum_sum(x) + a, [[11, 32], [35]]),
                (x + reverse(a), [[12, 21], [35]]),
                (reverse(x) + a, [[21, 12], [35]]),
                (x + Base.last(a), [[12, 22], [35]]),
                (Base.last(x) + a, [[21, 22], [35]]),
                (Base.first(x) + Base.last(a), [[12, 12], [35]]),
            ], maintain_order in (false, true)
        q = agg(group_by(lazy(df), col("g"); maintain_order), _st_with(col("s"), expr))
        out = collect(q)
        maintain_order || (out = sort(out, "g"))
        @test (collect(out["g"]), collect(out["s"])) == ([10, 20], xs(expected))
    end

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_group_by_scalar
    fs = Base.first(col("s"))
    fx = _st_field("x", fs)
    for (expr, expected) in [
                (fx, [10, 30]), (fx + Base.last(a), [12, 35]), (cum_sum(fx), [10, 30]),
                (reverse(fx), [10, 30]),
            ], maintain_order in (false, true)
        q = agg(group_by(lazy(df), col("g"); maintain_order), _st_with(fs, expr))
        out = collect(q)
        maintain_order || (out = sort(out, "g"))
        @test (collect(out["g"]), collect(out["s"])) == ([10, 20], [(x = i,) for i in expected])
    end

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_group_by_literal
    x42 = as_struct(alias(lit(42), "x"))
    g = DataFrame((; g = [10, 10, 20]))
    for (expr, value) in [(alias(lit(43), "x"), 43), (_st_field("x", x42), 42)]
        out = sort(agg(group_by(g, col("g")), _st_with(alias(x42, "s"), expr)), "g")
        @test _st_same(out, (g = [10, 20], s = [(x = value,), (x = value,)]))
    end

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_raises_on_duplicate_field_25207
    df1 = DataFrame((; a = [1], s = [(x = 1,)]))
    @test_throws PolarsError select(df1, _st_with(col("s"), a + 1, a - 1))

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_non_len_preserving
    df = DataFrame((; a = [1, 2, 3], s = [(x = 10,), (x = 10,), (x = 30,)]))
    u = unique(col("s"); maintain_order = true)
    @test _st_same(unnest(select(df, _st_with(u, _st_field("x", u) * 2)), "s"), (x = [20, 60],))

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_projection_pushdown
    df = DataFrame((; a = [1], b = [2]))
    q = select(
        with_columns(scan_parquet(write_temp_parquet(df)), alias(as_struct(col("a")), "s")),
        _st_with(col("s"), col("b")),
    )
    @test unnest(collect(q), "s") == df

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_nested_list_contains_struct
    T = @NamedTuple{a::Int, b::Int}
    L = Union{Missing, Vector{Union{Missing, T}}}
    df = DataFrame((; s = L[[(a = 1, b = 1), (a = 2, b = 3), missing], missing]))
    q = select(
        lazy(df), Lists.apply(col("s"), _st_with(element(), cum_sum(_st_field("a", element()))))
    )
    @test isequal(
        collect(collect(q)["s"]), [[(a = 1, b = 1), (a = 3, b = 3), missing], missing]
    )

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_nested_struct_contains_list
    T = @NamedTuple{a::Int, b::Vector{Union{Int, Missing}}}
    df = DataFrame((; s = Union{Missing, T}[(a = 1, b = [1, 2]), (a = 3, b = [3, missing]), missing]))
    q = select(lazy(df), _st_with(col("s"), Lists.apply(_st_field("b"), element() * element())))
    @test isequal(
        collect(collect(q)["s"]), [(a = 1, b = [1, 4]), (a = 3, b = [9, missing]), missing]
    )

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_nested_struct_contains_struct
    B = @NamedTuple{b_x::Int, b_y::Union{Missing, Int}}
    T = @NamedTuple{a::Int, b::Union{Missing, B}}
    rows = T[
        (a = 1, b = (b_x = 1, b_y = 1)), (a = 2, b = (b_x = 2, b_y = 2)),
        (a = 3, b = (b_x = 3, b_y = missing)), (a = 4, b = missing),
    ]
    df = DataFrame((; n = [1, 2, 3, 4, 5], s = Union{Missing, T}[rows; missing]))
    b = _st_field("b")
    inner = _st_with(b, alias(cum_sum(_st_field("b_x", b)), "b_z") + _st_field("b_y", b) + col("n"))
    out = collect(select(lazy(df), _st_with(col("s"), inner)))
    @test isequal(
        collect(out["s"]),
        [
            (a = 1, b = (b_x = 1, b_y = 1, b_z = 3)), (a = 2, b = (b_x = 2, b_y = 2, b_z = 7)),
            (a = 3, b = (b_x = 3, b_y = missing, b_z = missing)), (a = 4, b = missing), missing,
        ]
    )

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_chained
    T = @NamedTuple{x::Int}
    df = DataFrame((; a = [1, 2, missing], s = Union{Missing, T}[(x = 10,), (x = 20,), missing]))
    once = _st_with(col("s"), cum_sum(x) + a)
    @test isequal(
        _st_eval(df, _st_with(once, cum_sum(_st_field("x", once)) + a)),
        [(x = 12,), (x = 45,), missing]
    )

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_order_observe
    counts = value_counts(col("a"))
    sorted = sort(lazy(DataFrame((; a = [1, 1, 2]))), "a")
    @test occursin("SORT", explain(sorted))
    @test !occursin("SORT", explain(select(sorted, _st_with(counts, _st_field("count", counts) * 2))))

    # py-polars: datatypes/test_struct.py::test_with_fields_optimize_expr_fused_multiply_add_27233
    df = DataFrame((; s = [(x = 10, y = 11), (x = 20, y = 21)]))
    out = select(df, _st_with(col("s"), alias(x * lit(2) + _st_field("y"), "fma")))
    @test _st_same(unnest(out, "s"), (x = [10, 20], y = [11, 21], fma = [31, 61]))

    # py-polars: datatypes/test_struct.py::test_with_fields_agglist_in_over_unary_28674, ::test_with_fields_agglist_in_over_binary_28674
    lf = DataFrame((; g = ["a", "a", "b", "a", "b", "b"], x = [1, 2, 10, 3, 20, 30]))
    s = as_struct(alias(cum_sum(col("x")), "v"))
    v = _st_field("v", s)
    running = [1, 3, 10, 6, 30, 60]
    for (name, expr, values) in [
            ("abs", abs(v), running), ("double", v * 2, 2 .* running),
        ]
        out = select(lf, col("g"), alias(over(_st_with(s, alias(expr, name)), col("g")), "m"))
        ref = select(lf, col("g"), alias(over(as_struct(v, alias(expr, name)), col("g")), "m"))
        @test out == ref
        @test _st_same(
            unnest(out, "m"), NamedTuple{(:g, :v, Symbol(name))}((collect(lf["g"]), running, values))
        )
    end

    # py-polars: datatypes/test_struct.py::test_struct_with_fields_agglist_nulls_28674
    lf = DataFrame((; g = ["a", "b", "a", "b"], x = [1, missing, missing, 20]))
    out = select(lf, col("g"), alias(over(_st_with(s, alias(abs(v), "abs")), col("g")), "m"))
    @test _st_same(
        unnest(out, "m"),
        (g = ["a", "b", "a", "b"], v = [1, missing, missing, 20], abs = [1, missing, missing, 20])
    )
end
