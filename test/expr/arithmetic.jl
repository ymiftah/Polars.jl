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

# py-polars: operations/arithmetic/test_arithmetic.py::test_sqrt_neg_inf
@testset "sqrt of negative and infinite values" begin
    df = DataFrame((; val = [-Inf, -9.0, 0.0, 9.0, Inf]))
    @test isequal(collect(select(df, sqrt(col("val")))["val"]), [NaN, NaN, 0.0, 3.0, Inf])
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

# py-polars: operations/arithmetic/test_arithmetic.py::test_simd_float_sum_determinism, ::test_floor_division_float_int_consistency
@testset "float sum is deterministic; floor division of floats and integers" begin
    x = [
        0.021415853782953836, 0.06234123511682772, 0.016962384922753124, 0.002595968402539279,
        0.007632765529696731, 0.012105848332077212, 0.021439787151032317, 0.3223049133700719,
        0.10526670729539435, 0.0859029285522487,
    ]
    df = DataFrame((; x))
    @test all(collect(select(df, sum(col("x")))["x"]) == [0.6579683924555951] for _ in 1:10)

    # upstream draws random values; fixed ones here
    a = [-12.3, 7.0, -0.5, 14.9]
    fl = DataFrame((; a))
    @test collect(select(fl, fld(col("a"), 5))["a"]) == [-3.0, 1.0, -1.0, 2.0]
    @test collect(select(fl, fld(cast(col("a"), Int32), 5))["a"]) == [-3, 1, 0, 2]
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_series_expr_arithm
@testset "a vector on the left of an operator with an Expr" begin
    df = DataFrame((; a = [3, 2, 1]))
    s = [1, 2, 3]
    for op in (+, -, /, fld, *, mod)
        @test isequal(
            collect(select(df, alias(op(lit(s), col("a")), "r"))["r"]),
            collect(select(DataFrame((; s, a = [3, 2, 1])), alias(op(col("s"), col("a")), "r"))["r"]),
        )
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_fused_arithm
@testset "fused multiply-add is applied, but not with literals" begin
    df = DataFrame((; a = [1, 2, 3], b = [10, 20, 30], c = [5, 5, 5]))
    plan(es...) = explain(select(lazy(df), es...))
    es = (col("a") * col("b") + col("c"), alias(col("a") + col("b") * col("c"), "2"))
    @test occursin("col(\"a\").fma([col(\"b\"), col(\"c\")]), col(\"b\").fma([col(\"c\"), col(\"a\")]).alias(\"2\")", plan(es...))
    r = select(df, es...)
    @test collect(r["a"]) == [15, 45, 95] && collect(r["2"]) == [51, 102, 153]
    for (e, name, expected) in [
            (col("a") - col("b") * col("c"), "fsm", [-49, -98, -147]),
            (col("a") * col("b") - col("c"), "fms", [5, 35, 85]),
        ]
        @test occursin("col(\"a\").$name([col(\"b\"), col(\"c\")])", plan(e))
        @test collect(select(df, e)["a"]) == expected
    end
    @test occursin("2 - col(\"c\")", plan(lit(1) * lit(2) - col("c")))
    for e in (col("c") * 2 + 5, col("c") * 2 + col("c"), col("c") * 2 - 5, col("c") * 2 - col("c"), 5 - col("c") * 2, col("c") - col("c") * 2)
        @test !any(occursin(plan(e)), ["fms", "fsm", "fma"])
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_literal_no_upcast, ::test_fma_unknown_type_coercion_28315,
# ::test_int_operator_stability, ::test_literal_subtract_schema_13284
@testset "the dtype of a column next to a literal" begin
    df = DataFrame((; a = Float32[1, 2, 3]))
    r = select(df, alias(col("a") * -5 + 2, "fma"), alias(2 - col("a") * 5, "fsm"), alias(col("a") * 5 - 2, "fms"))
    @test collect(r["fma"]) == [-3, -8, -13] && collect(r["fsm"]) == [-3, -8, -13] && collect(r["fms"]) == [3, 8, 13]
    # an Int64 literal is typed here, so a Float32 column becomes Float64; upstream keeps Float32
    @test_broken all(n -> eltype(r[n]) == Float32, names(r))

    fm = DataFrame((; x = Float32[0, 1], w = Float32[1, 1]))
    r = select(fm, col("x") * col("w") + 1.0e-30 * (col("x") == 0))
    # a Float64 literal is typed here too, upstream gives Float32 [1e-30, 1.0]
    @test_broken eltype(r["x"]) == Float32
    r = select(fm, col("x") * col("w") + 1.0f-30 * (col("x") == 0))
    @test collect(r["x"]) == Float32[1.0f-30, 1] && eltype(r["x"]) == Float32

    # a Julia integer is an Int64 literal (see `convert(Expr, ::Int64)`), so smaller integers widen;
    # upstream keeps the dtype, which a literal of the same type does here
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        s = DataFrame((; s = T[10]))
        two = T(2)
        r = select(s, alias(fld(col("s"), two), "d"), alias(col("s") + two, "a"), alias(col("s") - two, "m"), alias(col("s") * two, "x"), alias(col("s") / two, "q"))
        @test [eltype(r[n]) for n in names(r)] == [T, T, T, T, Float64]
        @test [only(collect(r[n])) for n in names(r)] == [5, 12, 8, 20, 5.0]
        W = T == UInt64 ? Float64 : Int64
        r = select(s, alias(fld(col("s"), 2), "d"), alias(col("s") + 2, "a"), alias(col("s") - 2, "m"), alias(col("s") * 2, "x"))
        @test all(n -> eltype(r[n]) == W, names(r))
    end

    lf = lazy(DataFrame((; a = UInt8[23, 30])))
    schema(one) = collect_schema(agg(group_by(with_columns(lf, col("a") - lit(one)), "a"), len()))
    @test schema(UInt8(1)).types == (Union{Missing, UInt8}, Union{Missing, UInt32})
    @test schema(1).types == (Union{Missing, Int64}, Union{Missing, UInt32})
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_boolean_addition, ::test_bitwise_6311, ::test_arithmetic_null_count
@testset "boolean sums, integer bitwise flags, null counts" begin
    b = DataFrame((; a = [true, false, false], b = [true, false, true]))
    r = select(b, sum_horizontal(col("a"), col("b")))["a"]
    @test collect(r) == [2, 0, 1] && eltype(r) == UInt32

    df = DataFrame((; col1 = [0, 1, 2, 3], flag = [0, 0, 0, 0]))
    x = with_columns(df, when((col("col1") < 1) | (col("col1") >= 3), col("flag") | 2, col("flag")))
    x = with_columns(x, when(col("col1") > -1, col("flag") | 4, col("flag")))
    @test collect(x["col1"]) == [0, 1, 2, 3] && collect(x["flag"]) == [6, 4, 4, 6]

    n = DataFrame((; a = [1, missing, 2], b = [missing, 2, 1]))
    r = select(n, alias(col("a") + col("b"), "no"), alias(1 + col("b"), "l"), alias(col("a") + 1, "r"))
    @test [count(ismissing, collect(r[c])) for c in ("no", "l", "r")] == [2, 1, 1]
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_operator_arithmetic_with_nulls, ::test_null_column_arithmetic
@testset "arithmetic with a missing operand" begin
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float32, Float64)
        df = DataFrame((; n = T[2, 3]))
        for op in (+, fld, mod, *, -), null in (missing, lit(missing))
            r = select(df, op(col("n"), null))["n"]
            @test isequal(collect(r), [missing, missing]) && eltype(r) == Union{Missing, T}
        end
    end
    nn = DataFrame((; a = [missing, missing], b = [missing, missing]))
    for op in (+, mod, *, -), (l, r) in ((col("a"), col("b")), (col("a"), lit([missing])), (alias(lit([missing]), "a"), col("a")))
        @test isequal(collect(select(nn, op(l, r))["a"]), [missing, missing])
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_in_aggregation_3739
@testset "arithmetic on aggregations inside agg" begin
    df = DataFrame((; key = fill("a", 4), x = [4, 2, 2, 4], y = [2, 0, 2, 0]))
    x1 = col("x") - Polars.mean(col("x"))
    y1 = col("y") - Polars.mean(col("y"))
    r = agg(group_by(df, "key"), alias(sum(x1 * y1), "demean_dot"))
    @test collect(r["key"]) == ["a"] && collect(r["demean_dot"]) == [0.0]
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_on_df, ::test_df_series_division, ::test_raise_invalid_shape
@testset "arithmetic on every column of a frame" begin
    df = DataFrame((; a = [1.0, 2.0], b = [3.0, 4.0]))
    values(r) = (collect(r["a"]), collect(r["b"]))
    @test values(select(df, col("*") * 2)) == ([2.0, 4.0], [6.0, 8.0])
    @test values(select(df, col("*") + 2)) == ([3.0, 4.0], [5.0, 6.0])
    @test values(select(df, col("*") / 2)) == ([0.5, 1.0], [1.5, 2.0])
    @test values(select(df, col("*") - 2)) == ([-1.0, 0.0], [1.0, 2.0])
    @test values(select(df, col("*") % 2)) == ([1.0, 0.0], [1.0, 0.0])
    # the name of the left operand is kept, so a literal there needs `keep_name`
    @test values(select(df, keep_name(2 * col("*")))) == ([2.0, 4.0], [6.0, 8.0])
    @test values(select(df, keep_name(2 + col("*")))) == ([3.0, 4.0], [5.0, 6.0])
    @test_throws MethodError df + [1]

    s = DataFrame((; a = [2, 2, 4, 4, 6, 6], b = [2, 2, 10, 5, 6, 6]))
    two = lit(fill(2, 6))
    @test values(select(s, col("*") / two)) == ([1.0, 1.0, 2.0, 2.0, 3.0, 3.0], [1.0, 1.0, 5.0, 2.5, 3.0, 3.0])
    @test values(select(s, fld(col("*"), two))) == ([1, 1, 2, 2, 3, 3], [1, 1, 5, 2, 3, 3])
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_series, ::test_rpow_name_20071
@testset "operators between a column and itself or a scalar" begin
    for T in (Int64, Float64)
        df = DataFrame((; a = T[1, 2]))
        a = col("a")
        for (e, expected) in [
                (a * a, [1, 4]), (a / a, [1.0, 1.0]), (a + a, [2, 4]), (a - a, [0, 0]), (a + 1, [2, 3]),
                (a - 1, [0, 1]), (a / 1, [1.0, 2.0]), (fld(a, 2), [0, 1]), (a * 2, [2, 4]), (2 + a, [3, 4]),
                (1 - a, [0, -1]), (2 * a, [2, 4]), (1 / a, [1.0, 0.5]), (fld(1, a), T == Int64 ? [1, 0] : [1.0, 0.0]),
                (mod(1, a), [0, 1]), (mod(a, 1), [0, 0]), (-a, [-1, -2]), (1.0 - a, [0.0, -1.0]),
                (1.0 / a, [1.0, 0.5]), (1.0 * a, [1, 2]), (1.0 + a, [2, 3]), (mod(1.0, a), [0, 1]),
            ]
            @test collect(select(df, e)[1]) == expected
        end
        @test eltype(select(df, 1 / a)[1]) == Float64
        @test eltype(select(df, fld(1, a))[1]) == T
    end

    # a literal on the left names the column "literal", as for py-polars Exprs, not as for its Series
    r = select(DataFrame((; a = [1, 2])), lit(Int32(1))^col("a"))
    @test names(r) == ["literal"] && collect(r[1]) == [1, 1] && eltype(r[1]) == Int32
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_datetime
@testset "a DateTime column has no multiplication, division, remainder or power" begin
    df = DataFrame((; a = [DateTime(2021, 1, 1)]))
    a = col("a")
    for e in (fld(a, 2), a / 2, a * 2, mod(a, 2), a^2, 2 / a, fld(2, a), 2 * a, mod(2, a), 2^a)
        @test_throws PolarsError select(df, e)
    end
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
        # an Array column cannot be read, so its dtype comes from the display and its values from explode
        @test occursin("array[$(op === (/) ? "f64" : "i64"), 2]", Polars.native_repr(r))
        @test collect(explode(r, "a")["a"]) == expected
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_schema_owned_arithmetic_5669, ::test_schema_true_divide_6643,
# ::test_duration_division_schema, ::test_float_truediv_output_type
@testset "output schema of arithmetic" begin
    df = filter(lazy(DataFrame((; A = [1, 2, 3]))), col("A") >= 3)
    r = collect(with_columns(df, alias(-col("A"), "B")))
    @test names(r) == ["A", "B"] && collect(r["A"]) == [3] && collect(r["B"]) == [-3]

    q = select(select(lazy(DataFrame((; a = [1]))), col("a") / 2), Selectors.by_dtype(Int64))
    @test isempty(collect_schema(q).names) && size(collect(q)) == (0, 0)

    q = select(with_columns(lazy(DataFrame((; a = [1]))), cast_duration(col("a"))), col("a") / col("a"))
    @test collect_schema(q).types == (Union{Missing, Float64},)
    @test collect(collect(q)["a"]) == [1.0]

    ff = lazy(DataFrame((; f32 = Float32[], f64 = Float64[])))
    for (l, r, T) in [("f32", "f32", Float32), ("f32", "f64", Float64), ("f64", "f32", Float64), ("f64", "f64", Float64)]
        @test collect_schema(select(ff, alias(col(l) / col(r), "x"))).types == (Union{Missing, T},)
    end
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_raise_invalid_temporal
@testset "arithmetic between temporal and other dtypes raises" begin
    casts = Dict(
        :duration => x -> cast_duration(x), :int32 => x -> cast(x, Int32), :time => x -> cast(x, Dates.Time),
        :date => x -> cast(x, Date), :datetime => x -> cast(x, DateTime),
    )
    for (a, b, op) in [
            (:duration, :int32, +), (:int32, :duration, +), (:time, :int32, +), (:int32, :time, +), (:date, :int32, +),
            (:int32, :date, +), (:datetime, :duration, *), (:duration, :datetime, *), (:date, :duration, *),
            (:duration, :date, *), (:time, :duration, *), (:duration, :time, *),
        ]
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

