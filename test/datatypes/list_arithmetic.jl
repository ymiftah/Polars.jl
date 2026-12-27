# Arithmetic on List and Array columns. `fld` and `mod` are polars' `//` and `%`, `/` its `truediv`.

# An Array column can't be read into Julia: concatenating it onto an empty List column casts it to one.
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
const LA_DTYPES = Dict(
    Int8 => "i8", UInt8 => "u8", UInt32 => "u32", Int32 => "i32", Int64 => "i64",
    Float32 => "f32", Float64 => "f64", Bool => "bool", Missing => "null",
)

function la_array(name, shape)
    shape === :prim && return col(name)
    shape === :one && return Lists.to_array(col(name), 3)
    inner = Lists.apply(col(name), Lists.apply(element(), Lists.to_array(element(), 2)))
    return Lists.to_array(Lists.apply(inner, Lists.to_array(element(), 2)), 2)
end

# `op(l, r) == o` for every placement of the values into `kind` columns and every broadcasting;
# returns the combinations that fail
function la_check(kind, l, r, o, lT, rT, oT, op; skip_none = false)
    failed = []
    sides = kind === :list ? (:left, :left3, :both, :right, :right3, :none) :
        (:left, :left3, :both, :both3, :right, :right3, :none)
    for side in sides, broadcast in (:neither, :left, :right, :both)
        skip_none && side === :none && continue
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
    I, U, F, B = Int8, UInt8, Float32, Bool
    check(args...; kw...) = la_check(kind, args...; kw...)

    @test isempty(check(2, 3, 5, I, I, I, +))
    @test isempty(check(-5, 127, 124, I, I, I, -))
    @test isempty(check(-5, 127, -123, I, I, I, *))
    @test isempty(check(-5, 3, -2, I, I, I, fld))
    @test isempty(check(-5, 3, 1, I, I, I, mod))
    @test isempty(check(2, 128, 0.015625, U, U, Float64, /))

    @test isempty(check(2, 3, 5, U, U, U, +))
    @test isempty(check(2, 3, 255, U, U, U, -))
    @test isempty(check(2, 128, 0, U, U, U, *))
    @test isempty(check(5, 2, 2, U, U, U, fld))
    @test isempty(check(5, 2, 1, U, U, U, mod))

    @test isempty(check(1.7, 2.3, 4.0, F, F, F, +))
    @test isempty(check(1.7, 2.3, -0.5999999999999999, F, F, F, -))
    @test isempty(check(1.7, 2.3, 3.9099999999999997, F, F, F, *))
    @test isempty(check(7.0, 3.0, 2.0, F, F, F, fld))
    @test isempty(check(-5.0, 3.0, 1.0, F, F, F, mod))
    @test isempty(check(2.0, 128.0, 0.015625, F, F, F, /))

    # zero denominators
    for op in (fld, mod), l in (1, 0)
        @test isempty(check(l, 0, missing, U, U, U, op))
    end
    @test isempty(check(1, 0, Inf, U, U, Float64, /))
    @test isempty(check(0, 0, NaN, U, U, Float64, /))
    for (l, o, op) in ((1, Inf, fld), (1, NaN, mod), (1, Inf, /), (0, NaN, fld), (0, NaN, mod), (0, NaN, /))
        @test isempty(check(l, 0, o, F, F, F, op))
    end

    # nulls
    for (T, quotient) in ((I, Float64), (F, F)),
            (l, r) in ((missing, missing), (0, missing), (missing, 0), (3, missing), (missing, 3))
        for op in (+, -, *, fld, mod)
            @test isempty(check(l, r, missing, T, T, T, op))
        end
        @test isempty(check(l, r, missing, T, T, quotient, /))
    end

    # Boolean and Null upcasting
    if kind === :list
        @test isempty(check(true, true, 2, B, B, UInt32, +))
        @test isempty(check(true, true, 1.0, B, B, Float64, /))
    end
    @test isempty(check(true, 3, 4, B, U, U, +))
    @test isempty(check(true, 3, 254, B, U, U, -))
    @test isempty(check(true, 3, 3, B, U, U, *))
    # upstream skips `//` of two plain columns, which raises for Booleans
    @test isempty(check(true, 3, 0, B, U, U, fld; skip_none = true))
    @test isempty(check(true, 3, 1, B, U, U, mod))
    @test isempty(check(true, 128, 0.0078125, B, U, Float64, /))
    for op in (+, -, *, mod)
        @test isempty(check(missing, 3, missing, Missing, U, U, op))
    end
    @test isempty(check(missing, 3, missing, Missing, U, U, fld; skip_none = true))
    @test isempty(check(missing, 3, missing, Missing, U, Float64, /))
