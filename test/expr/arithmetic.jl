@testset "arithmetic null propagation (py-polars test_arithmetic_null_count)" begin
    # one operand missing per row
    df = DataFrame((; a = [1, missing, 2], b = [missing, 2, 1]))
    r = select(df, alias(col("a") + col("b"), "add"))
    @test isequal(collect(r[:add]), [missing, missing, 3])
end

@testset "direct-call arithmetic functions" begin
    # These functions are often called via operators, but also exist as direct callables
    df = DataFrame((; x = [1, 2, 3], y = [2, 2, 2]))

    # Direct-call forms should match operator forms
    r_op = select(df, (col("x") + col("y")) |> alias("add"))
    r_fn = select(df, add(col("x"), col("y")) |> alias("add"))
    @test r_op[:add] == r_fn[:add]

    r_op_sub = select(df, (col("x") - col("y")) |> alias("sub"))
    r_fn_sub = select(df, sub(col("x"), col("y")) |> alias("sub"))
    @test r_op_sub[:sub] == r_fn_sub[:sub]

    r_op_mul = select(df, (col("x") * col("y")) |> alias("mul"))
    r_fn_mul = select(df, mul(col("x"), col("y")) |> alias("mul"))
    @test r_op_mul[:mul] == r_fn_mul[:mul]

    # Comparison functions
    r_eq = select(df, eq(col("x"), col("y")) |> alias("eq"))
    @test collect(r_eq[:eq]) == [false, true, false]

    # lt collides with the non-exported Base.lt (used internally for sorting), so Polars
    # extends that method directly instead of exporting a bare `lt`
    r_lt = select(df, Base.lt(col("x"), col("y")) |> alias("lt"))
    @test collect(r_lt[:lt]) == [true, false, false]

    r_gt = select(df, gt(col("x"), col("y")) |> alias("gt"))
    @test collect(r_gt[:gt]) == [false, false, true]

    # Boolean functions
    r_and = select(df, and(col("x") > 1, col("y") == 2) |> alias("and"))
    @test collect(r_and[:and]) == [false, true, true]

    r_or = select(df, or(col("x") < 2, col("y") > 2) |> alias("or"))
    @test collect(r_or[:or]) == [true, false, false]
end

@testset "division follows Julia's rules" begin
    # Pairs of integer types, alike and mixed, against Julia's own results. A zero divisor gives
    # `missing` where Julia throws.
    checked(f) = (a, b) -> iszero(b) ? missing : f(a, b)
    values(T) = T <: Signed ? T[-100, -8, -7, -1, 0, 1, 7, 8, 100] : T[0, 1, 7, 8, 100, 200]
    typepairs = (
        (Int8, Int8), (Int64, Int64), (UInt32, UInt32), (Int8, UInt8), (UInt8, Int8), (Int64, UInt32),
        (UInt16, Int32),
    )
    for (A, B) in typepairs
        rows = vec([(a, b) for a in values(A), b in values(B)])
        df = DataFrame((; a = first.(rows), b = last.(rows)))
        # `UInt64` aside, polars computes in a type that holds the values of both
        wide = [Int64.(row) for row in rows]
        for f in (÷, %, fld, mod)
            got = collect(select(df, f(col("a"), col("b")))[1])
            @test isequal(got, [checked(f)(a, b) for (a, b) in wide])
            A === B && @test nonmissingtype(eltype(got)) === A
        end
        @test isequal(Float64.(collect(select(df, col("a") / col("b"))[1])), [a / b for (a, b) in wide])
    end

    floats = vec([(a, b) for a in (-7.5, -7.0, -0.5, 0.0, 7.0, 7.25), b in (-2.0, -0.5, 1.0, 3.0)])
    df = DataFrame((; a = first.(floats), b = last.(floats)))
    for f in (/, ÷, %, fld, mod)
        @test collect(select(df, f(col("a"), col("b")))[1]) ≈ [f(a, b) for (a, b) in floats]
    end
end

@testset "division: literals, nulls, names and other dtypes" begin
    df = DataFrame((; i = [7, -7, missing], u = UInt8[7, 8, 200], g = [1, 1, 2]))
    vals(e) = values_of(df, e)
    @test isequal(vals(col("i") / 2), [3.5, -3.5, missing])
    @test isequal(vals(col("i") ÷ 2), [3, -3, missing])
    @test isequal(vals(col("i") % 4), [3, -3, missing])
    @test isequal(vals(-9 ÷ col("i")), [-1, 1, missing])
    @test isequal(vals(-9 % col("i")), [-2, -2, missing])
    @test isequal(vals(fld(-9, col("i"))), [-2, 1, missing])
    @test isequal(vals(mod(-9, col("i"))), [5, -2, missing])
    for f in (/, ÷, %, fld, mod)
        @test all(ismissing, vals(f(col("i"), missing)))
        @test all(ismissing, vals(f(missing, col("i"))))
        @test names(select(df, f(col("i"), col("u")))) == ["i"]
    end
    @test vals(col("u") ÷ UInt8(3)) == UInt8[2, 2, 66]
    @test eltype(vals(col("u") % UInt8(3))) == UInt8
    @test isequal(vals(col("i") / 0), [Inf, -Inf, missing])
    @test isequal(vals(floor_div(col("i"), 2)), [3, -4, missing])

    # as a predicate, and on an aggregate per group
    @test collect(filter(DataFrame((; x = -3:3)), col("x") % 2 == -1)[:x]) == [-3, -1]
    r = collect(sort(agg(group_by(lazy(df), "g"), alias(Polars.min(col("i")) ÷ 2, "m")), "g"))
    @test isequal(collect(r[:m]), [-3, missing])

    # a Duration can be divided exactly, by a number or another Duration
    dur = DataFrame((; d = [Second(7)]))
    @test collect(select(dur, col("d") / 2)[1]) == [Millisecond(3500)]
    @test collect(select(dur, col("d") / col("d"))[1]) == [1.0]
