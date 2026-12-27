# Ported from py-polars operations/test_cast.py. py-polars casts strictly by default, so upstream's
# default is `strict = true` here.

_cast_values(df, e) = collect(select(df, alias(e, "r"))[:r])
_cast_column(v, dtype; kwargs...) = _cast_values(DataFrame((; a = v)), cast(col("a"), dtype; kwargs...))
# a length-1 frame cast through `select`, and the same value as a literal
function _cast_both(df, literal, dtype; strict)
    a = select(df, alias(cast(col("a"), dtype; strict), "r"))
    b = select(df, alias(cast(literal, dtype; strict), "r"))
    return [(collect(x[:r]), eltype(x[:r])) for x in (a, b)]
end
_plain(v) = (DataFrame((; a = [v])), lit(v))

# py-polars: operations/test_cast.py::test_string_date, ::test_invalid_string_date
@testset "cast String to Date" begin
    @test _cast_column(["2021-01-01"], Date; strict = true) == [Date(2021, 1, 1)]
    @test_throws PolarsError _cast_column(["2021-01-aa"], Date; strict = true)
    @test isequal(_cast_column(["2021-01-aa"], Date), [missing])
end

# py-polars: operations/test_cast.py::test_string_datetime, ::test_invalid_string_datetime
@testset "cast String to DateTime" begin
    strings = ["2021-12-19T00:39:57", "2022-12-19T16:39:57"]
    for unit in (:ns, :us, :ms)
        @test _cast_column(strings, DateTime; time_unit = unit) ==
            [DateTime(2021, 12, 19, 0, 39, 57), DateTime(2022, 12, 19, 16, 39, 57)]
    end
    # py-polars raises; a cast to DateTime is never strict here (docstring of `cast`)
    spaced = ["2021-12-19 00:39:57", "2022-12-19 16:39:57"]
    @test isequal(_cast_column(spaced, DateTime; time_unit = :ns, strict = true), [missing, missing])
end

# py-polars: operations/test_cast.py::test_string_datetime_timezone
@testset "cast String to a time zone aware DateTime" begin
    df = DataFrame((; a = ["1996-12-19T16:39:57 +00:00", "2022-12-19T00:39:57 +00:00"]))
    for (unit, zone, wall) in (
            (:ns, "America/Caracas", [DateTime(1996, 12, 19, 12, 39, 57), DateTime(2022, 12, 18, 20, 39, 57)]),
            (:ms, "America/Santiago", [DateTime(1996, 12, 19, 13, 39, 57), DateTime(2022, 12, 18, 21, 39, 57)]),
            (:us, "UTC", [DateTime(1996, 12, 19, 16, 39, 57), DateTime(2022, 12, 19, 0, 39, 57)]),
        )
        aware = cast(col("a"), DateTime; time_unit = unit, time_zone = zone)
        @test _cast_values(df, Dt.replace_time_zone(aware, nothing)) == wall
    end
end

# py-polars: operations/test_cast.py::test_leading_plus_zero_int, ::test_leading_plus_zero_uint, ::test_leading_plus_zero_float
@testset "cast String with a leading plus or zeros to a number" begin
    signed = ["-000000000000002", "-1", "-0", "0", "+0", "1", "+1", "0000000000000000000002", "+000000000000000000003"]
    for T in (Int8, Int16, Int32, Int64)
        got = _cast_column(signed, T; strict = true)
        @test got == [-2, -1, 0, 0, 0, 1, 1, 2, 3] && eltype(got) == T
    end
    unsigned = ["0", "+0", "1", "+1", "0000000000000000000002", "+000000000000000000003"]
    for T in (UInt8, UInt16, UInt32, UInt64)
        got = _cast_column(unsigned, T; strict = true)
        @test got == [0, 0, 1, 1, 2, 3] && eltype(got) == T
    end
    floats = ["-000000000000002.0", "-1.0", "-.5", "-0.0", "0.", "+0", "+.5", "1", "+1", "0000000000000000000002", "+000000000000000000003"]
    for T in (Float32, Float64)
        got = _cast_column(floats, T; strict = true)
        @test got == [-2.0, -1.0, -0.5, 0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 2.0, 3.0] && eltype(got) == T
    end
