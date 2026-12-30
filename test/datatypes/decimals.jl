# Values are checked as strings, which show the whole scale, and dtypes through the display.
function decimal_strings(df, name)
    values = collect(df[name])
    @test nonmissingtype(eltype(values)) <: Union{Missing, Decimal}
    strings = [ismissing(x) ? missing : string(x) for x in values]
    @test isequal(collect(select(df, cast(col(name), String))[name]), strings)
    return strings
end
decimal_dtype(df, name) = String(strip(split(Polars.native_repr(select(df, col(name))), '\n')[5], ['│', ' ']))
# the `keys` columns are left as they are, and come first
function decimal_frame(precision, scale; keys = (;), columns...)
    df = DataFrame(merge(keys, (; columns...)))
    casts = [cast_decimal(col(String(n)), precision, scale) for n in Base.keys(columns)]
    return select(df, [col(String(n)) for n in Base.keys(keys)]..., casts...)
end
function read_text_csv(text)
    path = joinpath(mktempdir(), "d.csv")
    write(path, text)
    return read_csv(path)
end

# py-polars: datatypes/test_decimal.py::test_decimal_format, ::test_string_to_decimal, ::test_read_csv_decimal,
# ::test_string_to_decimal_combined_prec_scale_24801, ::test_decimal_cast, ::test_decimal_from_large_ints_9084,
# ::test_cast_float_to_decimal_12775, ::test_decimal_supertype
@testset "making decimal columns from strings, floats, integers and CSV" begin
    for (input, scale) in [
            ("0.00", 2), ("-1.000000000000000000000000000", 27), ("0.0100", 4), ("0.010000000000000000000000000", 27),
        ]
        df = decimal_frame(38, scale; a = [input])
        @test decimal_strings(df, "a") == [input]
    end

    values = ["40.12", "3420.13", "120134.19", "3212.98", "12.90", "143.09", "143.9", "-62.44"]
    s = decimal_frame(8, 2; a = values)
    @test decimal_dtype(s, "a") == "decimal[8,2]"
    @test decimal_strings(s, "a") == ["40.12", "3420.13", "120134.19", "3212.98", "12.90", "143.09", "143.90", "-62.44"]
    s = decimal_frame(4, 2; a = ["0.01", "10.0"])
    @test decimal_dtype(s, "a") == "decimal[4,2]" && decimal_strings(s, "a") == ["0.01", "10.00"]

    df = with_columns(read_text_csv("a,b\n123.12,a\n1.1,a\n0.01,a"), cast_decimal(col("a"), 38, 2))
    @test decimal_dtype(df, "a") == "decimal[38,2]"
    @test decimal_strings(df, "a") == ["123.12", "1.10", "0.01"] && collect(df["b"]) == ["a", "a", "a"]

    d = decimal_frame(38, 1; decimals = ["2", "2", "-1.5"])
    r = with_columns(d, alias(cast(col("decimals"), Float32), "b2"))
    @test decimal_strings(r, "decimals") == ["2.0", "2.0", "-1.5"]
    @test collect(r["b2"]) == [2.0, 2.0, -1.5] && eltype(r["b2"]) == Float32

    numbers = ["2963091539321097135000000000", "25658709114149718824803874"]
    big_ints = read_text_csv("a\n" * join(numbers, "\n"))
    @test eltype(big_ints["a"]) == Int128
    @test decimal_strings(select(big_ints, cast_decimal(col("a"), 38, 0)), "a") == numbers

    f = DataFrame((; a = [1.5]))
    @test decimal_strings(select(f, cast_decimal(col("a"), 38, 0)), "a") == ["2"]
    @test decimal_strings(select(f, cast_decimal(col("a"), 38, 1)), "a") == ["1.5"]

    r = select(DataFrame((; column_0 = [0.12345678])), cast_decimal(col("column_0"), 38, 6) * 1)
    @test startswith(decimal_dtype(r, "column_0"), "decimal")
end