end

@testset "small integer columns: operations that need polars-ops' own dtype features" begin
    for T in (Int8, Int16)
        df = DataFrame((; x = T[3, -1, 2]))
        vals(e) = values_of(df, e)
        @test vals(-col("x")) == [-3, 1, -2]
        @test vals(abs(col("x"))) == [3, 1, 2]
        @test vals(clip(col("x"), lit(T(0)), lit(T(2)))) == [2, 0, 2]
        @test vals(cum_max(col("x"))) == [3, 3, 3]
        @test vals(exp(col("x"))) ≈ exp.([3, -1, 2])
        @test vals(arg_min(col("x"))) == [1]
        @test vals(is_in(col("x"), T[2, 3])) == [true, false, true]
        @test vals(top_k(col("x"), 2)) == [3, 2]
        @test isequal(vals(rolling_min(col("x"), 2)), [missing, -1, -1])
    end
end

@testset "derived comparison operators: <=, >=, !=" begin
    # polars' C ABI only wraps `eq`/`lt`/`gt` directly; `<=`/`>=`/`!=` are composed from those via
    # `not` (see `_le`/`_ge`/`_neq` in expr/operators.jl). Must agree with `eq`/`lt`/`gt` themselves,
    # including on rows with a null operand (where `not` must propagate null, not just flip a
    # `Bool`, for `<=`/`>=`/`!=` to have the right null semantics).
    df = DataFrame((; x = [1, 2, 3, missing], y = [2, 2, 2, 2]))

    r = select(
        df,
        (col("x") <= col("y")) |> alias("le"),
        (col("x") >= col("y")) |> alias("ge"),
        (col("x") != col("y")) |> alias("ne"),
    )
    @test isequal(collect(r[:le]), [true, true, false, missing])
    @test isequal(collect(r[:ge]), [false, true, true, missing])
    @test isequal(collect(r[:ne]), [true, false, true, missing])
end