end

# py-polars: operations/test_cast.py::test_strict_cast_int, ::test_cast_int
@testset "cast between signed and unsigned integers, strict and not" begin
    for (v, To) in (
            (Int8(-1), UInt8), (Int16(-1), UInt16), (Int32(-1), UInt32), (Int64(-1), UInt64),
            (UInt8(128), Int8), (UInt16(32768), Int16), (UInt32(2)^31, Int32), (UInt64(2)^63, Int64),
        )
        df, literal = _plain(v)
        @test_throws PolarsError select(df, cast(col("a"), To; strict = true))
        @test_throws PolarsError select(df, cast(literal, To; strict = true))
        for (got, T) in _cast_both(df, literal, To; strict = false)
            @test isequal(got, [missing]) && T == Union{Missing, To}
        end
    end
    for To in (Int8, Int16, Int32, Int64), strict in (true, false)
        df, literal = _plain(unsigned(To)(typemax(To)))
        for (got, T) in _cast_both(df, literal, To; strict)
            @test got == [typemax(To)] && T == To
        end
    end
end

# py-polars: operations/test_cast.py::test_strict_cast_temporal, ::test_cast_temporal
@testset "cast between temporal types and integers, strict and not" begin
    function succeeds(df, literal, To, expected, T = typeof(expected))
        for strict in (true, false), (got, eltype_) in _cast_both(df, literal, To; strict)
            @test got == [expected] && eltype_ == T
        end
        return
    end
    function fails(df, literal, To)
        @test_throws PolarsError select(df, cast(col("a"), To; strict = true))
        @test_throws PolarsError select(df, cast(literal, To; strict = true))
        for (got, _) in _cast_both(df, literal, To; strict = false)
            @test isequal(got, [missing])
        end
        return
    end
    # a DateTime column and literal of a given time unit, from the number of those units
    datetime(n, unit) = (
        select(DataFrame((; a = [n])), cast(col("a"), DateTime; time_unit = unit)),
        cast(lit(n), DateTime; time_unit = unit),
    )
    for (unit, per_ms) in ((:ms, 1), (:us, 10^3), (:ns, 10^6))
        for strict in (true, false)
            for (got, T) in _cast_both(_plain(Date(1970, 1, 1))..., DateTime; strict)
                @test got == [DateTime(1970, 1, 1)] && T == DateTime
            end
        end
        succeeds(datetime(0, unit)..., Date, Date(1970, 1, 1))
        succeeds(datetime(Dates.value(DateTime(2000, 1, 1, 1) - DateTime(1970)) * per_ms, unit)..., Dates.Time, Dates.Time(1))
    end
    for (P, To, expected) in (
            (Millisecond, Int32, Int32(1000)), (Microsecond, Int64, 10^6), (Nanosecond, Int64, 10^9),
        )
        succeeds(select(DataFrame((; a = [Second(1)])), cast(col("a"), P)), cast(lit(Second(1)), P), To, expected)
        succeeds(_plain(Dates.Time(1))..., P, P(Hour(1)), P)
    end
    for T in (UInt8, UInt16, UInt32, UInt64, Int8, Int16, Int32, Int64)
        succeeds(_plain(T(100))..., Date, Date(1970, 4, 11))
    end
    fails(_plain(typemax(Int64))..., Date)
    fails(_plain(-(Int64(2)^62))..., Date)
    fails(_plain(Date(1970, 5, 10))..., Int8)
    fails(_plain(Date(2149, 6, 7))..., Int16)
    far = Dates.value(DateTime(9999, 12, 31) - DateTime(1970)) * 1000
    fails(datetime(far, :us)..., Int8)
    fails(datetime(far, :us)..., Int16)
end