# py-polars: datatypes/test_decimal.py::test_decimal_raise_oob_precision, ::test_decimal_cast_limit
@testset "casting beyond decimal limits" begin
    @test_throws ArgumentError select(DataFrame((; a = [1.0])), cast_decimal(col("a"), 76, 38))

    nines = "9"^38
    fits = read_text_csv("a\n$nines\n-$nines")
    @test decimal_strings(select(fits, cast_decimal(col("a"), 38, 0)), "a") == [nines, "-" * nines]
    @test_throws ArgumentError select(fits, cast_decimal(col("a"), 39, 0))
    for x in ("1" * "0"^38, "-1" * "0"^38)
        @test_throws PolarsError select(read_text_csv("a\n$x"), cast_decimal(col("a"), 38, 0))
        r = select(read_text_csv("a\n$x"), cast_decimal(col("a"), 38, 0; strict = false))
        @test isequal(decimal_strings(r, "a"), [missing])
    end
end

# py-polars: datatypes/test_decimal.py::test_decimal_eq_number, ::test_decimal_compare
@testset "comparing decimal columns" begin
    a = decimal_frame(38, 2; a = ["1.5", "22.25", "10.0"])
    for (other, expected) in [
            (1, [false, false, false]), (1.5, [true, false, false]),
            (cast_decimal(lit("1.5"), 38, 1), [true, false, false]), (cast_decimal(lit(["1.5"]), 38, 1), [true, false, false]),
        ]
        @test collect(select(a, col("a") == other)["a"]) == expected
    end

    df = select(
        DataFrame(
            (;
                s = [missing, "1.2", "2.13", "4.99", "2.13", "1.2"],
                s2 = [missing, "1.200", "2.13", "4.99", "4.99", "2.13"],
            )
        ),
        cast_decimal(col("s"), 38, 2), cast_decimal(col("s2"), 38, 3),
    )
    for (op, expected) in [
            (<=, [missing, true, true, true, true, true]), (<, [missing, false, false, false, true, true]),
            (>=, [missing, true, true, true, false, false]), (>, [missing, false, false, false, false, false]),
        ]
        @test isequal(collect(select(df, alias(op(col("s"), col("s2")), "r"))["r"]), expected)
    end
end

# py-polars: datatypes/test_decimal.py::test_decimal_arithmetic, ::test_decimal_arithmetic_literal,
# ::test_decimal_series_value_arithmetic
@testset "decimal arithmetic with columns and literals" begin
    a, b = ["0.1", "10.1", "100.01"], ["20.1", "10.19", "39.21"]
    df = decimal_frame(20, 10; a, b, c = ["412.1023", "2349", "0"])
    r = select(
        df, alias(col("a") + col("b"), "out1"), alias(col("a") - col("b"), "out2"),
        alias(col("a") * col("b"), "out3"), alias(col("a") / col("b"), "out4"),
    )
    for (name, expected) in [
            "out1" => ["20.2000000000", "20.2900000000", "139.2200000000"],
            "out2" => ["-20.0000000000", "-0.0900000000", "60.8000000000"],
            "out3" => ["2.0100000000", "102.9190000000", "3921.3921000000"],
            "out4" => ["0.0049751244", "0.9911678116", "2.5506248406"],
        ]
        @test decimal_dtype(r, name) == "decimal[38,10]"
        @test decimal_strings(r, name) == expected
    end

    r = select(
        df, alias(col("a") * 10, "i"), alias(col("b") + 0.25, "f"),
        alias(col("c") / cast_decimal(lit("3"), 38, 0), "d"),
    )
    @test decimal_dtype(r, "i") == "decimal[38,10]" && decimal_dtype(r, "d") == "decimal[38,10]"
    @test decimal_strings(r, "i") == ["1.0000000000", "101.0000000000", "1000.1000000000"]
    @test collect(r["f"]) ≈ [20.35, 10.44, 39.46] && eltype(r["f"]) == Float64
    @test decimal_strings(r, "d") == ["137.3674333333", "783.0000000000", "0.0000000000"]

    s = decimal_frame(38, 2; s = ["0.10", "10.10", "100.01"])
    literal(x, scale) = cast_decimal(lit(x), 38, scale)
    for (e, dtype, expected) in [
            (col("s") + 10, "decimal[38,2]", ["10.10", "20.10", "110.01"]),
            (col("s") + literal("10", 0), "decimal[38,2]", ["10.10", "20.10", "110.01"]),
            (col("s") + literal("10.0001", 4), "decimal[38,4]", ["10.1001", "20.1001", "110.0101"]),
            (col("s") * 2 / 3, "decimal[38,2]", ["0.07", "6.73", "66.67"]),
            (col("s") / literal("1.5", 1), "decimal[38,2]", ["0.07", "6.73", "66.67"]),
            (col("s") - 5, "decimal[38,2]", ["-4.90", "5.10", "95.01"]),
        ]
        r = select(s, e)
        @test decimal_dtype(r, "s") == dtype
        @test decimal_strings(r, "s") == expected
    end
