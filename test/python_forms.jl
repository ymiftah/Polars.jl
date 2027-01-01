# Calls that can be written as in Python: which argument is a column, what the options are called, and which
# of them can be given by position. Each has to give what the other way to write it does, for which there are
# tests in the file of the function.

@testset "a string is a column in place of a number" begin
    df = DataFrame(
        (;
            a = [4, 7, 9], b = [2, 0, 3], flag = [true, false, true], n = [1, 2, 0], q = [0.5, 0.5, 0.5], s = ["xy", "z", "abc"],
            l = [[3, 1, 2], [5, 4, 6], [9, 8, 7]], day = [1, 28, 15], up = [1, 2, 3],
        )
    )
    a, b, n, l = col("a"), col("b"), col("n"), col("l")
    result(e) = values_of(df, e)
    for (with_name, with_expr) in (
            a - "b" => a - b, a * "b" => a * b, "a" * b => a * b, a / "b" => a / b, fld(a, "b") => fld(a, b),
            mod(a, "b") => mod(a, b), a^"n" => a^n, col("flag") & "flag" => col("flag") & col("flag"),
            is_between(b, "n", "a") => is_between(b, n, a), clip(a, "n", "b") => clip(a, n, b), clamp(a, "n", "up") => clip(a, n, col("up")),
            when("flag", "a", "b") => when(col("flag"), a, b), when("flag" => "a"; otherwise = "b") => when(col("flag"), a, b),
            datetime(lit(2024), "up", "day") => datetime(2024, col("up"), col("day")),
            Lists.get(l, "n") => Lists.get(l, n), Lists.head(l, "n") => Lists.head(l, n),
            Strings.head(col("s"), "n") => Strings.head(col("s"), n), Strings.pad_start(col("s"), "a") => Strings.pad_start(col("s"), a),
            quantile(a, "q") => quantile(a, col("q")), top_k(a, "n") => top_k(a, n), log("up", a) => log(col("up"), a),
        )
        # An error, such as for `n` with several values, has to be the same too.
        outcome(e) =
        try
            result(e)
        catch err
            err isa PolarsError || rethrow()
            replace(err.message, r"\n.*"s => "")
        end
        @test isequal(outcome(with_name), outcome(with_expr))
    end
    # next to these, it is a value
    strings = DataFrame((; s = ["a", "b", missing], a = ["x", "x", "x"]))
    text(e) = values_of(strings, e)
    s = col("s")
    @test isequal(text(s + "a"), ["aa", "ba", missing])
    @test isequal(text(s == "a"), [true, false, missing])
    @test isequal(text(s < "b"), [true, false, missing])
    @test text(fill_null(s, "a")) == ["a", "b", "a"]
    @test text(eq_missing(s, "a")) == [true, false, false]
end