@testset "Expr <: Number was dropped -- explicit mixed-argument operators" begin
    df = DataFrame((; x = [1, 2, 3]))

    # both mixed-argument orders, for every operator category -- note operand order matters for
    # the non-symmetric comparisons (`2 <= col("x")` is "is 2 <= x", the reverse of
    # `col("x") <= 2`), unlike `!=` which is symmetric either way
    r = select(
        df,
        (col("x") <= 2) |> alias("le1"), (2 <= col("x")) |> alias("le2"),
        (col("x") >= 2) |> alias("ge1"), (2 >= col("x")) |> alias("ge2"),
        (col("x") != 2) |> alias("ne1"), (2 != col("x")) |> alias("ne2"),
    )
    @test collect(r[:le1]) == [true, true, false]
    @test collect(r[:le2]) == [false, true, true]
    @test collect(r[:ge1]) == [false, true, true]
    @test collect(r[:ge2]) == [true, true, false]
    @test collect(r[:ne1]) == collect(r[:ne2]) == [true, false, true]

    # a literal `missing` operand builds a real null-literal comparison, not Julia's own
    # `missing`-propagation short-circuit (which would return the bare value `missing`, not an
    # `Expr`) -- this is what resolves the `Expr`/`Missing` method ambiguity described in
    # expr/operators.jl.
    for expr in (
            col("x") == missing, missing == col("x"),
            col("x") < missing, missing < col("x"),
            col("x") + missing, missing + col("x"),
        )
        @test expr isa Polars.Expr
    end

    # dot-broadcasting treats `Expr` as a scalar rather than trying to iterate it
    @test collect(select(df, col("x") .> 1)[:x]) == [false, true, true]

    # `isless`/`isequal`/sorting a `Vector{Expr}` are deliberately unsupported: an `Expr`
    # comparison builds another `Expr`, and answering with that instead of a `Bool` would violate
    # both functions' contracts
    @test_throws MethodError isless(col("x"), col("y"))
    @test_throws MethodError sort([col("x"), col("y")])
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_with_logical_on_series_4920, ::test_arithmetic_sub,
# ::test_date_datetime_sub, ::test_time_time_sub, ::test_compound_duration_21389
@testset "temporal and float subtraction" begin
    r = select(DataFrame((; a = [Date(2022, 6, 3)])), col("a") - Date(2022, 1, 1))
    @test collect(r["a"]) == [Day(153)]
    @test eltype(r["a"]) == Microsecond

    for (left, right, expected, T) in [
            (Date(2021, 1, 1), Date(2020, 1, 1), Day(366), Microsecond),
            (DateTime(2021, 1, 1), DateTime(2020, 1, 1), Day(366), Microsecond),
            (Microsecond(Day(1)), Microsecond(Day(2)), Day(-1), Microsecond),
            (2.0, 3.0, -1.0, Float64),
        ]
        df = DataFrame((; l = [left], r = [right]))
        a = select(df, left - col("r"))[1]
        b = select(df, col("l") - right)[1]
        @test collect(a) == [expected] && collect(b) == [expected]
        # a `DateTime` or `Period` literal is in nanoseconds, and polars computes in the coarser unit
        @test eltype(a) == T && eltype(b) == T
    end

    dd = DataFrame((; foo = [Date(2020, 1, 1)], bar = [DateTime(2020, 1, 5)]))
    r = select(dd, col("foo") - col("bar"), col("bar") - col("foo"))
    @test collect(r["foo"]) == [Day(-4)] && collect(r["bar"]) == [Day(4)]

    tt = select(DataFrame((; foo = [-1, 0, 10], bar = [1, 0, 1])), cast(col("foo"), DateTime), cast(col("bar"), DateTime))
    r = select(tt, Dt.time(col("foo")) - Dt.time(col("bar")), Dt.time(col("bar")) - Dt.time(col("foo")))
    @test collect(r["foo"]) == [Microsecond(86_399_999_998), Microsecond(0), Microsecond(9)]
    @test collect(r["bar"]) == [Microsecond(-86_399_999_998), Microsecond(0), Microsecond(-9)]

    lf = lazy(DataFrame((; ts = [DateTime(2024, 1, 1, 1, 2, 3)], duration = [Day(1)])))
    for (e, expected) in [
            (col("ts") + col("duration") * 2, DateTime(2024, 1, 3, 1, 2, 3)),
            (col("ts") - col("duration") * 2, DateTime(2023, 12, 30, 1, 2, 3)),
        ]
        q = select(lf, e)
        @test collect_schema(q).types == (Union{Missing, DateTime},)
        @test collect(collect(q)["ts"]) == [expected]
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_struct_arithmetic
@testset "struct arithmetic with a scalar" begin
    s = select(
        DataFrame((; a = [1, 2], c = [5, 6])),
        alias(as_struct(col("a"), alias(col("a") + col("c"), "c")), "cum_sum"),
    )
    for (e, expected) in [
            (col("cum_sum") * 2, [(2, 12), (4, 16)]),
            (col("cum_sum") - 2, [(-1, 4), (0, 6)]),
            (col("cum_sum") + 2, [(3, 8), (4, 10)]),
            (col("cum_sum") / 2, [(0.5, 3.0), (1.0, 4.0)]),
            (fld(col("cum_sum"), 2), [(0, 3), (1, 4)]),
            (col("cum_sum") * 3, [(3, 18), (6, 24)]),
        ]
        q = select(lazy(s), e)
        out = collect(q)["cum_sum"]
        @test [(v.a, v.c) for v in out] == expected
        @test collect_schema(q).types == (Union{Missing, eltype(out)},)
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_literal_no_upcast, ::test_fma_unknown_type_coercion_28315,
# ::test_int_operator_stability, ::test_literal_subtract_schema_13284
@testset "the dtype of a column next to a literal" begin
    df = DataFrame((; a = Float32[1, 2, 3]))
    r = select(df, alias(col("a") * -5 + 2, "fma"), alias(2 - col("a") * 5, "fsm"), alias(col("a") * 5 - 2, "fms"))
    @test collect(r["fma"]) == [-3, -8, -13] && collect(r["fsm"]) == [-3, -8, -13] && collect(r["fms"]) == [3, 8, 13]
    @test all(n -> eltype(r[n]) == Float32, names(r))

    fm = DataFrame((; x = Float32[0, 1], w = Float32[1, 1]))
    r = select(fm, col("x") * col("w") + 1.0e-30 * (col("x") == 0))
    @test collect(r["x"]) == Float32[1.0f-30, 1] && eltype(r["x"]) == Float32
    r = select(fm, col("x") * col("w") + 1.0f-30 * (col("x") == 0))
    @test collect(r["x"]) == Float32[1.0f-30, 1] && eltype(r["x"]) == Float32

    # An `Int64` is a literal of no type of its own, as in py-polars, so the column keeps its type. A smaller
    # integer has one, like a `lit(2, dtype = ...)`.
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        s = DataFrame((; s = T[10]))
        two = T(2)
        r = select(s, alias(fld(col("s"), two), "d"), alias(col("s") + two, "a"), alias(col("s") - two, "m"), alias(col("s") * two, "x"), alias(col("s") / two, "q"))
        @test [eltype(r[n]) for n in names(r)] == [T, T, T, T, Float64]
        @test [only(collect(r[n])) for n in names(r)] == [5, 12, 8, 20, 5.0]
        r = select(s, alias(fld(col("s"), 2), "d"), alias(col("s") + 2, "a"), alias(col("s") - 2, "m"), alias(col("s") * 2, "x"))
        @test all(n -> eltype(r[n]) == T, names(r))
        @test [only(collect(r[n])) for n in names(r)] == [5, 12, 8, 20]
    end

    lf = lazy(DataFrame((; a = UInt8[23, 30])))
    schema(one) = collect_schema(agg(group_by(with_columns(lf, col("a") - lit(one)), "a"), len()))
    @test schema(UInt8(1)).types == (Union{Missing, UInt8}, Union{Missing, UInt32})
    @test schema(1).types == (Union{Missing, UInt8}, Union{Missing, UInt32})
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_bitwise_6311
@testset "integer bitwise flags in when/then" begin
    df = DataFrame((; col1 = [0, 1, 2, 3], flag = [0, 0, 0, 0]))
    x = with_columns(df, when((col("col1") < 1) | (col("col1") >= 3), col("flag") | 2, col("flag")))
    x = with_columns(x, when(col("col1") > -1, col("flag") | 4, col("flag")))
    @test collect(x["col1"]) == [0, 1, 2, 3] && collect(x["flag"]) == [6, 4, 4, 6]
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_operator_arithmetic_with_nulls, ::test_null_column_arithmetic
@testset "arithmetic with a missing operand" begin
    for T in (Int8, Float64)
        df = DataFrame((; n = T[2, 3]))
        for op in (+, fld, mod, *, -), null in (missing, lit(missing))
            r = select(df, op(col("n"), null))["n"]
            @test isequal(collect(r), [missing, missing]) && eltype(r) == Union{Missing, T}
        end
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_series, ::test_rpow_name_20071
@testset "operators with a scalar on the left, and negation" begin
    df = DataFrame((; a = [1, 2]))
    a = col("a")
    for (e, expected) in [
            (1 - a, [0, -1]), (2 * a, [2, 4]), (1 / a, [1.0, 0.5]), (fld(1, a), [1, 0]), (mod(1, a), [0, 1]),
            (-a, [-1, -2]),
        ]
        @test collect(select(df, e)[1]) == expected
    end

    # a literal on the left names the column "literal", as for py-polars Exprs, not as for its Series
    r = select(DataFrame((; a = [1, 2])), lit(Int32(1))^col("a"))
    @test names(r) == ["literal"] && collect(r[1]) == [1, 1] && eltype(r[1]) == Int32
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_power_series
@testset "pow: dtypes and errors" begin
    df = DataFrame(
        (;
            a = Int64[1, 2], b = [missing, 2.0], c = [Date(2020, 2, 28), Date(2020, 3, 1)], d = UInt8[1, 2],
            e = Int8[1, 2], f = UInt16[1, 2], g = Int16[1, 2], h = UInt32[1, 2], i = Int32[1, 2],
            j = UInt64[1, 2], k = Int64[1, 2], m = UInt64[2^33, 2^33],
        )
    )
    for (e, expected, T) in [
            (col("a")^2, [1, 4], Int64), (col("b")^3, [missing, 8.0], Float64),
            (col("a")^col("a"), [1, 4], Int64), (col("b")^col("b"), [missing, 4.0], Float64),
            (col("a")^col("b"), [missing, 4.0], Float64), (col("d")^col("d"), [1, 4], UInt8),
            (col("e")^col("d"), [1, 4], Int8), (col("f")^col("d"), [1, 4], UInt16),
            (col("g")^col("d"), [1, 4], Int16), (col("h")^col("d"), [1, 4], UInt32),
            (col("i")^col("d"), [1, 4], Int32), (col("j")^col("d"), [1, 4], UInt64),
            (col("k")^col("d"), [1, 4], Int64), (col("a")^col("j"), [1, 4], Int64),
            (2.0^col("a"), [2.0, 4.0], Float64), (2^col("b"), [missing, 4.0], Float64),
            (Polars.pow(col("a"), lit(2)), [1, 4], Int64),
        ]
        r = select(df, e)[1]
        @test isequal(collect(r), expected) && nonmissingtype(eltype(r)) == T
    end
    for e in (col("a")^lit(missing), col("c")^2, 2^col("c"), col("a")^col("hi"), col("a")^col("m"), col("hi")^col("a"))
        @test_throws PolarsError select(df, e)
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_array_arithmetic_same_size
@testset "arithmetic of Array columns" begin
    base = DataFrame((; a = [1, 3], c = UInt8[2, 4], d = [2, 4]))
    df = select(
        base, alias(Lists.to_array(concat_list(col("a"), col("d")), 2), "a"),
        alias(Lists.to_array(concat_list(col("c"), col("c")), 2), "uint8"),
    )
    for (op, other, expected) in [
            (+, "a", [2, 4, 6, 8]), (-, "a", [0, 0, 0, 0]), (*, "a", [1, 4, 9, 16]),
            (/, "a", [1.0, 1.0, 1.0, 1.0]), (mod, "a", [0, 0, 0, 0]), (+, "uint8", [3, 4, 7, 8]),
        ]
        r = select(df, op(col("a"), col(other)))
        # the dtype comes from the display, as an Array has the same Julia type as a List
        @test occursin("array[$(op === (/) ? "f64" : "i64"), 2]", Polars.native_repr(r))
        @test collect(explode(r, "a")["a"]) == expected
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_raise_invalid_temporal
@testset "arithmetic between temporal and other dtypes raises" begin
    casts = Dict(
        :duration => x -> cast_duration(x), :int32 => x -> cast(x, Int32),
        :date => x -> cast(x, Date), :datetime => x -> cast(x, DateTime),
    )
    for (a, b, op) in [(:date, :int32, +), (:datetime, :duration, *)]
        df = select(DataFrame((; a = Int64[])), alias(casts[a](col("a")), "a"), alias(casts[b](col("a")), "b"))
        @test_throws PolarsError select(df, op(col("a"), col("b")))
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_duration_div_multiply
@testset "a duration times or divided by a number" begin
    lf = lazy(DataFrame((; a = Microsecond[Microsecond(100), Microsecond(200), Microsecond(3000)])))
    q = with_columns(
        lf, alias(col("a") / 2, "b"), alias(col("a") / 2.5, "c"), alias(col("a") * 2, "d"),
        alias(col("a") * 2.5, "e"), alias(col("a") / col("a"), "f"),
    )
    D = Union{Missing, Microsecond}
    @test collect_schema(q).types == (D, D, D, D, D, Union{Missing, Float64})
    r = collect(q)
    for (name, expected) in ["b" => [50, 100, 1500], "c" => [40, 80, 1200], "d" => [200, 400, 6000], "e" => [250, 500, 7500]]
        @test collect(r[name]) == Microsecond.(expected)
    end
    @test collect(r["f"]) == [1.0, 1.0, 1.0]

    q = with_columns(lf, alias(2 * col("a"), "b"), alias(2.5 * col("a"), "c"))
    @test collect_schema(q).types == (D, D, D)
    r = collect(q)
    @test collect(r["b"]) == Microsecond.([200, 400, 6000]) && collect(r["c"]) == Microsecond.([250, 500, 7500])
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_invalid_shapes_err
@testset "different lengths raise" begin
    df = DataFrame((; a = [1, 2]))
    @test_throws PolarsError select(df, col("a") + lit([1, 2, 3]))
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_i128, ::test_arithmetic_i128_nonint
@testset "arithmetic with an Int128 column" begin
    # integers too large for Int64 are read as such
    path = joinpath(mktempdir(), "a.csv")
    write(path, "a\n" * "170141183460469231731687303715884105727\n"^3)
    zeros128 = select(read_csv(path), alias(col("a") - col("a"), "z"))
    for T in (Int8, UInt64, Float64, Bool)
        df = hstack(zeros128, [Series("s", T == Bool ? Bool[0, 1, 1] : T[0, 1, 127])])
        r = select(df, alias(col("s") + col("z"), "sz"), alias(col("z") + col("s"), "zs"))
        for n in names(r)
            @test eltype(r[n]) == (T <: AbstractFloat ? Float64 : Int128)
            @test collect(r[n]) == (T == Bool ? [0, 1, 1] : [0, 1, 127])
        end
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_log_exp, ::test_log_broadcast
@testset "log10, log, exp and log1p of Float64, Int32 and Decimal columns" begin
    frames = [
        DataFrame((; a = Float64[1, 100, 1000], b = Float64[0, 2, 3])),
        DataFrame((; a = Int32[1, 100, 1000], b = Int32[0, 2, 3])),
        select(DataFrame((; a = ["1", "100", "1000"], b = ["0", "2", "3"])), cast_decimal(col("a"), 21, 3), cast_decimal(col("b"), 21, 3)),
    ]
    for df in frames
        q = select(
            lazy(df), alias(log10(col("a")), "log10"), alias(log(lit(ℯ), col("a")), "log"),
            alias(Polars.exp(col("b")), "exp"), alias(Polars.log1p(col("a")), "log1p"),
        )
        @test collect_schema(q).types == ntuple(_ -> Union{Missing, Float64}, 4)
        r = collect(q)
        @test collect(r["log10"]) ≈ [0, 2, 3]
        @test collect(r["log"]) ≈ log.([1.0, 100, 1000])
        @test collect(r["exp"]) ≈ exp.([0.0, 2, 3])
        @test collect(r["log1p"]) ≈ log1p.([1.0, 100, 1000])
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_truediv_decimal_schema_28372
@testset "the sum of a decimal column divided by a number" begin
    x = select(lazy(DataFrame((; x = ["1.0", "2.5", "3.5656"]))), cast_decimal(col("x"), 15, 2))
    r = collect(select(x, alias(sum(col("x")) / 7.0, "f"), alias(sum(col("x")) / 7, "i")))
    @test occursin("f64", Polars.native_repr(r)) && occursin("decimal[38,2]", Polars.native_repr(r))
    @test collect(r["f"]) ≈ [1.01]
    @test collect(select(r, cast(col("i"), String))[1]) == ["1.01"]