end

# py-polars: datatypes/test_decimal.py::test_decimal_arithmetic_schema, ::test_decimal_arithmetic_schema_float_20369,
# ::test_decimal_arithmetic_schema_int, ::test_truediv_decimal_schema_28372
@testset "dtype of decimal arithmetic" begin
    q = decimal_frame(15, 2; x = ["1.0"])
    for op in (*, /, -, +)
        planned = collect_schema(select(lazy(q), op(col("x"), col("x"))))
        r = select(q, op(col("x"), col("x")))
        @test planned.types == (Union{Missing, Decimal{38, 2, Int128}},)
        @test decimal_dtype(r, "x") == "decimal[38,2]"
    end

    s = decimal_frame(15, 6; x = ["1.0"])
    x = col("x")
    for (e, name, expected) in [
            (x - 1.0, "x", 0.0), (3.0 - x, "literal", 2.0), (3.0 / x, "literal", 3.0), (x / 3.0, "x", 0.333333),
            (x + 1.0, "x", 2.0), (1.0 + x, "literal", 2.0), (x * 1.0, "x", 1.0), (1.0 * x, "literal", 1.0),
        ]
        r = select(s, e)
        @test names(r) == [name] && isapprox(collect(r[name]), [expected]; rtol = 1.0e-5) && eltype(r[name]) == Float64
    end
    for (e, name, expected) in [
            (x - 1, "x", "0.000000"), (3 - x, "literal", "2.000000"), (3 / x, "literal", "3.000000"),
            (x / 3, "x", "0.333333"), (x + 1, "x", "2.000000"), (1 + x, "literal", "2.000000"),
            (x * 1, "x", "1.000000"), (1 * x, "literal", "1.000000"),
        ]
        r = select(s, e)
        @test names(r) == [name] && decimal_dtype(r, name) == "decimal[38,6]"
        @test decimal_strings(r, name) == [expected]
    end
end