@testset "options under the name that they have in Python" begin
    df = DataFrame((; k = [2, 1, 2, missing], v = [1.234, 5.678, 0.5, 2.0], s = ["b.", "a", "b", missing]))
    other = DataFrame((; k = [1, 2], w = [10, 20]))
    renamed = rename(other, "k" => "k2")
    k, v, s = col("k"), col("v"), col("s")
    r(e) = select(df, alias(e, "r"))
    same(x, y) = isequal(x, y) && collect_schema(lazy(x)) == collect_schema(lazy(y))

    @testset "joins" begin
        for f in (innerjoin, leftjoin, rightjoin, outerjoin, semijoin, antijoin)
            @test same(f(df, other; on = "k"), f(df, other, "k"))
            @test same(f(df, renamed; left_on = "k", right_on = :k2), f(df, renamed, "k", "k2"))
            @test same(collect(f(lazy(df), lazy(other); on = ["k"])), f(df, other, "k"))
        end
        @test names(innerjoin(df, renamed, "k", "k2"; coalesce = false)) == ["k", "v", "s", "k2", "w"]
        @test names(outerjoin(df, other, "k"; coalesce = true)) == ["k", "v", "s", "w"]
        @test names(outerjoin(df, other, "k")) == ["k", "v", "s", "k_right", "w"]
        @test_throws "needs the columns to join on" innerjoin(df, renamed; left_on = "k")
        left = DataFrame((; t = [1, 5, 10], x = ["a", "b", "c"]))
        right = DataFrame((; t = [1, 2, 10], y = [1, 2, 3]))
        @test same(join_asof(left, right; on = "t"), join_asof(left, right, "t"))
        @test isequal(collect(join_asof(left, right; on = "t", allow_exact_matches = false)["y"]), [missing, 2, 2])
        @test isequal(collect(join_asof(left, right; on = "t", allow_eq = false)["y"]), [missing, 2, 2])
        @test_throws "needs the columns to join on" join_asof(left, right)
    end

    @testset "frames" begin
        @test same(unique(df; subset = "k", keep = :first, maintain_order = true), unique(df, "k"; keep = :first, maintain_order = true))
        @test size(unique(df; subset = ["k", "s"]), 1) == 4 && size(unique(df; subset = nothing), 1) == 4
        @test same(drop_nulls(df; subset = "s"), drop_nulls(df, "s")) && size(drop_nulls(df; subset = "v"), 1) == 4
        @test size(drop_nulls(df; subset = nothing), 1) == 3 && size(drop_nans(df; subset = "v"), 1) == 4
        @test same(sort(df; by = "v"), sort(df, "v"))
        @test same(sort(df; by = ["k", "v"], descending = [true, false]), sort(df, "k", "v"; rev = [true, false]))
        @test same(sort(df, "v"; maintain_order = true), sort(df, "v"; stable = true))
        @test same(top_k(df, 2; by = "v"), top_k(df, 2, "v")) && same(top_k(df, 2, ["v"]), top_k(df, 2, "v"))
        @test same(bottom_k(df, 2; by = "v", reverse = true), top_k(df, 2, "v"))
        @test same(set_sorted(other, "k"; rev = false), set_sorted(other, "k"; descending = false))
        hours = DataFrame((; t = DateTime(2024) .+ Hour.([0, 2, 0, 1]), g = ["x", "x", "y", "y"], n = 1:4))
        @test same(upsample(hours, "t"; every = "1h", group_by = "g"), upsample(hours, "t"; every = "1h", by = "g"))
        for f in (() -> group_by_dynamic(hours, "t"; every = "1h", group_by = "g"), () -> rolling(hours, "t"; period = "1h", group_by = ["g"]))
            @test names(agg(f(), sum(col("n")))) == ["g", "t", "n"]
        end
        @test same(agg(group_by_dynamic(hours, "t"; every = "2h", group_by = "g"), len()), agg(group_by_dynamic(hours, "t", "g"; every = "2h"), len()))
        @test same(agg(rolling(hours, "t"; period = "2h", group_by = "g"), len()), agg(rolling(hours, "t", "g"; period = "2h"), len()))
    end

    @testset "expressions" begin
        for (python, julia) in (
                round(v; decimals = 1) => round(v, 1), round(v; digits = 1) => round(v, 1), round(v) => round(v, 0),
                log(v; base = 10) => log(10, v), log(v) => log(ℯ, v), clamp(v, 1, 3) => clip(v, 1, 3),
                Strings.contains(s, "."; literal = true) => Strings.contains_literal(s, "."),
                (s |> Strings.contains("."; literal = true)) => Strings.contains_literal(s, "."),
                rank(v; rev = true) => rank(v; descending = true), (v |> rank(; descending = true)) => rank(v; rev = true),
                arg_sort(v; descending = true) => arg_sort(v; rev = true), sort(v; descending = true) => sort(v; rev = true),
                sort_by(v, "s"; descending = true) => sort_by(v, "s"; rev = true),
                over(first(v), "k"; order_by = "v", rev = true) => over(first(v), "k"; order_by = "v", descending = true),
                is_sorted(v; descending = true) => is_sorted(v; rev = true),
                search_sorted(v, 2; rev = true) => search_sorted(v, 2; descending = true),
                Polars.sample(v, 2; seed = 1) => Polars.sample(v; n = 2, seed = 1),
                quantile(v, 0.3, :linear) => quantile(v, 0.3; method = :linear),
                gather_every(v, 2, 1) => gather_every(v, 2; offset = 1),
                asin(v / 10) => arcsin(v / 10), acos(v / 10) => arccos(v / 10), atan(v) => arctan(v), asinh(v) => arcsinh(v),
                acosh(v) => arccosh(v), atanh(v / 10) => arctanh(v / 10),
            )
            @test same(r(python), r(julia))
        end
        # and these are not all the same
        @test r(rank(v; rev = true)) != r(rank(v)) && r(round(v; decimals = 1)) != r(round(v))
        @test collect(r(first(v) |> x -> over(x, lit(1); order_by = "v", rev = true))["r"])[1] == 5.678
        @test collect(r(first(v) |> x -> over(x, lit(1); order_by = "v"))["r"])[1] == 0.5
        lists = DataFrame((; l = [[2, 3, 1]]))
        for e in (Lists.sort(col("l"); rev = true), Lists.sort(col("l"); descending = true), col("l") |> Lists.sort(; rev = true))
            @test collect(select(lists, e)["l"]) == [[3, 2, 1]]
        end
        array = Lists.to_array(col("l"), 3)
        for e in (Arrays.sort(array; rev = true), array |> Arrays.sort(; descending = true))
            @test collect(select(lists, Arrays.to_list(e))["l"]) == [[3, 2, 1]]
        end
        @test select(lists, Lists.gather_every(col("l"), 2, 1))["l"][1] == [3]
    end

    @testset "rolling windows" begin
        for f in (rolling_mean, rolling_sum, rolling_min, rolling_max, rolling_std, rolling_var, rolling_median)
            expected = r(f(v, 2; min_samples = 1))
            @test same(r(f(v; window_size = 2, min_samples = 1)), expected)
            @test same(r(v |> f(; window_size = 2, min_samples = 1)), expected)
        end
        @test same(r(rolling_quantile(v, 0.5; window_size = 2)), r(rolling_quantile(v, 2, 0.5)))
        @test same(r(v |> rolling_quantile(0.5; window_size = 2)), r(rolling_quantile(v, 2, 0.5)))
        rows = with_row_index(df, "i")
        ri(e) = select(rows, alias(e, "r"))
        for f in (rolling_mean_by, rolling_sum_by, rolling_min_by, rolling_max_by, rolling_std_by, rolling_var_by, rolling_median_by)
            expected = ri(f(v, "i", "2i"))
            for e in (f(v, "i"; window_size = "2i"), f(v, col("i"); window_size = "2i"), v |> f("i"; window_size = "2i"), v |> f(col("i"), "2i"))
                @test same(ri(e), expected)
            end
        end
    end
