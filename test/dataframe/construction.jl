import Arrow

# Element types for the "unmappable column type" testset at the bottom of this file. Defined at
# top level because a `struct` cannot be declared inside a `@testset` block.
mutable struct MutableColumnElement
    x::Int
end

struct ImmutableColumnElement
    x::Int
end

@testset "Base.show(io, ::MIME\"text/plain\", df::DataFrame) of a frame without rows" begin
    @test startswith(repr("text/plain", DataFrame((; a = Int[]))), "0×1 DataFrame")
end

@testset "DataFrame(series::AbstractVector{<:Series})" begin
    a = Series("a", [1, 2, 3])
    b = Series("b", ["x", "y", "z"])
    DataFrame([a, b])
    # the input series are cloned, not consumed
    @test collect(a) == [1, 2, 3]

    # an empty-named series falls back to "column_i" (0-based)
    unnamed = Series("", [true, false])
    df_unnamed = DataFrame([unnamed])
    @test Polars.names(df_unnamed) == ["column_0"]
    # Under the name it is given, the made-up one is in nobody's way.
    @test columns_of(DataFrame((; x = unnamed, column_0 = [2, 3]))) == (x = [true, false], column_0 = [2, 3])
    @test columns_of(DataFrame("column_1" => [2, 3], "x" => unnamed)) == (column_1 = [2, 3], x = [true, false])
    @test columns_of(DataFrame((; a = unnamed, b = unnamed))) == (a = [true, false], b = [true, false])
end

@testset "native_repr(df::DataFrame) -- polars' own Rust Display formatting" begin
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"]))
    @test contains(Polars.native_repr(df), "shape: (3, 2)")

    # Empty DataFrame doesn't crash and still reports its shape.
    empty_df = DataFrame((; a = Int[]))
    @test contains(Polars.native_repr(empty_df), "shape: (0, 1)")
end

@testset "bare all-missing column (Vector{Missing}) goes through group_by, filter and parquet" begin
    # survives a group_by/agg and a filter
    df_g = DataFrame((; g = ["a", "a", "b"], x = Vector{Missing}(missing, 3)))
    r = collect(agg(group_by(lazy(df_g), "g"), count(col("x"))))
    by_group = Dict(zip(r[:g], r[:x]))
    @test by_group == Dict("a" => UInt32(0), "b" => UInt32(0)) # count excludes nulls
    @test size(filter(df_g, is_null(col("x")))) == (3, 2)

    # round-trips through parquet
    path = write_temp_parquet(DataFrame((; x = Vector{Missing}(missing, 2))))
    @test isequal(collect(read_parquet(path)[:x]), [missing, missing])
end

@testset "columns that aren't `Vector`s (Tables.jl only promises AbstractVector)" begin
    df_range = DataFrame((; a = 1:3, b = ["x", "y", "z"]))
    @test size(df_range) == (3, 2)
    @test collect(df_range[:a]) == [1, 2, 3]

    # columns are fetched by name, in schema order, rather than by iteration order
    @test names(DataFrame((; z = [1], a = [2], m = [3]))) == ["z", "a", "m"]
end

@testset "round-tripping a Polars DataFrame back through the constructor" begin
    # `Tables.columns(::DataFrame)` returns a `DataFrameColumns`, which defines no `iterate`, so
    # feeding a `DataFrame` back in only works if the constructor goes through the Tables.jl
    # `AbstractColumns` interface rather than iterating the columns object.
    original = DataFrame(
        (;
            i = [1, 2, 3],
            s = ["a", "b", "c"],
            f = [1.5, 2.5, 3.5],
            n = [1, missing, 3],
            d = [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)],
        )
    )

    copy_of = DataFrame(original)
    @test names(copy_of) == names(original)
    @test copy_of == original

    # ... and through the columns object explicitly, the way a generic Tables.jl sink would
    @test DataFrame(Tables.columns(original)) == original
    @test DataFrame(Tables.columntable(original)) == original
end

@testset "an unmappable column type raises a catchable error" begin
    # No Arrow type at all, one polars has no dtype for, and two types in one column.
    @test_throws ArgumentError DataFrame((; x = [big(1)]))
    @test_throws ArgumentError DataFrame((; x = [v"1.0"]))
    @test_throws ArgumentError DataFrame((; x = Any[1, "two"]))
    # As in Python, a column of no values, or a list of them, has nulls, since there is no type to tell.
    @test eltype(DataFrame((; x = Any[]))["x"]) == Missing
    @test isequal(collect(DataFrame((; x = [[], []]))["x"]), [[], []])
    @test isequal(collect(DataFrame([(a = 1, b = []), (a = 2, b = [3])])["b"]), [[], [3]])
    @test collect(select(DataFrame((; a = [1])), is_in(col("a"), []))["a"]) == [false]

    # A struct is a struct column, mutable or not: its fields are copied at construction.
    m = MutableColumnElement(1)
    df = DataFrame((; m = [m], i = [ImmutableColumnElement(2)]))
    m.x = 3
    @test df[:m][1] == (x = 1,)
    @test df[:i][1] == (x = 2,)