# py-polars: datatypes/test_decimal.py::test_decimal_aggregations, ::test_decimal_cumulative_aggregations,
# ::test_decimal_df_vertical_sum, ::test_decimal_df_vertical_agg, ::test_decimal_min_over_21096,
# ::test_groupby_agg_single_element_11232, ::test_product_decimal_26721
@testset "decimal aggregations" begin
    df = decimal_frame(38, 2; keys = (; g = [1, 1, 2, 2]), a = ["0.1", "10.1", "100.01", "9000.12"])
    text(r, name) = decimal_strings(r, name)
    lists = agg(group_by(df, "g"; maintain_order = true), col("a"))
    flat = explode(lists, "a")
    @test collect(flat["g"]) == [1, 1, 2, 2] && text(flat, "a") == ["0.10", "10.10", "100.01", "9000.12"]

    aggs = [
        alias(sum(col("a")), "sum"), alias(min(col("a")), "min"), alias(max(col("a")), "max"),
        alias(Polars.mean(col("a")), "mean"), alias(Polars.median(col("a")), "median"),
    ]
    g = agg(group_by(df, "g"; maintain_order = true), aggs...)
    @test text(g, "sum") == ["10.20", "9100.13"] && text(g, "min") == ["0.10", "100.01"] && text(g, "max") == ["10.10", "9000.12"]
    @test collect(g["mean"]) ≈ [5.1, 4550.065] && collect(g["median"]) ≈ [5.1, 4550.065]
    r = select(df, aggs...)
    @test text(r, "sum") == ["9110.33"] && text(r, "min") == ["0.10"] && text(r, "max") == ["9000.12"]
    @test collect(r["mean"]) ≈ [2277.5825] && collect(r["median"]) ≈ [55.055]

    d = describe(df)
    column(name) = Dict(zip(collect(d["statistic"]), collect(d[name])))
    a = column("a")
    number(x) = x isa AbstractString ? parse(Float64, x) : Float64(x)
    for (stat, value) in [
            "count" => 4.0, "null_count" => 0.0, "mean" => 2277.5825, "std" => 4481.916846516863, "min" => 0.1,
            "25%" => 10.1, "50%" => 100.01, "75%" => 100.01, "max" => 9000.12,
        ]
        @test number(a[stat]) ≈ value
    end

    c = decimal_frame(38, 1; a = ["2.2", "1.1", "3.3"])
    r = select(c, alias(cum_sum(col("a")), "cum_sum"), alias(cum_min(col("a")), "cum_min"), alias(cum_max(col("a")), "cum_max"))
    @test text(r, "cum_sum") == ["2.2", "3.3", "6.6"]
    @test text(r, "cum_min") == ["2.2", "1.1", "1.1"] && text(r, "cum_max") == ["2.2", "2.2", "3.3"]

    @test text(sum(decimal_frame(38, 1; a = ["1.1", "2.2"])), "a") == ["3.3"]
    v = decimal_frame(38, 1; a = ["1.0", "2.0", "3.0"])
    @test text(min(v), "a") == ["1.0"] && text(max(v), "a") == ["3.0"]

    o = select(DataFrame((; x = [1, 2])), cast_decimal(col("x"), 38, 2))
    @test text(select(o, over(min(col("x")), "x")), "x") == ["1.00", "2.00"]

    one = decimal_frame(38, 0; keys = (; g = [-1]), decimal = ["-1"])
    r = collect(agg(group_by(lazy(one), "g"; maintain_order = true), min(col("decimal"))))
    @test collect(r["g"]) == [-1] && text(r, "decimal") == ["-1"] && decimal_dtype(r, "decimal") == "decimal[38,0]"

    p = decimal_frame(10, 5; x = ["1.1234", "2.2345", "0.5"])
    r = select(p, prod(col("x")))
    @test decimal_dtype(r, "x") == "decimal[38,5]" && text(r, "x") == ["1.25512"]
end

# py-polars: datatypes/test_decimal.py::test_decimal_agg
@testset "aggregations of a decimal column agree with those of integers" begin
    df = DataFrame((; g = [1, 1, 2, 2], x = [1, 10, 100, 1000]))
    ddf = with_columns(df, cast_decimal(col("x"), 38, 3))
    exprs = [
        alias(f(col("x")), name) for (name, f) in [
                "min" => min, "max" => max, "mean" => Polars.mean, "quantile" => (e -> Polars.quantile(e, 0.4)),
                "median" => Polars.median, "sum" => sum, "var" => Polars.var, "std" => Polars.std,
            ]
    ]
    for f in (d -> select(d, exprs), d -> sort(agg(group_by(d, "g"), exprs), "g"))
        a, b = select(f(df), cast(col("*"), Float64)), select(f(ddf), cast(col("*"), Float64))
        @test names(a) == names(b) && all(n -> collect(a[n]) ≈ collect(b[n]), names(a))
    end
end