end

# py-polars: operations/arithmetic/test_list.py::test_list_truediv_schema
# py-polars: operations/arithmetic/test_array.py::test_array_truediv_schema
@testset "dtype of List and Array true division" begin
    for (T, s) in ((Int64, "f64"), (Float32, "f32"))
        df = DataFrame((; lhs = [Union{Missing, T}[missing, 10]], rhs = T[2]))
        lf = select(lazy(df), col("lhs") / col("rhs"))
        @test nonmissingtype(only(collect_schema(lf).types)) ==
            Vector{Union{Missing, T == Int64 ? Float64 : Float32}}
        @test la_dtype(collect(lf)) == "list[$s]"
        arr = select(df, Lists.to_array(col("lhs"), 2), col("rhs"))
        out = select(arr, col("lhs") / col("rhs"))
        @test la_dtype(out) == "array[$s, 2]"
        @test isequal(la_values(out, "lhs", 1), [[missing, 5.0]])
    end
    # upstream only looks at the planned schema; computing it raises, there as here
    df = DataFrame((; lhs = [Union{Missing, Microsecond}[missing, Microsecond(10)]], rhs = [2]))
    lf = select(lazy(df), col("lhs") / col("rhs"))
    @test nonmissingtype(only(collect_schema(lf).types)) == Vector{Union{Missing, Microsecond}}
    @test_throws PolarsError collect(lf)
    arr = select(df, Lists.to_array(col("lhs"), 2), col("rhs"))
    @test_throws PolarsError select(arr, col("lhs") / col("rhs"))
end

# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_literal_dtype
# py-polars: operations/arithmetic/test_array.py::test_array_arithmetic_literal_dtype
# A Julia number is a literal of its own type (`1` is an Int64), where a Python number takes the type of
# the column (see `convert(Expr, ::Int64)` in src/expr/expr.jl). A literal of the column's type gives
# upstream's dtype.
@testset "dtype of arithmetic between List or Array columns and literals" begin
    cases = (
        # column, upstream's literal, in the column's type, op, dtype with Julia's literal, upstream's
        (Float32, 1, 1.0f0, +, "f64", "f32"),
        (Float32, 1, 1.0f0, -, "f64", "f32"),
        (Float32, 2, 2.0f0, *, "f64", "f32"),
        (Int8, 1, Int8(1), +, "i64", "i8"),
        (Int64, 1, 1, mod, "i64", "i64"),
        (Int64, 2, 2, fld, "i64", "i64"),
        (Float32, 1, 1.0f0, /, "f64", "f32"),
        (Int64, 2, 2, /, "f64", "f64"),
        (Int32, 1.5, 1.5, +, "f64", "f64"),
    )
    julia_types = Dict("f64" => Float64, "i64" => Int64, "f32" => Float32, "i8" => Int8)
    for (T, literal, typed, op, julia_dtype, upstream) in cases
        df = DataFrame((; a = [T[0]]))
        for (value, dtype) in ((literal, julia_dtype), (typed, upstream))
            lf = select(lazy(df), op(col("a"), value))
            @test nonmissingtype(only(collect_schema(lf).types)) == Vector{Union{Missing, julia_types[dtype]}}
            @test la_dtype(collect(lf)) == "list[$dtype]"
            arr = select(df, Lists.to_array(col("a"), 1))
            @test la_dtype(select(arr, op(col("a"), value))) == "array[$dtype, 1]"
        end
    end
end