# py-polars: operations/arithmetic/test_arithmetic.py::test_invalid_shapes_err, ::test_integer_divide_scalar_zero_lhs_19142
@testset "different lengths raise; zero divided by a column with zero" begin
    df = DataFrame((; a = [1, 2]))
    @test_throws PolarsError select(df, col("a") + lit([1, 2, 3]))
    r = select(DataFrame((; b = [1, 0])), alias(fld(lit([0]), col("b")), "f"), alias(mod(lit([0]), col("b")), "m"))
    @test isequal(collect(r["f"]), [0, missing]) && isequal(collect(r["m"]), [0, missing])
end

# py-polars: operations/arithmetic/test_arithmetic.py::test_arithmetic_i128, ::test_arithmetic_i128_nonint
@testset "arithmetic with an Int128 column" begin
    # there is no cast to Int128, but integers too large for Int64 are read as such
    path = joinpath(mktempdir(), "a.csv")
    write(path, "a\n" * "170141183460469231731687303715884105727\n"^3)
    zeros128 = select(read_csv(path), alias(col("a") - col("a"), "z"))
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float32, Float64, Bool)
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

    for T in (Float32, Float64)
        df = DataFrame((; a = T[1, 3, 9, 27, 81], b = T[3, 3, 9, 3, 9]))
        for (e, expected) in [
                (log(col("b"), col("a")), [0, 1, 1, 3, 2]),
                (log(lit(T(3)), col("a")), [0, 1, 2, 3, 4]),
                (log(col("b"), lit(T(81))), [4, 4, 2, 4, 2]),
            ]
            r = select(df, e)[1]
            @test collect(r) ≈ expected
            @test eltype(r) == T
        end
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
    for T in (Int8, Int16, Int32, Int64, Float32, Float64)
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

