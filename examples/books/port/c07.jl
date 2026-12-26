# Polars cookbook, chapter 7: Working with Nested Data Structures

ran("c07-01", Polars.version())

df = read_csv("../data/us_videos.csv"; try_parse_dates = true)
gap("c07-02", "glimpse"; workaround = "collect_schema(lazy(df)) and head(df); describe(df)")
ran("c07-02", (collect_schema(lazy(df)), head(df, 2)))

check("c07-03", head(df))

df = with_columns(df, Strings.to_date(col("trending_date"); format = "%y.%d.%m"))
ran("c07-04")
sc = collect_schema(lazy(df))
value("c07-05", nonmissingtype(sc.types[findfirst(==(:trending_date), sc.names)]), Date)

check("c07-06", head(select(df, "tags", Strings.split(col("tags"), "|") |> alias("tags in list"))))

gap("c07-07", "group_by on a DataFrame (only a LazyFrame has it)"; workaround = "group_by(lazy(df), ...) |> collect")
check("c07-07", head(sort(agg(group_by(lazy(df), col("trending_date"); maintain_order = true), col("video_id")), col("trending_date"); rev = true), 5))

check("c07-08", head(select(df, concat_list(col("views"), col("likes"), col("dislikes"), col("comment_count")) |> alias("engagement"))))

nested = DataFrame((; nested_list = [[[1, 2, 3], [4, 5, 6], [7, 8, 9], [10, 11, 12]], [[1, 2, 3], [4, 5, 6], [7, 8, 9], [10, 11, 12]]]))
ran("c07-09")
check("c07-10", nested)

# Python: strict=False, the column becomes strings. Julia has no `strict`; a Vector{Any} is what a user would write.
mixed = [[Any["a", 2, 3], Any[4, 5, 6], Any[7, 8, 9], Any[10, 11, 12]], [Any[1, 2, 3], Any[4, 5, 6], Any[7, 8, 9], Any[10, 11, 12]]]
gap("c07-11", "strict=false in the DataFrame constructor (mixed values to a common type)"; workaround = "convert the values in Julia: string.(x)")
try
    DataFrame((; nested_list = mixed))
catch e
    println("c07-11 mixed Any: ", first(sprint(showerror, e), 300))
end
df_mixed = DataFrame((; nested_list = [[string.(v) for v in row] for row in mixed]))
check("c07-11", df_mixed)
check("c07-12", df_mixed)

ran("c07-13")

df = with_columns(read_csv("../data/us_videos.csv"; try_parse_dates = true), Strings.to_date(col("trending_date"); format = "%y.%d.%m"))
check("c07-14", head(df))

agg_df = sort(collect(agg(group_by(lazy(df), col("trending_date"); maintain_order = true), col("views"), col("likes"), col("dislikes"), col("comment_count"))), col("trending_date"); rev = true)
check("c07-15", head(agg_df))

check(
    "c07-16", head(
        sort(
            select(
                agg_df,
                "trending_date",
                Lists.min(col("views")) |> alias("views_min"),
                Lists.max(col("likes")) |> alias("likes_max"),
                Lists.mean(col("dislikes")) |> alias("dislikes_mean"),
                Lists.sum(col("comment_count")) |> alias("comment_sum"),
            ), col("trending_date"); rev = true
        )
    )
)

t = collect(agg(group_by(lazy(df), col("trending_date"); maintain_order = true), col("channel_title")))
check("c07-17", head(sort(with_columns(t, Lists.join(col("channel_title"), lit(":"))), col("trending_date"); rev = true)))

check("c07-18", head(select(agg_df, "trending_date", Lists.lengths(col("views")) |> alias("item_cnt"))))

ran("c07-19")

trending = with_columns(collect(agg(group_by(lazy(df), col("channel_title"); maintain_order = true), col("trending_date"))), Lists.sort(col("trending_date")))
ran("c07-20")
# group_by has no defined order: sort by channel so that the same rows are shown on both sides
check("c07-21", head(trending); note = "which channels come first is not defined")
bychannel = trending

