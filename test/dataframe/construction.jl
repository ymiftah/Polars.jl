import Arrow

# Element types for the "unmappable column type" testset at the bottom of this file. Defined at
# top level because a `struct` cannot be declared inside a `@testset` block.
mutable struct MutableColumnElement
    x::Int
end

struct ImmutableColumnElement
    x::Int
end

@testset "Create from C Data interface" begin
    table = (; x = randn(Float32, 100))

    df = DataFrame(table)
    s = only(select(df, col("x") |> sum)[:x])

    @test s ≈ sum(table.x)

    df = nothing
end

@testset "Base.show(io, ::MIME\"text/plain\", df::DataFrame) -- full PrettyTables render" begin
    # Small non-empty DataFrame containing column names
    df_small = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"]))
    show_str = repr("text/plain", df_small)
    @test !isempty(show_str)
    @test contains(show_str, "a")
    @test contains(show_str, "b")

    # Empty DataFrame (0 rows)
    df_empty = DataFrame((; a = Int64[], b = String[]))
    show_str_empty = repr("text/plain", df_empty)
    @test !isempty(show_str_empty)
    @test contains(show_str_empty, "a")
    @test contains(show_str_empty, "b")

    # Wide DataFrame (>10 columns) to test truncation/layout handling
    cols = (; [Symbol("col$i") => collect(1:5) for i in 1:12]...)
    df_wide = DataFrame(cols)
    show_str_wide = repr("text/plain", df_wide)
    @test !isempty(show_str_wide)
    @test contains(show_str_wide, "col1") || contains(show_str_wide, "col")
end

@testset "Base.show(io, df::DataFrame) -- compact 2-arg form (P2.5)" begin
    # The plain 2-arg `show` (used by `println`/`string`/`sprint(show, df)`, and by a
    # `DataFrame` nested inside another container's own display, e.g. `[df, df]`) is compact and
    # doesn't grow with row/column count -- the full PrettyTables render lives on the
    # `MIME"text/plain"` method above instead (tested there), reached by the REPL's own top-level
    # display and by `repr("text/plain", df)`/`show(io, MIME("text/plain"), df)` explicitly.
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"]))
    @test sprint(show, df) == "3×2 DataFrame"
    @test sprint(print, df) == "3×2 DataFrame"

    # nesting inside another container's display must not explode into a full table per element
    nested = sprint(show, [df, df])
    @test !contains(nested, "─") # PrettyTables' horizontal rule character never appears
end

@testset "construction from various shapes" begin
    # multi-typed NamedTuple-of-vectors (the standard Tables.jl column-oriented shape)
    df = DataFrame((; i = [1, 2, 3], f = [1.5, 2.5, 3.5], s = ["a", "b", "c"], b = [true, false, true], d = [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)]))
    @test size(df) == (3, 5)
    @test collect(df[:i]) == [1, 2, 3]
    @test collect(df[:f]) == [1.5, 2.5, 3.5]
    @test collect(df[:s]) == ["a", "b", "c"]
    @test collect(df[:b]) == [true, false, true]
    @test collect(df[:d]) == [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)]

    # row-oriented Tables.jl input: Vector{<:NamedTuple}
    rows = [(; a = 1, b = "x"), (; a = 2, b = "y"), (; a = 3, b = "z")]
    df_rows = DataFrame(rows)
    @test size(df_rows) == (3, 2)
    @test collect(df_rows[:a]) == [1, 2, 3]
    @test collect(df_rows[:b]) == ["x", "y", "z"]
end

@testset "DataFrame(series::AbstractVector{<:Series})" begin
    a = Series("a", [1, 2, 3])
    b = Series("b", ["x", "y", "z"])
    df = DataFrame([a, b])
    @test size(df) == (3, 2)
    @test Polars.names(df) == ["a", "b"]
    @test collect(df[:a]) == [1, 2, 3]
    @test collect(df[:b]) == ["x", "y", "z"]

    # the input series are cloned, not consumed -- both the DataFrame and the originals stay usable
    @test collect(a) == [1, 2, 3]

    # an empty-named series falls back to "column_i" (0-based)
    unnamed = Series("", [true, false])
    df_unnamed = DataFrame([unnamed])
    @test Polars.names(df_unnamed) == ["column_0"]

    # duplicate resulting names raise, same as any other DataFrame constructor
    @test_throws PolarsError DataFrame([Series("dup", [1]), Series("dup", [2])])