end

@testset "arguments by position" begin
    df = DataFrame((; s = ["a", "bcd"], t = [DateTime(2024), DateTime(2024, 1, 2)], day = ["01.02.2024", "x"]))
    s, t = col("s"), col("t")
    column(e) = values_of(df, e)
    for fill in ("*", '*')
        @test column(Strings.pad_start(s, 3, fill)) == ["**a", "bcd"] == column(s |> Strings.pad_start(3, fill))
        @test column(Strings.pad_end(s, 3, fill)) == ["a**", "bcd"] == column(Strings.pad_end(s, 3; fill_char = fill))
    end
    @test column(s |> Strings.pad_start(2)) == [" a", "bcd"] && column(s |> Strings.pad_end(2)) == ["a ", "bcd"]
    @test_throws ArgumentError Strings.pad_start(s, 3, "**")
    ms = [1704067200000, 1704153600000]
    @test column(Dt.timestamp(t, :ms)) == ms == column(t |> Dt.timestamp(:ms)) == column(Dt.timestamp(t; time_unit = :ms))
    for e in (Dt.cast_time_unit(t, :ms), t |> Dt.cast_time_unit(:ms))
        @test column(cast(e, Int64)) == ms
    end
    @test isequal(column(Strings.to_date(col("day"), "%d.%m.%Y"; strict = false)), [Date(2024, 2, 1), missing])
    @test isequal(column(col("day") |> Strings.to_datetime("%d.%m.%Y"; strict = false)), [DateTime(2024, 2, 1), missing])
