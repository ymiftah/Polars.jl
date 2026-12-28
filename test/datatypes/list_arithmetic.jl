# Arithmetic on List and Array columns. `fld` and `mod` are polars' `//` and `%`, `/` its `truediv`.

# The values of a List column, or of an Array column, which concatenating it onto an empty List column casts to one.
function la_values(df, name, depth)
    T = depth == 1 ? Vector{Missing} : Vector{Vector{Vector{Missing}}}
    empty = DataFrame(NamedTuple{(Symbol(name),)}((T[],)))
    return collect(concat([empty, select(df, col(name))]; how = :vertical_relaxed)[name])
end
# polars' name of the dtype of the only column
la_dtype(df) = String(strip(split(Polars.native_repr(df), "\n")[5], ['│', ' ']))
la_approx(a, b) =
if ismissing(a) || ismissing(b)
    ismissing(a) && ismissing(b)
elseif a isa AbstractVector
    b isa AbstractVector && length(a) == length(b) && all(map(la_approx, a, b))
elseif a isa AbstractFloat || b isa AbstractFloat
    isequal(a, b) || isapprox(a, b; rtol = 1.0e-5)
else
    a == b
end

# `v` alone (:prim), inside a list (:one), or three levels down (:three)
function la_column(shape, T, v)
    shape === :prim && return Union{Missing, T}[v]
    shape === :one && return [Union{Missing, T}[missing, v, missing]]
    inner = Union{Missing, T}[missing, v]
    mid = Union{Missing, typeof(inner)}[inner, missing]
    return [Union{Missing, typeof(mid)}[mid, missing]]
end

# the shapes of the left, right and result column
const LA_SIDES = (
    left = (:one, :prim, :one), left3 = (:three, :prim, :three), both = (:one, :one, :one),
    both3 = (:three, :three, :three), right = (:prim, :one, :one), right3 = (:prim, :three, :three),
    none = (:prim, :prim, :prim),
)
const LA_DTYPES = Dict(Int8 => "i8", UInt8 => "u8", Float64 => "f64")

function la_array(name, shape)
    shape === :prim && return col(name)
    shape === :one && return Lists.to_array(col(name), 3)
    inner = Lists.apply(col(name), Lists.apply(element(), Lists.to_array(element(), 2)))
    return Lists.to_array(Lists.apply(inner, Lists.to_array(element(), 2)), 2)
end

# `op(l, r) == o` for every placement of the values into `kind` columns and every broadcasting;
# returns the combinations that fail
function la_check(kind, l, r, o, lT, rT, oT, op)
    failed = []
    sides = kind === :list ? (:left, :left3, :both, :right, :right3, :none) :
        (:left, :left3, :both, :both3, :right, :right3, :none)
    for side in sides, broadcast in (:neither, :left, :right, :both)
        ls, rs, os = LA_SIDES[side]
        n = broadcast === :neither ? 1 : 3
        df = DataFrame((; l = repeat(la_column(ls, lT, l), n), r = repeat(la_column(rs, rT, r), n)))
        if kind === :array
            df = select(df, alias(la_array("l", ls), "l"), alias(la_array("r", rs), "r"))
        end
        # `broadcast` names the side that is repeated to the length of the other
        a = broadcast === :right ? Base.first(col("l")) : col("l")
        b = broadcast === :left ? Base.first(col("r")) : col("r")
        out = select(df, alias(op(a, b), "o"))
        s = LA_DTYPES[oT]
        dtype = os === :prim ? s :
            kind === :list ? (os === :one ? "list[$s]" : "list[list[list[$s]]]") :
            (os === :one ? "array[$s, 3]" : "array[$s, (2, 2, 2)]")
        got = kind === :array && os !== :prim ? la_values(out, "o", os === :one ? 1 : 3) : collect(out["o"])
        (la_dtype(out) == dtype && la_approx(got, repeat(la_column(os, oT, o), n))) ||
            push!(failed, (; side, broadcast, dtype = la_dtype(out), got))
    end
    return failed
end

# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_values
# py-polars: operations/arithmetic/test_array.py::test_array_arithmetic_values
@testset "arithmetic values on $kind columns" for kind in (:list, :array)
    I, U = Int8, UInt8
    check(args...) = la_check(kind, args...)

    @test isempty(check(2, 3, 5, I, I, I, +))
    @test isempty(check(-5, 3, -2, I, I, I, fld))
    @test isempty(check(2, 128, 0.015625, U, U, Float64, /))
    @test isempty(check(3, missing, missing, I, I, I, +))
end

# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_literal_dtype
# py-polars: operations/arithmetic/test_array.py::test_array_arithmetic_literal_dtype
# A Julia number is a literal of its own type (`1` is an Int64), where a Python number takes the type of
# the column (see `convert(Expr, ::Int64)` in src/expr/expr.jl). A literal of the column's type gives
# upstream's dtype.
@testset "dtype of arithmetic between List or Array columns and literals" begin
    df = DataFrame((; a = [Float32[0]]))
    julia_types = Dict("f64" => Float64, "f32" => Float32)
    # Julia's literal, and upstream's, in the column's type
    for (value, dtype) in ((1, "f64"), (1.0f0, "f32"))
        lf = select(lazy(df), col("a") + value)
        @test nonmissingtype(only(collect_schema(lf).types)) == Vector{Union{Missing, julia_types[dtype]}}
        @test la_dtype(collect(lf)) == "list[$dtype]"
        arr = select(df, Lists.to_array(col("a"), 1))
        @test la_dtype(select(arr, col("a") + value)) == "array[$dtype, 1]"
    end
end

# py-polars: operations/arithmetic/test_list.py::test_list_and_numeric_arithmetic_same_size
@testset "List with numeric arithmetic" begin
    df = DataFrame((; list = [[1, 2], [3]], int64 = [2, 3]))
    for (x, y) in (("list", "int64"), ("int64", "list"))
        out = select(df, col(x) + col(y))
        @test names(out) == [x]
        @test collect(out[x]) == [[3, 4], [6]]
    end
end