# py-polars: datatypes/test_decimal.py::test_decimal_sum_widens_precision_27576, ::test_decimal_streaming
@testset "decimal sums, streaming and in memory" begin
    df = decimal_frame(7, 2; v = ["99999.99", "99999.99", "1.00"])
    for engine in (:streaming, :in_memory)
        r = collect(select(lazy(df), sum(col("v"))); engine)
        @test decimal_dtype(r, "v") == "decimal[38,2]" && decimal_strings(r, "v") == ["200000.98"]
    end

    # upstream's random.seed(1) data
    group = ["a", "b", "b", "c", "a", "b", "c", "a", "b", "b", "a", "b", "c", "b", "b", "c", "a", "a", "b", "b"]
    value = [
        "80346699271560.23316509462310", "4633885412315.983884007365384", "43214635779361.83969615168838",
        "4937295442718.362050816169971", "1469002041198.441648387650724", "68529907722240.53239276890786",
        "89725562259043.90184139882033", "35547842272913.26832720914834", "3559444568441.308667312603548",
        "48159626629868.77000205743786", "49215730366770.51666648798134", "81041099279068.45771489593286",
        "5613575812543.533714230442382", "65584867272829.19587094794890", "89002313050090.84830107981189",
        "60826488103292.56565749137888", "17549705612425.95930318134312", "60086104064643.70105068869466",
        "7088489836302.503047650348534", "99826152761858.63076795942600",
    ]
    lf = lazy(select(DataFrame((; group, value)), col("group"), cast_decimal(col("value"), 38, 18)))
    r = sort(collect(agg(group_by(lf, "group"), sum(col("value"))); engine = :streaming), "group")
    @test collect(r["group"]) == ["a", "b", "c"]
    @test decimal_strings(r, "value") ==
        ["244215083629512.120161049441284000", "510640422312378.070344831471216000", "161102921617598.363263936811563000"]
end

# py-polars: datatypes/test_decimal.py::test_decimal_in_filter, ::test_decimal_sort, ::test_decimal_unique,
# ::test_unique, ::test_decimal_write_parquet_12375, ::test_shift_over_12957, ::test_fill_null,
# ::test_decimal_dynamic_float_st
@testset "filter, sort, unique, parquet, shift and fill_null of decimals" begin
    df = with_columns(DataFrame((; foo = [1, 2, 3], bar = ["6", "7", "8"])), cast_decimal(col("bar"), 38, 0))
    r = filter(df, col("foo") > 1)
    @test collect(r["foo"]) == [2, 3] && decimal_strings(r, "bar") == ["7", "8"]

    d = select(DataFrame((; foo = [1, 2, 3], bar = ["3.4", "2.1", "4.5"], baz = [1, 1, 2])), col("foo"), cast_decimal(col("bar"), 38, 1), col("baz"))
    for (by, foo, bar) in [
            ("bar", [2, 1, 3], ["2.1", "3.4", "4.5"]), (["bar", "foo"], [2, 1, 3], ["2.1", "3.4", "4.5"]),
            (["foo", "bar"], [1, 2, 3], ["3.4", "2.1", "4.5"]),
        ]
        s = sort(d, by)
        @test collect(s["foo"]) == foo && decimal_strings(s, "bar") == bar && collect(s["baz"]) == [1, 1, 2]
    end
    @test collect(select(d, sort_by(col("foo"), "bar"; rev = true))["foo"]) == [3, 1, 2]
    @test collect(select(d, sort_by(col("foo"), ["baz", "bar"]))["foo"]) == [2, 1, 3]

    u = select(DataFrame((; foo = [1, 1, 2], bar = ["3.4", "3.4", "4.5"])), col("foo"), cast_decimal(col("bar"), 38, 1))
    r = sort(unique(u), "bar")
    @test collect(r["foo"]) == [1, 2] && decimal_strings(r, "bar") == ["3.4", "4.5"]

    s = decimal_frame(38, 1; a = ["1.1", "1.1", "2.2"])
    for keep in (false, true)
        @test sort(decimal_strings(select(s, unique(col("a"); maintain_order = keep)), "a")) == ["1.1", "2.2"]
    end
    @test collect(select(s, n_unique(col("a")))["a"]) == [2]
    @test collect(select(s, arg_unique(col("a")))["a"]) == [0, 2] # 0-based, as in py-polars

    w = select(DataFrame((; hi = [true, false, true, false], bye = ["1", "2", "3", "47283957238957239875"])), col("hi"), cast_decimal(col("bye"), 38, 0))
    path = joinpath(mktempdir(), "d.parquet")
    write_parquet(path, w)
    back = read_parquet(path)
    @test decimal_dtype(back, "bye") == "decimal[38,0]"
    @test decimal_strings(back, "bye") == ["1", "2", "3", "47283957238957239875"]

    so = decimal_frame(38, 1; keys = (; a = [1, 1, 2, 2]), b = ["1.1", "1.1", "2.2", "2.2"])
    r = select(so, alias(over(shift(col("b"), 1), "a"), "x"), alias(over(shift(col("a"), 1), "b"), "y"))
    @test isequal(decimal_strings(r, "x"), [missing, "1.1", missing, "2.2"])
    @test isequal(collect(r["y"]), [missing, 1, missing, 2])

    fn = decimal_frame(38, 1; a = ["1.2", missing, "1.4"])
    @test decimal_strings(select(fn, fill_null(col("a"), cast_decimal(lit("0.0"), 38, 1))), "a") == ["1.2", "0.0", "1.4"]
    for (strategy, middle) in [:zero => "0.0", :max => "1.4", :min => "1.2", :one => "1.0", :forward => "1.2", :backward => "1.4", :mean => "1.3"]
        @test decimal_strings(select(fn, fill_null(col("a"); strategy)), "a") == ["1.2", middle, "1.4"]
    end

    f = filter(decimal_frame(38, 1; a = ["2.0", "0.5"]), is_between(col("a"), 0.45, 0.9))
    @test decimal_strings(f, "a") == ["0.5"]