end

@testset "a frame first, in the functions that write a file" begin
    df = DataFrame((; a = [1, 2], b = ["x", missing]))
    dir = mktempdir()
    for (write_f, read_f, options) in (
            (write_csv, read_csv, (; separator = ';')), (write_parquet, read_parquet, (; compression = :zstd)),
            (write_ipc, read_ipc, (; compression = :zstd)), (write_ndjson, read_ndjson, (;)), (write_json, read_json, (;)),
        )
        path = joinpath(dir, string(write_f))
        write_f(df, path; options...)
        @test isequal(read_f(path; (write_f === write_csv ? options : (;))...), df)
        @test sprint(io -> write_f(df, io)) == sprint(io -> write_f(io, df))
    end
end

@testset "the columns to read" begin
    df = DataFrame((; a = [1, 2], b = ["x", "y"], c = [1.5, 2.5]))
    dir = mktempdir()
    for (write_f, read_f) in ((write_csv, read_csv), (write_parquet, read_parquet), (write_ipc, read_ipc))
        path = joinpath(dir, string(write_f))
        write_f(path, df)
        # A CSV file gives them in its own order, in Python too.
        expected = write_f === write_csv ? ["a", "c"] : ["c", "a"]
        @test names(read_f(path; columns = ["c", "a"])) == expected
        @test names(read_f(path; columns = [2, 0])) == expected # counting from 0
        @test names(read_f(path; columns = "b", n_rows = 1)) == ["b"]
        @test size(read_f(path; columns = nothing)) == (2, 3)
        @test_throws PolarsError read_f(path; columns = ["zz"])
    end
end