check("c07-22", head(with_columns(bychannel, Lists.first(col("trending_date")) |> alias("first_trending_date"), Lists.last(col("trending_date")) |> alias("last_trending_date"))))
check("c07-23", head(with_columns(bychannel, Lists.get(col("trending_date"), 7; null_on_oob = true) |> alias("8th_element"))))
check("c07-24", head(with_columns(bychannel, Lists.head(col("trending_date"), 5) |> alias("first_5"), Lists.tail(col("trending_date"), 10) |> alias("last_10"))))
r25 = head(with_columns(bychannel, Lists.head(Lists.sort(col("trending_date"); descending = true), 3) |> alias("3_most_recent_dates")))
check("c07-25", r25)
check("c07-26", r25)
check(
    "c07-27", head(
        select(
            bychannel, "trending_date",
            Lists.slice(col("trending_date"), lit(0), lit(2)) |> alias("first_2_dates"),
            Lists.slice(col("trending_date"), lit(-3), lit(1)) |> alias("3rd_date_to_last"),
            Lists.slice(col("trending_date"), lit(7), lit(missing)) |> alias("from_8th_date_to_end")
        )
    )
)
check(
    "c07-28", head(
        select(
            bychannel, "trending_date",
            Lists.gather(col("trending_date"), implode(lit([0, -1]))) |> alias("first_and_last"),
            Lists.gather(col("trending_date"), implode(lit([0, 0, 0, 0]))) |> alias("first_repeated"),
            Lists.gather(col("trending_date"), implode(lit([0, 10])); null_on_oob = true) |> alias("first_and_10th_or_null")
        )
    )
)

t = collect(agg(group_by(lazy(df), col("trending_date"); maintain_order = true), col("category_id")))
t = with_columns(t, Lists.sort(col("category_id")))
check(
    "c07-29", head(
        with_columns(
            t,
            col("category_id"),
            Lists.lengths(col("category_id")) |> alias("category_id_cnt"),
            Lists.unique(col("category_id")) |> alias("category_id_unique"),
            Lists.lengths(Lists.unique(col("category_id"))) |> alias("category_id_unique_cnt")
        )
    )
)

check("c07-30", head(with_columns(bychannel, Lists.sample_n(col("trending_date"), 3; with_replacement = true, seed = 0) |> alias("samples"))))

agg_df = collect(agg(group_by(lazy(df), col("trending_date"); maintain_order = true), col("views"), col("channel_title")))
ran("c07-31")
check("c07-32", head(agg_df))

# Python's pl.first()/pl.last() are nth(0)/nth(-1); pl.last() raises in Python
fails("c07-33") do
    select(agg_df, "views", Lists.apply(col("views"), element()) |> alias("pl.element"), Lists.apply(col("views"), nth(-1)) |> alias("pl.last"))
end

ctd = select(
    agg_df, Lists.head(col("channel_title"), 2),
    Lists.head(Lists.apply(col("channel_title"), Strings.uppercase(element())), 2) |> alias("channel_title_upper")
)
check("c07-34", head(ctd))
check("c07-35", head(with_columns(ctd, Lists.apply(col("channel_title_upper"), filter(element(), Strings.contains_literal(element(), "A"))))))

vrank = Lists.apply(col("views"), rank(element(); method = :dense, descending = true)) |> alias("views_rank")
check("c07-36", head(select(agg_df, "trending_date", "views", vrank)))
views_rank_df = select(agg_df, "trending_date", "views", vrank)
check("c07-37", head(views_rank_df))

exploded = explode(views_rank_df, ["views", "views_rank"])
top3 = collect(agg(group_by(filter(lazy(exploded), col("views_rank") <= 3), col("trending_date"); maintain_order = true), col("*")))
check("c07-38", head(top3))
check("c07-39", head(exploded))
check(
    "c07-40", head(
        select(
            top3, "views_rank", "views",
            Lists.apply(col("views"), max(element()) - element()) |> alias("diff from the most views")
        )
    )
)
check("c07-41", head(top3))
t = with_columns(
    top3,
    Lists.slice(col("views_rank"), lit(0), lit(2)) |> alias("views_rank_1"),
    Lists.slice(col("views_rank"), lit(-2), lit(2)) |> alias("views_rank_2")
)
check(
    "c07-42", head(
        select(
            t, "views_rank_1", "views_rank_2",
            Lists.set_intersection(col("views_rank_1"), col("views_rank_2")) |> alias("intersection"),
            Lists.union(col("views_rank_1"), col("views_rank_2")) |> alias("union"),
            Lists.set_difference(col("views_rank_1"), col("views_rank_2")) |> alias("difference"),
            Lists.set_symmetric_difference(col("views_rank_1"), col("views_rank_2")) |> alias("symmetric_difference")
        )
    )
)

# Google Analytics cells (43 to 56). Python 1.43 fails in the reference (schema inference), and so does read_json here.
# Python fixes it with read_json(path, infer_schema_length=None); Polars.jl's read_json has no such option.
ran("c07-43")
ga_path = "../data/ga_20170801.json"
try
    read_json(ga_path)
    println("read_json ok")