end

# py-polars: datatypes/test_decimal.py::test_decimal_list_get_13847, ::test_decimal_explode,
# ::test_fallible_decimal_aggregated_with_filter
@testset "decimals in lists" begin
    lists = select(
        DataFrame((; a = [["1.1", "1.2"], ["2.1"]])), Lists.agg(col("a"), cast_decimal(element(), 38, 1)),
    )
    @test decimal_strings(select(lists, Lists.get(col("a"), 0)), "a") == ["1.1", "2.1"] # 0-based, as in py-polars
    @test decimal_strings(explode(lists, "a"), "a") == ["1.1", "1.2", "2.1"]

    u = select(DataFrame((; foo = [1, 1, 2], bar = ["3.4", "3.4", "4.5"])), col("foo"), cast_decimal(col("bar"), 38, 1))
    h = explode(agg(group_by(u, "foo"; maintain_order = true), head(col("bar"), 1)), "bar")
    @test collect(h["foo"]) == [1, 2] && decimal_strings(h, "bar") == ["3.4", "4.5"]

    q = decimal_frame(38, 1; keys = (; g = [10, 10, 20, 10]), a = ["1.0", "0.0", "2.0", "1.0"])
    one, zero_ = cast_decimal(lit("1.0"), 38, 1), cast_decimal(lit("0.0"), 38, 1)
    for maintain_order in (true, false)
        out = collect(agg(group_by(lazy(q), "g"; maintain_order), alias(one / filter(col("a"), col("a") != zero_), "div")))
        flat = explode(sort(out, "g"), "div")
        @test collect(flat["g"]) == [10, 10, 20] && decimal_strings(flat, "div") == ["1.0", "1.0", "0.5"]
    end
end

