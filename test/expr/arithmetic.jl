@testset "arithmetic operators" begin
    df = DataFrame((; x = [1, 2, 3], y = [10, 20, 30]))

    r = select(
        df, (col("x") + col("y")) |> alias("add"),
        (col("y") - col("x")) |> alias("sub"),
        (col("x") * col("y")) |> alias("mul"),
        (col("y") / col("x")) |> alias("div"),
        (col("x")^2) |> alias("pow")
    )
    @test r[:add] == [11, 22, 33]
    @test r[:sub] == [9, 18, 27]
    @test r[:mul] == [10, 40, 90]
    @test collect(r[:div]) == [10.0, 10.0, 10.0]
    @test collect(r[:pow]) == [1, 4, 9]

    # mixed scalar/Expr promotion, both directions
    r2 = select(df, (col("x") + 1) |> alias("addscalar"), (1 + col("x")) |> alias("scalaradd"))
    @test r2[:addscalar] == [2, 3, 4]
    @test r2[:scalaradd] == [2, 3, 4]
end

@testset "unary negation (-expr) (see plans/parity/gap_closure_scope.md)" begin
    df = DataFrame((; a = Union{Missing, Int}[1, -2, 3, missing]))
    r = select(df, alias(-col("a"), "n"))
    @test isequal(collect(r[:n]), [-1, 2, -3, missing])
end

@testset "comparison operators" begin
    df = DataFrame((; x = [1, 2, 3]))

    @test filter(df, col("x") == 2)[:x] == [2]
    @test filter(df, col("x") < 2)[:x] == [1]
    @test filter(df, col("x") > 2)[:x] == [3]
end

@testset "boolean operators" begin
    df = DataFrame((; a = [true, true, false, false], b = [true, false, true, false]))

    r = select(
        df, (col("a") & col("b")) |> alias("and"),
        (col("a") | col("b")) |> alias("or"),
        xor(col("a"), col("b")) |> alias("xorcol")
    )
    @test collect(r[:and]) == [true, false, false, false]
    @test collect(r[:or]) == [true, true, true, false]
    @test collect(r[:xorcol]) == [false, true, true, false]
end

@testset "boolean operators Kleene three-valued logic with missing" begin
    # `&`/`|` on Polars.jl route through the same Rust `Expr::and`/`Expr::or` as py-polars'
    # `&`/`|` dunders (verified against `polars-compute`'s `boolean::and`/`or` kernel source,
    # explicitly Kleene-logic), so a `false`/`true` operand short-circuits regardless of a
    # `missing` on the other side -- distinct from strict null propagation, where any missing
    # operand would poison the whole row.
    df = DataFrame((; a = [false, true, missing], b = Union{Missing, Bool}[missing, missing, missing]))
    r = select(df, alias(col("a") & col("b"), "and"), alias(col("a") | col("b"), "or"))
    @test isequal(collect(r[:and]), [false, missing, missing]) # false & anything = false
    @test isequal(collect(r[:or]), [missing, true, missing]) # true | anything = true

    # bitwise `|`/`&` also work on plain integer columns (not just Bool), per py-polars'
    # test_bitwise_6311 -- these are the same Rust operator, not a separate boolean-only path
    df_int = DataFrame((; flag = [0, 0, 0, 0]))
    r_int = select(df_int, alias(Polars.or(col("flag"), lit(2)), "flag"))
    @test collect(r_int[:flag]) == [2, 2, 2, 2]
end

@testset "arithmetic null propagation (py-polars test_arithmetic_null_count / test_null_column_arithmetic)" begin
    # one operand missing per-row, both broadcast directions
    df = DataFrame((; a = [1, missing, 2], b = [missing, 2, 1]))
    r = select(
        df, alias(col("a") + col("b"), "add"),
        alias(lit(1) + col("b"), "broadcast_left"),
        alias(col("a") + lit(1), "broadcast_right"),
    )
    @test isequal(collect(r[:add]), [missing, missing, 3])
    @test isequal(collect(r[:broadcast_left]), [missing, 3, 2])
    @test isequal(collect(r[:broadcast_right]), [2, missing, 3])

    # an entirely-null column: every row of the result is missing, not an error. Uses an
    # explicitly-typed `Union{Missing,Int}` fixture rather than the bare `[missing, missing]`
    # literal -- the latter constructs as a plain `Vector{Missing}`, which currently crashes
    # DataFrame construction with an UndefVarError (see plans/parity/batch-1-math-arithmetic.md;
    # genuine Julia-side gap, deferred to the dataframe/construction.jl batch, not this one).
    df_null = DataFrame((; a = Union{Missing, Int}[missing, missing], b = Union{Missing, Int}[missing, missing]))
    r_null = select(df_null, alias(col("a") + col("b"), "add"))
    @test isequal(collect(r_null[:add]), [missing, missing])
