# The Struct dtype. The `struct` expression namespace and `as_struct` are in structs.jl.

_st_eval(df, expr) = collect(select(df, alias(expr, "r"))["r"])
_st_field(name, s = col("s")) = Structs.field_by_name(s, name)
_st_with(s, exprs...) = Structs.with_fields(s, exprs...)
_st_same(df, expected::NamedTuple) =
    names(df) == [String(k) for k in keys(expected)] &&
    all(isequal(collect(df[String(k)]), v) for (k, v) in pairs(expected))
@testset "struct columns: construction and values" begin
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
    deep = (a_deep = 1, b_deep = (a_deeper = [1, 2, 4],))
    @test collect(DataFrame((; a = [1], b = [deep]))["b"]) == [deep]

    # py-polars: datatypes/test_struct.py::test_struct_cols
    nested = (
        struct_col = (inner = 1,), nested_struct_col = (struct_col = (inner = 1,),),
        list_of_struct_col = [(inner = 1,)],
        struct_list_struct_col = (list_struct_col = [(inner = 1,)],),
    )
    df = DataFrame(map(v -> [v], nested))
    for (name, value) in pairs(nested)
        @test collect(df[String(name)]) == [value]
    end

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

@testset "struct columns: unnest" begin
    # py-polars: datatypes/test_struct.py::test_zfs_construction, ::test_zfs_unnest
    for n in [0, 5]
        df = DataFrame((; a = fill((;), n)))
        @test length(collect(df["a"])) == n
        @test size(unnest(df, "a")) == (n, 0)
    end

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

    # py-polars: datatypes/test_struct.py::test_struct_is_in
    s1 = select(DataFrame((; x = [4, 3, 4, 9], y = [0, 4, 6, 2])), as_struct(col("x"), col("y")))
    s2 = select(DataFrame((; x = [4, 3, 5, 9], y = [0, 7, 6, 2])), as_struct(col("x"), col("y")))
    both = hstack(s1, [get_column(rename(s2, "x" => "o"), "o")])
    @test _st_eval(both, is_in(col("x"), implode(col("o")))) == [true, false, false, true]

    # py-polars: datatypes/test_struct.py::test_leaf_list_eq_19613
    @test DataFrame((; a = [1])) != DataFrame((; a = [(a = 1,)]))

    # py-polars: datatypes/test_struct.py::test_struct_cast_string_multiple_chunks_21650
    df = DataFrame((; a = [(a = 1, b = 2)]))
    @test _st_eval(concat([df, df]), cast(col("a"), String)) == ["{1,2}", "{1,2}"]
end

@testset "struct columns: unique of a list of structs" begin
    s(a, b) = (a = a, b = b)
    # py-polars: datatypes/test_struct.py::test_list_of_struct_unique
    df = DataFrame((; l = [[s(1, 11), s(2, 12), s(1, 11)]]))
    @test sort(only(_st_eval(df, Lists.unique(col("l"))))) == [s(1, 11), s(2, 12)]
end

@testset "struct columns: group_by of zero-field structs" begin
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
end

@testset "struct with_fields" begin
    # `pl.field(name)` is the field of the struct being modified, spelled here through that struct.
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
end