end

# py-polars: operations/arithmetic/test_neg.py::test_neg_operator, ::test_neg_method, ::test_neg_series_operator,
# ::test_neg_duration, ::test_neg_overflow_wrapping, ::test_neg_unsigned_int, ::test_neg_non_numeric, ::test_neg_decimal
@testset "negation: dtypes, nulls and errors" begin
    for T in (Int8, Float64)
        r = select(DataFrame((; a = Union{Missing, T}[-1, 0, 1, missing])), -col("a"))["a"]
        @test collect(skipmissing(r)) == [1, 0, -1] && ismissing(r[4])
        @test nonmissingtype(eltype(r)) == T
    end
    d = DataFrame((; a = Union{Missing, Microsecond}[Microsecond(Hour(2)), Microsecond(Day(-2)), missing]))
    @test isequal(collect(select(d, -col("a"))["a"]), [Microsecond(Hour(-2)), Microsecond(Day(2)), missing])
    r = select(DataFrame((; a = Int8[-128])), -col("a"))["a"]
    @test collect(r) == [-128] && eltype(r) == Int8
    @test_throws PolarsError select(DataFrame((; a = UInt8[1, 2, 3])), -col("a"))
    @test_throws PolarsError select(DataFrame((; a = ["p", "q", "r"])), -col("a"))

    dec = select(DataFrame((; a = ["-1.5", "0.0", "5.0", missing])), cast_decimal(col("a"), 2, 1))
    r = select(dec, -col("a"))
    @test occursin("decimal[2,1]", Polars.native_repr(r))
    @test isequal(collect(select(r, cast(col("a"), String))[1]), ["1.5", "0.0", "-5.0", missing])
