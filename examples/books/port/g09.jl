# Guide, chapter 9: Combining Expressions

ran("g09-01", Polars.version())
fruit = read_csv("data/fruit.csv")
check("g09-02", filter(fruit, col("is_round") & (col("weight") > 1000)))
check(
    "g09-03", with_columns(
        DataFrame((; i = [6.0, 0, 2, 2.5], j = [7.0, 1, 2, 3])),
        (col("i") * col("j")) |> alias("*"), Polars.mul(col("i"), col("j")) |> alias("Expr.mul()")
    )
)
check("g09-04", select(fruit, col("name"), col("weight") / 1000))
d = DataFrame((; i = [0.0, 2, 2, -2, -2], j = [1, 2, 3, 4, -5]))
i, j = col("i"), col("j")
check(
    "g09-05", with_columns(
        d, (i + j) |> alias("i + j"), (i - j) |> alias("i - j"), (i * j) |> alias("i * j"), (i / j) |> alias("i / j"),
        fld(i, j) |> alias("i // j"), (i^j) |> alias("i ** j"), mod(j, 2) |> alias("j % 2"), dot(i, j) |> alias("i ⋅ j")
    )
)
gap("g09-05", "pl.Config display settings (float_precision, numeric alignment)")
gap("g09-06", "pl.Config display settings")
check("g09-07", select(DataFrame((;)), lit("a") > lit("b")))
check("g09-08", filter(select(fruit, col("name"), col("weight")), col("weight") >= 1000))
x = 4
value("g09-09", 3 < x < 5, true)
fails("g09-10") do
    select(DataFrame((;)), lit(3) < lit(x) < lit(5))
end
value("g09-11", Polars.item(select(DataFrame((;)), (lit(3) < lit(x)) & (lit(x) < lit(5)))), true)
value("g09-12", Polars.item(select(DataFrame((;)), is_between(lit(x), 3, 5))), true)
check(
    "g09-13", with_columns(
        DataFrame((; a = [-273.15, 0, 42, 100], b = [1.4142, 2.7183, 42, 3.1415])),
        (col("a") == col("b")) |> alias("a == b"), (col("a") <= col("b")) |> alias("a <= b"), (col("*") > 0) |> suffix(" > 0"),
        (abs(col("b") - sqrt(lit(2))) < 1.0e-3) |> alias("b ≈ √2"), ((1 < col("b")) & (col("b") < 3)) |> alias("1 < b < 3")
    )
)
r = select(
    DataFrame((;)),
    (lit(true) > 0) |> alias("bool_num"),
    (Polars.time(23, 58) > Polars.time(0, 0)) |> alias("time_time"),
    (datetime(1969, 7, 21; hour = 2, minute = 56) < date(1976, 7, 20)) |> alias("datetime_date"),
    (lit("5") < cast(lit(3), String)) |> alias("str_num"),
    (Dt.time(datetime(1999, 1, 1)) != Polars.time(0, 0)) |> alias("datetime_time")
)
check("g09-14", transpose(r; keep_names_as = "comparison", new_col_names = ["allowed"]))
x = 7
p, q = lit(3) < lit(x), lit(x) < lit(5)
value("g09-15", Polars.item(select(DataFrame((;)), p & q)), false)
p, q = col("p"), col("q")
check(
    "g09-16", with_columns(
        DataFrame((; p = [true, true, false, false], q = [true, false, true, false])),
        (p & q) |> alias("p & q"), (p | q) |> alias("p | q"), ~p |> alias("~p"), xor(p, q) |> alias("p ^ q"),
        ~(p & q) |> alias("p ↑ q"), ~(p | q) |> alias("p ↓ q")
    )
)
value("g09-17", Polars.item(select(DataFrame((;)), lit(10) | lit(34))), 42)
x, y = col("x"), col("y")
bits = with_columns(
    DataFrame((; x = UInt8[1, 1, 0, 0, 7, 10], y = UInt8[1, 0, 1, 0, 2, 34])),
    (x & y) |> alias("x & y"), (x | y) |> alias("x | y"), ~x |> alias("~x"), xor(x, y) |> alias("x ^ y")
)
check("g09-18", bits)
check("g09-19", select(bits, map_elements(v -> string(v; base = 2, pad = 8), col("*"); return_type = String)))
scientists = DataFrame(
    (;
        first_name = ["George", "Grace", "John", "Kurt", "Ada"],
        last_name = ["Boole", "Hopper", "Tukey", "Gödel", "Lovelace"],
        country = ["England", "United States", "United States", "Austria-Hungary", "England"],
    )
)
check("g09-20", scientists)
check("g09-21", select(scientists, concat_list(col("^*_name\$")) |> alias("concat_list"), as_struct(col("*")) |> alias("struct")))
check(
    "g09-22", select(
        scientists, concat_str(col("*"); separator = " ") |> alias("concat_str"),
        format("{}, {} from {}", "last_name", "first_name", "country") |> alias("format")
    )
)
prefs = DataFrame(
    (;
        id = [1, 7, 42, 101, 999], has_pet = [true, false, true, false, true], likes_travel = [false, false, false, false, true],
        likes_movies = [true, false, true, false, true], likes_books = [false, false, true, true, true],
    )
)
others = Selectors.as_expr(exclude("id"))
prefs = with_columns(prefs, all_horizontal(others) |> alias("all"), any_horizontal(others) |> alias("any"))
check("g09-23", prefs)
check("g09-24", select(prefs, sum_horizontal(col("*")) |> alias("sum"), max_horizontal(col("*")) |> alias("max"), min_horizontal(col("*")) |> alias("min")))
likes = col("^likes_.*\$")
check(
    "g09-25", select(
        prefs, col("id"),
        when(all_horizontal(likes) => lit("Likes everything"), any_horizontal(likes) => lit("Likes something"); otherwise = lit("Likes nothing")) |> alias("likes_what")
    )
)
orders = DataFrame((; order_amount = [500, 750, 1200, 800, 1100], status = ["Approved", "Processing", "Processing", "Declined", "Processing"]))
check("g09-26", with_columns(orders, when(col("order_amount") > 1000, lit("Flagged"), missing) |> alias("status")))
check("g09-27", with_columns(orders, when(col("order_amount") > 1000, lit("Flagged"), col("status")) |> alias("status")))
