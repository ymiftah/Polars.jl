# Guide chapter 13: summarizing and aggregating
import XLSX
ran("g13-01")
fruit = read_csv("data/fruit.csv")
fruit_grouped = group_by(lazy(fruit), "is_round")
ran("g13-02", fruit_grouped)
gap("g13-03", "GroupBy.len() shortcut (and group_by on a DataFrame)"; workaround = "agg(group_by(lazy(df), ...), len())")
check("g13-03", agg(fruit_grouped, len()))
gap("g13-04", "read_excel, set_sorted"; workaround = "XLSX.jl reads the sheet")
top2000 = drop_nulls(DataFrame(XLSX.readtable("data/top2000-2023.xlsx", 1; infer_eltypes = true, stop_in_empty_row = false)), ["positie"])
ran("g13-04", top2000)
check("g13-05", sort(agg(group_by(lazy(top2000), "jaar"), concat_str(col("artiest"), lit(" - "), col("titel")) |> alias("songs")), "jaar"; rev = true))
gap("g13-06", "GroupBy.head / GroupBy.tail"; workaround = "agg(head(col(\"*\"), 3)), then explode")
g = group_by(lazy(top2000), "jaar"; maintain_order = true)
h = explode(agg(g, head(col("*"), 3)), ["positie", "titel", "artiest"])
check("g13-06", head(sort(h, "jaar"; rev = true), 9))
gap("g13-07", "GroupBy.head / GroupBy.tail"; workaround = "agg(tail(col(\"*\"), 3)), then explode")
t = explode(agg(g, Base.tail(col("*"), 3)), ["positie", "titel", "artiest"])
check("g13-07", head(sort(t, "jaar"; rev = true), 9))
check("g13-08", head(sort(agg(group_by(lazy(top2000), "artiest"), len()), "len"; rev = true), 10))
sales = read_csv("data/sales.csv")
value("g13-09", names(sales), ["Date", "Day", "Month", "Year", "Customer_Age", "Age_Group", "Customer_Gender", "Country", "State", "Product_Category", "Sub_Category", "Product", "Order_Quantity", "Unit_Cost", "Unit_Price", "Profit", "Cost", "Revenue"])
r = agg(group_by(lazy(select(sales, "Product_Category", "Sub_Category", "Unit_Price")), "Product_Category", "Sub_Category"), max(col("*")))
check("g13-10", head(sort(r, "Unit_Price"; rev = true), 10))
r = agg(group_by(lazy(select(sales, "Country", "Profit")), "Country"), sum(col("*")))
check("g13-11", sort(r, "Profit"; rev = true))
r = agg(group_by(lazy(select(sales, "Sub_Category", "Product")), "Sub_Category"), n_unique(col("*")))
check("g13-12", head(sort(r, "Product"; rev = true), 10))
println("g13-12 counts equal Python: ", collect(head(sort(r, "Product"; rev = true), 10))[:Product] == read_ipc(joinpath(Main.Book.BASE, "ref/g13-12.arrow"))[:Product])
r = agg(group_by(lazy(select(sales, "Age_Group", "Order_Quantity")), "Age_Group"), mean(col("*")))
check("g13-13", sort(r, "Order_Quantity"; rev = true))
r = agg(group_by(lazy(select(sales, "Age_Group", "Revenue")), "Age_Group"), quantile(col("*"), 0.9))
check("g13-14", sort(r, "Revenue"; rev = true))
cpr = group_by(lazy(select(sales, "Country", "Profit", "Revenue")), "Country")
check("g13-15", agg(cpr, col("Profit"), col("Revenue")))
check(
    "g13-16", agg(
        group_by(lazy(sales), "Country"),
        col("Profit") |> alias("All Profits Per Transactions"),
        col("Revenue") |> prefix("All "),
        (col("Revenue") - col("Profit")) |> alias("Cost")
    )
)
check(
    "g13-17", agg(
        cpr,
        sum(col("Profit")) |> prefix("Total "),
        mean(col("Profit")) |> alias("Average Profit per Transaction"),
        sum(col("Revenue")) |> prefix("Total "),
        mean(col("Revenue")) |> alias("Average Revenue per Transaction")
    )
)
check("g13-18", agg(cpr, sum(col("*")) |> prefix("Total "), mean(col("*")) |> prefix("Average ")))
cp = group_by(lazy(select(sales, "Country", "Profit")), "Country")
check("g13-19", agg(cp, (col("Profit") > 1000) |> alias("Profit > 1000"), sum(col("Profit") > 1000) |> alias("Transactions with Profit > 1000")))
function sum_transactions_above_threshold(c, threshold)
    n = only(Polars.Meta.root_names(c))
    return (c > threshold) |> alias("$n > $threshold"), sum(c > threshold) |> alias("Transactions with $n > $threshold")