# py-polars: operations/arithmetic/test_pow.py::test_pow_dtype
@testset "pow: output dtype of each integer base" begin
    df = DataFrame(
        (;
            foo = UInt32[1, 2, 3, 4, 5], a = Int64[1, 2, 3, 4, 5], b = UInt64[1, 2, 3, 4, 5], c = Int32[1, 2, 3, 4, 5],
            d = UInt32[1, 2, 3, 4, 5], e = Int16[1, 2, 3, 4, 5], f = UInt16[1, 2, 3, 4, 5], g = Int8[1, 2, 1, 2, 1],
            h = UInt8[1, 2, 1, 2, 1],
        )
    )
    bases = ["a", "b", "c", "d", "e", "f", "g", "h"]
    q = with_columns(
        lazy(df), alias(col("foo") * 2^2, "scaled_foo"), alias(col("foo") * 2^2.1, "scaled_foo2"),
        [alias(col(x)^col("h"), "$(x)_pow_h") for x in bases]...,
    )
    q = drop(q, bases)
    # `2^2` is a Julia Int64, so scaled_foo is Int64; upstream's untyped literal keeps UInt32
    types = [UInt32, Int64, Float64, Int64, UInt64, Int32, UInt32, Int16, UInt16, Int8, UInt8]
    @test collect(collect_schema(q).types) == [Union{Missing, t} for t in types]
    r = collect(q)
    @test [eltype(r[n]) for n in names(r)] == types
    @test eltype(select(df, col("foo") * UInt32(4))["foo"]) == UInt32
