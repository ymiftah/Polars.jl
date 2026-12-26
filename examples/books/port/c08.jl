# Polars cookbook, chapter 8: Reshaping and Tidying Data
using Polars: Selectors as cs

ran("c08-01", Polars.version())
df = read_csv("../data/academic.csv")
check("c08-02", head(df))

prep(d) = filter(
    select(d, col("year") |> alias("academic_year"), cast(cs.as_expr(cs.numeric()), Int64)),
    cast(Strings.slice(col("academic_year"), lit(0), lit(4)), Int32) >= 2018
)
df = prep(df)
ran("c08-03")
check("c08-04", head(df))

types = ["students", "us_students", "undergraduate", "graduate", "non_degree", "opt"]
long_df = unpivot(df, ["academic_year"]; on = types, variable_name = "student_type", value_name = "count")
check("c08-05", head(long_df))
check("c08-06", select(long_df, unique(col("student_type"))))

gap("c08-07", "unpivot(on = selector): `on` takes names only (and `index` is positional)"; workaround = "on = names(select(df, cs.numeric()))")
numeric_names = names(select(df, cs.numeric()))
check("c08-07", head(unpivot(df, ["academic_year"]; on = numeric_names)))
lf = lazy(df)
ran("c08-08")
check("c08-09", head(collect(unpivot(lf, ["academic_year"]; on = numeric_names, variable_name = "student_type", value_name = "count"))))

long_df = unpivot(prep(read_csv("../data/academic.csv")), ["academic_year"]; on = types, variable_name = "student_type", value_name = "count")
ran("c08-10")
check("c08-11", head(long_df))

check("c08-12", pivot(long_df, "student_type", "academic_year", "count"))

sumof(t) = sum(filter(col("count"), col("student_type") == t)) |> alias(t)
check("c08-13", collect(agg(group_by(lazy(long_df), col("academic_year"); maintain_order = true), sumof.(types)...)))

student_types = collect(select(long_df, unique(col("student_type")))["student_type"])
check("c08-14", collect(agg(group_by(lazy(long_df), col("academic_year"); maintain_order = true), sumof.(student_types)...)); note = "column order follows unique(), undefined")

gap("c08-15", "DataFrame.unstack"; workaround = "hstack of renamed slices")
parts = [slice(select(long_df, col("count") |> alias("count_$i")), 5i, 5) for i in 0:5]
check("c08-15", concat(parts; how = :horizontal))

dups = concat([head(df, 1), df])
check("c08-16", dups)
long_dups = unpivot(dups, ["academic_year"]; on = types, variable_name = "student_type", value_name = "count")
ran("c08-17")
# Python raises here (the default aggregation is item()). Does Polars.jl?
let r = pivot(long_dups, "student_type", "academic_year", "count")
    println("c08-18 default pivot with duplicates gives:\n", head(r, 2))
end
fails("c08-18") do
    pivot(long_dups, "student_type", "academic_year", "count")
end
check("c08-19", pivot(long_dups, "student_type", "academic_year", "count"; agg = min(element())))
check("c08-20", pivot(long_dups, "student_type", "academic_year", "count"; agg = element()))
check("c08-21", collect(agg(group_by(lazy(long_dups), col("academic_year"); maintain_order = true), [filter(col("count"), col("student_type") == t) |> alias(t) for t in student_types]...)); note = "column order follows unique()")

academic_df = prep(read_csv("../data/academic.csv"))
ran("c08-22")
check("c08-23", academic_df)
status_df = with_columns(read_csv("../data/status.csv"), cast(cs.as_expr(cs.float()), Int64))
check("c08-24", status_df)

joined = select(innerjoin(academic_df, status_df, "academic_year", "year"), col("academic_year"), col("students"), cs.as_expr(cs.contains("visa")))
check("c08-25", head(joined))
visa = names(select(joined, cs.contains("visa")))
viz = with_columns(
    unpivot(joined, ["academic_year", "students"]; on = visa, variable_name = "visa_type", value_name = "count"),
    col("count") / col("students") |> alias("percent_of_total")
)
ran("c08-26", viz)

svisa = names(select(status_df, cs.contains("visa")))
status_long = unpivot(status_df, ["year"]; on = svisa, variable_name = "visa_type", value_name = "count")
check("c08-27", head(status_long))
jn(v) = select(innerjoin(academic_df, status_long, "academic_year", "year"; validate = v), "academic_year", "students", "visa_type", "count")
check("c08-28", jn(:one_to_many))
fails(() -> jn(:one_to_one), "c08-29")

a = DataFrame((; int = [1, 2, 3], value = [10, 20, 30]))
b = DataFrame((; int = [4, 5, 6]))
gap("c08-30", "set_sorted"; workaround = "not needed for join_asof on sorted data")
check("c08-30", join_asof(b, a, "int"; strategy = :backward))

check("c08-31", academic_df)
df1 = head(academic_df, 2); df2 = slice(academic_df, 2, 2); df3 = tail(academic_df, 1)
ran("c08-32", (df1, df2, df3))
check("c08-33", concat([df1, df2, df3]; how = :vertical))
check("c08-34", vstack(vstack(df1, df2), df3))
check("c08-35", concat([select(df1, "academic_year"), select(df2, "students")]; how = :horizontal))
check("c08-36", concat([select(df1, "academic_year"), select(df2, "students"), select(df3, "us_students")]; how = :horizontal))
hs(x, y) = hstack(x, [y[n] for n in names(y)])
gap("c08-37", "hstack(df, df): only hstack(df, Vector{Series})"; workaround = "hstack(df, [other[n] for n in names(other)])")
check("c08-37", hs(select(df1, "academic_year"), select(df2, "students")))
fails("c08-38") do
    hs(hs(select(df1, "academic_year"), select(df2, "students")), select(df3, "us_students"))
end
gap("c08-39", "DataFrame.extend (in place)"; workaround = "df = vstack(df, other)")
df1 = vstack(vstack(df1, df2), df3)
check("c08-39", df1)
check("c08-40", df1)

gap("c08-41", "DataFrame.partition_by"; workaround = "[filter(df, col(k) == v) for v in unique values]")
partsy = [filter(academic_df, col("academic_year") == y) for y in collect(academic_df["academic_year"])]
ran("c08-41", map(size, partsy))

try
    check("c08-42", transpose(academic_df; include_header = true))
catch e
    println("c08-42 include_header: ", first(sprint(showerror, e), 200))
    gap("c08-42", "transpose(include_header = true)"; workaround = "transpose(df; keep_names_as = \"column\")")
    check("c08-42", transpose(academic_df; keep_names_as = "column"))
end

r = select(academic_df, reshape(col("academic_year"), 1, 5), reshape(col("students"), 1, 5))
check("c08-43", r)
try
    println("c08-43 r[:students] = ", r["students"])
catch e
    println("c08-43 read Array column: ", first(sprint(showerror, e), 300))
end
try
    pivot(long_dups, "student_type", "academic_year", "count"; agg = Polars.item(element()))
    println("item agg: no error")
catch e
    println("c08-18 item(element()) raises: ", first(sprint(showerror, e), 120))
end