end

@testset "native_repr(df::DataFrame) -- polars' own Rust Display formatting" begin
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"]))
    s = Polars.native_repr(df)

    @test s isa String
    @test !isempty(s)
    @test contains(s, "a")
    @test contains(s, "b")
    @test contains(s, "shape: (3, 2)")

    # Distinct from the PrettyTables-based `Base.show` render -- different formatting engine.
    @test s != repr("text/plain", df)

    # Empty DataFrame doesn't crash and still reports its shape.
    empty_df = DataFrame((; a = Int[]))
    @test contains(Polars.native_repr(empty_df), "shape: (0, 1)")
end

@testset "mixed-type column coercion" begin
    # Int/Float64 mix in a single column literal promotes to Float64 (plain Julia array
    # promotion, not a Polars-specific coercion path)
    df = DataFrame((; x = [1, 2.5, 3]))
    @test eltype(collect(df[:x])) == Float64
    @test collect(df[:x]) == [1.0, 2.5, 3.0]

    # missing mixed into a column literal promotes to Union{T,Missing}
    df_null = DataFrame((; x = [1, missing, 3]))
    @test isequal(collect(df_null[:x]), [1, missing, 3])
    @test Polars.schema(df_null).types == (Union{Missing, Int64},)
end

@testset "bare all-missing column (Vector{Missing}) builds a genuine Null-dtype column, not a crash (see plans/parity/gap_closure_scope.md A2)" begin
    # Exercised end-to-end -- not just that construction succeeds -- across schema,
    # group_by, filter, and a parquet round-trip.
    df = DataFrame((; x = Vector{Missing}(missing, 2)))
    @test size(df) == (2, 1)
    @test isequal(collect(df[:x]), [missing, missing])
    @test Polars.schema(df).types == (Missing,)

    # a bare untyped literal, which infers as `Vector{Missing}`, works the same way
    df_lit = DataFrame((; x = [missing, missing]))
    @test isequal(collect(df_lit[:x]), [missing, missing])

    # survives a group_by/agg and a filter, not just construction+readback
    df_g = DataFrame((; g = ["a", "a", "b"], x = Vector{Missing}(missing, 3)))
    r = collect(agg(group_by(lazy(df_g), "g"), count(col("x"))))
    by_group = Dict(zip(r[:g], r[:x]))
    @test by_group == Dict("a" => UInt32(0), "b" => UInt32(0)) # count excludes nulls
    @test size(filter(df_g, is_null(col("x")))) == (3, 2)

    # round-trips through parquet
    path = write_temp_parquet(df)
    @test isequal(collect(read_parquet(path)[:x]), [missing, missing])
end

@testset "Base.names/Tables.columnnames read only the schema, no query (P1.3)" begin
    # `Base.names`/`Tables.columnnames` read only the Arrow schema. Going through `schema(df)`
    # instead would run a null-count `select` over every column just to answer "what are the
    # names" -- cheap on tiny test frames, but a real cost on a wide/long one.
    df = DataFrame((; a = [1, 2, 3], b = ["x", "y", "z"], c = [1.5, missing, 3.5]))
    @test Polars.names(df) == ["a", "b", "c"]
    @test Tables.columnnames(df) == (:a, :b, :c)
    @test Tables.getcolumn(df, 2) == ["x", "y", "z"]
    @test Tables.getcolumn(df, 1) == [1, 2, 3]

    # `Tables.schema` must still report the null-count-refined types (the thing `Base.names`
    # deliberately skips computing)
    sch = Tables.schema(df)
    @test sch.names == (:a, :b, :c)
    @test sch.types == (Int64, String, Union{Missing, Float64})
end