end

# py-polars: expr/test_arity.py::test_expression_literal_series_order, ::test_when_then_broadcast_nulls_12665,
# ::test_negate_inlined_14278, ::test_nested_level_literals_17377
@testset "literal vectors, broadcasting and nested literals" begin
    df = DataFrame((; a = [1, 2, 3]))
    r = select(df, col("a") + lit([1, 2, 3]))
    @test names(r) == ["a"] && collect(r[1]) == [2, 4, 6]
    r = select(df, lit([1, 2, 3]) + col("a"))
    @test collect(r[1]) == [2, 4, 6]

    th = DataFrame((; val = [1, 2, 3, 4], threshold = [4, missing, missing, 1]))
    r = select(th, alias(when(col("val") > col("threshold"), 1, 0), "when"))
    @test collect(r["when"]) == [0, 0, 0, 1]

    ng = DataFrame((; group = ["A", "A", "B", "B", "B", "C", "C"], value = [1, 2, 3, 4, 5, 6, 7]))
    q = agg(
        group_by(lazy(ng), "group"), alias(tail(as_struct(col("group"), col("value")), 2), "list"),
        alias(Polars.count(tail(sort(col("value")), 2)), "count"),
    )
    r = collect(sort(q, "group"))
    @test collect(r["group"]) == ["A", "B", "C"]
    @test [[(v.group, v.value) for v in l] for l in r["list"]] ==
        [[("A", 1), ("A", 2)], [("B", 4), ("B", 5)], [("C", 6), ("C", 7)]]
    @test collect(r["count"]) == [2, 2, 2]

    q = agg(
        group_by(lazy(DataFrame((; group = [1, 2], value = [1, 2]))), "group"),
        alias(when(all(col("value") < 0), missing, Polars.mean(col("value"))), "res"),
    )
    @test collect_schema(q).types == (Union{Missing, Int64}, Union{Missing, Float64})
    @test sort(collect(collect(q)["res"])) == [1.0, 2.0]
