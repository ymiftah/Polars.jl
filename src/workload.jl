"""
The part of it that loading TimeZones.jl or CategoricalArrays.jl has Julia compile anew, called when their extensions
are precompiled.
"""
function _extension_workload()
    df = DataFrame((; a = [1, 2, 3], i = [1, missing, 3], s = ["x", missing, "z"], b = ["x", "y", "z"], c = [1.5, 2.5, 3.5]))
    show(IOContext(devnull, :limit => true), MIME"text/plain"(), df)
    foreach(collect, (df[name] for name in names(df)))
    df["a"] .* 2
    collect(filter(select(lazy(df), col("a"), cast(col("c"), String), lit("u") |> alias("u")), col("a") > 1))
    unpivot(select(df, "b", "a"), ["a"]; index = ["b"])
    return nothing
end

"""
What most sessions begin with, called when the package is precompiled so that Julia doesn't compile it anew for each
of them.
"""
function _workload()
    df = DataFrame(
        (;
            a = [1, 2, 3], i = [1, missing, 3], s = ["x", missing, "z"], b = ["x", "y", "z"], c = [1.5, missing, 2.5], d = [true, false, true],
            t = [Dates.DateTime(2024), missing, Dates.DateTime(2025)], l = [[1], [2, 3], Int[]],
            day = [Dates.Date(2024), Dates.Date(2025), missing],
        )
    )
    shown(df) = show(IOContext(devnull, :limit => true), MIME"text/plain"(), df)
    shown(df)
    foreach(collect, (df[name] for name in names(df)))
    df[1, "a"], df["b"][1], df["c"][1], Tables.schema(df), df[1:2, :]
    df["a"] .* 2, df["c"] .+ 1.5, sum(df["a"]), Series("a", [1, 2])
    cum_sum(df["a"]), fill_null(df["c"], 0), is_in(df["a"], [1, 2]), null_count(df["c"])

    for T in (Int8, Int16, Int32, UInt8, UInt16, UInt32, UInt64, Float32)
        types = select(df, cast(col("a"), T), alias(cast(col("c"), T), "c"))
        collect(types["a"]), collect(types["c"]), types["a"][1], types["c"][1]
    end

    a, b, c = col("a"), col("b"), col("c")
    lf = with_columns(lazy(df), alias(a * 2 + 1, "e"), alias((c - mean(c)) / 1.5, "f"), cast(a, Float64) |> alias("g"))
    lf = filter(lf, (a > 1) | (b == "x") & (c <= 2.0))
    collect(select(lf, a, b, when(a >= 2, lit("u"), b) |> alias("w"), fill_null(c, 0.0) |> alias("h")))
    by = agg(group_by(lf, "b"), sum(a), alias(mean(c), "m"), alias(len(), "n"))
    shown(collect(sort(by, "m"; rev = true)))
    agg(group_by(df, "b"), alias(max(a), "m"))
    head(sort(filter(df, a > 1), "a"), 2)
    leftjoin(df, select(df, "a", "b"), "a"), innerjoin(df, select(df, "a", "b"), "a")
    describe(df)
    pivot(unpivot(select(df, "b", "a"), ["a"]; index = ["b"]), "variable"; index = ["b"], values = ["value"])
    agg(rolling(df[1:1, ["a", "t"]], "t"; period = "1d"), sum(a)), agg(group_by_dynamic(df[1:1, ["a", "t"]], "t"; every = "1mo"), sum(a))

    mktempdir() do dir
        csv, parquet = joinpath(dir, "x.csv"), joinpath(dir, "x.parquet")
        write_csv(csv, select(df, "a", "b", "c", "day"))
        write_parquet(parquet, df)
        read_csv(csv), read_parquet(parquet), collect(filter(scan_csv(csv), a > 1)), collect(select(scan_parquet(parquet), a))
    end
    try
        select(df, col("no such column"))
    catch e
        sprint(showerror, e)
    end
    return nothing
end