end

@testset "columns of different lengths are an error, whichever is longer" begin
    # A longer later column used to be cut to the length of the first without a word.
    @test_throws "column z has 4 rows, but column x has 3" DataFrame((; x = [1, 2, 3], z = [1, 2, 3, 4]))
    @test_throws "column z has 2 rows, but column x has 3" DataFrame((; x = [1, 2, 3], z = ["a", "b"]))
    @test_throws "column z has 2 rows, but column x has 0" DataFrame((; x = Int[], z = [1, 2]))
end

@testset "column types beyond plain Vectors" begin
    @test isequal(collect(DataFrame((; x = Any[1, missing]))[:x]), [1, missing])
    @test collect(DataFrame((; x = Float16[1.5]))[:x]) == Float16[1.5]
    @test collect(DataFrame((; x = split("a b")))[:x]) == ["a", "b"]
    @test DataFrame((; x = [(1, "a"), (2, "b")]))[:x][2] == NamedTuple{(Symbol(1), Symbol(2))}((2, "b"))
    # A dictionary with names is a struct. With other keys, it is a list of its pairs.
    @test DataFrame((; x = [Dict("k" => 1)]))[:x][1] == (; k = 1)
    @test DataFrame((; x = [Dict(2 => 1)]))[:x][1] == [(key = 2, value = 1)]
    @test names(DataFrame((;))) == String[]

    # Dates a nanosecond DateTime could not hold.
    far = [DateTime(1600), DateTime(9999, 12, 31)]
    @test collect(DataFrame((; far))[:far]) == far
end

@testset "an Arrow.jl table makes the same DataFrame as the columns it was written from" begin
    source = (;
        i = [1, 2, 3], f = [1.5, missing, 2.5], b = [true, false, true],
        s = ["a", "é", "a string longer than twelve bytes"], d = Date(2024) .+ Day.(0:2),
        t = DateTime(2024) .+ Hour.(0:2), l = [[1], [2, 3], Int[]], n = [(a = i, b = "x") for i in 1:3],
    )
    df = DataFrame(source)
    @test DataFrame(Arrow.Table(take!(Arrow.tobuffer(source)))) == df
    # and one written from a DataFrame comes back as it was
    @test DataFrame(Arrow.Table(take!(Arrow.tobuffer(df)))) == df
end

@testset "a DateTime column joins and compares with one polars made" begin
    t = [DateTime(2024, 1, d) for d in 1:3]
    df = DataFrame((; t, v = 1:3))
    made = select(df, cast_datetime(cast(col("t"), Int64)) |> alias("t"), col("v") |> alias("w"))
    @test collect(sort(innerjoin(df, made, "t"), "v")[:w]) == 1:3
    # `lit(::DateTime)` is a nanosecond value, so that comparing never truncates the column
    fine = select(df, Dt.cast_time_unit(col("t"); time_unit = :ns) + cast(lit(1), Dates.Nanosecond) |> alias("t"))
    @test size(filter(fine, col("t") > lit(t[1])), 1) == 3
end

@testset "expressions of unequal lengths are an error" begin
    # a `select` whose expressions produce mismatched row counts is a clean PolarsError, not a
    # process abort (py-polars test_raise_invalid_shape_19108)
    df = DataFrame((; foo = [1, 2], bar = [3, 4]))
    @test_throws PolarsError select(df, head(col("foo"), 0), head(col("bar"), 1))
end

@testset "a column backed by something other than a Vector" begin
    m = [1 2; 3 4]
    @test collect(DataFrame(Tables.table(m))[2]) == [2, 4]
    @test collect(DataFrame((; x = view(m, :, 1)))[:x]) == [1, 3]
    @test collect(DataFrame((; x = view(m, 2, :)))[:x]) == [3, 4]
    @test collect(DataFrame((; x = view(reshape(1:4, 2, 2), :, 2)))[:x]) == [3, 4]
    @test collect(DataFrame((; x = vec(m)))[:x]) == [1, 3, 2, 4]
    @test collect(DataFrame((; x = reinterpret(Int64, [1.0])))[:x]) == [reinterpret(Int64, 1.0)]

    # memory that is only valid for as long as the array that wraps it
    function wrapped()
        ptr = Ptr{Int64}(Libc.malloc(800))
        a = unsafe_wrap(Array, ptr, (50, 2))
        a .= 7
        finalizer(_ -> (unsafe_store!.(ptr .+ 8 .* (0:99), -1); Libc.free(ptr)), a)
        return DataFrame((; x = view(a, :, 2)))
    end
    df = wrapped()
    GC.gc(); GC.gc()
    @test collect(df[:x]) == fill(7, 50)