end

# py-polars: expr/test_arity.py::test_broadcast_string_ops_12632
@testset "string predicates broadcast a single value against a column" begin
    df = DataFrame((; name = ["a", "b", "c"], null_utf8 = Union{Missing, String}[missing, missing, missing]))
    null = cast(lit(missing), String)
    for (e, expected) in [
            (lit("a"), [true, false, false]), (head(col("name"), 1), [true, false, false]),
            (null, [missing, missing, missing]), (head(col("null_utf8"), 1), [missing, missing, missing]),
        ]
        for f in (Strings.contains_literal, Strings.contains, Strings.starts_with, Strings.ends_with)
            @test isequal(collect(select(df, f(e, col("name")))[1]), expected)
        end
        for f in (Strings.strip_chars, Strings.strip_chars_start, Strings.strip_chars_end)
            @test size(select(df, f(e, col("name"))), 1) == 3
        end
    end
end

# py-polars: expr/test_dunders.py::test_add_parse_str_input_as_literal, ::test_truediv_parse_str_input_as_col_name
@testset "a string operand is a literal" begin
    @test collect(select(DataFrame((; a = ["x", "y"])), col("a") + "b")["a"]) == ["xb", "yb"]
    df = DataFrame((; a = [10, 12], b = [5, 4]))
    # py-polars reads the "b" of `col("a") / "b"` as a column name; here a string is a value, as for `+`
    @test_throws PolarsError select(df, col("a") / "b")
    r = select(df, col("a") / col("b"))["a"]
    @test collect(r) == [2.0, 3.0] && eltype(r) == Float64
