# The 22 queries of PDS-H, after queries/polars of https://github.com/pola-rs/polars-benchmark: written again in Julia.
# Copyright (c) its authors, under the Apache License 2.0, see LICENSE-APACHE.
include("bench.jl")
using Dates
import Polars: Strings, Dt

const c = col
join_on(b, l, r; how = innerjoin) = a -> how(a, b, l, r)
keep(cond) = df -> filter(df, cond)
by(names...) = df -> group_by(df, names...)
aggr(exprs...) = groups -> agg(groups, exprs...)
pick(exprs...) = df -> select(df, exprs...)
add(exprs...) = df -> with_columns(df, exprs...)
order(names...; kw...) = df -> sort(df, names...; kw...)
top(n) = df -> head(df, n)
between(x, a, b) = is_between(c(x), a, b; closed = :left)
revenue() = c("l_extendedprice") * (1 - c("l_discount"))

q1(t) = t.lineitem |> keep(c("l_shipdate") <= Date(1998, 9, 2)) |> by("l_returnflag", "l_linestatus") |> aggr(
    sum(c("l_quantity")) |> alias("sum_qty"),
    sum(c("l_extendedprice")) |> alias("sum_base_price"),
    sum(c("l_extendedprice") * (1.0 - c("l_discount"))) |> alias("sum_disc_price"),
    sum(c("l_extendedprice") * (1.0 - c("l_discount")) * (1.0 + c("l_tax"))) |> alias("sum_charge"),
    mean(c("l_quantity")) |> alias("avg_qty"),
    mean(c("l_extendedprice")) |> alias("avg_price"),
    mean(c("l_discount")) |> alias("avg_disc"),
    len() |> alias("count_order"),
) |> order("l_returnflag", "l_linestatus")

function q2(t)
    q = t.part |> join_on(t.partsupp, "p_partkey", "ps_partkey") |> join_on(t.supplier, "ps_suppkey", "s_suppkey") |>
        join_on(t.nation, "s_nationkey", "n_nationkey") |> join_on(t.region, "n_regionkey", "r_regionkey") |>
        keep(c("p_size") == 15) |> keep(Strings.ends_with(c("p_type"), "BRASS")) |> keep(c("r_name") == "EUROPE")
    keys = ["p_partkey", "ps_supplycost"]
    return q |> by("p_partkey") |> aggr(min(c("ps_supplycost"))) |> join_on(q, keys, keys) |>
        pick("s_acctbal", "s_name", "n_name", "p_partkey", "p_mfgr", "s_address", "s_phone", "s_comment") |>
        order("s_acctbal", "n_name", "s_name", "p_partkey"; rev = [true, false, false, false]) |> top(100)
end

q3(t) = t.customer |> keep(c("c_mktsegment") == "BUILDING") |> join_on(t.orders, "c_custkey", "o_custkey") |>
    join_on(t.lineitem, "o_orderkey", "l_orderkey") |> keep(c("o_orderdate") < Date(1995, 3, 15)) |>
    keep(c("l_shipdate") > Date(1995, 3, 15)) |> add(revenue() |> alias("revenue")) |>
    by("o_orderkey", "o_orderdate", "o_shippriority") |> aggr(sum(c("revenue"))) |>
    pick(c("o_orderkey") |> alias("l_orderkey"), "revenue", "o_orderdate", "o_shippriority") |>
    order("revenue", "o_orderdate"; rev = [true, false]) |> top(10)

q4(t) = t.orders |> join_on(filter(t.lineitem, c("l_commitdate") < c("l_receiptdate")), "o_orderkey", "l_orderkey"; how = semijoin) |>
    keep(between("o_orderdate", Date(1993, 7, 1), Date(1993, 10, 1))) |> by("o_orderpriority") |>
    aggr(len() |> alias("order_count")) |> order("o_orderpriority")

q5(t) = t.region |> join_on(t.nation, "r_regionkey", "n_regionkey") |> join_on(t.customer, "n_nationkey", "c_nationkey") |>
    join_on(t.orders, "c_custkey", "o_custkey") |> join_on(t.lineitem, "o_orderkey", "l_orderkey") |>
    join_on(t.supplier, ["l_suppkey", "n_nationkey"], ["s_suppkey", "s_nationkey"]) |> keep(c("r_name") == "ASIA") |>
    keep(between("o_orderdate", Date(1994, 1, 1), Date(1995, 1, 1))) |> add(revenue() |> alias("revenue")) |>
    by("n_name") |> aggr(sum(c("revenue"))) |> order("revenue"; rev = true)

