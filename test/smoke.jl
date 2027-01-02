# The main operations, one after the other. CI also runs this file on its own, with the released library
# instead of one that is built from this repository, as `main` is used with that library until the next
# release. So whatever needs a function that isn't in the release of `Artifacts.toml` doesn't belong here.
using Polars, Test, Dates
import Arrow

@testset "smoke test" begin
    same(df, expected) = names(df) == collect(String.(keys(expected))) && all(isequal(collect(df[name]), expected[name]) for name in keys(expected))
    sales = DataFrame(
        (;
            shop = ["a", "b", "a", "c", "b"], amount = [1.5, 2.5, 3.5, missing, 0.5], items = [1, 2, 3, 4, 5],
            time = DateTime(2024, 1, 1) .+ Hour.(0:4),
        )
    )
    shops = DataFrame((; shop = ["a", "b", "d"], city = ["Bern", "Zürich", "Genf"]))

    @testset "files" begin
        mktempdir() do dir
            for (write, read, scan, sink) in (
                    (write_csv, read_csv, scan_csv, sink_csv), (write_parquet, read_parquet, scan_parquet, sink_parquet),
                    (write_ipc, read_ipc, scan_ipc, sink_ipc), (write_ndjson, read_ndjson, scan_ndjson, sink_ndjson),
                )
                path, copy = joinpath(dir, "sales"), joinpath(dir, "copy")
                write(path, select(sales, "shop", "amount", "items"))
                sink(scan(path), copy)
                for df in (read(path), collect(scan(copy)))
                    @test same(df, (; shop = ["a", "b", "a", "c", "b"], amount = [1.5, 2.5, 3.5, missing, 0.5], items = 1:5))
                end
            end
            write(joinpath(dir, "options.csv"), "# made by hand\nx;day\n1;2024-01-31\n-;2024-02-01\n")
            df = read_csv(joinpath(dir, "options.csv"); comment_prefix = "#", separator = ';', null_value = "-", try_parse_dates = true)
            @test same(df, (; x = [1, missing], day = [Date(2024, 1, 31), Date(2024, 2, 1)]))
        end
    end

    @testset "rows and columns" begin
        @test same(select(sales, col("items") * 2, alias(col("amount") + 1, "more")), (; items = 2:2:10, more = [2.5, 3.5, 4.5, missing, 1.5]))
        @test collect(with_columns(sales, alias(col("items") ÷ 2, "half"))["half"]) == [0, 1, 1, 2, 2]
        @test collect(filter(sales, col("amount") > 1)["items"]) == [1, 2, 3]
        @test collect(filter(sales, is_in(col("shop"), ["a", "c"]))["items"]) == [1, 3, 4]
        @test collect(sort(sales, "items"; rev = true)["items"]) == 5:-1:1
        @test collect(head(sales, 2)["shop"]) == ["a", "b"]
        @test collect(unique(sales, "shop"; maintain_order = true)["items"]) == [1, 2, 4]
        @test collect(select(sales, Strings.uppercase(col("shop")))["shop"]) == ["A", "B", "A", "C", "B"]
        @test collect(select(sales, Dt.hour(col("time")))["time"]) == 0:4
        @test collect(select(sales, over(sum(col("items")), "shop"))["items"]) == [4, 7, 4, 4, 7]
        @test size(concat([sales, sales])) == (10, 4)
    end

    @testset "casts and nested columns" begin
        df = DataFrame((; n = ["1", "x"], day = [Date(2024, 1, 31), Date(2024, 2, 1)]))
        @test_throws PolarsError select(df, cast(col("n"), Int64))
        @test isequal(collect(select(df, cast(col("n"), Int64; strict = false))["n"]), [1, missing])
        @test collect(select(df, cast(col("day"), DateTime))["day"]) == [DateTime(2024, 1, 31), DateTime(2024, 2, 1)]
        @test collect(select(sales, Categoricals.starts_with(cast_categorical(col("shop")), "a"))["shop"]) == [true, false, true, false, false]
        @test eltype(cast(df[:, ["day"]], DateTime)["day"]) == DateTime
        @test only(DataFrame((; a = [Dict("x" => 1)]))["a"]) == (; x = 1)
        pairs = select(sales, alias(Lists.to_array(concat_list(col("items"), col("items") * 2), 2), "pair"))
        @test collect(select(pairs, Arrays.sum(col("pair")))["pair"]) == 3:3:15
    end

    @testset "ordered categories, business days and text" begin
        sizes = DataFrame((; size = ["large", "small", "medium"], day = Date(2024, 1, 4) .+ Day.(0:2)))
        ordered = with_columns(sizes, cast_enum(col("size"), ["small", "medium", "large"]))
        @test collect(sort(ordered, "size")["size"]) == ["small", "medium", "large"]
        @test_throws PolarsError select(sizes, cast_enum(col("size"), ["small"]))
        @test collect(select(sizes, Dt.is_business_day(col("day")))["day"]) == [true, true, false]
        @test collect(select(sizes, n = business_day_count(Date(2024, 1, 1), "day"))["n"]) == [3, 4, 5]
        @test collect(select(sizes, Strings.replace_many(col("size"), ["large", "small"], ["L", "S"]))["size"]) == ["L", "S", "medium"]
        @test collect(select(sales, is_close(col("items") / 10, 0.3))["items"]) == [false, false, true, false, false]
        mktempdir() do dir
            for (sink, read) in ((sink_csv, read_csv), (sink_parquet, read_parquet))
                root = joinpath(dir, string(nameof(sink)))
                sink(lazy(sales), PartitionByKey(root; by = "shop"))
                files = [joinpath(folder, file) for (folder, _, names) in walkdir(root) for file in names]
                @test length(files) == 3 && sum(size(read(file), 1) for file in files) == 5
            end
        end
    end

    @testset "results in parts, types of a new frame and other encodings" begin
        query = with_columns(lazy(sales), alias(col("items") * 2, "twice"))
        parts = collect(collect_batches(query; chunk_size = 2))
        @test [size(part, 1) for part in parts] == [2, 2, 1] && vcat(parts...)["twice"] == 2:2:10
        @test size(first(collect_batches(query; chunk_size = 1))) == (1, 5) # and the rest is left
        seen = Int[]
        sink_batches(df -> (append!(seen, df["items"]); nothing), query)
        @test seen == 1:5
        @test [size(part, 1) for part in iter_slices(sales, 3)] == [3, 2]
        # Another task stops them, before it starts reading or while it waits.
        batches = collect_batches(query; chunk_size = 1)
        reader = @async collect(batches)
        finalize(batches)
        @test timedwait(() -> istaskdone(reader), 30) === :ok

        typed = DataFrame([[1, 2], ["x", "y"]]; schema = ["a" => Int8, "b" => String])
        @test names(typed) == ["a", "b"] && eltype(typed["a"]) == Int8
        @test occursin("<table", repr(MIME("text/html"), typed))
        mktempdir() do dir
            path = joinpath(dir, "latin1.csv")
            write(path, UInt8['c', 'i', 't', 'y', '\n', 'Z', 0xfc, 'r', 'i', 'c', 'h', '\n'])
            @test collect(read_csv(path; encoding = "latin1")["city"]) == ["Zürich"]
        end
    end

    @testset "values by other columns and evenly spaced ones" begin
        best = agg(group_by(sales, "shop"; maintain_order = true), col("items") |> max_by("time"))
        @test collect(best["items"]) == [3, 5, 4]
        @test isempty(agg(group_by(head(sales, 0), "shop"), col("items") |> max_by("time")))
        @test collect(select(sales, arg_sort_by([col("shop"), col("items")]; descending = [false, true]))[1]) == [2, 0, 4, 1, 3]
        @test collect(select(sales, cumulative_eval(col("items"), sum(element())))["items"]) == [1, 3, 6, 10, 15]
        @test collect(select(sales, linear_space(0, 1, 5))[1]) == 0:0.25:1
        @test isequal(collect(select(sales, rolling_corr(col("items"), col("items") * 2; window_size = 3))[1])[1:2], [missing, missing])
        @test collect(remove(sales, col("items") > 2)["items"]) == [1, 2]
        @test size(agg(having(group_by(sales, "shop"), len() > 1), len())) == (2, 2)
        days = select(sales, datetime_range(first(col("time")), DateTime(2024, 1, 3)))[1]
        @test collect(days) == DateTime(2024):Day(1):DateTime(2024, 1, 3)
    end

    @testset "groups" begin
        groups = sort(agg(group_by(sales, "shop"), sum(col("amount")), alias(count(col("items")), "n")), "shop")
        @test same(groups, (; shop = ["a", "b", "c"], amount = [5.0, 3.0, 0.0], n = [2, 2, 1]))
        @test collect(agg(group_by_dynamic(sales, "time"; every = "2h"), sum(col("items")))["items"]) == [3, 7, 5]
        @test collect(agg(rolling(sales, "time"; period = "2h"), sum(col("items")))["items"]) == [1, 3, 5, 7, 9]
        @test names(pivot(sales, "shop", "time", "items")) == ["time", "a", "b", "c"]
    end

    @testset "joins" begin
        @test collect(innerjoin(sales, shops, "shop")["items"]) == [1, 2, 3, 5]
        @test isequal(collect(leftjoin(sales, shops, "shop")["city"]), ["Bern", "Zürich", "Bern", missing, "Zürich"])
        @test collect(antijoin(sales, shops, "shop")["items"]) == [4]
        rates = DataFrame((; time = DateTime(2024) .+ Minute.([30, 170]), rate = [1.1, 1.2]))
        @test isequal(collect(join_asof(sales, rates, "time")["rate"]), [missing, 1.1, 1.1, 1.2, 1.2])
        @test isequal(collect(join_asof(sales, rates, "time"; tolerance = "40m")["rate"]), [missing, 1.1, missing, 1.2, missing])
    end

    @testset "options, types and order as in Python" begin
        @test collect(fill_null(sales; strategy = "forward")["amount"]) == [1.5, 2.5, 3.5, 3.5, 0.5]
        wide = DataFrame((; x = Int128[1, 2]))
        @test eltype(wide["x"]) == Int128 && collect(select(wide, sum(col("x")))["x"]) == [3]
        @test eltype(select(sales, col("items") |> cast(UInt128))["items"]) == UInt128
        @test collect(select(sales, max_by(col("items"), when(col("shop") == "c", 1, 0)))["items"]) == [4]
        @test collect(select(sales, 2 < col("items"))["items"]) == [false, false, true, true, true]
        @test collect(sort(sales, "shop"; stable = true)["items"]) == [1, 3, 2, 5, 4]
        @test (sales |> head(2))["items"] == [1, 2]
        mktempdir() do dir
            path = joinpath(dir, "symbols.arrow")
            Arrow.write(path, (; s = [:a, :b])) # an extension type
            @test collect(read_ipc(path)["s"]) == ["a", "b"]
        end
    end

    @testset "values, rounding and files as in Python" begin
        @test sales == DataFrame(sales) && sales != with_columns(sales, col("items") + 1)
        signs = select(DataFrame((; x = [-7, 7])), col("x") ÷ 2 |> alias("div"), col("x") % 2 |> alias("rem"))
        @test same(signs, (; div = [-3, 3], rem = [-1, 1]))
        @test collect(select(DataFrame((; x = [b"a", b"b"])), col("x") == b"a")["x"]) == [true, false]
        rates = DataFrame((; at = DateTime(2024) .+ Minute.([30, 170]), rate = [1.1, 1.2]))
        @test "at" in names(join_asof(sales, rates, "time", "at"; coalesce = false))
        mktempdir() do dir
            path = joinpath(dir, "sales.csv.gz")
            write_csv(path, sales; compression = :gzip)
            @test read(path, 2) == [0x1f, 0x8b] && size(read_csv(path)) == size(sales)
        end
    end

    @testset "columns by themselves, and functions of frames" begin
        @test sales["items"] |> cum_sum == [1, 3, 6, 10, 15] && null_count(sales["amount"]) == 1
        @test append(sales["items"], Series("more", [6])) == 1:6
        @test rows_by_key(shops, "shop")["a"] |> only |> only == "Bern"
        @test hash_rows(sales)[1] isa UInt64 && Polars.name(to_struct(sales, "s")) == "s"
        @test match_to_schema(shops, ["shop" => String]; extra_columns = :ignore) |> names == ["shop"]
        @test names(select(sales, col("shop") |> map_name(uppercase))) == ["SHOP"]
        @test collect(select(DataFrame((; x = [b"ab", b"c"])), col("x") |> Binaries.encode("hex"))["x"]) == ["6162", "63"]
        plan = lazy(sales) |> filter(col("items") > 1)
        @test explain(plan; optimizations = QueryOptFlags(false)) != explain(plan)
        result, times = profile(plan)
        @test size(result, 1) == 4 && "node" in names(times)
        io = IOBuffer()
        write_ipc_stream(io, sales)
        @test read_ipc_stream(take!(io)) == sales
        io = IOBuffer()
        write_parquet(io, sales; metadata = ["from" => "here"])
        @test read_parquet_metadata(take!(io))["from"] == "here"
        @test collect(read_lines(IOBuffer("a\nb\n"))["line"]) == ["a", "b"]
    end

    @testset "functions of Julia" begin
        @test collect(select(sales, map_elements(x -> x^2, col("items"); return_type = Int64))["items"]) == [1, 4, 9, 16, 25]
        @test collect(select(sales, col("items") |> rolling_map(sum, 2; min_samples = 1))["items"]) == [1, 3, 5, 7, 9]
        @test size(collect(map_batches(part -> head(part, 2), lazy(sales)))) == (2, size(sales, 2))
    end
end