end

# py-polars: operations/arithmetic/test_pos.py::test_pos, ::test_pos_string, ::test_pos_datetime
@testset "unary plus" begin
    for x in ([1, 2], [""], [DateTime(2022, 1, 1)])
        @test collect(select(DataFrame((; x)), +col("x"))["x"]) == x
    end
end

# py-polars: expr/test_arity.py::test_expression_literal_series_order
@testset "a literal vector on either side of a column" begin
    df = DataFrame((; a = [1, 2, 3]))
    r = select(df, col("a") + lit([1, 2, 3]))
    @test names(r) == ["a"] && collect(r[1]) == [2, 4, 6]
    r = select(df, lit([1, 2, 3]) + col("a"))
    @test collect(r[1]) == [2, 4, 6]
end

# py-polars: expr/test_dunders.py::test_add_parse_str_input_as_literal, ::test_truediv_parse_str_input_as_col_name
@testset "a string next to + is a literal, and a column next to /" begin
    @test collect(select(DataFrame((; a = ["x", "y"])), col("a") + "b")["a"]) == ["xb", "yb"]
    df = DataFrame((; a = [10, 12], b = [5, 4]))
    for b in ("b", :b, col("b"))
        r = select(df, col("a") / b)["a"]
        @test collect(r) == [2.0, 3.0] && eltype(r) == Float64
    end