end

# py-polars: expr/test_exprs.py::test_suffix, ::test_prefix, ::test_filter_where, ::test_len_expr, ::test_unique_stable,
# ::test_entropy, ::test_dot_in_group_by, ::test_null_count_expr, ::test_head, ::test_tail
@testset "expression verbs: names, filter, len, unique, entropy, dot, head, tail" begin
    f = fruits_cars_df()
    @test names(select(f, suffix(col("*"), "_reverse"))) == ["fruits_reverse", "cars_reverse", "A_reverse", "B_reverse"]
    @test names(select(f, prefix(col("*"), "reverse_"))) == ["reverse_fruits", "reverse_cars", "reverse_A", "reverse_B"]

    df = DataFrame((; a = [1, 2, 3, 1, 2, 3], b = [4, 5, 6, 7, 8, 9]))
    r = agg(group_by(df, "a"; maintain_order = true), alias(filter(col("b"), col("b") > 4), "c"))
    @test collect(r["a"]) == [1, 2, 3] && collect(r["c"]) == [[7], [5, 8], [6, 9]]

    k = DataFrame((; key = [fill("a", 6); fill("b", 6)], n = UInt8[1, 4, 4, 2, 2, 3, 1, 3, 0, 2, 3, 4]))
    r = sort(agg(group_by(k, "key"), [alias(filter(col("n"), col("n") == i), "n_$i") for i in 0:4]...), "key")
    @test [collect(r["n_$i"]) for i in 0:4] ==
        [[[], [0]], [[1], [1]], [[2, 2], [2]], [[3], [3, 3]], [[4, 4], [4]]]

    l = DataFrame((; a = [1, 2, 3, 3, 3], b = ["a", "a", "b", "a", "a"]))
    @test collect(select(l, len())["len"]) == [5]
    r = agg(group_by(l, "b"; maintain_order = true), len())
    @test collect(r["b"]) == ["a", "b"] && collect(r["len"]) == [4, 1]

    u = DataFrame((; a = [1, 1, 1, 1, 2, 2, 2, 3, 3]))
    @test collect(select(u, unique(col("a"); maintain_order = true))["a"]) == [1, 2, 3]

    en = DataFrame((; group = ["A", "A", "A", "B", "B", "B", "B", "C"], id = [1, 2, 1, 4, 5, 4, 6, 7]))
    r = agg(group_by(en, "group"; maintain_order = true), entropy(col("id"); normalize = true))
    @test collect(r["id"]) ≈ [1.0397207708399179, 1.371381017771811, 0.0]

    dg = DataFrame((; group = ["a", "a", "a", "b", "b", "b"], x = fill(1, 6), y = 1:6))
    r = agg(group_by(dg, "group"; maintain_order = true), alias(Polars.dot(col("x"), col("y")), "dot"))
    @test collect(r["dot"]) == [6, 15]

    nc = select(DataFrame((; key = ["a", "b", "b", "a"], val = [1, 2, missing, 1])), null_count(col("*")))
    @test collect(nc["key"]) == [0] && collect(nc["val"]) == [1]

    h = DataFrame((; a = 1:5))
    for (n, first_n, last_n) in [(0, Int[], Int[]), (3, [1, 2, 3], [3, 4, 5]), (10, 1:5, 1:5)]
        @test collect(select(h, head(col("a"), n))["a"]) == first_n
        @test collect(select(h, tail(col("a"), n))["a"]) == last_n
    end
end