# py-polars: operations/test_cast.py::test_cast_string, ::test_strict_cast_string
@testset "cast String to a number at its limits, strict and not" begin
    for (s, To, expected) in (
                ("127", Int8, typemax(Int8)), ("32767", Int16, typemax(Int16)),
                ("2147483647", Int32, typemax(Int32)), ("9223372036854775807", Int64, typemax(Int64)),
                ("1.0", Float32, 1.0f0), ("1.0", Float64, 1.0),
            ), strict in (true, false)
        for (got, T) in _cast_both(_plain(s)..., To; strict)
            @test got == [expected] && T == To
        end
    end
    for (s, To) in (("128", Int8), ("32768", Int16), ("2147483648", Int32), ("9223372036854775808", Int64))
        df, literal = _plain(s)
        @test_throws PolarsError select(df, cast(col("a"), To; strict = true))
        @test_throws PolarsError select(df, cast(literal, To; strict = true))
        for (got, _) in _cast_both(df, literal, To; strict = false)
            @test isequal(got, [missing])
        end
    end
end

# py-polars: operations/test_cast.py::test_cast_categorical_name_retention
@testset "cast of a Categorical keeps the name" begin
    categorical = select(DataFrame((; a = ["1"])), cast_categorical(col("a")))
    for e in (cast(col("a"), String), cast_categorical(col("a")))
        out = select(categorical, e)
        @test Tables.columnnames(out) == (:a,) && collect(out[:a]) == ["1"]
    end
end

# py-polars: operations/test_cast.py::test_cast_date_to_time, ::test_cast_time_to_date, ::test_err_on_time_datetime_cast, ::test_err_on_invalid_time_zone_cast
@testset "casts between types that don't convert" begin
    dates = DataFrame((; a = [Date(1970, 1, 1), Date(2000, 12, 31)]))
    times = DataFrame((; a = [Dates.Time(10), Dates.Time(11, 30, 59)]))
    @test_throws PolarsError select(dates, cast(col("a"), Dates.Time))
    @test_throws PolarsError select(times, cast(col("a"), Date))
    @test_throws PolarsError select(times, cast(col("a"), DateTime))
    @test_throws PolarsError select(DataFrame((; a = [DateTime(2021, 1, 1)])), cast(col("a"), DateTime; time_zone = "qwerty"))
end

# py-polars: operations/test_cast.py::test_cast_decimal_to_boolean, ::test_cast_decimal_to_decimal_high_precision, ::test_cast_integer_to_decimal, ::test_invalid_cast_float_to_decimal
@testset "cast to and from Decimal" begin
    @test _cast_values(DataFrame((; a = ["0.0", "1.5", "-1.5"])), cast(cast_decimal(col("a"), 38, 1), Bool)) == [false, true, true]
    nines = "9"^22
    @test _cast_values(DataFrame((; a = [nines])), cast(cast_decimal(cast_decimal(col("a"), 38, 0), 22, 0), String)) == [nines]
    @test _cast_values(DataFrame((; a = [1, 2, 3])), cast(cast_decimal(col("a"), 10, 2), String)) == ["1.00", "2.00", "3.00"]
    # broken: py-polars raises, `cast_decimal` has no `strict` keyword and gives missing
    for v in (Inf, NaN)
        df = DataFrame((; a = [v]))
        @test isequal(_cast_values(df, cast(cast_decimal(col("a"), 10, 2), String)), [missing])
        @test_broken try
            select(df, cast_decimal(col("a"), 10, 2))
            false
        catch e
            e isa PolarsError
        end
    end
end

# py-polars: operations/test_cast.py::test_list_uint8_to_bytes, ::test_list_uint8_to_bytes_strict
@testset "cast List(UInt8) to Binary" begin
    # `Vector{Vector{UInt8}}` would be read as Binary already, so build the List with `implode`
    binary(values; kwargs...) = _cast_values(DataFrame((; a = values)), cast(col("a"), Vector{UInt8}; kwargs...))
    empty_list = select(DataFrame((; a = UInt8[])), implode(col("a")))
    @test _cast_values(empty_list, cast(col("a"), Vector{UInt8})) == [UInt8[]]
    lists = DataFrame((; g = [1, 1, 2, 2], a = UInt8[1, 2, 3, 4]))
    lists = sort(collect(agg(group_by(lazy(lists), "g"), col("a"))), "g")
    for strict in (false, true)
        @test _cast_values(lists, cast(col("a"), Vector{UInt8}; strict)) == [[0x01, 0x02], [0x03, 0x04]]
    end
    nullable = [Union{Missing, UInt8}[1, 2], missing, Union{Missing, UInt8}[3, 4]]
    @test isequal(binary(nullable), [[0x01, 0x02], missing, [0x03, 0x04]])
    L = Vector{Union{Missing, UInt8}}
    mixed = Union{Missing, L}[missing, L([111, 110, 101]), L([12, missing]), L([116, 119, 111]), L(0:255)]
    # a list with a null in it becomes a null
    @test isequal(binary(mixed), [missing, Vector{UInt8}("one"), missing, Vector{UInt8}("two"), collect(0x00:0xff)])
    @test_throws PolarsError binary([Union{Missing, UInt8}[1, 2], [3, missing]]; strict = true)