end

# py-polars: expr/test_exprs.py::test_log_broadcast, ::test_log_broadcast_upcasting, ::test_log
@testset "log with a column as base: dtype pairs" begin
    x, b = [1, 3, 9, 27, 81], [3, 3, 9, 3, 9]
    df = DataFrame((; a = Float64.(x), b = Float64.(b)))
    for (e, expected) in [
            (log(col("b"), col("a")), [0, 1, 1, 3, 2]),
            (log(lit(3.0), col("a")), [0, 1, 2, 3, 4]),
            (log(col("b"), lit(81.0)), [4, 4, 2, 4, 2]),
        ]
        r = select(df, e)[1]
        @test collect(r) ≈ expected
        @test eltype(r) == Float64
    end
    for (A, B, T) in [(Float32, Float64, Float32), (Int32, Int32, Float64)]
        df = DataFrame((; a = A.(x), base = B.(b)))
        r = select(df, log(col("base"), col("a")))["a"]
        @test collect(r) ≈ [0, 1, 1, 3, 2]
        @test eltype(r) == T
    end
end

# py-polars: expr/test_exprs.py::test_dtype_col_selection
@testset "selecting columns by dtype" begin
    empty_ = DataFrame(
        (;
            a1 = DateTime[], b = Date[], c = Dates.Time[], e = Int8[], f = Int16[], g = Int32[], h = Int64[],
            i = Float32[], j = Float64[], k = UInt8[], l = UInt16[], m = UInt32[], n = UInt64[], o = Float16[],
        )
    )
    df = with_columns(
        empty_, alias(cast_datetime(col("a1"); time_unit = :ms), "a2"), alias(cast_datetime(col("a1"); time_unit = :ms), "a3"),
        alias(cast_datetime(col("a1"); time_unit = :ns), "a4"), alias(cast_duration(col("h")), "d1"),
        alias(cast_duration(col("h"); time_unit = :ms), "d2"), alias(cast_duration(col("h"); time_unit = :us), "d3"),
        alias(cast_duration(col("h"); time_unit = :ns), "d4"),
    )
    picked(s) = names(select(df, s))
    @test picked(Selectors.integer()) == ["e", "f", "g", "h", "k", "l", "m", "n"]
    @test picked(Selectors.float()) == ["i", "j", "o"]
    @test picked(Selectors.numeric()) == ["e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o"]
    @test picked(Selectors.temporal()) == ["a1", "b", "c", "a2", "a3", "a4", "d1", "d2", "d3", "d4"]
    @test picked(Selectors.datetime()) == ["a1", "a2", "a3", "a4"]
    @test picked(Selectors.duration()) == ["d1", "d2", "d3", "d4"]