end

@testset "columns that are Series keep the dtype polars has them in" begin
    df = DataFrame((; i = [1_234_567, missing], s = ["a", "b"]))
    df = select(
        df, cast_datetime(col("i"); time_unit = :ns) |> alias("t"), cast_categorical(col("s")) |> alias("c"),
        cast_decimal(col("i"), 12, 2) |> alias("d"), col("s"),
    )
    @test Polars.native_repr(DataFrame(df)) == Polars.native_repr(df)

    # with columns of Julia values in between, and under other names
    mixed = DataFrame((; x = [1, 2], t = df[:t], c2 = df[:c], y = ["p", "q"], again = df[:t]))
    @test names(mixed) == ["x", "t", "c2", "y", "again"]
    @test names(df) == ["t", "c", "d", "s"]
    @test Polars.native_repr(select(mixed, col("t"), col("c2") |> alias("c"))) ==
        Polars.native_repr(select(df, "t", "c"))
    @test isequal(collect(mixed[:again]), collect(df[:t]))
    @test collect(mixed[:y]) == ["p", "q"]
    @test names(DataFrame((; b = df[:s], s = df[:c]))) == ["b", "s"]

    @test_throws PolarsError DataFrame((; t = df[:t], z = [1, 2, 3]))
end

@testset "Julia types without an Arrow type of the same name" begin
    days = Date(2024, 1, 3) .- [Date(2024, 1, 1), Date(2024, 1, 2)]
    @test eltype(days) == Day
    @test collect(DataFrame((; days))[:days]) == [Millisecond(Day(2)), Millisecond(Day(1))]
    @test isequal(collect(DataFrame((; x = [Hour(1), missing]))[:x]), [Millisecond(Hour(1)), missing])
    @test DataFrame((; x = [(w = Week(1), m = [Minute(1)])]))[:x][1] ==
        (w = Millisecond(Week(1)), m = [Millisecond(Minute(1))])
    @test collect(DataFrame((; x = [pi, pi]))[:x]) == [Float64(pi), Float64(pi)]
end

@testset "a column that can't be read is shown as the text polars casts it to" begin
    # Such as a Datetime with a time zone, without TimeZones.jl. The tests load it, so the text of others.
    df = select(DataFrame((; x = [1.5, missing], l = [[1, 2], [3, 4]])), col("x"), Lists.to_array(col("l"), 2))
    @test isequal(collect(Polars._TextColumn(df, "x")), ["1.5", missing])
    @test collect(Polars._TextColumn(df, "l")) == ["(not readable)", "(not readable)"] # there is no such cast
    # as part of a table, where the type of such a column is `Any`
    table = Polars._TextTable(df, names(df), [Any, Any])
    @test isequal([table[i, j] for i in 1:2, j in 1:2], ["1.5" "(not readable)"; missing "(not readable)"])
end

@testset "Null columns are `Missing`, and can be stored again" begin
    df = DataFrame((; a = [missing, missing]))
    @test eltype(df[:a]) == Missing
    @test collect(df[:a]) isa Vector{Missing}
    @test ismissing(df[:a][2])
    @test Tables.schema(df).types == (Missing,)
    @test size(DataFrame((; a = collect(df[:a])))) == (2, 1)
    @test size(DataFrame(Tables.rowtable(df))) == (2, 1)
    @test collect(DataFrame((; a = Missing[]))[:a]) isa Vector{Missing}
    nested = [[missing], Missing[]]
    @test isequal(collect(DataFrame((; a = nested))[:a]), nested)
    @test isequal(collect(DataFrame((; a = [(; x = missing, y = 1)]))[:a]), [(; x = missing, y = 1)])
end

@testset "Symbols and characters are stored as strings" begin
    stored(v) = collect(DataFrame((; a = v))[:a])
    @test stored([:x, :é]) == ["x", "é"]
    @test isequal(stored(['a', missing, '∀']), ["a", missing, "∀"])
    @test stored([[:x], Symbol[]]) == [["x"], String[]]
    @test stored([(; s = :x)]) == [(; s = "x")]
    @test stored([Dict(:k => :v)]) == [(; k = "v")]
    @test stored([Dict('k' => :v)]) == [[(; key = "k", value = "v")]]
end