end

# py-polars: operations/test_cast.py::test_all_null_cast_5826, ::test_bool_numeric_supertype, ::test_cast_consistency, ::test_cast_python_dtypes, ::test_invalid_bool_to_cat
@testset "cast: all null, sum of a Bool, literals, Julia types, Bool to Categorical" begin
    out = _cast_column(Union{Missing, String}[missing], Bool; strict = true)
    @test isequal(out, [missing]) && eltype(out) == Union{Missing, Bool}

    df = DataFrame((; v = collect(1:6)))
    for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
        @test only(_cast_values(df, cast(sum(col("v") < 3), T) / len())) ≈ 2 / 6
    end

    base = with_columns(DataFrame(NamedTuple()), alias(lit(0.0), "a"))
    out = with_columns(base, alias(cast(col("a"), String), "b"), alias(cast(lit(0.0), String), "c"))
    @test (collect(out[:a]), collect(out[:b]), collect(out[:c])) == ([0.0], ["0.0"], ["0.0"])

    for (T, E) in ((Int, Int64), (Float64, Float64), (Bool, Bool), (String, String))
        @test eltype(_cast_column([0, 1], T)) == E
    end

    for v in (true, false)
        @test_throws PolarsError select(DataFrame((; a = [v])), cast_categorical(col("a")))
    end
end

# Lists and structs can't be named as a target dtype, so their inner types are cast with
# `Lists.apply` and `as_struct`.
# py-polars: operations/test_cast.py::test_nested_strict_casts_failing, ::test_nested_strict_casts_succeeds, ::test_strict_cast_nested
@testset "strict casts inside lists and structs" begin
    to_int(e, T; strict = true) = cast(e, T; strict)
    retype(Tx, Ty) = as_struct(
        to_int(Structs.field_by_name(col("s"), "x"), Tx), to_int(Structs.field_by_name(col("s"), "y"), Ty),
    )
    list(v) = DataFrame((; a = v))
    @test_throws PolarsError select(list([["A"]]), Lists.apply(col("a"), to_int(element(), Int8)))
    @test_throws PolarsError select(list([[["A"]]]), Lists.apply(col("a"), Lists.apply(element(), to_int(element(), Int8))))
    structs = select(
        DataFrame((; x = ["1", "A", "3", "X", "5"], y = ["2", "B", "4", "Y", "6"])),
        alias(as_struct(col("x"), col("y")), "s"),
    )
    @test_throws PolarsError select(structs, retype(Int8, Int32))

    ints(df) = _cast_values(df, Lists.apply(col("a"), to_int(element(), Int64)))
    @test ints(select(list([["A"], ["1"], ["2"]]), slice(col("a"), 1, 2))) == [[1], [2]]
    odd = lit([true, false, true, false, true])
    @test ints(filter(list([["1"], ["A"], ["2"], ["B"], ["3"]]), odd)) == [[1], [2], [3]]
    rows = [(x = 1, y = 2), (x = 3, y = 4), (x = 5, y = 6)]
    @test _cast_values(filter(structs, odd), retype(Int64, Int64)) == rows
    masked = select(structs, alias(when(odd, col("s"), missing), "s"))
    @test isequal(
        _cast_values(masked, when(is_not_null(col("s")), retype(Int64, Int64), missing)),
        [rows[1], missing, rows[2], missing, rows[3]],
    )

    df = DataFrame((; a = ["42", "10a"]))
    @test_throws PolarsError select(df, as_struct(alias(cast(col("a"), Int32; strict = true), "x")))
    @test isequal(_cast_values(df, as_struct(alias(cast(col("a"), Int32), "x"))), [(x = 42,), (x = missing,)])
