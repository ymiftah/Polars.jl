# What the cases share. They run in the folder with the data, build/small or build/full.
using Polars

"""Runs `query`, prints the time, and saves the result for compare.py: its sums if it is large."""
function bench(name, query; engine = :streaming)
    GC.gc()
    seconds = @elapsed df = collect(query; engine)
    println(rpad(name, 12), lpad(round(seconds; digits = 2), 8), " s ", lpad(size(df, 1), 10), " rows")
    if size(df, 1) > 200_000
        numbers = [n for n in names(df) if eltype(df[n]) <: Union{Missing, Number}]
        df = select(
            df, len() |> alias("rows"), [sum(cast(col(n), Float64)) for n in numbers]...,
            [null_count(col(n)) |> alias("nulls_$n") for n in names(df)]...,
        )
    end
    write_parquet(joinpath(mkpath("out/jl"), "$name.parquet"), df)
    return nothing
end

"""Runs `f` and prints the time and what it returned."""
function step(f, name)
    GC.gc()
    seconds = @elapsed result = f()
    println(rpad(name, 48), lpad(round(seconds; digits = 2), 8), " s  ", result)
    return result
end

"""The only value of a query with one row and one column."""
value(query) = collect(query; engine = :streaming)[1][1]

atexit(() -> println("peak memory ", round(Sys.maxrss() / 2^30; digits = 2), " GB"))