@testset "options as strings" begin
    df = DataFrame((; k = [1, 2, 2], v = [3, missing, 5], s = ["b", "a", "c"], day = Date.(2024, 1, 1:3), at = DateTime.(2024, 1, 1:3)))
    k, v, s, day, at = col("k"), col("v"), col("s"), col("day"), col("at")
    calls = [
        x -> select(df, fill_null(v; strategy = x("forward"))), x -> select(df, v |> fill_null(strategy = x("max"))),
        x -> select(df, rank(k; method = x("dense"))), x -> select(df, rank(k; method = x("random"), seed = 1)),
        x -> select(df, rolling_rank(k, 2; method = x("min"))), x -> select(df, quantile(k, 0.4; method = x("linear"))),
        x -> select(df, is_between(k, 1, 2; closed = x("none"))), x -> select(df, interpolate(v; method = x("nearest"))),
        x -> select(df, Strings.encode(s, x("hex"))), x -> select(df, Strings.decode(Strings.encode(s, "base64"), x("base64"))),
        x -> select(df, Dt.epoch(at, x("ms"))), x -> select(df, at |> Dt.epoch(x("d"))), x -> select(df, Dt.timestamp(at, x("ns"))),
        x -> select(df, Dt.cast_time_unit(at, x("ms"))), x -> select(df, at |> Dt.with_time_unit(x("ns"))),
        x -> select(df, cast(day, DateTime; time_unit = x("ns"))), x -> select(df, from_epoch(k, x("d"))),
        x -> select(df, date_range(Date(2024), Date(2024, 1, 3); closed = x("left"))),
        x -> select(df, datetime_range(DateTime(2024), DateTime(2024, 1, 3); interval = "1d", time_unit = x("ms"))),
        x -> select(df, implode(k) |> Lists.diff(1; null_behavior = x("drop"))),
        x -> unique(df, "k"; keep = x("last"), maintain_order = true), x -> concat([df, df]; how = x("vertical")),
        x -> concat([select(df, "k"), select(df, "s")]; how = x("horizontal")), x -> concat([df, select(df, "k")]; how = x("align")),
        x -> collect(concat([lazy(df), lazy(df)]; how = x("diagonal"))), x -> collect(lazy(df); engine = x("streaming")),
        x -> innerjoin(df, unique(df, "k"), "k"; validate = x("m:1"), maintain_order = x("left")),
        x -> leftjoin(df, df, "k"; coalesce = x("keep_columns")), x -> join_asof(df, df, "day"; strategy = x("forward")),
        x -> update(df, df, "s"; how = x("left")), x -> agg(group_by_dynamic(df, "day"; every = "2d", label = x("right"), closed = x("right")), len()),
        x -> describe(df; interpolation = x("higher")), x -> unstack(select(df, "k"); step = 2, how = x("horizontal"), fill_values = 0),
        x -> read_parquet(IOBuffer(sprint(io -> write_parquet(io, df; compression = x("zstd"))))),
        x -> read_ipc(IOBuffer(sprint(io -> write_ipc(io, df; compression = x("lz4"))))),
        x -> read_csv(IOBuffer(sprint(io -> write_csv(io, df; quote_style = x("always")))); encoding = x("utf8")),
        x -> select(df, Selectors.datetime(x("us"))),
    ]
    for f in calls
        @test isequal(f(String), f(Symbol))
        @test collect_schema(lazy(f(String))) == collect_schema(lazy(f(Symbol)))
    end
    @test estimated_size(df, "kb") == estimated_size(df, :kb)

    # names that only Python has
    @test isequal(collect(lazy(df); engine = "in-memory"), df) && isequal(collect(lazy(df); engine = "auto"), df)
    for (python, julia) in ("m:m" => :many_to_many, "m:1" => :many_to_one)
        @test isequal(innerjoin(df, unique(df, "k"), "k"; validate = python, maintain_order = :left), innerjoin(df, unique(df, "k"), "k"; validate = julia, maintain_order = :left))
    end
    @test_throws PolarsError innerjoin(df, df, "k"; validate = "1:m")
    @test_throws PolarsError innerjoin(df, df, "k"; validate = "1:1")
    windows(; options...) = agg(group_by_dynamic(df, "day"; every = "1w", options...), len())
    @test windows(; label = "datapoint") == windows(; label = :data_point)
    @test windows(; start_by = "window") == windows(; start_by = :window_bound)
    @test windows(; start_by = "datapoint") == windows(; start_by = :data_point)

    # single characters
    @test read_csv(IOBuffer("a;b\n'1;2';3\n"); separator = ";", quote_char = "'") == DataFrame((; a = ["1;2"], b = [3]))
    @test sprint(io -> write_csv(io, DataFrame((; a = [1], b = [2])); separator = "|")) == "a|b\n1|2\n"
    @test_throws "single character" read_csv(IOBuffer("a;b\n1;2\n"); separator = ";;")

    @test_throws "unknown" concat([df, df]; how = "sideways")
    @test_throws "unknown" collect(lazy(df); engine = "gpu")
end