end

@testset "pow: null exponent raises cleanly (py-polars test_power_series, Step 5 process-abort check)" begin
    df = DataFrame((; a = [1, 2]))
    @test_throws PolarsError select(df, alias(col("a")^lit(missing), "a"))
end

@testset "arithmetic edge cases" begin
    # Division by zero produces Inf (for float division)
    df_div = DataFrame((; x = [1.0, 2.0, 3.0], y = [1.0, 0.0, -1.0]))
    r_div = select(df_div, col("x") / col("y") |> alias("div"))
    @test r_div[:div][1] == 1.0
    @test isinf(r_div[:div][2]) && r_div[:div][2] > 0
    @test r_div[:div][3] == -3.0

    # Negative exponent produces fractional result
    df_pow = DataFrame((; x = [2.0, 3.0], n = [-1.0, -2.0]))
    r_pow = select(df_pow, col("x")^col("n") |> alias("pow"))
    @test r_pow[:pow][1] ≈ 0.5
    @test r_pow[:pow][2] ≈ 1 / 9

    # Modulo operation
    df_mod = DataFrame((; x = [10, 11, 12], y = [3, 3, 3]))
    r_mod = select(df_mod, (col("x") % col("y")) |> alias("rem"))
    @test collect(r_mod[:rem]) == [1, 2, 0]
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

    r_op_div = select(df, (col("x") ÷ col("y")) |> alias("div"))
    r_fn_div = select(df, div(col("x"), col("y")) |> alias("div"))
    @test collect(r_op_div[:div]) == collect(r_fn_div[:div])

    r_op_pow = select(df, (col("x")^2) |> alias("pow"))
    r_fn_pow = select(df, pow(col("x"), lit(2)) |> alias("pow"))
    @test collect(r_op_pow[:pow]) == collect(r_fn_pow[:pow])

    r_op_rem = select(df, (col("x") % col("y")) |> alias("rem"))
    r_fn_rem = select(df, rem(col("x"), col("y")) |> alias("rem"))
    @test collect(r_op_rem[:rem]) == collect(r_fn_rem[:rem])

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
    # Every pair of integer types, against Julia's own results. A zero divisor gives `missing` where
    # Julia throws.
    checked(f) = (a, b) -> iszero(b) ? missing : f(a, b)
    ints = (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32)
    values(T) = T <: Signed ? T[-100, -8, -7, -1, 0, 1, 7, 8, 100] : T[0, 1, 7, 8, 100, 200]
    for A in ints, B in ints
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
    vals(e) = collect(select(df, alias(e, "r"))[1])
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
    @test floor_div(col("i"), 2) isa Polars.Expr
    @test isequal(vals(floor_div(col("i"), 2)), [3, -4, missing])

    # as a predicate, and on an aggregate per group
    @test collect(filter(DataFrame((; x = -3:3)), col("x") % 2 == -1)[:x]) == [-3, -1]
    r = collect(sort(agg(group_by(lazy(df), "g"), alias(Polars.min(col("i")) ÷ 2, "m")), "g"))
    @test isequal(collect(r[:m]), [-3, missing])

    # a Duration can be divided exactly, by a number or another Duration
    dur = DataFrame((; d = [Second(7)]))
    @test collect(select(dur, col("d") / 2)[1]) == [Millisecond(3500)]
    @test collect(select(dur, col("d") / col("d"))[1]) == [1.0]

    # Julia's own methods are untouched
    @test (7 ÷ 2, -7 % 2, fld(-7, 2), mod(-7, 2)) == (3, -1, -4, 1)
end

@testset "small integer columns: operations that need polars-ops' own dtype features" begin
    for T in (Int8, Int16)
        df = DataFrame((; x = T[3, -1, 2]))
        vals(e) = collect(select(df, alias(e, "r"))[1])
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