# py-polars: operations/arithmetic/test_array.py::test_array_literal_broadcast
@testset "Array arithmetic with an Array literal" begin
    a = select(DataFrame((; A = [[0.1, 0.2], [0.3, 0.4]])), Lists.to_array(col("A"), 2))
    l = Lists.to_array(implode(lit([3.0, 5.0])), 2)
    A = col("A")
    out = select(
        a,
        alias(A * l, "mul"), alias(A / l, "div"), alias(A + l, "add"), alias(A - l, "sub"),
        alias(l / A, "div_"), alias(l + A, "add_"), alias(l - A, "sub_"), alias(l * A, "mul_"),
    )
    expected = (
        mul = [[0.30000000000000004, 1.0], [0.8999999999999999, 2.0]],
        div = [[0.03333333333333333, 0.04], [0.09999999999999999, 0.08]],
        add = [[3.1, 5.2], [3.3, 5.4]],
        sub = [[-2.9, -4.8], [-2.7, -4.6]],
        div_ = [[30.0, 25.0], [10.0, 12.5]],
        add_ = [[3.1, 5.2], [3.3, 5.4]],
        sub_ = [[2.9, 4.8], [2.7, 4.6]],
        mul_ = [[0.30000000000000004, 1.0], [0.8999999999999999, 2.0]],
    )
    @test names(out) == collect(String.(keys(expected)))
    for name in keys(expected)
        @test la_values(out, String(name), 1) == expected[name]
    end
end

# py-polars: operations/arithmetic/test_array.py::test_array_arith_double_nested_shape
# py-polars: operations/arithmetic/test_array.py::test_array_elementwise_arithmetic_19682
# py-polars: operations/arithmetic/test_array.py::test_array_arithmetic_dtype_mismatch
@testset "Array shapes and dtypes in arithmetic" begin
    ones6 = DataFrame((; x = ones(Int, 6)))
    a = select(ones6, alias(reshape(col("x"), -1, 3, 2), "a"))
    b = select(ones6, alias(reshape(col("x"), -1, 2, 3), "b"))
    @test_throws PolarsError select(concat([a, b]; how = :horizontal), col("a") + col("b"))

    nested(df) = collect(concat([DataFrame((; a = Vector{Vector{Missing}}[])), df]; how = :vertical_relaxed)["a"])
    v = select(DataFrame((; x = 1:6)), alias(reshape(col("x"), -1, 2, 3), "a"))
    v = with_columns(v, alias(lit(1), "sc"))
    for (expr, expected) in (
            (col("a") + col("a"), [[[2, 4, 6], [8, 10, 12]]]),
            (col("a") + col("sc"), [[[2, 3, 4], [5, 6, 7]]]),
            (col("sc") + col("a"), [[[2, 3, 4], [5, 6, 7]]]),
        )
        out = select(v, alias(expr, "a"))
        @test la_dtype(out) == "array[i64, (2, 3)]"
        @test nested(out) == expected
    end
    zero_width = select(DataFrame((; a = [Int[]])), Lists.to_array(col("a"), 0))
    out = select(zero_width, col("a") + col("a"))
    @test la_dtype(out) == "array[i64, 0]"
    @test la_values(out, "a", 1) == [Int[]]

    df = DataFrame((; a = [[1], [2]], b = [[1, 1], [999, 999]]))
    arr = select(df, Lists.to_array(col("a"), 1), Lists.to_array(col("b"), 2))
    @test_throws PolarsError select(arr, col("a") + col("b"))
    lists = DataFrame((; a = [[[1]], [[1]]], b = [1, 1]))
    lists = select(lists, Lists.to_array(col("a"), 1), col("b"))
    for expr in (col("a") + col("a"), col("a") + col("b"), col("b") + col("a"))
        @test_throws PolarsError select(lists, expr)
    end
end