q6(t) = t.lineitem |> keep(between("l_shipdate", Date(1994, 1, 1), Date(1995, 1, 1))) |> keep(is_between(c("l_discount"), 0.05, 0.07)) |>
    keep(c("l_quantity") < 24) |> add(c("l_extendedprice") * c("l_discount") |> alias("revenue")) |> pick(sum(c("revenue")))

function q7(t)
    nations = filter(t.nation, is_in(c("n_name"), ["FRANCE", "GERMANY"]))
    pair(a, b) = (c("cust_nation") == a) & (c("supp_nation") == b)
    return t.customer |> join_on(nations, "c_nationkey", "n_nationkey") |> (df -> rename(df, ["n_name"], ["cust_nation"])) |>
        join_on(t.orders, "c_custkey", "o_custkey") |> join_on(t.lineitem, "o_orderkey", "l_orderkey") |>
        join_on(t.supplier, "l_suppkey", "s_suppkey") |> join_on(nations, "s_nationkey", "n_nationkey") |>
        (df -> rename(df, ["n_name"], ["supp_nation"])) |> keep(pair("FRANCE", "GERMANY") | pair("GERMANY", "FRANCE")) |>
        keep(is_between(c("l_shipdate"), Date(1995, 1, 1), Date(1996, 12, 31))) |>
        add(revenue() |> alias("volume"), Dt.year(c("l_shipdate")) |> alias("l_year")) |>
        by("supp_nation", "cust_nation", "l_year") |> aggr(sum(c("volume")) |> alias("revenue")) |>
        order("supp_nation", "cust_nation", "l_year")
end

function q8(t)
    n1 = select(t.nation, "n_nationkey", "n_regionkey")
    n2 = select(t.nation, "n_nationkey", "n_name")
    return t.part |> join_on(t.lineitem, "p_partkey", "l_partkey") |> join_on(t.supplier, "l_suppkey", "s_suppkey") |>
        join_on(t.orders, "l_orderkey", "o_orderkey") |> join_on(t.customer, "o_custkey", "c_custkey") |>
        join_on(n1, "c_nationkey", "n_nationkey") |> join_on(t.region, "n_regionkey", "r_regionkey") |>
        keep(c("r_name") == "AMERICA") |> join_on(n2, "s_nationkey", "n_nationkey") |>
        keep(is_between(c("o_orderdate"), Date(1995, 1, 1), Date(1996, 12, 31))) |> keep(c("p_type") == "ECONOMY ANODIZED STEEL") |>
        pick(Dt.year(c("o_orderdate")) |> alias("o_year"), revenue() |> alias("volume"), c("n_name") |> alias("nation")) |>
        add(when(c("nation") == "BRAZIL", c("volume"), 0) |> alias("_tmp")) |> by("o_year") |>
        aggr(round(sum(c("_tmp")) / sum(c("volume")), 2) |> alias("mkt_share")) |> order("o_year")
end

q9(t) = t.part |> join_on(t.partsupp, "p_partkey", "ps_partkey") |> join_on(t.supplier, "ps_suppkey", "s_suppkey") |>
    join_on(t.lineitem, ["p_partkey", "ps_suppkey"], ["l_partkey", "l_suppkey"]) |> join_on(t.orders, "l_orderkey", "o_orderkey") |>
    join_on(t.nation, "s_nationkey", "n_nationkey") |> keep(Strings.contains(c("p_name"), "green")) |>
    pick(
    c("n_name") |> alias("nation"), Dt.year(c("o_orderdate")) |> alias("o_year"),
    revenue() - c("ps_supplycost") * c("l_quantity") |> alias("amount"),
) |> by("nation", "o_year") |> aggr(round(sum(c("amount")), 2) |> alias("sum_profit")) |>
    order("nation", "o_year"; rev = [false, true])

q10(t) = t.customer |> join_on(t.orders, "c_custkey", "o_custkey") |> join_on(t.lineitem, "o_orderkey", "l_orderkey") |>
    join_on(t.nation, "c_nationkey", "n_nationkey") |> keep(between("o_orderdate", Date(1993, 10, 1), Date(1994, 1, 1))) |>
    keep(c("l_returnflag") == "R") |>
    by("c_custkey", "c_name", "c_acctbal", "c_phone", "n_name", "c_address", "c_comment") |>
    aggr(round(sum(revenue()), 2) |> alias("revenue")) |>
    pick("c_custkey", "c_name", "revenue", "c_acctbal", "n_name", "c_address", "c_phone", "c_comment") |>
    order("revenue"; rev = true) |> top(20)