@testset "derived comparison operators: <=, >=, != (Julia-side P2.1)" begin
    # polars' C ABI only wraps `eq`/`lt`/`gt` directly; `<=`/`>=`/`!=` are composed from those via
    # `not` (see `_le`/`_ge`/`_neq` in expr/expr.jl). Must agree with `eq`/`lt`/`gt` themselves,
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

@testset "arccos / degrees / radians (API gap batch four, Phase 1; fixture mirrors py-polars' test_trigonometric)" begin
    # Upstream's exact fixture (`test_trigonometric` in series_test.py, parametrized over `arccos`
    # among others): null propagates as null, NaN propagates as NaN, and `arccos(π)` is NaN because
    # π > 1 is out of arccos's [-1, 1] domain -- the edge a happy-path-only fixture would miss.
    dftrig = DataFrame((; a = Union{Float64, Missing}[0.0, π, missing, NaN]))

    r = select(dftrig, alias(arccos(col("a")), "arccos"))
    out = collect(r[:arccos])
    @test out[1] ≈ acos(0.0)
    @test isnan(out[2]) # out-of-domain (π > 1), not an error
    @test ismissing(out[3])
    @test isnan(out[4])

    # degrees/radians over the same fixture, at least the null case (both are pure elementwise
    # linear scalings with no domain restriction, so no analogous NaN-from-domain case exists)
    r2 = select(dftrig, alias(degrees(col("a")), "deg"), alias(radians(col("a")), "rad"))
    deg = collect(r2[:deg])
    rad = collect(r2[:rad])
    @test deg[1] ≈ 0.0 && rad[1] ≈ 0.0
    @test deg[2] ≈ 180.0 && rad[2] ≈ π * π / 180
    @test ismissing(deg[3]) && ismissing(rad[3])
    @test isnan(deg[4]) && isnan(rad[4])

    # test_trigonometric_invalid_input: a String column must raise a catchable PolarsError, not
    # abort the process -- CLAUDE.md documents two real incidents of exactly this failure mode for
    # other functions, so this matters more here than it does upstream. Message text is
    # deliberately not asserted on, only that it raises cleanly.
    dfstr = DataFrame((; s = ["1", "2", "3"]))
    @test_throws PolarsError select(dfstr, arccos(col("s")))
end

@testset "arcsin / arctan (py-polars test_trigonometric fixture)" begin
    # Same fixture/shape as the `arccos` testset above: null propagates, NaN propagates,
    # `arcsin(π)` is NaN (π > 1, out of arcsin's [-1, 1] domain) while `arctan` has no domain
    # restriction at all.
    dftrig = DataFrame((; a = Union{Float64, Missing}[0.0, π, missing, NaN]))

    r = select(dftrig, alias(arcsin(col("a")), "asin"), alias(arctan(col("a")), "atan"))
    asin_out = collect(r[:asin])
    atan_out = collect(r[:atan])

    @test asin_out[1] ≈ asin(0.0)
    @test isnan(asin_out[2]) # out-of-domain (π > 1), not an error
    @test ismissing(asin_out[3])
    @test isnan(asin_out[4])

    @test atan_out[1] ≈ atan(0.0)
    @test atan_out[2] ≈ atan(π) # no domain restriction
    @test ismissing(atan_out[3])
    @test isnan(atan_out[4])

    dfstr = DataFrame((; s = ["1", "2", "3"]))
    @test_throws PolarsError select(dfstr, arcsin(col("s")))
    @test_throws PolarsError select(dfstr, arctan(col("s")))
end