# py-polars: operations/arithmetic/test_list.py::test_list_add_supertype
# py-polars: operations/arithmetic/test_array.py::test_array_add_supertype
# py-polars: operations/arithmetic/test_list.py::test_list_numeric_op_validity_combination
# py-polars: operations/arithmetic/test_array.py::test_array_numeric_op_validity_combination
@testset "List and Array arithmetic: supertypes and validity" begin
    df = DataFrame((; a = [Int8[1], Int8[2]], b = [[1], [999]]))
    out = select(df, col("a") + col("b"))
    @test la_dtype(out) == "list[i64]" && collect(out["a"]) == [[2], [1001]]
    out = select(select(df, Lists.to_array(col("a"), 1), Lists.to_array(col("b"), 1)), col("a") + col("b"))
    @test la_dtype(out) == "array[i64, 1]" && la_values(out, "a", 1) == [[2], [1001]]

    a = Union{Missing, Vector{Union{Missing, Int32}}}[[1], [2], missing, [missing], [11], [1111]]
    b = Union{Missing, Vector{Union{Missing, Int64}}}[[1], [3], [11], [1111], missing, [missing]]
    expected = [[2], [5], missing, [missing], missing, [missing]]
    df = DataFrame((; a, b))
    out = select(df, col("a") + col("b"))
    @test la_dtype(out) == "list[i64]" && isequal(collect(out["a"]), expected)
    arr = select(df, Lists.to_array(col("a"), 1), Lists.to_array(col("b"), 1))
    arr = select(arr, col("a") + col("b"))
    @test la_dtype(arr) == "array[i64, 1]" && isequal(la_values(arr, "a", 1), expected)

    # list or Array against a number, each side broadcast in turn
    for (list, number, op, row) in (
            (Vector{Int32}[[1]], missing, +, [missing]),
            (Union{Missing, Vector{Int32}}[missing], 1, +, missing),
            (Union{Missing, Vector{Int32}}[missing], 0, +, missing),
            (Union{Missing, Vector{Int32}}[missing], 0, fld, missing),
        )
        for (n, expr) in (
                (1, op(col("a"), col("b"))),
                (3, op(col("a"), Base.first(col("b")))),
                (3, op(Base.first(col("a")), col("b"))),
                (3, op(col("a"), col("b"))),
            )
            df = DataFrame((; a = repeat(list, n), b = fill!(Vector{Union{Missing, Int64}}(undef, n), number)))
            out = select(df, expr)
            @test la_dtype(out) == "list[i64]" && isequal(collect(out["a"]), fill(row, n))
            out = select(select(df, Lists.to_array(col("a"), 1), col("b")), expr)
            @test la_dtype(out) == "array[i64, 1]" && isequal(la_values(out, "a", 1), fill(row, n))
        end
    end

    a = Union{Missing, Vector{Union{Missing, Vector{Union{Missing, Int}}}}}[[[1, missing], missing], missing]
    b = [[[0, 0], [0, 0]], [[0, 0], [0, 0]]]
    arr = select(
        DataFrame((; a, b)),
        alias(Lists.to_array(Lists.apply(col("a"), Lists.to_array(element(), 2)), 2), "a"),
        alias(Lists.to_array(Lists.apply(col("b"), Lists.to_array(element(), 2)), 2), "b"),
    )
    out = select(arr, col("a") + col("b"))
    @test la_dtype(out) == "array[i64, (2, 2)]"
    nested = concat([DataFrame((; a = Vector{Vector{Missing}}[])), out]; how = :vertical_relaxed)
    @test isequal(collect(nested["a"]), a)
end

# py-polars: operations/arithmetic/test_list.py::test_list_add_alignment
# py-polars: operations/arithmetic/test_list.py::test_list_add_empty_lists
# py-polars: operations/arithmetic/test_list.py::test_list_to_list_arithmetic_double_nesting_raises_error
# py-polars: operations/arithmetic/test_list.py::test_list_add_height_mismatch
@testset "List arithmetic: alignment, empty lists and shape errors" begin
    df = DataFrame((; a = [[1, 1], [1, 1, 1]], b = [[1, 1, 1], [1, 1]]))
    @test_throws PolarsError select(df, col("a") + col("b"))

    df = DataFrame(
        (;
            a = [[1, 1, 1], [1], [1, 1], [1, 1, 1]], b = [[1, 1], [1], [1, 1, 1], [1]],
            c = [1, 1, 1, 1], p = [true, true, false, false],
        )
    )
    df = slice(filter(df, col("p")), 1, 10)
    for (frame, expected) in ((df, [[2]]), (concat([df, df]), [[2], [2]]))
        for rhs in (col("b"), lit(1), col("c"), implode(lit([1])))
            @test collect(select(frame, col("a") + rhs)["a"]) == expected
        end
    end

    ops = (+, -, *, fld, mod, /)
    for first_row in (
            [[Int[]], Vector{Int}[]],
            Union{Missing, Vector{Vector{Int}}}[[Int[]], missing],
        )
        df = DataFrame((; x = [first_row, Vector{Vector{Int}}[]], r = [1, 1]))
        for op in ops
            out = select(df, op(col("x"), Base.first(col("r"))))
            @test la_dtype(out) == (op === (/) ? "list[list[list[f64]]]" : "list[list[list[i64]]]")
            @test isequal(collect(out["x"]), collect(df["x"]))
        end
    end

    double = DataFrame((; s = Vector{Vector{Int32}}[]))
    three = DataFrame((; s = [Int32[1], Int32[2], Int32[3]]))
    for op in ops
        @test_throws PolarsError select(double, op(col("s"), col("s")))
        @test_throws PolarsError select(three, op(col("s"), lit(Series("t", [1, 1]))))
    end