function q11(t)
    stock = t.partsupp |> join_on(t.supplier, "ps_suppkey", "s_suppkey") |> join_on(t.nation, "s_nationkey", "n_nationkey") |>
        keep(c("n_name") == "GERMANY")
    value = round(sum(c("ps_supplycost") * c("ps_availqty")), 2)
    limit = select(stock, (value |> alias("tmp")) * (0.0001 / t.scale))
    return crossjoin(stock |> by("ps_partkey") |> aggr(value |> alias("value")), limit) |> keep(c("value") > c("tmp")) |>
        pick("ps_partkey", "value") |> order("value"; rev = true)
end

q12(t) = t.orders |> join_on(t.lineitem, "o_orderkey", "l_orderkey") |> keep(is_in(c("l_shipmode"), ["MAIL", "SHIP"])) |>
    keep(c("l_commitdate") < c("l_receiptdate")) |> keep(c("l_shipdate") < c("l_commitdate")) |>
    keep(between("l_receiptdate", Date(1994, 1, 1), Date(1995, 1, 1))) |>
    add(is_in(c("o_orderpriority"), ["1-URGENT", "2-HIGH"]) |> alias("line_count")) |> by("l_shipmode") |>
    aggr(sum(c("line_count")) |> alias("high_line_count"), sum(not(c("line_count"))) |> alias("low_line_count")) |> order("l_shipmode")

q13(t) = leftjoin(t.customer, filter(t.orders, not(Strings.contains(c("o_comment"), "special.*requests"))), "c_custkey", "o_custkey") |>
    by("c_custkey") |> aggr(count(c("o_orderkey")) |> alias("c_count")) |> by("c_count") |> aggr(len() |> alias("custdist")) |>
    order("custdist", "c_count"; rev = [true, true])

q14(t) = t.lineitem |> join_on(t.part, "l_partkey", "p_partkey") |> keep(between("l_shipdate", Date(1995, 9, 1), Date(1995, 10, 1))) |>
    pick(round(100.0 * sum(when(Strings.starts_with(c("p_type"), "PROMO"), revenue(), 0)) / sum(revenue()), 2) |> alias("promo_revenue"))

function q15(t)
    rev = t.lineitem |> keep(between("l_shipdate", Date(1996, 1, 1), Date(1996, 4, 1))) |> by("l_suppkey") |>
        aggr(sum(revenue()) |> alias("total_revenue")) |> pick(c("l_suppkey") |> alias("supplier_no"), "total_revenue")
    return t.supplier |> join_on(rev, "s_suppkey", "supplier_no") |> keep(c("total_revenue") == max(c("total_revenue"))) |>
        add(round(c("total_revenue"), 2)) |> pick("s_suppkey", "s_name", "s_address", "s_phone", "total_revenue") |> order("s_suppkey")
end

function q16(t)
    complaints = t.supplier |> keep(Strings.contains(c("s_comment"), ".*Customer.*Complaints.*")) |> pick("s_suppkey")
    return t.part |> join_on(t.partsupp, "p_partkey", "ps_partkey") |> keep(c("p_brand") != "Brand#45") |>
        keep(not(Strings.contains(c("p_type"), "MEDIUM POLISHED*"))) |> keep(is_in(c("p_size"), [49, 14, 23, 45, 19, 3, 36, 9])) |>
        join_on(complaints, "ps_suppkey", "s_suppkey"; how = antijoin) |> by("p_brand", "p_type", "p_size") |>
        aggr(n_unique(c("ps_suppkey")) |> alias("supplier_cnt")) |>
        order("supplier_cnt", "p_brand", "p_type", "p_size"; rev = [true, false, false, false])
end

function q17(t)
    q = t.part |> keep(c("p_brand") == "Brand#23") |> keep(c("p_container") == "MED BOX") |> join_on(t.lineitem, "p_partkey", "l_partkey")
    return q |> by("p_partkey") |> aggr(0.2 * mean(c("l_quantity")) |> alias("avg_quantity")) |>
        pick(c("p_partkey") |> alias("key"), "avg_quantity") |> join_on(q, "key", "p_partkey") |>
        keep(c("l_quantity") < c("avg_quantity")) |> pick(round(sum(c("l_extendedprice")) / 7.0, 2) |> alias("avg_yearly"))
end

function q18(t)
    large = t.lineitem |> by("l_orderkey") |> aggr(sum(c("l_quantity")) |> alias("sum_quantity")) |> keep(c("sum_quantity") > 300)
    return t.orders |> join_on(large, "o_orderkey", "l_orderkey"; how = semijoin) |> join_on(t.lineitem, "o_orderkey", "l_orderkey") |>
        join_on(t.customer, "o_custkey", "c_custkey") |> by("c_name", "o_custkey", "o_orderkey", "o_orderdate", "o_totalprice") |>
        aggr(sum(c("l_quantity")) |> alias("col6")) |>
        pick("c_name", c("o_custkey") |> alias("c_custkey"), "o_orderkey", c("o_orderdate") |> alias("o_orderdat"), "o_totalprice", "col6") |>
        order("o_totalprice", "o_orderdat"; rev = [true, false]) |> top(100)