@testset "A column of mixed types gets the type they have in common" begin
    stored(v) = collect(DataFrame((; a = v))[:a])
    @test stored(Any[1, 2.5]) == stored(Real[1, 2.5]) == [1.0, 2.5]
    @test eltype(stored(Any[Int8(1), Int16(2)])) == Int16
    @test isequal(stored(Any[true, missing, 2]), [1, missing, 2])
    @test stored(Any[SubString("abc", 1, 2), "q", :z]) == ["ab", "q", "z"]
    @test stored(Any[Date(2020), DateTime(2021)]) == [DateTime(2020), DateTime(2021)]
    @test stored(Any[Second(1), Microsecond(5)]) == [Second(1), Microsecond(5)]
    @test isequal(stored([Any[1, 2.5], Any[missing], Any[]]), [[1.0, 2.5], [missing], []])
    @test stored(Any[view([1, 2], 1:1), [2.5], 1:2]) == [[1.0], [2.5], [1.0, 2.0]]
    # rows whose fields differ in type
    @test stored([(; a = 1), (; a = 2.5)]) == [(; a = 1.0), (; a = 2.5)]
    @test isequal(stored([(; a = [1]), (; a = [missing]), (; a = missing)]), [(; a = [1]), (; a = [missing]), (; a = missing)])
    @test isequal(stored([Dict("a" => 1), Dict("b" => 2.5)]), [(; a = 1, b = missing), (; a = missing, b = 2.5)])
    @test isequal(stored([(; a = 1), (; b = 2)]), [(; a = 1, b = missing), (; a = missing, b = 2)])
    @test stored([Dict{String, Any}("a" => 1, "b" => "x")]) == [(; a = 1, b = "x")]
    for bad in (Any[1, "a"], Any[(; a = Any[1, "x"])], [Dict{Int, Any}(1 => 1, 2 => "x")])
        e = try
            DataFrame((; a = bad))
        catch e
            e
        end
        @test e isa ArgumentError && occursin("in common", e.msg)
    end
end

@testset "a frame from pairs" begin
    df = DataFrame((; a = [1, 2], b = ["x", missing]))
    @test DataFrame("a" => [1, 2], "b" => ["x", missing]) == df
    @test DataFrame([:a => [1, 2], :b => ["x", missing]]) == df
    @test DataFrame(["a" => df["a"]]) == select(df, "a")
    @test_throws ArgumentError DataFrame("a" => [1], "a" => [2])
    # pairs that aren't columns are rows, as for any other table
    @test names(DataFrame([1 => 2, 3 => 4])) == ["first", "second"]
end

@testset "nothing is no null, and the error says what is" begin
    @test_throws "missing" DataFrame((; a = [1, nothing, 3]))
    @test_throws "missing" DataFrame((; a = Union{Missing, Nothing}[nothing, missing]))
end

@testset "rows with other fields, and single values" begin
    # As in Python, the rows are combined, with nulls where one has no such field.
    for rows in (
            [(a = 1, b = "x"), (a = 2, c = 1.5)], [Dict("a" => 1, "b" => "x"), Dict("a" => 2, "c" => 1.5)],
            [Dict(:a => 1, :b => "x"), Dict(:a => 2, :c => 1.5)],
        )
        df = DataFrame(rows)
        @test Set(names(df)) == Set(["a", "b", "c"])
        @test collect(df["a"]) == [1, 2] && isequal(collect(df["b"]), ["x", missing]) && isequal(collect(df["c"]), [missing, 1.5])
    end
    # A `Dict` has no order, so its names are sorted.
    many = Dict(name => [1] for name in ["q", "b", "z", "a", "m"])
    @test names(DataFrame(many)) == names(DataFrame([Dict(name => 1 for name in keys(many))])) == ["a", "b", "m", "q", "z"]
    @test fieldnames(typeof(DataFrame((; s = [Dict("z" => 1, "a" => 2)]))["s"][1])) == (:a, :z)
    # An integer and a float are floats, and a number and a string are strings, among the rows only.
    @test collect(DataFrame([(a = 1,), (a = 2.5,)])["a"]) == [1.0, 2.5]
    @test collect(DataFrame([(a = 1,), (a = "x",)])["a"]) == ["1", "x"]
    # A single value fills the column.
    df = DataFrame((; a = [1, 2], b = "x", c = missing, d = 1.5, e = Date(2024)))
    @test collect(df["b"]) == ["x", "x"] && isequal(collect(df["c"]), [missing, missing]) && collect(df["d"]) == [1.5, 1.5]
    @test collect(df["e"]) == [Date(2024), Date(2024)]
    @test size(DataFrame((; a = 1, b = "x"))) == (1, 2)
    # `nothing` isn't a null
    @test_throws "Use `missing` for a null" DataFrame((; a = [[1, 2], [nothing]]))
    @test_throws "use `missing` for a null" DataFrame((; a = nothing))
end

@enum ConstructionColor red green blue

@testset "the values of an @enum" begin
    df = DataFrame((; color = [green, missing, red], n = 1:3))
    @test isequal(collect(df["color"]), ["green", missing, "red"])
    @test collect(sort(df, "color"; nulls_last = true)["n"]) == [3, 1, 2] # in the order of the enum, not of the alphabet
    @test collect(filter(df, col("color") == green)["n"]) == [1]
    @test collect(filter(df, is_in(col("color"), [red, blue]))["n"]) == [3]
    @test collect(filter(df, col("color") < green)["n"]) == [3]
    @test isequal(collect(Series("c", [red, missing])), ["red", missing])
    @test isempty(collect(filter(df, col("color") == "purple")["n"])) # which is not in the enum
    @test_throws PolarsError filter(df, col("color") < "purple")
    @test collect(DataFrame((; a = [[red], [blue, green]]))["a"]) == [["red"], ["blue", "green"]]