@testset "arccosh / arcsinh / arctanh / cot / cbrt (API gap audit quick-win batch)" begin
    # arccosh: domain [1, ∞) -- 0.5 is out of domain (NaN, not an error), matching the
    # arccos/arcsin out-of-domain convention above. Julia's own `acosh` throws a `DomainError`
    # for out-of-domain input rather than returning NaN, so out-of-domain is asserted directly
    # rather than compared against a Base call.
    dfcosh = DataFrame((; a = Union{Float64, Missing}[1.0, 0.5, missing, NaN]))
    r = select(dfcosh, alias(arccosh(col("a")), "acosh"))
    out = collect(r[:acosh])
    @test out[1] ≈ Base.acosh(1.0)
    @test isnan(out[2]) # out-of-domain (0.5 < 1), not an error
    @test ismissing(out[3])
    @test isnan(out[4])

    # arcsinh: no domain restriction.
    dfsinh = DataFrame((; a = Union{Float64, Missing}[0.0, -1.0, missing, NaN]))
    r2 = select(dfsinh, alias(arcsinh(col("a")), "asinh"))
    out2 = collect(r2[:asinh])
    @test out2[1] ≈ Base.asinh(0.0)
    @test out2[2] ≈ Base.asinh(-1.0)
    @test ismissing(out2[3])
    @test isnan(out2[4])

    # arctanh: domain (-1, 1) -- 2.0 is out of domain (NaN).
    dftanh = DataFrame((; a = Union{Float64, Missing}[0.0, 2.0, missing, NaN]))
    r3 = select(dftanh, alias(arctanh(col("a")), "atanh"))
    out3 = collect(r3[:atanh])
    @test out3[1] ≈ Base.atanh(0.0)
    @test isnan(out3[2]) # out-of-domain (|2.0| > 1), not an error
    @test ismissing(out3[3])
    @test isnan(out3[4])

    # cot: undefined at multiples of π -- cos/sin -> a division by zero (Inf), not NaN.
    dfcot = DataFrame((; a = Union{Float64, Missing}[0.5, 0.0, missing, NaN]))
    r4 = select(dfcot, alias(Base.cot(col("a")), "cot"))
    out4 = collect(r4[:cot])
    @test out4[1] ≈ Base.cot(0.5)
    @test isinf(out4[2]) && out4[2] > 0 # cot(0) -> +Inf, a pole not a domain error
    @test ismissing(out4[3])
    @test isnan(out4[4])

    # py-polars' own shared fixture (series_test.py::test_trigonometric, parametrized over these
    # three among others): [0.0, π, None, NaN]. π is out of arctanh's (-1,1) domain but *inside*
    # arccosh's [1,∞) domain -- upstream's shared parametrization doesn't happen to exercise
    # arccosh's own domain edge (that's what the dedicated 0.5 fixture above is for), but does
    # cross-check the in-domain value against `np.arccosh`/`np.arcsinh` directly, which the
    # hand-picked fixture above doesn't.
    dftrig_pi = DataFrame((; a = Union{Float64, Missing}[0.0, π, missing, NaN]))
    r_pi = select(
        dftrig_pi, alias(arcsinh(col("a")), "asinh"), alias(arccosh(col("a")), "acosh"),
        alias(arctanh(col("a")), "atanh")
    )
    @test collect(r_pi[:asinh])[1:2] ≈ Base.asinh.([0.0, π])
    @test collect(r_pi[:acosh])[2] ≈ Base.acosh(Float64(π)) # in-domain (π > 1), a real value
    @test isnan(collect(r_pi[:atanh])[2]) # out-of-domain (π > 1)
    @test ismissing(collect(r_pi[:asinh])[3]) && ismissing(collect(r_pi[:acosh])[3]) &&
        ismissing(collect(r_pi[:atanh])[3])
    @test isnan(collect(r_pi[:asinh])[4]) && isnan(collect(r_pi[:acosh])[4]) &&
        isnan(collect(r_pi[:atanh])[4])

    # py-polars' own test_trigonometric_cot: cot(π) is a huge finite value, not exactly ±Inf --
    # π isn't exactly representable in Float64, so sin(π) is a tiny nonzero epsilon rather than
    # an exact zero, landing near (not at) the pole. Distinct from cot(0)'s exact-zero pole above;
    # both matter; upstream's expected value is `-8.1656e15` (checked here via Julia's own `cot`
    # rather than the hardcoded literal, since the two should be bit-for-bit identical Float64 ops).
    r4b = select(dftrig_pi, alias(Base.cot(col("a")), "cot"))
    @test collect(r4b[:cot])[2] ≈ Base.cot(Float64(π))
    @test collect(r4b[:cot])[2] < -1.0e15 # sanity-check against upstream's literal -8.1656e15

    # cbrt: unlike sqrt, has no domain restriction -- a negative input has a real cube root.
    dfcbrt = DataFrame((; a = Union{Float64, Missing}[-8.0, 0.0, missing, NaN]))
    r5 = select(dfcbrt, alias(Base.cbrt(col("a")), "cbrt"))
    out5 = collect(r5[:cbrt])
    @test out5[1] ≈ -2.0
    @test out5[2] == 0.0
    @test ismissing(out5[3])
    @test isnan(out5[4])

    dfstr = DataFrame((; s = ["1", "2", "3"]))
    @test_throws PolarsError select(dfstr, arccosh(col("s")))
    @test_throws PolarsError select(dfstr, arcsinh(col("s")))
    @test_throws PolarsError select(dfstr, arctanh(col("s")))
    @test_throws PolarsError select(dfstr, Base.cot(col("s")))

    # cbrt is the one outlier here: unlike every other function in this testset (and unlike
    # `abs`/`arccos`/`arcsin`/`arctan` above), it shares polars' `PowFunction` family with `sqrt`,
    # which implicitly casts a String column to Float64 rather than raising -- a non-numeric
    # string becomes `missing`, not a `PolarsError`. Verified live before writing this assertion;
    # do not "fix" it to `@test_throws` without re-checking against upstream, since `sqrt` itself
    # has never been asserted either way in this suite (see `test/expr/math.jl`).
    r6 = select(dfstr, alias(Base.cbrt(col("s")), "cbrt"))
    @test collect(r6[:cbrt]) ≈ Base.cbrt.([1.0, 2.0, 3.0])
    dfstr_nonnumeric = DataFrame((; s = ["abc", "def"]))
    r7 = select(dfstr_nonnumeric, alias(Base.cbrt(col("s")), "cbrt"))
    @test all(ismissing, collect(r7[:cbrt]))

    # py-polars' own test_trigonometric_invalid_input also checks a Date column (via `cosh`, as
    # one representative function), not just String -- ported here across every function closed
    # in this batch, since a wrapped operation panicking or aborting on an untested dtype is
    # exactly the failure mode `guard_error` exists to catch (see CLAUDE.md).
    dfdate = DataFrame((; s = [Date(1990, 2, 28), Date(2022, 7, 26)]))
    @test_throws PolarsError select(dfdate, arccosh(col("s")))
    @test_throws PolarsError select(dfdate, arcsinh(col("s")))
    @test_throws PolarsError select(dfdate, arctanh(col("s")))
    @test_throws PolarsError select(dfdate, Base.cot(col("s")))

    # cbrt again the outlier: silently casts a Date's physical (days-since-epoch) representation
    # to Float64 rather than raising, consistent with its String leniency above.
    r8 = select(dfdate, alias(Base.cbrt(col("s")), "cbrt"))
    @test !any(ismissing, collect(r8[:cbrt]))