end

# py-polars: operations/arithmetic/test_list.py::test_list_date_to_numeric_arithmetic_raises_error
# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_same_size
# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_nulls
# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_error_cases
# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_invalid_dtypes
@testset "List with List arithmetic" begin
    dates = DataFrame((; l = [Date(1970, 1, 2)], r = [Int32[1]]))
    for (op, expected) in ((+, 2), (-, 0), (*, 1), (fld, 1), (mod, 0), (/, 1.0))
        @test collect(select(dates, op(to_physical(col("l")), col("r")))["l"]) == [[expected]]
        @test_throws PolarsError select(dates, op(col("l"), col("r")))
        @test_throws PolarsError select(dates, op(col("r"), col("l")))
    end

    u8(expr) = Lists.apply(expr, cast(element(), UInt8))
    df = with_columns(DataFrame((; a = [[1, 2], [3]], uint8 = [[2, 2], [4]])), u8(col("uint8")))
    for (op, other, expected) in (
            (+, "a", [[2, 4], [6]]),
            (-, "a", [[0, 0], [0]]),
            (*, "a", [[1, 4], [9]]),
            (/, "a", [[1.0, 1.0], [1.0]]),
            (mod, "a", [[0, 0], [0]]),
            (+, "uint8", [[3, 4], [7]]),
        )
        out = select(df, op(col("a"), col(other)))
        @test names(out) == ["a"]
        @test collect(out["a"]) == expected
        @test la_dtype(out) == (op === (/) ? "list[f64]" : "list[i64]")
    end

    for (a, b, expected) in (
            ([[1, 2, 3]], [[1, missing, 5]], [[2, missing, 8]]),
            (
                Union{Missing, Vector{Int}}[[2], missing, [5]],
                Union{Missing, Vector{Int}}[missing, [3], [2]],
                [missing, missing, [7]],
            ),
        )
        df = DataFrame((; a, b))
        narrow = Lists.apply(col("a"), cast(element(), Int32))
        for lhs in (col("a"), narrow)
            out = select(df, lhs + col("b"))
            @test isequal(collect(out["a"]), expected)
            @test la_dtype(out) == "list[i64]"
        end
    end

    quotient(a, b) = select(DataFrame((; a)), col("a") / lit(Series("b", b)))
    a = [[1, 2], [1, 2], [1, 2]]
    @test_throws PolarsError quotient(a, [[1, 2], [3, 4]])
    @test_throws PolarsError quotient(a, Union{Missing, Vector{Int}}[[1, 2], missing])
    @test_throws PolarsError quotient(a, [[1]])
    @test_throws PolarsError quotient([[1, 2], [2, 3]], Union{Missing, Vector{Int}}[[1], missing])

    df = DataFrame((; a = [[1, 2]], b = ["hello"]))
    @test_throws PolarsError select(df, col("a") + col("b"))
    df = DataFrame((; a = [[1]], b = [[[1]]]))
    @test_throws PolarsError select(df, col("a") + col("b"))
    mixed = select(
        DataFrame((; x = [1, 1], b = [1, 1])),
        alias(concat_list(Lists.to_array(concat_list(col("x")), 1)), "a"), col("b"),
    )
    @test la_dtype(select(mixed, col("a"))) == "list[array[i64, 1]]"
    @test_throws PolarsError select(mixed, col("a") + col("b"))
    @test_throws PolarsError select(mixed, col("b") + col("a"))
end