end

@testset "a name with a NUL character" begin
    df = select(DataFrame((; a = [1], c = [2])), alias(col("a"), "a\0b"), col("c"))
    @test names(df) == ["a\0b", "c"]
    @test collect(df["a\0b"]) == [1] && collect(df[1]) == [1]
    @test names(select(df, col("a\0b") + 1)) == ["a\0b"]
    @test collect(select(df, as_struct(col("a\0b"), col("c")) |> alias("s"))["s"])[1] == NamedTuple{(Symbol("a\U10ffff" * "b"), :c)}((1, 2))
    # What Tables.jl calls the column is a name for it too.
    row = NamedTuple{(Symbol("a\U10ffff" * "b"), :c)}((1, 2))
    @test Tables.columntable(df) == map(value -> [value], row) && Tables.rowtable(df) == [row] && df[1, :] == row
    @test collect(Tables.getcolumn(df, first(Tables.columnnames(df)))) == [1]
    @test occursin("Int64", sprint(show, MIME"text/plain"(), df))
    @test Polars._TextTable(df, names(df), [Any, Any])[1, 1] == "1" # as for a column that can't be read
end

@testset "types that polars doesn't have" begin
    for (values, message) in (
            [Month(1)] => "a `Month` can't be a value of a column", [Year(1), missing] => "a `Year` can't be",
            [Set([1])] => "`collect` it for a list", [col("a")] => "a `Polars.Expr` can't be", [sin] => "can't be a value of a column",
            [DataFrame((; a = [1]))] => "a `DataFrame` can't be",
        )
        @test_throws ArgumentError DataFrame((; a = values))
        @test_throws message DataFrame((; a = values))
        @test_throws message Series("a", values)
    end
end

# py-polars: constructors/test_constructors.py, constructors/test_dataframe.py
@testset "schema: names and types" begin
    columns = (; a = [1, 2, missing], b = ["x", "y", "z"])
    types(df) = [nonmissingtype(T) for T in Tables.schema(df).types]

    df = DataFrame(; schema = ["a" => Int64, "b" => String, "c" => Vector{Float32}, "d" => DateTime, "e" => Date])
    @test size(df) == (0, 5) && names(df) == ["a", "b", "c", "d", "e"]
    @test types(df) == [Int64, String, Vector{Union{Missing, Float32}}, DateTime, Date]
    @test names(DataFrame(; schema = (a = Int64, b = String))) == ["a", "b"]
    @test names(DataFrame((;); schema = ["a", "b"])) == names(DataFrame([]; schema = (a = Int8, b = Date))) == ["a", "b"]
    only_names = DataFrame(; schema = ["a", "b"])
    @test size(only_names) == (0, 2) && names(only_names) == ["a", "b"] && types(only_names) == [Union{}, Union{}]
    @test types(DataFrame(; schema = ["a", "b"], schema_overrides = (; a = Int8), strict = false)) == [Int8, Union{}]
    @test size(DataFrame(nothing; schema = (; a = Int8))) == (0, 1) && size(DataFrame(nothing)) == (0, 0)
    # Next to others, it is a column like any other if it has no types. So it is if it can't be a schema.
    @test DataFrame(; schema = ["x", "y"], n = [1, 2]) == DataFrame((; schema = ["x", "y"], n = [1, 2]))
    @test names(DataFrame(; schema = [1, 2])) == ["schema"]
    @test names(DataFrame(; a = [1], schema = ["b"], schema_overrides = (; b = Int8))) == ["b"]
    @test names(DataFrame(; strict = [true])) == ["strict"]
    @test DataFrame(; a = [1, 2], schema = (; a = Int8)) == DataFrame((; a = Int8[1, 2]))

    # The names of the data give it the order of the schema. Others are new names.
    df = DataFrame(columns; schema = (b = String, a = Int8))
    @test names(df) == ["b", "a"] && types(df) == [String, Int8] && isequal(collect(df["a"]), columns.a)
    @test names(DataFrame(columns; schema = ["b", "a"])) == ["b", "a"]
    @test isequal(DataFrame(columns; schema = ["p", "q"]), DataFrame((; p = columns.a, q = columns.b)))
    @test names(DataFrame(columns; schema = ["a", "q"])) == ["a", "q"]
    @test types(DataFrame(columns; schema = ["p" => Int32, "q" => String])) == [Int32, String]
    @test types(DataFrame(columns; schema = (a = nothing, b = String))) == [Int64, String]
    @test names(DataFrame(columns; schema = Dict("b" => String, "a" => Int8))) == ["a", "b"]
    for schema in (["a"], ["a", "b", "c"], (; a = Int64), (a = Int64, c = String), (a = Int64, b = String, c = Int8), ["a", "a"], Dict("x" => Int8, "y" => Int8))
        @test_throws ArgumentError DataFrame(columns; schema)
    end
    for schema in ("a", [1, 2], ["a" => "Int64", "b" => 1])
        @test_throws "`schema` has the names of the columns" DataFrame(columns; schema)
    end

    @test types(DataFrame(columns; schema_overrides = Dict("a" => UInt8))) == [UInt8, String]
    @test isequal(DataFrame(columns; schema_overrides = Dict("nope" => UInt8)), DataFrame(columns))
    @test types(DataFrame(columns; schema = ["p", "q"], schema_overrides = ["p" => Float64])) == [Float64, String]

    # each kind of data
    @test names(DataFrame([[1, 2], ["x", "y"]]; schema = ["a", "b"])) == ["a", "b"]
    @test types(DataFrame([1, 2, 3]; schema = ["a" => Int8])) == [Int8]
    @test names(DataFrame([1 2; 3 4]; schema = ["a", "b"])) == ["a", "b"]
    @test types(DataFrame(["a" => [1], "b" => [2]]; schema = (a = Int8, b = Int16))) == [Int8, Int16]
    @test types(DataFrame("a" => [1], "b" => [2]; schema_overrides = (; b = Int16))) == [Int64, Int16]
    @test names(DataFrame([Series("x", [1]), Series("y", [2])]; schema = ["a", "b"])) == ["a", "b"]
    @test types(DataFrame(DataFrame(columns); schema = (a = Int8, b = String))) == [Int8, String]
    # Those of a frame or a vector of `Series` get the names by position, as in Python, and those of a table by name.
    swapped, renamed = DataFrame((; b = [3, 4], a = [1, 2])), DataFrame((; b = [1, 2], a = [3, 4]))
    @test DataFrame((; a = [1, 2], b = [3, 4]); schema = ["b", "a"]) == swapped
    @test DataFrame("a" => [1, 2], "b" => [3, 4]; schema = ["b", "a"]) == swapped
    @test DataFrame(DataFrame((; a = [1, 2], b = [3, 4])); schema = ["b", "a"]) == renamed
    @test DataFrame([Series("a", [1, 2]), Series("b", [3, 4])]; schema = ["b", "a"]) == renamed
    @test types(DataFrame(renamed; schema = (a = Int8, b = Int16))) == [Int8, Int16]
    @test DataFrame(renamed; schema = Dict("a" => Int64, "b" => Int64)) == renamed # which has no order
    @test types(DataFrame(Series("a", [1]); schema = (; a = Int8))) == [Int8]