@testset "arguments in the order of Python" begin
    df = DataFrame((; x = [3, 1, 2], g = ["a", "b", "a"], l = [[1, 2, 2], [4], Int[]], s = ["aaa", "b", "aa"], n = [16, 2, 10]))
    x, l, s = col("x"), col("l"), col("s")
    column(e) = values_of(df, e)
    @test column(datetime(2024, 5, x, 6, 7, 8, 9)) == column(datetime(2024, 5, x; hour = 6, minute = 7, second = 8, microsecond = 9))
    @test column(datetime(2024, 5, x, "x")) == DateTime.(2024, 5, [3, 1, 2], [3, 1, 2])
    @test column(map_batches(x, series -> series .+ 1)) == column(map_elements(x, value -> value + 1; return_type = Int64)) == [4, 2, 3]
    @test map_groups(group_by(df, "g"; maintain_order = true), group -> head(group, 1)) == head(df, 2)
    @test column(Strings.replace(s, "a", "b"; n = 2)) == column(s |> Strings.replace("a", "b"; n = 2)) == ["bba", "b", "bb"]
    @test column(Strings.replace(s, "a", "b"; n = -1)) == ["bbb", "b", "bb"]
    @test column(Strings.replace(s, "a", "b"; n = 0)) == ["aaa", "b", "aa"]
    @test column(Strings.replace(s, ".", "b"; literal = true, n = 2)) == ["aaa", "b", "aa"]
    @test column(Strings.to_integer(lit("10"); base = "n")) == column(Strings.to_integer(lit("10"); base = col("n"))) == [16, 2, 10]
    @test isequal(unnest(select(df, s |> Strings.extract_groups("(?<first>a)")))["first"], ["a", missing, "a"])

    @test column(Lists.unique(l; maintain_order = true)) == column(l |> Lists.unique(maintain_order = true)) == [[1, 2], [4], []]
    @test column(l |> Lists.unique() |> Lists.sort()) == [[1, 2], [4], []]
    array = Lists.to_array(implode(x), 3)
    @test only(select(df, Arrays.unique(array; maintain_order = true))[1]) == only(select(df, array |> Arrays.unique(maintain_order = true))[1]) == [3, 1, 2]
    @test isequal(column(l |> Lists.std(ddof = 0)), column(Lists.std(l; ddof = 0))) && isequal(column(l |> Lists.var(ddof = 0)), column(Lists.var(l; ddof = 0)))
    @test isequal(column(l |> Lists.diff(1)), column(Lists.diff(l))) && isequal(column(l |> Lists.diff(1)), [[missing, 1, 0], [missing], []])
    @test isequal(column(l |> Lists.to_struct(fields = ["a", "b"])), column(Lists.to_struct(l, ["a", "b"])))
    @test names(unnest(select(df, l |> Lists.to_struct(fields = i -> "n$i", upper_bound = 2)), "l")) == ["n0", "n1"]
    @test_throws "upper_bound" Lists.to_struct(l)
    @test column(rank(x, "dense"; descending = true)) == [1, 3, 2] && column(is_between(x, 1, 2, "none")) == falses(3)
    @test column(search_sorted(sort(x), 2, "right")) == [2] && isequal(column(interpolate(lit([1, missing, 5]), "nearest")), [1, 5, 5])

    nulls = DataFrame((; a = [1, missing], b = [missing, "x"]))
    @test isequal(fill_null(nulls; strategy = "backward", limit = 1), DataFrame((; a = [1, missing], b = ["x", "x"])))
    @test isequal(collect(fill_null(lazy(nulls); strategy = :forward)), DataFrame((; a = [1, 1], b = [missing, "x"])))
    fields = unnest(select(DataFrame((; s = [(; a = 1)])), Structs.with_fields(col("s"), lit(2) |> alias("b"); c = lit(3))), "s")
    @test names(fields) == ["a", "b", "c"]
end

@testset "a method of Python with its option as a keyword" begin
    df = DataFrame((; g = ["a", "b", "a"], x = [1, 2, 3], o = [3, 1, 2], n = [1, missing, 2]))
    @test columns_of(agg(group_by(df; maintain_order = true, k = col("x") % 2), sum(col("x")))) == (k = [1, 0], x = [4, 2])
    @test columns_of(agg(group_by(df, "g"; maintain_order = true, k = col("x") % 2), sum(col("x")))) == (g = ["a", "b"], k = [1, 0], x = [4, 2])
    @test names(collect(agg(group_by(lazy(df); k = "g"), len()))) == ["k", "len"]
    for by in ("g", :g, ["g"], col("g"), ("g",))
        @test values_of(df, over(sum(col("x")); partition_by = by)) == [4, 2, 4]
    end
    @test_throws "not both" over(sum(col("x")), "g"; partition_by = "g")
    @test [size(part, 1) for part in partition_by(df; by = "g")] == [2, 1]
    @test values_of(fill_null(df; value = 0), col("n")) == [1, 0, 2]
    @test estimated_size(df; unit = :kb) ≈ estimated_size(df) / 1024 && estimated_size(df; unit = "mb") ≈ estimated_size(df) / 1024^2
    @test_throws "expected one of" estimated_size(df; unit = :pages)

    # k = 5
    @test sort(values_of(df, top_k_by(col("x"), "o"))) == [1, 2, 3] && values_of(df, top_k_by(col("x"), "o", 2)) == [1, 3]
    @test values_of(df, top_k_by(col("x"), 2, "o")) == [1, 3] && values_of(df, col("x") |> top_k_by("o", 1)) == [1]
    @test values_of(df, bottom_k_by(col("x"), "o", 1)) == [2] && values_of(df, col("x") |> bottom_k_by(1, "o")) == [2]
    @test length(values_of(DataFrame((; x = 1:9)), col("x") |> bottom_k_by("x"))) == 5
