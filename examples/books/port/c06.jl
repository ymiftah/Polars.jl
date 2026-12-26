# Cookbook chapter 6: Performing String Manipulations
ran("c06-01")
df = read_csv("../data/google_store_reviews.csv")
check("c06-02", head(df))
skip("c06-03", "docs", "display setting (string length)")
content = col("content"); user = col("userName")
check("c06-04", head(select(filter(df, Strings.starts_with(content, "Very")), "content")))
check("c06-05", head(select(filter(df, Strings.ends_with(user, "Smith")), "userName")))
check("c06-06", head(select(filter(df, Strings.contains_literal(content, "happy")), "content")))
check("c06-07", head(select(filter(df, Strings.contains(content, lit("very happy|best app|I love"))), "content")))
gap("c06-08", "str.contains_any (several literal patterns)"; workaround = "Strings.contains with a regex alternation")
value("c06-08", size(filter(df, Strings.contains(content, lit("happy|love|best"))), 1), 1237)
check("c06-09", select(filter(df, Strings.count_matches(content, lit("very happy|best app|I love")) > 2), "content"))
check("c06-10", head(select(filter(df, Strings.len_chars(user) > 10), "userName")))

df = read_csv("../data/google_store_reviews.csv")
check("c06-11", head(df))
at = col("at")
fmt = "%Y-%m-%d %H:%M:%S"
check("c06-12", head(select(df, "at", Strings.to_date(at; format = fmt) |> alias("at(date)"))))
gap("c06-13", "str.to_time"; workaround = "Dt.time(Strings.to_datetime(...))")
check("c06-13", head(select(df, "at", Dt.time(Strings.to_datetime(at; format = fmt)) |> alias("at(time)"))))
check("c06-14", head(select(df, "at", Strings.to_datetime(at; format = fmt) |> alias("at(datetime)"))))
gap("c06-15", "str.strptime(dtype, format), str.to_time"; workaround = "to_date / to_datetime / Dt.time")
check(
    "c06-15", head(
        select(
            df, "at", Strings.to_date(at; format = fmt) |> alias("at(date)"),
            Dt.time(Strings.to_datetime(at; format = fmt)) |> alias("at(time)"),
            Strings.to_datetime(at; format = fmt) |> alias("at(datetime)")
        )
    )
)

ran("c06-16")
df = read_csv("../data/google_store_reviews.csv")
check("c06-17", head(df))
check("c06-18", head(select(df, "userName", Strings.slice(user, lit(3), lit(missing)) |> alias("4thCharAndAfter"))); note = "length is mandatory: lit(missing) for the rest")
check("c06-19", head(select(df, "userName", Strings.slice(user, lit(3), lit(5)) |> alias("5CharsAfter4thChar"))))
check("c06-20", head(select(df, "userName", Strings.slice(user, lit(-2), lit(1)) |> alias("TheLastToSecondChar"))))
word = lit("([A-Za-z]+)")
pair = lit("([A-Za-z]{3}) ([0-9]+)")
check("c06-21", head(select(df, "content", Strings.extract(content, word, 1) |> alias("extract"))); note = "group_index is mandatory")
check(
    "c06-22", head(
        select(
            df, "content",
            Strings.extract(content, pair, 0) |> alias("extract whole matches specified"),
            Strings.extract(content, pair, 1) |> alias("extract group 1 specified"),
            Strings.extract(content, pair, 2) |> alias("extract group 2 specified")
        )
    )
)
ex = (Strings.extract(content, word, 1) |> alias("extract"), Strings.extract_all(content, word) |> alias("extract_all"))
check("c06-23", head(select(df, "content", ex...)))
check("c06-24", head(select(df, "content", ex...)))
check(
    "c06-25", head(
        select(
            df, "content", Strings.extract(content, pair, 0) |> alias("extract"),
            Strings.extract_groups(content, "([A-Za-z]{3}) ([0-9]+)") |> alias("extract_groups")
        )
    )
)
check("c06-26", head(select(df, "content", Strings.extract_all(content, lit("(?i)([A-Z]+)")) |> alias("extract_all"))))

ran("c06-27")
df = DataFrame((; text = ["  I aM a HUmAn.  ", "it is NOT   easy!  ", " WHY are You cool"]))
check("c06-28", head(df))
text = col("text")
check("c06-29", select(df, "text", Strings.strip_chars(text, lit(missing)) |> alias("stripped_text")); note = "no argument-less strip_chars: lit(missing)")
check("c06-30", select(df, "text", Strings.replace(text, lit("a"), lit("new_a"); literal = true) |> alias("replaced_text")))
check("c06-31", select(df, "text", Strings.replace_all(text, lit("a"), lit("new_a"); literal = true) |> alias("replaced_all_text")))
gap("c06-32", "str.to_titlecase"; workaround = "map_elements")
titlecase_word(w) = isempty(w) ? w : uppercasefirst(lowercase(w))
check("c06-32", select(df, "text", map_elements(x -> join(titlecase_word.(split(x, " ")), " "), text; return_type = String) |> alias("title_case")))
check("c06-33", select(df, "text", Strings.lowercase(text) |> alias("lower_case")))
check("c06-34", select(df, "text", Strings.uppercase(text) |> alias("upper_case")))
check("c06-35", select(df, "text", Strings.pad_start(text, lit(20); fill_char = '~') |> alias("pad_start"), Strings.pad_end(text, lit(20); fill_char = '~') |> alias("pad_end")))
check("c06-36", select(df, "text", Strings.pad_start(text, lit(20); fill_char = '0') |> alias("pad_start")))

df = read_csv("../data/google_store_reviews.csv")
check("c06-37", head(df))
check("c06-38", head(select(df, "content", Strings.split(content, " ") |> alias("split"))))
check("c06-39", head(select(df, "content", Strings.splitn(content, " ", 10) |> alias("splitn"), Strings.split_exact(content, " ", 10) |> alias("split_exact"))))
ran("c06-40")
df = DataFrame((; colA = ["a", "b", "c", "d"], colB = ["aa", "bb", "cc", "dd"]))
check("c06-41", df)
check("c06-42", select(df, col("*"), (col("colB") + " new") |> alias("newColB")))
check("c06-43", select(df, col("*"), (col("colA") + col("colB")) |> alias("colC")))
check("c06-44", select(df, col("*"), concat_str(lit(100) + 3, lit(" "), col("colA"), col("colB"); separator = "::") |> alias("newCol")))
check("c06-45", select(df, col("*"), Strings.join(col("colA"), ", ") |> alias("concatenatedColA")))
