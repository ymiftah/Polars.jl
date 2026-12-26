# Guide, chapter 6: Reading and Writing Data
import XLSX, SQLite, DBInterface, StringEncodings

ran("g06-01", Polars.version())
skip("g06-02", "docs", "shell cat")
penguins = read_csv("data/penguins.csv")
check("g06-03", penguins)
penguins = read_csv("data/penguins.csv"; null_value = "NA")
check("g06-04", penguins)
check("g06-05", transpose(null_count(penguins); keep_names_as = "column", new_col_names = ["null_count"]))
fails("g06-06") do
    read_csv("data/directors.csv")
end
function utf8_copy(path, encoding)
    copy = tempname() * ".csv"
    write(copy, open(io -> read(io, String), path, StringEncodings.Encoding(encoding)))
    return copy
end
gap("g06-07", "read_csv(encoding=...): only UTF-8 can be read"; workaround = "convert the file first with StringEncodings.jl")
check("g06-07", read_csv(utf8_copy("data/directors.csv", "GB18030")); note = "the wrong encoding, on purpose; GB18030 extends EUC-CN")
skip("g06-08", "third party", "chardet")
gap("g06-09", "read_csv(encoding=...): only UTF-8 can be read"; workaround = "convert the file first with StringEncodings.jl")
check("g06-09", read_csv(utf8_copy("data/directors.csv", "EUC-JP")))
gap("g06-10", "read_excel"; workaround = "DataFrame(XLSX.readtable(...)) with XLSX.jl")
# The first row under the header is empty, where XLSX.jl would stop reading.
songs = DataFrame(XLSX.readtable("data/top2000-2023.xlsx", 1; infer_eltypes = true, stop_in_empty_row = false))
check("g06-10", drop_nulls(songs, ["positie"]))
check("g06-11", read_csv("data/stock/nvda/201?.csv"))
all_stocks = read_csv("data/stock/**/*.csv")
check("g06-12", all_stocks)
filenames = ["data/stock/asml/$year.csv" for year in 1999:2023 if isleapyear(year)]
value("g06-13", filenames, ["data/stock/asml/$y.csv" for y in (2000, 2004, 2008, 2012, 2016, 2020)])
check("g06-14", concat([read_csv(f) for f in filenames]))
# 39.7 million rows: only the shape is compared, the frame itself is not collected
trips = scan_parquet("data/taxi/yellow_tripdata_*.parquet")
value("g06-15", (Polars.item(collect(select(trips, len()))), length(collect_schema(trips).names)), (39656098, 19))
skip("g06-16", "docs", "shell cat")
pokedex = read_json("data/pokedex.json")
check("g06-17", pokedex)
check("g06-18", select(unnest(explode(pokedex, ["pokemon"]), ["pokemon"]), "id", "name", "type", "height", "weight"))
skip("g06-19", "docs", "shell cat")
skip("g06-20", "python", "json.loads and pprint")
wikimedia = read_ndjson("data/wikimedia.ndjson")
check("g06-21", wikimedia)
check("g06-22", select(unnest(rename(wikimedia, ["id"], ["edit_id"]), ["meta"]), "timestamp", "title", "user", "comment"))
skip("g06-23", "data", "Wikipedia page over the network (read with pandas)")
db = SQLite.DB("data/sakila.db")
query(sql) = DataFrame(DBInterface.execute(db, sql))
gap("g06-24", "read_database_uri / read_database: no database input"; workaround = "DataFrame(DBInterface.execute(SQLite.DB(path), sql)) with SQLite.jl")
check(
    "g06-24", query(
        """
        SELECT f.film_id, f.title, c.name AS category, f.rating, f.length / 60.0 AS length
        FROM film AS f, film_category AS fc, category AS c
        WHERE fc.film_id = f.film_id AND fc.category_id = c.category_id
        LIMIT 10"""
    )
)
gap("g06-25", "read_database_uri / read_database: no database input"; workaround = "SQLite.jl as above")
films = query("SELECT * FROM film")
film_categories = query("SELECT * FROM film_category")
categories = query("SELECT * FROM category")
r = innerjoin(innerjoin(films, film_categories, "film_id"; suffix = "_fc"), categories, "category_id"; suffix = "_c")
check("g06-25", head(select(r, col("film_id"), col("title"), col("name") |> alias("category"), col("rating"), col("length") / 60), 10))
# work/g06/data links to the book's own folder, so write next to it
write_csv("out/all_stocks.csv", all_stocks)
ran("g06-26")
gap("g06-27", "write_excel"; workaround = "XLSX.writetable with XLSX.jl")
XLSX.writetable("out/all_stocks.xlsx", "Sheet1" => Polars.Tables.columntable(all_stocks); overwrite = true)
value("g06-27", isequal(DataFrame(XLSX.readtable("out/all_stocks.xlsx", 1; infer_eltypes = true)), all_stocks), true)
write_parquet("out/all_stocks.parquet", all_stocks)
ran("g06-28")
