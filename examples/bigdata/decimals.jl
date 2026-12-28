# The tables of tpchgen-cli with Float64 for Decimal, as polars-benchmark has them. From file to file, in batches.
include("bench.jl")
using DataDecimals: Decimal
mkpath("tpch")
for file in readdir("tpch_raw")
    table = scan_parquet("tpch_raw/$file")
    schema = collect_schema(table)
    decimals = [string(n) for (n, T) in zip(schema.names, schema.types) if T <: Union{Missing, Decimal}]
    floats = isempty(decimals) ? table : with_columns(table, [cast(col(n), Float64) for n in decimals]...)
    step("Decimal to Float64: $file") do
        sink_parquet(floats, "tpch/$file")
        "$(length(decimals)) columns"
    end
end