@testset "columns that aren't `Vector`s (Tables.jl only promises AbstractVector)" begin
    # A range, a `SubArray`, another package's column type -- all must build.

    # a range
    df_range = DataFrame((; a = 1:3, b = ["x", "y", "z"]))
    @test size(df_range) == (3, 2)
    @test collect(df_range[:a]) == [1, 2, 3]

    # a view
    backing = [10, 20, 30, 40]
    df_view = DataFrame((; a = view(backing, 2:4)))
    @test collect(df_view[:a]) == [20, 30, 40]

    # a reinterpreted/lazily-mapped column
    df_step = DataFrame((; a = 0:2:4))
    @test collect(df_step[:a]) == [0, 2, 4]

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
    @test size(copy_of) == size(original)
    @test collect(copy_of[:i]) == [1, 2, 3]
    @test collect(copy_of[:s]) == ["a", "b", "c"]
    @test collect(copy_of[:f]) == [1.5, 2.5, 3.5]
    @test isequal(collect(copy_of[:n]), [1, missing, 3])
    @test collect(copy_of[:d]) == [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3)]
    @test copy_of == original

    # ... and through the columns object explicitly, the way a generic Tables.jl sink would
    @test DataFrame(Tables.columns(original)) == original
    @test DataFrame(Tables.columntable(original)) == original
end

@testset "an unmappable column type raises a catchable error" begin
    # No Arrow type at all, one polars has no dtype for, and two types in one column.
    @test_throws ArgumentError DataFrame((; x = [big(1)]))
    @test_throws PolarsError DataFrame((; x = [nothing]))
    @test_throws ArgumentError DataFrame((; x = Any[1, "two"]))
    @test_throws ArgumentError DataFrame((; x = Any[])) # nothing to infer a type from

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
    @test DataFrame((; x = [Dict("k" => 1)]))[:x][1] == [(key = "k", value = 1)]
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

@testset "shape/null edge cases (py-polars test_shape.py, test_null.py)" begin
    # a `select` whose expressions produce mismatched row counts is a clean PolarsError, not a
    # process abort (py-polars test_raise_invalid_shape_19108)
    df = DataFrame((; foo = [1, 2], bar = [3, 4]))
    @test_throws PolarsError select(df, head(col("foo"), 0), head(col("bar"), 1))

    # `unique()` on an all-`missing` column collapses to a single `missing` row, not one row per
    # `missing` value (py-polars test_null_grouping_12950)
    df_null = DataFrame((; x = Union{Missing, Int}[missing, missing]))
    r_unique = Base.unique(df_null)
    @test size(r_unique) == (1, 1)
    @test ismissing(r_unique[:x][1])

    # `filter(lit(true))` on an already-empty (0-row) frame stays empty, not an error
    # (py-polars test_null_lit_filter_16664)
    df_empty = DataFrame((; x = Int[]))
    @test size(filter(df_empty, lit(true))) == (0, 1)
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

@testset "a column of a dtype without a Julia type doesn't hide the others" begin
    df = select(
        DataFrame((; x = [1, missing], l = [[1, 2], [3, 4]])), col("x"),
        cast_decimal(col("x"), 10, 2) |> alias("dec"), Lists.to_array(col("l"), 2) |> alias("arr"),
    )
    @test names(df) == ["x", "dec", "arr"]
    @test Polars.schema(df).types == (Union{Missing, Int64}, Any, Any)
    @test collect_schema(lazy(df)).types == (Union{Missing, Int64}, Any, Any)
    @test Tables.schema(df).names == (:x, :dec, :arr)
    @test isequal(collect(df[:x]), [1, missing])
    # reading the column itself still says what is wrong
    @test_throws ErrorException df[:dec]
    @test_throws "Array dtype" df[:arr]

    shown = sprint(show, MIME("text/plain"), df)
    @test occursin("2×3 DataFrame", shown)
    @test occursin("1.00", shown) # polars' own text for a Decimal
    @test occursin("(not readable)", shown) # polars can't cast an Array to a String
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
    @test stored([Dict(:k => 1)]) == [[(; key = "k", value = 1)]]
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
    @test stored([Dict("a" => 1), Dict("b" => 2.5)]) == [[(; key = "a", value = 1.0)], [(; key = "b", value = 2.5)]]
    for bad in (Any[1, "a"], [(; a = 1), (; b = 2)], Any[(; a = Any[1, "x"])], [Dict{String, Any}("a" => 1, "b" => "x")])
        e = try
            DataFrame((; a = bad))
        catch e
            e
        end
        @test e isa ArgumentError && occursin("in common", e.msg)
    end
end