# py-polars: operations/arithmetic/test_list.py::test_list_and_numeric_arithmetic_same_size
# py-polars: operations/arithmetic/test_list.py::test_list_and_numeric_arithmetic_nulls
# py-polars: operations/arithmetic/test_list.py::test_list_and_numeric_arithmetic_error_cases
@testset "List with numeric arithmetic" begin
    df = DataFrame((; list = [[1, 2], [3]], int64 = [2, 3], uint8 = UInt8[2, 4], nested = [[[1, 2]], [[5]]]))
    for (op, x, y, expected) in (
            (+, "list", "int64", [[3, 4], [6]]),
            (-, "list", "int64", [[-1, 0], [0]]),
            (*, "list", "int64", [[2, 4], [9]]),
            (/, "list", "int64", [[0.5, 1.0], [1.0]]),
            (mod, "list", "int64", [[1, 0], [0]]),
            (+, "list", "uint8", [[3, 4], [7]]),
            (+, "nested", "int64", [[[3, 4]], [[8]]]),
            (+, "int64", "list", [[3, 4], [6]]),
            (*, "int64", "list", [[2, 4], [9]]),
            (+, "uint8", "list", [[3, 4], [7]]),
            (*, "uint8", "list", [[2, 4], [12]]),
        )
        out = select(df, op(col(x), col(y)))
        @test names(out) == [x]
        @test collect(out[x]) == expected
    end

    for (a, b, expected) in (
            ([[1, 2], [3]], [1, missing], [[2, 3], [missing]]),
            ([[[1, 2]], [[3]]], [missing, 1], [[[missing, missing]], [[4]]]),
            ([[[2, missing]], [[3, 6]]], [3, 4], [[[5, missing]], [[7, 10]]]),
        )
        df = DataFrame((; a, b))
        narrow = a[1][1] isa Vector ?
            Lists.apply(col("a"), Lists.apply(element(), cast(element(), Int32))) :
            Lists.apply(col("a"), cast(element(), Int32))
        for (lhs, rhs) in ((col("a"), col("b")), (narrow, col("b")), (col("b"), col("a")), (cast(col("b"), Int32), col("a")))
            @test isequal(collect(select(df, alias(lhs + rhs, "r"))["r"]), expected)
        end
    end

    df = DataFrame((; a = [[1, 2], [3, 4], [5, 6]]))
    @test_throws PolarsError select(df, col("a") + lit(Series("b", [1, 2])))
    @test_throws PolarsError select(df, col("a") / lit(Series("b", [1, missing])))
    df = DataFrame((; a = [[1, 2], [3, 4]], b = ["hello", "world"]))
    @test_throws PolarsError select(df, col("a") + col("b"))
end

# py-polars: operations/arithmetic/test_list.py::test_list_arithmetic_div_ops_zero_denominator
@testset "List division by zero, $T" for T in (Int64, Float64)
    df = DataFrame((; s = Union{Missing, Vector{Union{Missing, T}}}[[0], [1], [missing], missing]))
    float = T == Float64
    # the rows for the numerators [0], [1], [null], null (the denominators, for `1 op s`)
    rows(x, y) = Union{Missing, Vector{Union{Missing, Float64}}}[[x], [y], [missing], missing]
    for broadcast in (true, false), list in (true, false)
        constant(v) = !list ? (broadcast ? lit(v) : lit(fill(v, 4))) :
            (broadcast ? implode(lit([v])) : lit(Series("c", fill([v], 4))))
        one, zero_ = constant(1), constant(0)
        s = col("s")
        for (expr, expected) in (
                (one / s, rows(Inf, 1.0)),
                (s / (list ? zero_ : one), list ? rows(NaN, Inf) : rows(0.0, 1.0)),
                (fld(one, s), float ? rows(Inf, 1.0) : rows(missing, 1.0)),
                (fld(s, zero_), float ? rows(NaN, Inf) : rows(missing, missing)),
                (mod(one, s), float ? rows(NaN, 0.0) : rows(missing, 0.0)),
                (mod(s, zero_), float ? rows(NaN, NaN) : rows(missing, missing)),
            )
            out = select(df, alias(expr, "r"))
            @test isequal(collect(out["r"]), expected)
        end
    end
end