end

@testset "schema: rows" begin
    records = [Dict("a" => 1, "b" => "x"), Dict("a" => 2, "c" => 1.5)]
    # The fields by name, in this order, and `missing` for one that isn't there.
    df = DataFrame(records; schema = (c = Float32, a = Int8, z = String))
    @test isequal(df, DataFrame((; c = [missing, 1.5f0], a = Int8[1, 2], z = [missing, missing])))
    @test nonmissingtype(eltype(df["z"])) == String
    @test names(DataFrame(records; schema = ["a", "c"])) == ["a", "c"]
    @test size(DataFrame(records; schema = ["p", "q"])) == (2, 2)
    @test eltype(DataFrame([(; a = 1), (; a = 2)]; schema_overrides = Dict("a" => Float64))["a"]) == Float64

    # Those of a tuple have no names.
    for schema in (["a" => Int8, "b" => String], (a = Int8, b = String))
        @test DataFrame([(1, "x"), (2, "y")]; schema) == DataFrame((; a = Int8[1, 2], b = ["x", "y"]))
    end
end

@testset "schema: conversions" begin
    converted(values, T; options...) = collect(DataFrame((; a = values); schema = (; a = T), options...)["a"])
    @test converted([1.0, 2.0], Int64) == [1, 2] && converted([true, false], Int8) == [1, 0]
    @test isequal(converted([missing, missing], Int64), [missing, missing])
    @test isempty(converted([], Vector{Int8}))
    @test isequal(converted([[1], missing, [2, 3]], Vector{Float64}), [[1.0], missing, [2.0, 3.0]])
    @test converted([(x = 1, y = "p")], @NamedTuple{x::Int8, y::String}) == [(x = Int8(1), y = "p")]
    @test eltype(converted([dec"1.25"], Decimal{10, 2})) == Decimal{10, 2, Int128}
    # Text is read as a date or a time.
    @test isequal(converted(["2024-01-02", missing], Date), [Date(2024, 1, 2), missing])
    @test converted(["2024-01-02 03:04:05"], DateTime) == [DateTime(2024, 1, 2, 3, 4, 5)]
    @test converted(["03:04:05"], Time) == [Time(3, 4, 5)]
    @test converted([Date(2024)], DateTime) == [DateTime(2024)]

    # A value that doesn't fit is an error, or missing.
    @test_throws PolarsError converted([300], Int8)
    @test isequal(converted([300, 1], Int8; strict = false), [missing, 1])
    @test_throws PolarsError converted(["1", "x"], Int64)
    @test isequal(converted(["1", "x"], Int64; strict = false), [1, missing])
    @test_throws PolarsError converted(["x"], Date)
    # A fraction isn't cut off without a word.
    @test_throws "aren't whole" converted([1.5, 2.0], Int64)
    @test converted([1.5, 2.0], Int64; strict = false) == [1, 2]
    @test_throws "aren't whole" converted([dec"1.50"], Int64)
    @test_throws "aren't whole" converted([[1.5, 2.0], missing], Vector{Int8})
    @test_throws "aren't whole" converted([[(x = 1.5,)]], Vector{@NamedTuple{x::Int8}})
    @test converted([dec"2.00"], Int64) == [2] && isequal(converted([[1.0], missing, Float64[]], Vector{Int8}), [[1], missing, Int8[]])
    @test converted([(x = 1.0, y = 0.1)], @NamedTuple{x::Int8, y::Float32}) == [(x = Int8(1), y = 0.1f0)]
    # As in Python
    @test isequal(converted([" 1", "1.0", "1e2", "0x10", "+5"], Int64; strict = false), [missing, 1, 100, missing, 5])
    @test converted(["9007199254740993"], Int64; strict = false) == [9007199254740993]
    @test isequal(converted(["true", "false", "x"], Bool; strict = false), [true, false, missing])
    @test_throws PolarsError converted([NaN], Int8)
    @test_throws ArgumentError converted([1], Vector)
