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
    result(e) = collect(select(df, alias(e, "r"))["r"])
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
    text(e) = collect(select(strings, alias(e, "r"))["r"])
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
    column(e) = collect(select(df, alias(e, "r"))["r"])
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
        @test names(read_f(path; columns = ["c", "a"])) == ["c", "a"]
        @test names(read_f(path; columns = [2, 0])) == ["c", "a"] # counting from 0
        @test names(read_f(path; columns = "b", n_rows = 1)) == ["b"]
        @test size(read_f(path; columns = nothing)) == (2, 3)
        @test_throws PolarsError read_f(path; columns = ["zz"])
    end
end
