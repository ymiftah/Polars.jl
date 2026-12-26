# Cookbook chapter 2: Reading and Writing Files. Julia's outputs go to ../data/output/jl
import XLSX, Avro
ran("c02-01")
df = read_csv("../data/customer_shopping_data.csv")
check("c02-02", head(df))
df = read_csv("../data/customer_shopping_data_no_header.csv")
check("c02-03", head(df))
df = read_csv("../data/customer_shopping_data_no_header.csv"; has_header = false)
check("c02-04", head(df))
column_names = ["invoice_no", "customer_id", "gender", "age", "category", "quantity", "price", "payment_method", "invoice_date", "shopping_mall"]
gap("c02-05", "read_csv/scan_csv: new_columns (column names for a headerless file)"; workaround = "rename(df, names(df), column_names) after reading")
renamed(df) = rename(df, names(df), column_names)
df = renamed(read_csv("../data/customer_shopping_data_no_header.csv"; has_header = false))
check("c02-05", head(df))
gap("c02-06", "read_csv: new_columns (as c02-05)"; workaround = "rename after reading; try_parse_dates works")
df = renamed(read_csv("../data/customer_shopping_data_no_header.csv"; has_header = false, try_parse_dates = true))
check("c02-06", head(df))
gap("c02-07", "read_csv/scan_csv: schema_overrides/dtypes (column types for the CSV parser)"; workaround = "cast(df, Dict(...)) after reading; does not help where the inferred type fails to parse")
df = cast(renamed(read_csv("../data/customer_shopping_data_no_header.csv"; has_header = false, try_parse_dates = true)), Dict("age" => Int8, "quantity" => Int32))
check("c02-07", head(df))
write_csv("../data/output/jl/shopping_data_output.csv", df; include_header = false, separator = ',')
value("c02-08", read("../data/output/jl/shopping_data_output.csv", String) == read("../data/output/shopping_data_output.csv", String), true)
gap("c02-09", "scan_csv: new_columns and schema_overrides"; workaround = "rename and cast on the LazyFrame")
lf = scan_csv("../data/customer_shopping_data_no_header.csv"; has_header = false, try_parse_dates = true)
lf = cast(rename(lf, [string(n) for n in collect_schema(lf).names], column_names), Dict("age" => Int8, "quantity" => Int32))
check("c02-09", collect(head(lf)))
sink_csv(lf, "../data/output/jl/shopping_data_output_sink.csv")
value("c02-10", read("../data/output/jl/shopping_data_output_sink.csv", String) == read("../data/output/shopping_data_output_sink.csv", String), true)

parquet_input = "../data/venture_funding_deals.parquet"
df = collect(select(scan_parquet(parquet_input; row_index_name = "row_cnt"), "Company", "Amount", "Valuation", "Industry"))
check("c02-11", head(df); note = "no columns= keyword; select on the scan. (Python also drops row_cnt here)")
sch = collect_schema(scan_parquet(parquet_input))
value(
    "c02-12", [string(n) => string(Base.nonmissingtype(t)) for (n, t) in zip(sch.names, sch.types)],
    [n => "String" for n in ["Company", "Amount", "Lead investors", "Valuation", "Industry", "Date reported"]]
)
out_parquet = "../data/output/jl/venture_funding_deals_output.parquet"
fails_lz4 = try
    write_parquet(out_parquet, df; compression = :lz4, compression_level = 10); "accepted"
catch e
    sprint(showerror, e)
end
write_parquet(out_parquet, df; compression = :lz4_raw)
ran("c02-13", fails_lz4; note = "compression=:lz4 -> $fails_lz4")
lf = scan_parquet(parquet_input)
check("c02-14", collect(head(lf)))
sink_parquet(lf, out_parquet; maintain_order = false)
ran("c02-15")
df = read_parquet("../data/venture_funding_deals_partitioned"; hive_partitioning = true)
check("c02-16", head(df))
part_out = "../data/output/jl/venture_partitioned"
rm(part_out; recursive = true, force = true)
sink_parquet(lazy(df), PartitionByKey(part_out; by = "Industry", include_key = false))
back = read_parquet(part_out; hive_partitioning = true)
value("c02-17", size(back), size(df))
println(names(back), " ", names(df))

delta_in = "../data/venture_funding_deals_delta"
gap("c02-18", "read_delta / Delta Lake"; workaround = "read_parquet on the table's parquet files, only right for a table without removed files; Delta.jl packages not tested")
check("c02-18", head(read_parquet(delta_in * "/*.parquet")))
gap("c02-19", "scan_delta"; workaround = "scan_parquet on the files (same caveat)")
check("c02-19", collect(head(scan_parquet(delta_in * "/*.parquet"))))
gap("c02-20", "write_delta")
gap("c02-21", "write_delta with partition_by")
partdelta = "../data/output/venture_funding_deals_delta_partitioned_output"   # written by the Python run
gap("c02-22", "read_delta of a partitioned table (a glob over the parquet files also reads removed files: no workaround)")
println("glob rows: ", size(read_parquet(partdelta * "/Industry=*/*.parquet"; hive_partitioning = true), 1))
gap("c02-23", "read_delta with partition filters")
skip("c02-24", "python", "import of credentials")
gap("c02-25", "read_delta from S3")
skip("c02-25", "service", "needs an AWS account")