end

@testset "strict = false: values without a common type" begin
    text(values; options...) = collect(DataFrame((; a = values); strict = false, options...)["a"])
    @test_throws "single element type" DataFrame((; a = [1, "x"]))
    @test text([1, "x"]) == ["1", "x"] && text(["x", 1.5, true]) == ["x", "1.5", "true"]
    @test isequal(text([Date(2024, 1, 2), missing, 1]), ["2024-01-02", missing, "1"])
    @test text([(; a = 1), "x"]) == ["{1}", "x"]
    @test isequal(text([1.5, "x"]; schema = (; a = Int64)), [1, missing])
    @test isequal(text([1, "2", "x"]; schema_overrides = (; a = Float32)), [1, 2, missing])
    # each kind of data
    @test DataFrame("a" => [1, "x"]; strict = false) == DataFrame([[1, "x"]], ["a"]; strict = false) == DataFrame((; a = ["1", "x"]))
    @test collect(DataFrame([Dict("a" => 1), Dict("a" => Date(2024))]; strict = false)["a"]) == ["1", "2024-01-01"]
    # What isn't a value at all is still an error.
    @test_throws "use `missing` for a null" text([1, nothing])
    @test_throws ArgumentError text([1, sin])
    # With columns as keywords too: a single `Bool` can only be the option.
    @test names(DataFrame(; a = [1, 2], strict = false)) == ["a"]
    @test collect(DataFrame(; a = [1, "x"], strict = false)["a"]) == ["1", "x"]
    @test names(DataFrame(; a = [1, 2], strict = [true, false])) == ["a", "strict"]
end

@testset "a vector of pairs whose type doesn't say what they are" begin
    expected = DataFrame((; a = [1, 2], b = ["x", missing]))
    @test isequal(DataFrame(["a" => [1, 2], "b" => ["x", missing]]), expected)
    @test isequal(DataFrame(Pair{String}["a" => [1, 2], "b" => ["x", missing]]), expected)
    @test isequal(DataFrame(Any["a" => [1, 2], :b => ["x", missing]]), expected)
    @test isequal(DataFrame([name => collect(expected[name]) for name in names(expected)]), expected)
    @test isequal(DataFrame(Pair[name => expected[name] for name in names(expected)]), expected)
    @test names(DataFrame(Pair{String}["a" => [1], "b" => [2]]; schema = ["x", "y"])) == ["x", "y"]
    # rows, for Tables.jl
    @test names(DataFrame(Pair{String}["a" => 1, "b" => 2.5])) == ["first", "second"]
    @test DataFrame(Any[(; a = 1), (; a = 2)]) == DataFrame((; a = [1, 2]))
end

@testset "strict = false: lists without a common type" begin
    df = DataFrame((; a = [[1], ["x"]]); strict = false)
    @test collect(df["a"]) == [["1"], ["x"]]
    df = DataFrame((; a = [[1, missing], missing, ["x", 2.5], []]); strict = false)
    @test isequal(collect(df["a"]), [["1", missing], missing, ["x", "2.5"], []])
    @test_throws ArgumentError DataFrame((; a = [[1], ["x"]]))