end

# py-polars: expr/test_exprs.py::test_pos_neg
@testset "negation and unary plus keep column names" begin
    df = DataFrame((; x = [3, 2, 1], y = [6, 7, 8]))
    r = with_columns(df, -col("x"), col("y"), -lit(1))
    @test names(r) == ["x", "y", "literal"]
    @test collect(r["x"]) == [-3, -2, -1] && collect(r["y"]) == [6, 7, 8] && collect(r["literal"]) == [-1, -1, -1]
    @test collect(with_columns(df, +col("y"))["y"]) == [6, 7, 8]
end

# py-polars: expr/test_exprs.py::test_lit_dtypes, ::test_lit_empty_tu
@testset "dtype of literals" begin
    df = DataFrame((; a = [1]))
    d = DateTime(2049, 10, 5, 1, 2, 3, 987)
    r = select(
        df, alias(lit(d), "dtm"), alias(lit(Day(1)), "dur"), alias(lit(Float16(0)), "f16"), alias(lit(0.0f0), "f32"),
        alias(lit(0.0), "f64"), alias(lit(UInt16(0)), "u16"), alias(lit(Int16(0)), "i16"), alias(lit([8]), "i64"),
        alias(lit([[1, 2, 3]]), "list_i64"),
    )
    repr = join(Polars.native_repr(select(r, col(n))) for n in names(r))
    # A Float16 is a Float32 one
    for t in ("datetime[μs]", "duration[μs]", "f32", "f64", "u16", "i16", "i64", "list[i64]")
        @test occursin(t, repr)
    end
    @test [r[n][1] for n in ("dtm", "dur", "f32", "f64", "u16", "i16", "i64")] == [d, Day(1), 0, 0, 0, 0, 8]
    @test collect(r["list_i64"][1]) == [1, 2, 3]
    r = select(df, lit(DateTime(2023, 1, 1)))
    @test r[1][1] == DateTime(2023, 1, 1)
end

# py-polars: expr/test_exprs.py::test_slice_rejects_non_integral, ::test_slice
@testset "slice: offsets and lengths that raise, len and wildcard" begin
    sl = lazy(DataFrame((; a = [0, 1, 2, 3], b = [1.5, 2, 3, 4])))
    for e in (slice(col("a"), head(col("b"), 1), 1), slice(col("a"), 1, slice(col("b"), 2, 2)), slice(col("a"), lit("1"), 1))
        @test_throws PolarsError collect(select(sl, e))
    end
    df = DataFrame((; a = [0, 1, 2, 3], b = [1, 2, 3, 4]))
    @test collect(select(df, slice(col("a"), 1, len()))["a"]) == [1, 2, 3]
    r = select(df, slice(col("*"), 1, 1))
    @test collect(r["a"]) == [1] && collect(r["b"]) == [2]
end

# py-polars: expr/test_exprs.py::test_operators_vs_expressions
@testset "operators agree with the named functions and with Julia" begin
    df = DataFrame((; x = [5, 6, 7, 4, 8], y = [1.5, 2.5, 1.0, 4.0, -5.75], z = [-9, 2, -1, 4, 8]))
    for (c1, c2) in (("x", "z"), ("y", "x"))
        a, b = col(c1), col(c2)
        for op in (==, >, >=, <, <=, !=, fld, mod, -, /, *, +)
            @test collect(select(df, op(a, b))[1]) == op.(collect(df[c1]), collect(df[c2]))
        end
    end
    x, y, z = col("x"), col("y"), col("z")
    r = select(df, (x >= z) & (y >= z) & (y == y) & (z <= x) & (y != x))
    xs, ys, zs = (collect(df[n]) for n in ("x", "y", "z"))
    @test collect(r[1]) == (xs .>= zs) .& (ys .>= zs) .& (zs .<= xs) .& (ys .!= xs)
    r = select(df, (x == y) | (x == y) | (y == z) | (cast(y, Int64) == z))
    @test collect(r[1]) == (xs .== ys) .| (ys .== zs) .| (trunc.(Int, ys) .== zs)
end

@testset "÷ and % of two columns of $T are those of Julia" for T in (
        Int8, Int16, Int32, Int64, Int128, UInt8, UInt16, UInt32, UInt64, UInt128, Float32, Float64,
    )
    values = T <: Unsigned ? T[0, 1, 2, 7, 100, typemax(T)] :
        T <: Integer ? T[0, 1, -1, 7, -7, 100, typemax(T), typemin(T), typemin(T) + 1] :
        T[0, 1, -1, 2.5, -2.5, 7, -7, 1000, Inf, -Inf, NaN]
    divisors = T <: Unsigned ? T[0, 1, 3, 7, typemax(T)] : T <: Integer ? T[0, 1, 3, -3, 7, typemax(T), typemin(T)] :
        T[0, 1, 3, -3, 2.5, -2.5, 1.0e10, Inf, -Inf, NaN]
    # Julia throws for a whole number divided by 0, and polars gives a null. With a float, 1 ÷ 0 is Inf as in Python, and
    # polars computes the remainder from the quotient, which is NaN for a divisor of Inf.
    by_julia(f, a, b) = T <: Integer ? (b == 0 ? missing : f(a, b)) : f === div ? trunc(a / b) : isinf(b) ? T(NaN) : f(a, b)
    same(x, y) = isequal(x, y) || x == 0 && y == 0
    pairs = vec(collect(Iterators.product(values, divisors)))
    df = DataFrame((; a = [first.(pairs); missing; T(1)], b = [last.(pairs); T(1); missing]))
    for (f, op) in ((div, ÷), (rem, %))
        result = select(df, op(col("a"), col("b")))["a"]
        @test nonmissingtype(eltype(result)) == T
        @test all(splat(same), zip(result, [[by_julia(f, a, b) for (a, b) in pairs]; missing; missing]))
        # a value for all rows, on either side
        for x in divisors
            @test all(splat(same), zip(values_of(DataFrame((; a = values)), op(col("a"), lit(x))), by_julia.(f, values, x)))
        end
        for x in values
            @test all(splat(same), zip(values_of(DataFrame((; b = divisors)), op(lit(x), col("b"))), by_julia.(f, x, divisors)))
        end
    end