end
check("g13-20", agg(cp, sum_transactions_above_threshold(col("Profit"), 999)...))
fold_example = DataFrame((; col1 = [2], col2 = [3], col3 = [4]))
gap("g13-21", "fold (and reduce/cum_fold) over expressions"; workaround = "Julia's reduce over a vector of expressions, or sum_horizontal")
check("g13-21", with_columns(fold_example, reduce((acc, x) -> acc + x, col.(names(fold_example)); init = lit(0)) |> alias("sum")))
products = DataFrame((; product_A = [10, 20, 30], product_B = [20, 30, 40], product_C = [30, 40, 50]))
weights = ["product_A" => 0.5, "product_B" => 1.5, "product_C" => 2.0]
weighted_exprs = [(col(p) * w) |> alias(p) for (p, w) in weights]
gap("g13-22", "fold over expressions"; workaround = "Julia's reduce")
products_with_weighted_sum = with_columns(products, reduce(+, weighted_exprs; init = lit(0)) |> alias("weighted_sum"))
check("g13-22", products_with_weighted_sum)
ranked = select(top2000, "jaar", "artiest", "titel", "positie", over(rank(col("positie")), "jaar") |> alias("year_rank"))
println("year_rank dtype with default: ", eltype(ranked[:year_rank]), " ", ranked[:year_rank][1:3])
gap("g13-23", "DataFrame.sample"; workaround = "sample_n of an as_struct of all columns, then unnest (other rows than Python for the same seed is possible)")
r = select(ranked, sample_n(as_struct(col("*")), 10; seed = 42) |> alias("s"))
check("g13-23", unnest(r, ["s"]); note = "Polars.jl's rank defaults to method=:dense, Python's to average")
# the same window with Python's default method
let p = read_ipc(joinpath(Main.Book.BASE, "ref/g13-23.arrow")), a = with_columns(ranked, over(rank(col("positie"); method = :average), "jaar") |> alias("year_rank"))
    j = innerjoin(p, a, ["jaar", "positie"]; suffix = "_jl")
    println("g13-23 rank(:average) matches Python on the sampled rows: ", size(j, 1) == 10 && all(j[:year_rank] .== j[:year_rank_jl]))
end
dates = select(DataFrame((;)), date_range(Date(2024, 4, 1), Date(2024, 4, 26); interval = "2d") |> alias("date"))
dates = filter(dates, Dt.weekday(col("date")) < 6)
dates_repeated = sort(concat([dates, dates]), "date")
small_sales_df = hstack(dates_repeated, [Series("store", repeat(["Store A", "Store B"], size(dates, 1))), Series("sales", [200, 150, 220, 160, 250, 180, 270, 190, 280, 210, 210, 170, 220, 180, 240, 190, 250, 200, 260, 210])])
ran("g13-24", small_sales_df; note = "no set_sorted in Polars.jl")
result = collect(agg(rolling(lazy(small_sales_df), "date", ["store"]; period = "7d"), sum(col("sales")) |> alias("sum_of_last_7_days_sales")))
final_df = innerjoin(small_sales_df, result, ["date", "store"])
check("g13-25", final_df)
u = upsample(small_sales_df, "date"; every = "1d", by = ["store"], stable = true)
check("g13-26", u; note = "correct: the book marks store as sorted although it is not, so Python upsamples nothing")
check("g13-27", select(u, "date", forward_fill(col("store")), interpolate(col("sales"))); note = "follows from g13-26")
try
    select(small_sales_df, sum("sales"))
catch e
    println("sum(\"sales\"): ", first(sprint(showerror, e), 80))
end
for f in (mean, max, min, first, last, median, n_unique, count, std)
    try
        x = f("sales"); println(f, "(\"sales\") -> ", typeof(x), " ", x isa Polars.Expr ? "" : x)
    catch e
        println(f, "(\"sales\"): ", first(sprint(showerror, e), 60))
    end
end
# the book marks "store" as sorted, which it is not, so Python upsamples nothing; compare with Python without that mark