# py-polars: expr/test_exprs.py::test_log_broadcast, ::test_log_broadcast_upcasting, ::test_log, ::test_exp_log1p
@testset "log with a column as base, exp and log1p: every dtype pair" begin
    x, b = [1, 3, 9, 27, 81], [3, 3, 9, 3, 9]
    for T in (Float16, Float32, Float64)
        df = DataFrame((; a = T.(x), b = T.(b), three = fill(T(3), 5), top = fill(T(81), 5)))
        # there is no Float16 literal or cast to Float16, so that dtype uses constant columns
        three, top = T == Float16 ? (col("three"), col("top")) : (lit(T(3)), lit(T(81)))
        for (e, expected) in [
                (log(col("b"), col("a")), [0, 1, 1, 3, 2]),
                (log(three, col("a")), [0, 1, 2, 3, 4]),
                (log(col("b"), top), [4, 4, 2, 4, 2]),
            ]
            r = select(df, e)[1]
            @test collect(r) ≈ expected
            @test eltype(r) == T
        end
    end
    for (A, B, T) in [
            (Float16, Float16, Float16), (Float16, Float32, Float16), (Float16, Float64, Float16),
            (Float32, Float16, Float32), (Float32, Float32, Float32), (Float32, Float64, Float32),
            (Float64, Float16, Float64), (Float64, Float32, Float64), (Float64, Float64, Float64),
            (Float16, Int32, Float16), (Float32, Int32, Float32), (Float64, Int32, Float64),
            (Int32, Float16, Float16), (Int32, Float32, Float32), (Int32, Float64, Float64),
            (Int32, Int32, Float64), (Int64, Int64, Float64),
        ]
        df = DataFrame((; a = A.(x), base = B.(b)))
        r = select(df, log(col("base"), col("a")))["a"]
        @test collect(r) ≈ [0, 1, 1, 3, 2]
        @test eltype(r) == T
    end
    dec = select(DataFrame((; a = string.(x), base = string.(b))), cast_decimal(col("a"), 21, 3), cast_decimal(col("base"), 21, 3))
    r = select(dec, log(col("base"), col("a")))["a"]
    @test collect(r) ≈ [0, 1, 1, 3, 2] && eltype(r) == Float64

    y = [1, 3, 9, 4, 10]
    for (In, Out) in [(Int32, Float64), (Float16, Float16), (Float32, Float32), (Float64, Float64)]
        df = DataFrame((; a = In.(y)))
        r = select(df, alias(Polars.exp(col("a")), "e"), alias(Polars.log1p(col("a")), "l"))
        @test collect(r["e"]) ≈ Out.(exp.(Float64.(y)))
        @test collect(r["l"]) ≈ Out.(log1p.(Float64.(y)))
        @test eltype(r["e"]) == Out && eltype(r["l"]) == Out
    end
end

# py-polars: expr/test_exprs.py::test_dtype_col_selection, ::test_exclude, ::test_exclude_invalid_input
@testset "selecting columns by dtype, and excluding them" begin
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

    ex = DataFrame((; a = Int64[], b = Int64[], c = String[]))
    for (s, expected) in [
            (exclude("a"), ["b", "c"]), (exclude("a", "b"), ["c"]), (exclude(Int64), ["c"]),
            (exclude(String, Float32), ["a", "b"]),
        ]
        @test names(select(ex, s)) == expected
    end
    @test_throws MethodError exclude(5)
    @test_throws MethodError exclude(["a"], Date(2024, 1, 1))
    @test_throws MethodError exclude(Int64, "a")
end

# py-polars: expr/test_exprs.py::test_list_eval_expression, ::test_arr_contains
@testset "list evaluation of element(), and contains" begin
    df = DataFrame((; a = [1, 8, 3], b = [4, 5, 2]))
    r = with_columns(df, alias(Lists.agg(concat_list(col("a"), col("b")), Polars.rank(element())), "rank"))
    @test collect(r["a"]) == [1, 8, 3] && collect(r["rank"]) == [[1, 2], [2, 1], [2, 1]]
    r = select(df, alias(Lists.agg(implode(col("a")), element()), "a"))
    @test collect(r["a"]) == [[1, 8, 3]]

    an = DataFrame((; animals = [["cat", "mouse", "dog"], ["dog", "hedgehog", "mouse", "cat"], ["peacock", "mouse", "aardvark"]]))
    r = collect(filter(lazy(an), Lists.contains(col("animals"), "mouse")))
    @test collect(r["animals"]) == collect(an["animals"])
    r = filter(an, Lists.contains(col("animals"), "mouse"), ~Lists.contains(col("animals"), "hedgehog"))
    @test collect(r["animals"]) == [["cat", "mouse", "dog"], ["peacock", "mouse", "aardvark"]]