# py-polars: operations/arithmetic/test_list.py::test_list_to_primitive_arithmetic
@testset "triple nested List with primitive arithmetic" begin
    l1 = Union{Missing, Vector{Union{Missing, Int16}}}
    l2 = Union{Missing, Vector{l1}}
    l3 = Union{Missing, Vector{l2}}
    rows = l3[
        [[[missing, missing, missing, missing, missing]]],
        [[[3, 7]], [[-3], [missing], Int[], Int[], missing], Int[], missing],
        [[[1, 2, 3, 4, 5]]],
        [[[3, 7]], [[0], [missing], Int[], Int[], missing]],
        [[[3, 7]]],
    ]
    # an offset into the values and a masked out row
    sliced = slice(DataFrame((; l = rows)), 1, 10)
    lhs = select(sliced, alias(when(int_range(0, len()) != 1, col("l"), missing), "l"))
    N = [missing]
    E = Int[]
    @test isequal(
        collect(lhs["l"]),
        [[[[3, 7]], [[-3], N, E, E, missing], E, missing], missing, [[[3, 7]], [[0], N, E, E, missing]], [[[3, 7]]]],
    )

    function check(df, expr, expected)
        out = select(df, alias(expr, "o"))
        @test la_dtype(out) == "list[list[list[i32]]]"
        @test isequal(collect(out["o"]), expected)
        return
    end
    NN = [missing, missing]
    NE = [N, N, E, E, missing]

    df = with_columns(lhs, alias(lit(Series("r", Union{Missing, Int32}[5, 1, 0, missing])), "r"))
    check(
        df, fld(col("l"), col("r")),
        [[[[0, 1]], [[-1], N, E, E, missing], E, missing], missing, [[NN], NE], [[NN]]],
    )
    check(
        df, fld(col("r"), col("l")),
        [[[[1, 0]], [[-2], N, E, E, missing], E, missing], missing, [[[0, 0]], NE], [[NN]]],
    )
    check(
        lhs, col("l") - lit(Int32(1)),
        [[[[2, 6]], [[-4], N, E, E, missing], E, missing], missing, [[[2, 6]], [[-1], N, E, E, missing]], [[[2, 6]]]],
    )
    check(
        lhs, lit(Int32(1)) - col("l"),
        [[[[-2, -6]], [[4], N, E, E, missing], E, missing], missing, [[[-2, -6]], [[1], N, E, E, missing]], [[[-2, -6]]]],
    )

    # the list side broadcast
    one = slice(lhs, 2, 1)
    @test isequal(collect(one["l"]), [[[[3, 7]], [[0], N, E, E, missing]]])
    df = with_columns(concat([one for _ in 1:5]), alias(lit(Series("r", Union{Missing, Int32}[1, 2, 3, missing, 5])), "r"))
    check(
        df, Base.first(col("l")) - col("r"),
        [
            [[[2, 6]], [[-1], N, E, E, missing]],
            [[[1, 5]], [[-2], N, E, E, missing]],
            [[[0, 4]], [[-3], N, E, E, missing]],
            [[NN], NE],
            [[[-2, 2]], [[-5], N, E, E, missing]],
        ],
    )
    check(
        df, col("r") - Base.first(col("l")),
        [
            [[[-2, -6]], [[1], N, E, E, missing]],
            [[[-1, -5]], [[2], N, E, E, missing]],
            [[[0, -4]], [[3], N, E, E, missing]],
            [[NN], NE],
            [[[2, -2]], [[5], N, E, E, missing]],
        ],
    )
end

# py-polars: operations/arithmetic/test_list.py::test_list_boolean_arithmetic_23146
@testset "Boolean List arithmetic" begin
    df = DataFrame((; x = [1]))
    bools(v) = implode(lit(v))
    for (expr, dtype, expected) in (
            (bools([true]) + bools([true]), "list[u32]", [[2]]),
            (bools([true, false]) + bools([true, true]), "list[u32]", [[2, 1]]),
            # upstream's `1` takes the type of the column, giving Int32; Julia's is an Int64
            (bools([true, false]) + 1, "list[i64]", [[2, 1]]),
            (bools([true, false]) + Int32(1), "list[i32]", [[2, 1]]),
        )
        out = select(df, alias(expr, "literal"))
        @test la_dtype(out) == dtype
        @test collect(out["literal"]) == expected
    end
    out = select(DataFrame((; a = [[true, false]], b = [[1, 2]])), col("a") + col("b"))
    @test la_dtype(out) == "list[i64]" && collect(out["a"]) == [[2, 2]]
    out = select(DataFrame((; a = [[true, false]], b = [[128, 128]])), col("a") / col("b"))
    @test la_dtype(out) == "list[f64]" && collect(out["a"]) == [[0.0078125, 0.0]]
end