end

@testset "log1p / log10 (API gap batch four, Phase 1; domain edges per py-polars' test_exp_log1p)" begin
    dflog = DataFrame((; x = [0.0, -1.0, -2.0, 1.0, 9.0]))
    r = select(dflog, alias(Base.log1p(col("x")), "log1p"))
    out = collect(r[:log1p])
    @test out[1] == 0.0
    @test isinf(out[2]) && out[2] < 0 # log1p(-1) -> -Inf
    @test isnan(out[3]) # log1p(-2) -> NaN, below domain
    @test out[4] ≈ Base.log1p(1.0)
    @test out[5] ≈ Base.log1p(9.0)

    dflog10 = DataFrame((; x = [1.0, 10.0, 100.0, 0.0, -5.0]))
    r2 = select(dflog10, alias(Base.log10(col("x")), "log10"))
    out2 = collect(r2[:log10])
    @test out2[1:3] ≈ [0.0, 1.0, 2.0]
    @test isinf(out2[4]) && out2[4] < 0 # log10(0) -> -Inf
    @test isnan(out2[5]) # log10(negative) -> NaN

    # missing passthrough for both
    dfmissing = DataFrame((; x = Union{Float64, Missing}[1.0, missing]))
    r3 = select(dfmissing, alias(Base.log1p(col("x")), "log1p"), alias(Base.log10(col("x")), "log10"))
    @test ismissing(collect(r3[:log1p])[2])
    @test ismissing(collect(r3[:log10])[2])
end

@testset "Expr <: Number was dropped -- explicit mixed-argument operators (Julia-side P2.1)" begin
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
    # expr/expr.jl.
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