end

@testset "frames with 0.0 and -0.0 are equal" begin
    for (a, b) in ([0.0, 1.0] => [-0.0, 1.0], [0.0, missing] => [-0.0, missing], [[0.0]] => [[-0.0]], [(; x = 0.0)] => [(; x = -0.0)])
        @test DataFrame((; a)) == DataFrame((; a = b)) && hash(DataFrame((; a))) == hash(DataFrame((; a = b)))
    end
    # Also next to whole numbers
    zeros = [DataFrame((; a = [zero])) for zero in (0, 0.0, -0.0, Int8(0), -0.0f0)]
    @test all(a == b for a in zeros for b in zeros) && allequal(hash.(zeros))
    @test DataFrame((; a = [NaN, missing])) == DataFrame((; a = [NaN, missing]))
    @test DataFrame((; a = [[1.0]])) != DataFrame((; a = [[1.0, 2.0]])) && DataFrame((; a = [0.0])) != DataFrame((; a = [missing]))
end

struct WideInside
    a::Int
    b::Union{Missing, Int128}
end
struct WideFurtherInside
    inside::WideInside
end
struct NotWide
    price::Decimal{10, 2, Int64}
    at::DateTime
end

@testset "dictionaries as rows and as values" begin
    # A type and a set of names that change from row to row
    rows = [Dict{String, Any}("b" => 1, "a" => 2), missing, Dict{String, Any}("c" => "x", "a" => 2.5), Dict{String, Any}()]
    df = DataFrame(rows)
    @test same_frame(df, DataFrame((; a = [2, missing, 2.5, missing], b = [1, missing, missing, missing], c = [missing, missing, "x", missing])))
    values = collect(DataFrame((; r = rows))["r"])
    @test isequal(values, [(; a = 2.0, b = 1, c = missing), missing, (; a = 2.5, b = missing, c = "x"), (; a = missing, b = missing, c = missing)])
    # The keys of several types at once
    mixed = Any[Dict(:a => 1), Dict("a" => 2, "b" => 3), Dict{Any, Any}("a" => 4, :b => 5), (; a = 6)]
    @test same_frame(DataFrame(mixed), DataFrame((; a = [1, 2, 4, 6], b = [missing, 3, 5, missing])))
    # Without names, they are no rows, but pairs for a column of lists.
    for rows in ([Dict(1 => 2)], [Dict("a" => 1), Dict(1 => 2)], Any[(; a = 1), Dict(1 => 2)])
        @test_throws "its keys are names" DataFrame(rows)
    end
    @test only(DataFrame((; a = [Dict(1 => 2)]))["a"]) == [(; key = 1, value = 2)]
end

@testset "128-bit integers inside of a struct" begin # polars took their bytes for the values
    for value in ((; a = Int128(1)), WideInside(1, 2), WideFurtherInside(WideInside(1, missing)), [WideInside(1, 2)])
        @test_throws "can't have `Int128` values" DataFrame((; a = [value]))
        @test_throws "can't have `Int128` values" DataFrame((; a = [Dict(1 => value)]))
    end
    df = DataFrame((; a = [NotWide(dec"1.25", DateTime(2024))]))
    @test only(df["a"]) == (; price = dec"1.25", at = DateTime(2024))
end

@testset "values that Arrow.jl would send as an extension type" begin
    for value in (Base.UUID(1), v"1.2", [v"1.2"], (; a = Base.UUID(1)), Dict(1 => v"1.2"))
        @test_throws "convert it to a type that polars has first" DataFrame((; a = [value, value]))
        @test_throws "convert it to a type that polars has first" DataFrame((; a = Any[value, missing]))
    end
end

@testset "columns of no type, and of structs that don't fit together" begin
    @test eltype(DataFrame((; a = Union{}[]))["a"]) == Missing
    mixed = [(a = 1,), (a = "x",)]
    for column in (mixed, [[value] for value in mixed], [Dict("a" => 1), Dict("a" => "x")])
        @test_throws ArgumentError DataFrame((; column))
    end
    # As rows, or if asked for, numbers become text, as in Python.
    @test collect(DataFrame(mixed)["a"]) == ["1", "x"]
    @test collect(DataFrame((; column = mixed); strict = false)["column"]) == [(a = "1",), (a = "x",)]
    @test collect(DataFrame([(a = (b = 1,),), (a = (b = "x",),)])["a"]) == [(b = "1",), (b = "x",)]
    @test collect(DataFrame([(a = (b = 1,),), (a = (b = 2.5,),)])["a"]) == [(b = 1.0,), (b = 2.5,)]
end

@testset "pairs in a vector of another type" begin
    for T in (Pair{String, Any}, Pair{String}, Pair, Any)
        @test columns_of(DataFrame(T["a" => [1, 2], "b" => ["x", "y"]])) == (a = [1, 2], b = ["x", "y"])
    end
end