catch e
    println("c07-44 read_json: ", first(sprint(showerror, e), 300))
end
"Rewrites a JSON array of objects as one object per line (plain Julia), for read_ndjson, which can look at all rows."
function array_to_ndjson(src, dst)
    open(dst, "w") do io
        depth = 0; instr = false; esc = false
        for b in read(src)
            if instr
                write(io, b)
                esc ? (esc = false) : b == UInt8('\\') ? (esc = true) : b == UInt8('"') && (instr = false)
                continue
            end
            b in (UInt8('{'), UInt8('[')) && (depth += 1)
            depth >= 2 && !isspace(Char(b)) && write(io, b)
            b == UInt8('"') && (instr = true)
            if b in (UInt8('}'), UInt8(']'))
                depth -= 1
                depth == 1 && write(io, '\n')
            end
        end
    end
    return dst
end
ndj = array_to_ndjson(ga_path, "../../work/ga.ndjson")
gap("c07-44", "read_json has no infer_schema_length/schema option, so this file can't be read"; workaround = "rewrite as NDJSON in Julia, read_ndjson(...; infer_schema_length = nothing)")
ga = read_ndjson(ndj; infer_schema_length = nothing)
check("c07-44", head(ga))
ga = select(ga, "visitId", "date", "totals", "trafficSource", "customDimensions", "channelGrouping")
check("c07-45", head(ga))
check("c07-46", head(select(ga, "totals", "trafficSource", "customDimensions")))
ga = with_columns(ga, as_struct(col("visitId"), col("date"), col("channelGrouping")) |> alias("structFromCols"))
ran("c07-47")
check("c07-48", head(select(ga, "visitId", "date", "channelGrouping", as_struct(col("visitId"), col("date"), col("channelGrouping")) |> alias("structFromCols"))))
t = collect(agg(group_by(lazy(ga), col("channelGrouping"); maintain_order = true), col("visitId"), count(col("visitId")) |> alias("numVisits")))
n = maximum(skipmissing(select(t, Lists.lengths(col("visitId")) |> alias("n"))["n"]))
gap("c07-49", "expr.len() (only count(), which skips nulls); list.to_struct without field names"; workaround = "count(x); names field_0:n-1 from the longest list")
check("c07-49", with_columns(sort(t, col("numVisits")), Lists.to_struct(col("visitId"), ["field_$i" for i in 0:(n - 1)]) |> alias("struct_from_list")))
check("c07-50", head(unnest(select(ga, "structFromCols", col("structFromCols") |> alias("structFromColsToBeUnpacked")), ["structFromColsToBeUnpacked"])))
check("c07-51", head(unnest(select(ga, col("trafficSource")), ["trafficSource"])))
check("c07-52", head(unnest(select(ga, "structFromCols", Structs.rename_fields(col("structFromCols"), ["a", "b", "c"]) |> alias("renamedStructToBeUnpacked")), ["renamedStructToBeUnpacked"])))
check("c07-53", head(select(ga, "structFromCols", Structs.field_by_name(col("structFromCols"), "channelGrouping"))))
t = select(ga, unique(as_struct(col("channelGrouping"), Structs.field_by_name(col("trafficSource"), "source"))) |> alias("channelAndSource"))
check("c07-54", sort(unnest(t, ["channelAndSource"]), [col("channelGrouping"), col("source")]))
enc = select(ga, Structs.json_encode(col("totals")) |> alias("total_str"))
gap("c07-55", "str.json_decode and str.json_path_match (JSON held in a string column can't be decoded)"; workaround = "write the strings to a file, read_ndjson it, hstack")
tmp = joinpath(mktempdir(), "totals.ndjson")
open(io -> foreach(x -> println(io, coalesce(x, "{}")), enc["total_str"]), tmp, "w")
dec = read_ndjson(tmp; infer_schema_length = nothing)
check("c07-55", head(hstack(enc, [select(dec, as_struct(col("*")) |> alias("total_struct"))["total_struct"]])))
ran("c07-56")

# what a named column does inside list.eval (Python raises)
let d = DataFrame((; a = [[1, 2], [3]], b = [10, 20]))
    for ex in (col(""), col("b"))
        try
            println("list.eval ", select(d, Lists.apply(col("a"), ex))["a"])
        catch e
            println("list.eval error: ", first(sprint(showerror, e), 200))
        end
    end
end