df = read_json("../data/world_population.json")
check("c02-26", head(select(df, names(df)[1:10])))
write_json("../data/output/jl/world_population_output.json", df)
ran("c02-27")
# Python fails here: cannot parse '32.9' (f64) as Int64
msg(f) = try
    x = f(); "ran, size $(size(x))"
catch e
    sprint(showerror, e)
end
m28 = msg(() -> read_ndjson("../data/world_population.jsonl"))
ran("c02-28", m28; note = "default: $(first(m28, 200))")
println("c02-28: ", m28)
df = read_ndjson("../data/world_population.jsonl"; infer_schema_length = nothing)
check("c02-28", head(select(df, names(df)[1:10])); note = "workaround infer_schema_length=nothing")
write_ndjson("../data/output/jl/world_population_output.jsonl", df)
ran("c02-29")
m30 = msg(() -> (lf = scan_ndjson("../data/world_population.jsonl"); collect(head(select(lf, [string(n) for n in collect_schema(lf).names[1:10]])))))
println("c02-30: ", m30)
ran("c02-30", m30; note = "default: $(first(m30, 200))")

ran("c02-31")
gap("c02-32", "write_excel"; workaround = "XLSX.writetable with XLSX.jl")
shopping = read_csv("../data/customer_shopping_data.csv")
XLSX.writetable("../data/output/jl/shopping.xlsx", "Output Sheet1" => Polars.Tables.columntable(shopping); overwrite = true)
ran("c02-32")
gap("c02-33", "read_excel"; workaround = "XLSX.readtable with XLSX.jl. The dates stay text, as they are in the file")
r = head(DataFrame(XLSX.readtable("../data/output/jl/shopping.xlsx", "Output Sheet1"; infer_eltypes = true)))
check("c02-33", with_columns(r, Strings.to_date(col("invoice_date"); format = "%d/%m/%Y")))

ran("c02-34")
csv_in = "../data/customer_shopping_data.csv"
ipc_path = "../data/output/jl/customer_shopping_data.arrow"
df = read_csv(csv_in)
write_ipc(ipc_path, df)
ran("c02-35")
df = read_ipc(ipc_path)
check("c02-36", head(df))
gap("c02-37", "write_avro"; workaround = "Avro.writetable with Avro.jl")
population = select(read_json("../data/world_population.json"), "country", "pop2023", "density")
Avro.writetable("../data/output/jl/population.avro", Polars.Tables.columntable(population))
ran("c02-37")
gap("c02-38", "read_avro"; workaround = "Avro.readtable with Avro.jl")
check("c02-38", head(DataFrame(Avro.readtable("../data/output/jl/population.avro"))))
gap("c02-39", "scan_iceberg"; workaround = "none")
lf = scan_ipc(ipc_path)
ran("c02-40")
# Python panics here: the query reads the file it sinks into
sink_ipc(lf, ipc_path)
value("c02-41", size(read_ipc(ipc_path)), size(df); note = "sinking a scan into its own file works (Python panics)")
fails("c02-42") do   # the same LazyFrame after its file was replaced; Python fails too (the file is broken there)
    write_ipc("../data/output/jl/customer_shopping_data_lazy.arrow", collect(lf))
end
lf = scan_csv(csv_in)
sink_ipc(lf, "../data/output/jl/customer_shopping_data_from_csv.arrow")
value("c02-43", read_ipc("../data/output/jl/customer_shopping_data_from_csv.arrow") == df, true)

df = DataFrame((; Letter = ["A", "B", "C"], Value = [1, 2, 3]))
ran("c02-44")
gap("c02-45", "iterating over groups (for name, df in df.group_by(...)); no partition_by either"; workaround = "filter for each value of unique(df[\"Letter\"])")
gap("c02-46", "iterating over groups"; workaround = "loop over unique keys and filter")
for name in unique(df["Letter"])
    write_csv("../data/output/jl/letter_$(name).csv", filter(df, col("Letter") == name))
end
value("c02-46", [read("../data/output/jl/letter_$l.csv", String) for l in "ABC"], ["Letter,Value\nA,1\n", "Letter,Value\nB,2\n", "Letter,Value\nC,3\n"])
df = read_csv("../data/output/jl/letter_*.csv")
check("c02-47", head(df))
lf = scan_csv("../data/output/jl/letter_*.csv")
check("c02-48", collect(head(lf)))
gap("c02-49", "collect_all (several LazyFrames in parallel)"; workaround = "collect.(lfs), one after the other")
lfs = [scan_csv(joinpath("../data/output/jl", f)) for f in readdir("../data/output/jl") if startswith(f, "letter_")]
dfs = collect.(lfs)
value("c02-49", [(d["Letter"][1], d["Value"][1]) for d in dfs], [("A", 1), ("B", 2), ("C", 3)])

ran("c02-50")
skip("c02-51", "python", "import of credentials")
for (id, what) in (
        "c02-52" => "read_database_uri (connectorx)", "c02-53" => "read_database_uri (adbc)", "c02-54" => "read_database with a connection",
        "c02-55" => "write_database (adbc)", "c02-56" => "write_database (sqlalchemy)", "c02-57" => "read_database_uri (adbc)",
    )
    gap(id, what; workaround = "DBInterface/LibPQ.jl give Tables.jl tables that DataFrame() takes (not tested)")
end
ran("c02-58")