end

# py-polars: expr/test_exprs.py::test_pos_neg, ::test_power_by_expression, ::test_logical_boolean
@testset "negation keeps names, power by expression, no boolean context" begin
    df = DataFrame((; x = [3, 2, 1], y = [6, 7, 8]))
    r = with_columns(df, -col("x"), col("y"), -lit(1))
    @test names(r) == ["x", "y", "literal"]
    @test collect(r["x"]) == [-3, -2, -1] && collect(r["y"]) == [6, 7, 8] && collect(r["literal"]) == [-1, -1, -1]
    @test collect(with_columns(df, +col("y"))["y"]) == [6, 7, 8]

    pw = DataFrame((; a = [1, missing, missing, 4, 5, 6], b = [1, 2, missing, 4, missing, 6]))
    r = select(pw, alias(Polars.pow(col("a"), col("b")), "pow_expr"), alias(col("a")^col("b"), "pow_op"), alias(2^col("b"), "pow_op_left"))
    for n in ("pow_expr", "pow_op")
        @test isequal(collect(r[n]), [1, missing, missing, 256, missing, 46656])
    end
    @test isequal(collect(r["pow_op_left"]), [2, 4, missing, 16, missing, 64])

    @test_throws TypeError col("colx") && col("coly")
    @test_throws TypeError col("colx") || col("coly")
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
    # a `DateTime` or `Period` literal is in nanoseconds (py-polars: microseconds), see CLAUDE.md. A Float16 one is Float32
    for t in ("datetime[ns]", "duration[ns]", "f32", "f64", "u16", "i16", "i64", "list[i64]")
        @test occursin(t, repr)
    end
    @test [r[n][1] for n in ("dtm", "dur", "f32", "f64", "u16", "i16", "i64")] == [d, Day(1), 0, 0, 0, 0, 8]
    @test collect(r["list_i64"][1]) == [1, 2, 3]
    r = select(df, lit(DateTime(2023, 1, 1)))
    @test r[1][1] == DateTime(2023, 1, 1)
end

# py-polars: expr/test_exprs.py::test_replace_no_cse, ::test_slice_rejects_non_integral, ::test_slice
@testset "replace on an aggregation; slice" begin
    lf = lazy(DataFrame((; a = [1], b = [2])))
    @test !occursin("POLARS_CSER", explain(select(lf, replace(sum(col("a") * col("a")), 1, missing))))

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
    same(e, f) = isequal(collect(select(df, e)[1]), collect(select(df, f)[1]))
    for c1 in ("x", "y", "z"), c2 in ("x", "y", "z")
        c1 == c2 && continue
        a, b = col(c1), col(c2)
        for (op, f) in [
                (==, Polars.eq), (>, Polars.gt), (fld, Polars.floor_div), (mod, Polars.mod), (-, Polars.sub),
                (*, Polars.mul), (+, Polars.add),
            ]
            @test same(op(a, b), f(a, b))
        end
        for op in (==, >, >=, <, <=, !=, fld, mod, -, /, *, +)
            @test collect(select(df, op(a, b))[1]) == op.(collect(df[c1]), collect(df[c2]))
        end
    end
    @test same(xor(col("x"), col("z")), Polars.xor(col("x"), col("z")))
    x, y, z = col("x"), col("y"), col("z")
    r = select(df, (x >= z) & (y >= z) & (y == y) & (z <= x) & (y != x))
    xs, ys, zs = (collect(df[n]) for n in ("x", "y", "z"))
    @test collect(r[1]) == (xs .>= zs) .& (ys .>= zs) .& (zs .<= xs) .& (ys .!= xs)
    r = select(df, (x == y) | (x == y) | (y == z) | (cast(y, Int64) == z))
    @test collect(r[1]) == (xs .== ys) .| (ys .== zs) .| (trunc.(Int, ys) .== zs)
end