end

@testset "positions and names that don't exist, with strict or require_all" begin
    df = DataFrame((; a = [1], b = [2]))
    @test names(select(df, nth(0, 9; strict = false))) == ["a"] && names(select(df, nth(9; strict = false))) == []
    @test names(select(df, Selectors.by_name("a", "z"; require_all = false))) == ["a"]
    @test names(select(df, Selectors.by_index(1, 7; require_all = false))) == ["b"]
    @test_throws PolarsError select(df, nth(9))
    @test_throws PolarsError select(df, Selectors.by_name("z"))
    @test_throws PolarsError select(df, Selectors.by_index(7))
end

@testset "joins: coalesce = nothing, and the names of the keys given once" begin
    a, b = DataFrame((; t = [1, 2], x = [1, 2])), DataFrame((; t = [2, 3], x = [missing, 30], y = [20, 30]))
    for join in (innerjoin, leftjoin, outerjoin)
        @test join(a, b, "t"; coalesce = nothing) == join(a, b, "t")
        @test_throws Exception join(a, b; on = "t", left_on = "t", right_on = "t")
    end
    @test names(innerjoin(a, b, "t"; coalesce = true)) == ["t", "x", "x_right", "y"]
    @test names(innerjoin(a, b, "t"; coalesce = false)) == ["t", "x", "t_right", "x_right", "y"]
    @test names(join_asof(a, b; on = "t", coalesce = false)) == ["t", "x", "t_right", "x_right", "y"]
    @test names(join_asof(a, b; on = "t")) == names(join_asof(a, b; on = "t", coalesce = nothing)) == ["t", "x", "x_right", "y"]
    @test update(a, select(b, "t", "x"); on = "t") == update(a, select(b, "t", "x"), "t")
    other = rename(select(b, "t", "x"), "t" => "u")
    @test columns_of(update(a, other; left_on = "t", right_on = "u")) == (t = [1, 2], x = [1, 2])
    @test merge_sorted(a, select(b, "t", "x"); key = "t") == merge_sorted(a, select(b, "t", "x"), "t")
end

@testset "a name of Python that we have no function for" begin
    df = DataFrame((; a = [1]))
    for (f, text) in (
            (() -> df.pipe) => "x |> f", (() -> df.map_rows) => "map_elements(f)", (() -> lazy(df).profile) => "has no function `profile`",
            (() -> df.rechunk) => "Differences from Python", (() -> df["a"].to_list()) => "collect(series)",
        )
        @test_throws text f()
    end
    # an expression after the pipe
    @test_throws "x |> over(\"g\")" col("x") |> sum |> over(col("g"))
    @test_throws "x |> over(\"g\")" col("x") |> sort_by(col("o"))
    for (f, call) in (
            (() -> col("x") |> get(col("o"))) => "get(expr, col(...))", (() -> col("x") |> rolling(col("o"); period = "2d")) => "rolling(expr, col(...); period = ...)",
            (() -> col("x") |> Strings.pad_end(col("o"))) => "pad_end(expr, col(...))",
        )
        @test contains(error_text(f), "write `$call`")
    end
    @test contains(error_text(() -> col("x") |> Polars.replace(1 => 100)), "replace(expr, old => new)")
    @test contains(error_text(() -> maximum(df)), "select(df, col(\"*\") |> maximum)")
    windows = group_by_dynamic(DataFrame((; t = [DateTime(2024)])), "t"; every = "1d")
    @test_throws "col(\"*\") |> head(n)" head(windows, 1)
end