# py-polars: datatypes/test_decimal.py::test_decimal_round, ::test_decimal_truncate
@testset "floor, ceil, round and truncation of decimals" begin
    fixed(cents) = string(cents < 0 ? "-" : "", abs(cents) ÷ 100, ".", lpad(abs(cents) % 100, 2, '0'))
    values = [n // 100 for n in -150:249]
    df = decimal_frame(3, 2; a = [fixed(n) for n in -150:249])
    expected(f) = [fixed(Int(f(v) * 100)) for v in values]
    @test decimal_strings(select(df, floor(col("a"))), "a") == expected(floor)
    @test decimal_strings(select(df, ceil(col("a"))), "a") == expected(ceil)
    for digits in 0:3
        # ties to even, as Python's `round` of a Decimal
        want = digits >= 2 ? expected(identity) : expected(v -> round(Int, v * 10^digits) // 10^digits)
        r = select(df, round(col("a"), digits))
        @test decimal_dtype(r, "a") == "decimal[3,2]" && decimal_strings(r, "a") == want
    end

    # there is no `truncate`; `round` towards zero is the same
    s = decimal_frame(10, 4; srs = ["-3.9999", "-2.5050", "-1.2345", "-0.0001", "0.0001", "0.1234", "1.9999"])
    for (decimals, want) in [
            (0, ["-3.0000", "-2.0000", "-1.0000", "0.0000", "0.0000", "0.0000", "1.0000"]),
            (1, ["-3.9000", "-2.5000", "-1.2000", "0.0000", "0.0000", "0.1000", "1.9000"]),
            (4, decimal_strings(s, "srs")),
        ]
        r = select(s, round(col("srs"), decimals; mode = :to_zero))
        @test decimal_dtype(r, "srs") == "decimal[10,4]" && decimal_strings(r, "srs") == want
    end
end

# py-polars: datatypes/test_decimal.py::test_decimal_horizontal_20482, ::test_decimal_horizontal_different_scales_16296
@testset "horizontal min, max and sum of decimals" begin
    df = decimal_frame(18, 6; a = ["123.000000", "234.000000"], b = ["123.000000", "234.000000"])
    fs = ("min" => min_horizontal, "max" => max_horizontal, "sum" => sum_horizontal)
    r = collect(select(lazy(df), [alias(f(col("a"), col("b")), n) for (n, f) in fs]...))
    @test decimal_strings(r, "min") == decimal_strings(r, "max") == ["123.000000", "234.000000"]
    @test decimal_strings(r, "sum") == ["246.000000", "468.000000"]

    df = select(
        DataFrame((; a = ["1.111"], b = ["2.22"], c = ["3.3"])),
        cast_decimal(col("a"), 18, 3), cast_decimal(col("b"), 18, 2), cast_decimal(col("c"), 18, 1),
    )
    r = select(df, [alias(f(col("a", "b", "c")), n) for (n, f) in fs]...)
    @test [decimal_strings(r, n) for n in ("min", "max", "sum")] == [["1.111"], ["3.300"], ["6.631"]]
end

@testset "Decimals of Julia" begin
    values = [dec"1.25", dec"-10.5", missing, dec"0"]
    df = DataFrame((; x = values, l = [[dec"1.5"], missing, [missing], Decimal{2, 1}[]], s = [(; a = x) for x in values]))
    # Always with 38 digits, as in py-polars: polars gives null for the sum of a Decimal(3, 2) and a Decimal(3, 1)
    # if it needs four.
    @test decimal_dtype(df, "x") == "decimal[38,2]"
    @test eltype(df[:x]) == Union{Missing, Decimal{38, 2, Int128}}
    for column in keys(Tables.columntable(df))
        @test isequal(collect(df[column]), Tables.columntable(df)[column])
        @test isequal([df[column][i] for i in 1:4], collect(df[column]))
    end
    @test isequal(collect(df[:x]), values)
    @test isequal(collect(df[:l]), [[dec"1.5"], missing, [missing], []])
    @test isequal(collect(df[:s]), [(; a = x) for x in values])
    @test occursin("1.25", sprint(show, MIME("text/plain"), df)) && !occursin("(\"", sprint(show, MIME("text/plain"), df))

    narrow = select(DataFrame((; x = ["1.25", "-9.99"])), cast(col("x"), Decimal{3, 2}))
    @test decimal_dtype(narrow, "x") == "decimal[3,2]" && eltype(narrow[:x]) == Decimal{3, 2, Int128}
    @test decimal_dtype(DataFrame(narrow), "x") == decimal_dtype(DataFrame((; x = narrow[:x])), "x") == "decimal[3,2]"
    x = col("x")
    for (e, expected) in (
            x + dec"0.001" => ["1.251", "-9.989"], dec"10.5" - x => ["9.25", "20.49"], x * dec"2" => ["2.50", "-19.98"],
            fill_null(x, dec"0") => ["1.25", "-9.99"], when(x > dec"1", dec"0.5", dec"100") => ["0.5", "100.0"],
            coalesce(x, dec"12345.678") => ["1.250", "-9.990"], lit(dec"0.05") => ["0.05"],
            lit(typemax(DataDecimals.Decimal128{2})) => ["9"^36 * ".99"],
            lit(DataDecimals.DecimalValue(-12345, 3)) => ["-12.345"], lit(DataDecimals.Decimal256{1}("1.5")) => ["1.5"],
        )
        @test decimal_strings(select(narrow, alias(e, "r")), "r") == expected
    end
    for (e, expected) in (
            (x > dec"1.249") => [true, false], (x == dec"1.250") => [true, false], (dec"-9.99" != x) => [true, false],
            is_between(x, dec"-10", dec"0") => [false, true],
        )
        @test collect(select(narrow, e)[1]) == expected
    end
    @test isequal(collect(select(df, is_in(x, [dec"1.25", dec"0"]))[1]), [true, false, missing, true])
    @test decimal_strings(fill_null(df[:, ["x"]], dec"7.125"), "x")[3] in ("7.12", "7.125")

    # columns of several types, and of types that hold less than a column needs
    column(values) = decimal_strings(DataFrame((; x = values)), "x")
    @test column([dec"1.5", dec"1.25"]) == column(Any[dec"1.5", dec"1.25"]) == ["1.50", "1.25"]
    @test column(Any[1, dec"1.5", missing, big(2) |> Int])[[1, 2, 4]] == ["1.0", "1.5", "2.0"]
    @test column([DataDecimals.DecimalValue(1, 3), DataDecimals.DecimalValue(1, 2)]) == ["0.001", "0.010"]
    @test isempty(column(Decimal{10, 2}[])) && isequal(column(Union{Missing, Decimal64{2}}[missing]), [missing])
    @test_throws "0 to 38 digits" DataFrame((; x = [DataDecimals.Decimal256{40}("1.5")]))
    @test_throws "0 to 38 digits" lit(DataDecimals.Decimal256{40}("1.5"))
    negative = DataDecimals.Decimal{5, -2, Int64}
    @test_throws "0 to 38 digits" DataFrame((; x = negative[]))
    @test_throws "0 to 38 digits" cast(col("x"), negative)
    @test_throws "0 to 38 digits" map_batches(identity, col("x"); return_type = negative)
    @test_throws OverflowError DataFrame((; x = [typemax(DataDecimals.Decimal256{2})]))
    @test_throws OverflowError lit(typemax(DataDecimals.Decimal256{2}))
    @test_throws "has no precision and scale" cast(x, Decimal)

    # next to a Categorical, which makes polars.jl read a struct field by field
    mixed = select(
        DataFrame((; c = ["x", "y"], d = [dec"-1.5", missing], f = [Float16(0.5), missing])),
        alias(as_struct(cast_categorical(col("c")), col("d"), col("f")), "s"),
    )
    @test isequal(collect(mixed[:s]), [(c = "x", d = dec"-1.5", f = Float16(0.5)), (c = "y", d = missing, f = missing)])
    @test mixed[:s][1].d isa Decimal{38, 1, Int128}
end

@testset "Decimals in files and functions" begin
    df = DataFrame((; a = [dec"1.25", dec"-3.5"], b = [missing, dec"1e-10"]))
    dir = mktempdir()
    path(name) = joinpath(dir, name)
    write_parquet(path("x.parquet"), df)
    write_ipc(path("x.arrow"), df)
    write_csv(path("x.csv"), df)
    @test isequal(read_parquet(path("x.parquet")), df) && isequal(read_ipc(path("x.arrow")), df)
    back = read_csv(path("x.csv"); schema_overrides = Dict("a" => Decimal{5, 2}, "b" => Union{Missing, Decimal64{10}}))
    @test decimal_dtype(back, "a") == "decimal[5,2]" && decimal_dtype(back, "b") == "decimal[18,10]"
    @test isequal(back, df)

    twice(x) = 2x
    @test decimal_strings(select(df, map_elements(twice, col("a"))), "a") == ["2.50", "-7.00"]
    r = select(df, map_elements(twice, col("a"); return_type = Decimal{10, 3}))
    @test decimal_strings(r, "a") == ["2.500", "-7.000"] && decimal_dtype(r, "a") == "decimal[10,3]"
    @test decimal_strings(select(df, map_batches(x -> 2 .* x, col("a"))), "a") == ["2.50", "-7.00"]
    @test isequal(Tables.rowtable(df), [(a = dec"1.25", b = missing), (a = dec"-3.5", b = dec"1e-10")])
end
