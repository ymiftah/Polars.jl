# Polars cookbook, chapter 10: Interoperability. Julia counterparts: Tables.jl sources, arrays, Arrow.jl
import DuckDB
using Tables, Arrow, TimeZones

ran("c10-01", Polars.version())
df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6]))
value("c10-02", df isa DataFrame, true)

# pandas -> a Julia table (column table / row table); DataFrames.jl is not installed here
pandas_df = Tables.columntable(df)
value("c10-03", pandas_df == (a = [1, 2, 3], b = [4, 5, 6]) ? true : typeof(pandas_df), true)
ran("c10-04", Tables.schema(df))
df = DataFrame(pandas_df)
value("c10-05", df isa DataFrame, true)
value("c10-06", DataFrame(Tables.rowtable(pandas_df)) isa DataFrame, true)

s = Series("", [1, 2, 3])
ran("c10-07")
value("c10-08", collect(s) == [1, 2, 3], true)
value("c10-09", Series("", collect(s)) isa Series, true)

ran("c10-10")
arr = [1 2 3; 4 5 6]
ran("c10-11")
# orient="col": each row of `arr` becomes a column
try
    DataFrame(arr)
catch e
    println("c10-12 DataFrame(matrix): ", first(sprint(showerror, e), 200))
end
df = DataFrame(Tables.table(permutedims(arr); header = [:a, :b]))
check("c10-12", df)
value("c10-13", Tables.matrix(df), [1 4; 2 5; 3 6])
value("c10-14", Tables.rowtable(df), [(a = 1, b = 4), (a = 2, b = 5), (a = 3, b = 6)])

# np.gcd on two expressions: a Julia function on several columns goes through as_struct
r = with_columns(df, map_elements(x -> gcd(x.a, x.b), as_struct(col("a"), col("b")); return_type = Int64) |> alias("gcd"))
check("c10-15", r)
r2 = with_columns(df, map_batches((a, b) -> Series("gcd", gcd.(a, b)), [col("a"), col("b")]; return_type = Int64) |> alias("gcd"))
println("map_batches gcd: ", collect(r2["gcd"]))

s = Series("", [1, 2, 3])
ran("c10-16")
value("c10-17", collect(s), [1, 2, 3])

ran("c10-18")
# pyarrow hive dataset -> scan_parquet of the directory
file_path = "../data/venture_funding_deals_partitioned"
lfp = scan_parquet(file_path; hive_partitioning = true)
ran("c10-19", collect(head(lfp, 5)))
tbl = collect(lfp)
check("c10-20", head(tbl))
# to_arrow: there is no Arrow table object, the way is through IPC
io = IOBuffer()
write_ipc(io, tbl)
at = Arrow.Table(take!(io))
ran("c10-21", at)
println("c10-21 Arrow.Table columns ", Tables.columnnames(at), " rows ", length(Tables.getcolumn(at, 1)))
println("c10-21 DataFrame(Arrow.Table) roundtrip equal: ", isequal(DataFrame(at), tbl))
println("c10-21 DataFrame(df) direct to Arrow.write: ")
try
    io = IOBuffer(); Arrow.write(io, tbl); seekstart(io)
    println("  Arrow.write(df) ok, roundtrip equal: ", isequal(DataFrame(Arrow.Table(io)), tbl))
catch e
    println("  ", first(sprint(showerror, e), 200))
end
check("c10-22", collect(head(lfp)))
value("c10-23", length(collect(collect(select(lfp, "Company"))["Company"])), size(tbl, 1))

ran("c10-24")
duck = DuckDB.DBInterface.connect(DuckDB.DB, ":memory:")
DuckDB.register_data_frame(duck, DataFrame((; a = [1, 2, 3])), "df")
ran("c10-25")
check("c10-26", DataFrame(DuckDB.DBInterface.execute(duck, "SELECT * FROM df")))

# a harder round trip through the Julia side: Tables and Arrow with missing, dates, nested and categorical
using Polars: Selectors as cs
hard = DataFrame(
    (;
        i = Union{Missing, Int}[1, missing], f = [1.5, NaN], s = ["é", missing], d = [Date(2020, 1, 1), missing],
        t = [DateTime(2020, 1, 1, 12), missing], l = [[1, 2], missing], st = [(x = 1, y = "a"), (x = 2, y = "b")], n = [missing, missing], b = [true, false],
    )
)
hard = with_columns(
    hard, cast_categorical(col("s")) |> alias("c"), cast_decimal(col("i"), 10, 2) |> alias("dec"),
    Dt.replace_time_zone(col("t"), "America/Toronto") |> alias("tz"), cast_duration(col("i")) |> alias("dur"), Dt.time(col("t")) |> alias("time")
)
println(collect_schema(lazy(hard)))
for (name, f) in (
        ("columntable", x -> DataFrame(Tables.columntable(x))), ("rowtable", x -> DataFrame(Tables.rowtable(x))),
        ("df itself", x -> DataFrame(x)),
        ("Arrow.write/read", x -> (io = IOBuffer(); Arrow.write(io, x); seekstart(io); DataFrame(Arrow.Table(io)))),
        ("write_ipc/Arrow.Table", x -> (io = IOBuffer(); write_ipc(io, x); DataFrame(Arrow.Table(take!(io))))),
        ("write_ipc/read_ipc", x -> (p = tempname(); write_ipc(p, x); read_ipc(p))),
    )
    for c in names(hard)
        one = select(hard, c)
        try
            back = f(one)
            a, b = collect_schema(lazy(one)).types[1], collect_schema(lazy(back)).types[1]
            (a == b && isequal(one, back)) || println("roundtrip ", name, " column ", c, ": ", a, " -> ", b, " equal=", isequal(one, back), " ", collect(back[c]))
        catch e
            println("roundtrip ", name, " column ", c, " ERROR ", first(replace(sprint(showerror, e), '\n' => ' '), 160))
        end
    end
end