end

@testset "÷ and %: literals alone, Booleans, nulls and other types" begin
    df = DataFrame((; b = [true, false, missing], i = [7, -7, missing], d = [Minute(1), Minute(2), missing], n = [missing, missing, missing]))
    @test values_of(df, lit(-7) ÷ 2) == [-3] && values_of(df, lit(-7) % 2) == [-1]
    @test isequal(values_of(df, col("b") % 2.5), [1.0, 0.0, missing])
    @test isequal(values_of(df, 2.5 % col("b")), [0.5, NaN, missing])
    for expr in (col("n") % col("i"), col("i") ÷ col("n"), col("n") % col("d"), 2 % col("n"))
        @test isequal(values_of(df, expr), [missing, missing, missing])
    end
    for expr in (col("d") ÷ col("d"), col("d") % 2, col("b") ÷ 2.5)
        @test_throws PolarsError select(df, expr)
    end
    # in groups, over windows, for no rows and for the values of lists
    groups = DataFrame((; g = [1, 1, 2], x = [-7, 7, -5], l = [[-7, 7], [5], [-3]]))
    by_group = agg(group_by(groups, "g"; maintain_order = true), col("x") ÷ 2, alias(sum(col("x")) % 3, "r"))
    @test columns_of(by_group) == (g = [1, 2], x = [[-3, 3], [-2]], r = [0, -2])
    @test values_of(groups, (col("x") ÷ 2) |> sum |> over("g")) == [0, 0, -2]
    @test values_of(groups, col("l") ÷ 2) == [[-3, 3], [2], [-1]]
    @test values_of(head(groups, 0), col("x") % 2) == Int64[]
    @test collect(collect(select(lazy(groups), col("x") % 2); engine = :streaming)["x"]) == [-1, 1, -1]
end

@testset "÷ and % of lists, arrays and structs" begin
    df = DataFrame(
        (;
            l = [[-7, 7, missing], Int[], missing, [5]], m = [[2, -2, 1], Int[], [1, 2], missing], i = [2, 3, 2, missing],
            n = [[[-7], [7, -5]], [Int[]], [[1]], missing], s = [(x = -7, y = 9), (x = 7, y = -9), missing, (x = 0, y = 1)],
        )
    )
    # Rows before the first one that is read, and one with a list and no result, which has to leave its values out.
    sliced = slice(concat([df, df]), 3, 5)
    rows(frame, expr) = isequal(values_of(sliced, expr), [values_of(frame, expr); values_of(frame, expr)][4:8])
    for (expr, expected) in (
            col("l") ÷ 2 => [[-3, 3, missing], [], missing, [2]], col("l") % 2 => [[-1, 1, missing], [], missing, [1]],
            col("l") ÷ col("i") => [[-3, 3, missing], [], missing, [missing]], col("l") % col("m") => [[-1, 1, missing], [], missing, missing],
            col("i") ÷ col("m") => [[1, -1, 2], [], [2, 1], missing], 20 % col("l") => [[6, 6, missing], [], missing, [0]],
            col("l") ÷ 0 => [[missing, missing, missing], [], missing, [missing]], col("l") ÷ 2.5 => [[-2.0, 2.0, missing], [], missing, [2.0]],
            col("n") ÷ 2 => [[[-3], [3, -2]], [[]], [[0]], missing], col("n") % 2 => [[[-1], [1, -1]], [[]], [[1]], missing],
            col("s") ÷ 2 => [(x = -3, y = 4), (x = 3, y = -4), missing, (x = 0, y = 0)],
            col("s") % col("i") => [(x = -1, y = 1), (x = 1, y = 0), missing, (x = missing, y = missing)],
        )
        @test isequal(values_of(df, expr), expected) && rows(df, expr)
    end
    array = select(df, filter(col("l"), Lists.lengths(col("l")) == 3) |> Lists.to_array(3))
    @test isequal(values_of(array, col("l") ÷ 2), [[-3, 3, missing]]) && isequal(values_of(array, col("l") % col("l")), [[0, 0, missing]])
    @test first_dtype(select(array, col("l") % 2)) == first_dtype(array)
end