end

# py-polars: operations/test_cast.py::test_cast_temporals_overflow_16039
@testset "casts to a nanosecond DateTime out of range" begin
    ns(v; kwargs...) = _cast_column(v, DateTime; time_unit = :ns, kwargs...)
    @test ns([DateTime(2025, 1, 1)]; strict = true) == [DateTime(2025, 1, 1)]
    @test ns([Date(1677, 9, 22)]; strict = true) == [DateTime(1677, 9, 22)]
    @test ns([Date(2262, 4, 11)]; strict = true) == [DateTime(2262, 4, 11)]
    # py-polars raises for these; a cast to DateTime is never strict here (docstring of `cast`)
    @test isequal(ns([DateTime(9999, 1, 1)]; strict = true), [missing])
    @test isequal(ns([DateTime(2025, 1, 1), DateTime(9999, 1, 1)]; strict = true), [DateTime(2025, 1, 1), missing])
    @test isequal(ns([Date(1677, 9, 21)]; strict = true), [missing])
    @test isequal(ns([Date(2262, 4, 12)]; strict = true), [missing])
    lists = DataFrame((; a = [[DateTime(2025, 1, 1)], [DateTime(9999, 1, 1)]]))
    out = _cast_values(lists, Lists.apply(col("a"), cast(element(), DateTime; time_unit = :ns)))
    @test isequal(out, [[DateTime(2025, 1, 1)], [missing]])
end

const _NUMERIC = (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float32, Float64)

# py-polars: operations/test_cast.py::test_cast_to_self_is_pruned, ::test_prune_superfluous_cast, ::test_not_prune_necessary_cast
@testset "a cast to the column's own dtype is dropped from the plan" begin
    lf = with_columns(lazy(DataFrame((; x = [1]))), alias(cast(col("x"), Int64; strict = true), "y"))
    @test occursin("col(\"x\").alias(\"y\")", explain(lf))
    @test collect(collect(lf)[:y]) == [1]
    for T in _NUMERIC
        lf = lazy(DataFrame((; a = T[1, 2, 3])))
        @test !occursin("strict_cast", explain(select(lf, cast(col("a"), T; strict = true))))
    end
    lf = lazy(DataFrame((; a = UInt16[1, 2, 3])))
    @test occursin("strict_cast", explain(select(lf, cast(col("a"), UInt8; strict = true))))
end

# py-polars: operations/test_cast.py::test_cast_optimizer_in_list_eval_23924, ::test_lit_cast_arithmetic_23677, ::test_lit_cast_arithmetic_matrix_schema
@testset "the planned schema of arithmetic with casts is the collected one" begin
    function planned_is_collected(q)
        planned, got = collect_schema(q), Tables.schema(collect(q))
        return planned.names == got.names && nonmissingtype.(planned.types) == nonmissingtype.(got.types)
    end
    wrong = []
    for T in _NUMERIC, I in _NUMERIC, op in (*, /)
        lists = select(DataFrame((; a = T[1])), implode(col("a")))
        inner = cast(op(element(), cast(element(), I; strict = true)), T; strict = true)
        planned_is_collected(select(lazy(lists), Lists.apply(col("a"), inner))) || push!(wrong, (T, I, op))
    end
    @test isempty(wrong)

    q = select(lazy(DataFrame((; a = Float32[1]))), col("a") / lit(Int32(1)))
    @test Tables.schema(collect(q)).types == (Float64,)

    for C in (_NUMERIC..., Missing), L in (_NUMERIC..., Missing), op in (*, /)
        # Missing stands for py-polars' Unknown: an untyped integer column and literal
        df = DataFrame((; a = C === Missing ? [1] : C[1]))
        planned_is_collected(select(lazy(df), op(col("a"), L === Missing ? lit(1) : lit(L(1))))) || push!(wrong, (C, L, op))
    end
    @test isempty(wrong)
end