end

function q19(t)
    match(brand, containers, quantity, size) = (c("p_brand") == brand) & is_in(c("p_container"), containers) &
        is_between(c("l_quantity"), quantity...) & is_between(c("p_size"), 1, size)
    return t.part |> join_on(t.lineitem, "p_partkey", "l_partkey") |> keep(is_in(c("l_shipmode"), ["AIR", "AIR REG"])) |>
        keep(c("l_shipinstruct") == "DELIVER IN PERSON") |> keep(
        match("Brand#12", ["SM CASE", "SM BOX", "SM PACK", "SM PKG"], (1, 11), 5) |
            match("Brand#23", ["MED BAG", "MED BOX", "MED PKG", "MED PACK"], (10, 20), 10) |
            match("Brand#34", ["LG CASE", "LG BOX", "LG PACK", "LG PKG"], (20, 30), 15)
    ) |> pick(round(sum(revenue()), 2) |> alias("revenue"))
end

function q20(t)
    shipped = t.lineitem |> keep(between("l_shipdate", Date(1994, 1, 1), Date(1995, 1, 1))) |> by("l_partkey", "l_suppkey") |>
        aggr(sum(c("l_quantity")) * 0.5 |> alias("sum_quantity"))
    canada = innerjoin(t.supplier, filter(t.nation, c("n_name") == "CANADA"), "s_nationkey", "n_nationkey")
    return t.part |> keep(Strings.starts_with(c("p_name"), "forest")) |> pick(unique(c("p_partkey"))) |>
        join_on(t.partsupp, "p_partkey", "ps_partkey") |>
        join_on(shipped, ["ps_suppkey", "p_partkey"], ["l_suppkey", "l_partkey"]) |> keep(c("ps_availqty") > c("sum_quantity")) |>
        pick(unique(c("ps_suppkey"))) |> join_on(canada, "ps_suppkey", "s_suppkey") |> pick("s_name", "s_address") |> order("s_name")
end

function q21(t)
    late = c("l_receiptdate") > c("l_commitdate")
    l1 = t.lineitem |> keep(late) |> join_on(t.supplier, "l_suppkey", "s_suppkey") |>
        join_on(filter(t.nation, c("n_name") == "SAUDI ARABIA"), "s_nationkey", "n_nationkey") |>
        join_on(filter(t.orders, c("o_orderstatus") == "F"), "l_orderkey", "o_orderkey"; how = semijoin)
    per_order = semijoin(t.lineitem, l1, "l_orderkey") |> by("l_orderkey") |>
        aggr(n_unique(c("l_suppkey")) |> alias("n_supp"), n_unique(filter(c("l_suppkey"), late)) |> alias("n_late_supp"))
    return innerjoin(l1, per_order, "l_orderkey") |> keep((c("n_supp") > 1) & (c("n_late_supp") == 1)) |> by("s_name") |>
        aggr(len() |> alias("numwait")) |> order("numwait", "s_name"; rev = [true, false]) |> top(100)
end

function q22(t)
    q = t.customer |> add(Strings.slice(c("c_phone"), lit(0), lit(2)) |> alias("cntrycode")) |>
        keep(Strings.contains(c("cntrycode"), "13|31|23|29|30|18|17")) |> pick("c_acctbal", "c_custkey", "cntrycode")
    average = q |> keep(c("c_acctbal") > 0.0) |> pick(mean(c("c_acctbal")) |> alias("avg_acctbal"))
    return crossjoin(antijoin(q, t.orders, "c_custkey", "o_custkey"), average) |> keep(c("c_acctbal") > c("avg_acctbal")) |>
        by("cntrycode") |> aggr(count(c("c_acctbal")) |> alias("numcust"), round(sum(c("c_acctbal")), 2) |> alias("totacctbal")) |>
        order("cntrycode")
end

const QUERIES = [q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14, q15, q16, q17, q18, q19, q20, q21, q22]
const TABLES = (:customer, :lineitem, :nation, :orders, :part, :partsupp, :region, :supplier)

# pdsh.jl <scale> [engine]
tables = (; (T => scan_parquet("tpch/$T.parquet") for T in TABLES)..., scale = parse(Float64, ARGS[1]))
engine = Symbol(get(ARGS, 2, "streaming"))
foreach(i -> bench("pdsh_q$i", QUERIES[i](tables); engine), eachindex(QUERIES))
