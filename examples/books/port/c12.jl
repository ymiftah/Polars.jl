# Polars cookbook, chapter 12: Testing and Debugging
using Test
using Polars: Selectors as cs

ran("c12-01", Polars.version())
lf = scan_csv("../data/pokemon.csv")
ran("c12-02")
add_ranks(q) = with_columns(
    q,
    rank(col("Attack"); method = :dense) |> alias("Atk Rank"),
    rank(col("Defense"); method = :dense) |> alias("Def Rank"),
    rank(col("Speed"); method = :dense) |> alias("Spe Rank")
)
q = sort(select(add_ranks(lf), "Name", "Total", "Attack", "Defense", "Speed", col("^.*Rank\$")), col("Total"))
check("c12-03", collect(head(q)))
# the book's regex is '^*Rank$'
try
    collect(head(select(add_ranks(lf), col("^*Rank\$")), 2)) |> names |> println
catch e
    println("c12-03 regex ^*Rank\$: ", first(sprint(showerror, e), 200))
end
bad(q) = sort(select(q, "Name", "Total", "Attack", "Deffense", "Speed", col("^.*Rank\$")), col("Total"))
fails(() -> collect(head(bad(add_ranks(lf)))), "c12-04")
try
    collect(head(bad(add_ranks(lf))))
catch e
    println("c12-04 message:\n", first(sprint(showerror, e), 900))
end
check("c12-05", collect(head(sort(add_ranks(lf), col("Total")))))
fails(() -> head(bad(add_ranks(collect(lf)))), "c12-06")

keep_cols(q) = select(q, "Name", "Total", "Attack", "Defense", "Speed", col("^.*Rank\$"))
check("c12-07", lf |> add_ranks |> keep_cols |> q -> sort(q, col("Total")) |> head |> collect)

keep_grass_or_fire(q) = filter(q, is_in(col("Type 1"), ["Grass", "Fire"]) | is_in(col("Type 2"), ["Grass", "Fire"]))
ran("c12-08")
p = lf |> add_ranks |> keep_grass_or_fire |> keep_cols
gap("c12-09", "LazyFrame.show_graph (dot graph of the query plan)"; workaround = "explain(lf) (text)")
ran("c12-09", explain(p))
gap("c12-10", "LazyFrame.show_graph(optimized = false)"; workaround = "explain(lf; optimized = false)")
ran("c12-10", explain(p; optimized = false))
println(explain(p))
ran("c12-11")
println(explain(p; optimized = false))
ran("c12-12")
p2 = lf |> keep_grass_or_fire |> keep_cols |> add_ranks
gap("c12-13", "LazyFrame.show_graph"; workaround = "explain")
ran("c12-13", explain(p2))
gap("c12-14", "explain(streaming = true): the streaming plan; also no profile()"; workaround = "explain(lf) shows the in-memory plan; collect(lf; engine = :streaming) runs it")
ran("c12-14", (explain(p2), collect(p2; engine = :streaming)))
try
    println(explain(p2; streaming = true))
catch e
    println("c12-14 explain(streaming=true): ", first(sprint(showerror, e), 150))
end

skip("c12-15", "third party", "cuallee")
df = collect(lf)
check("c12-16", head(df))
for i in 17:21
    skip("c12-$i", "third party", "cuallee data quality checks")
end

# The pytest demo (not a cell): the same tests with Test and Polars.jl
d = read_csv("../data/pokemon.csv") |> keep_grass_or_fire
d = add_ranks(select(d, "Name", "Type 1", "Type 2", "Total", "Attack", "Defense", "Speed"))
expected = read_csv("../data/pytest_expected_output.csv")
@testset "pytest demo" begin
    @test sort(names(d)) == sort(["Name", "Type 1", "Type 2", "Total", "Attack", "Defense", "Speed", "Atk Rank", "Def Rank", "Spe Rank"])
    @test size(keep_grass_or_fire(d), 1) == size(d, 1)
    @test Polars.item(select(select(d, all_horizontal(is_between(col("^.*Rank\$"), 1, size(d, 1)))), all(col("*")))) === true
    @test all(Polars.item(select(d, null_count(col(c)))) == 0 for c in ["Atk Rank", "Def Rank", "Spe Rank"])
    println("schemas: ", collect_schema(lazy(d)).types[end], " vs ", collect_schema(lazy(expected)).types[end])
    println("d == expected: ", d == expected, "  isequal: ", isequal(d, expected))
    @test isequal(d, expected)
end
# what a failing comparison says, and whether dtypes and tolerance are looked at
a = DataFrame((; x = [1.0, 2.0])); b = DataFrame((; x = [1.0, 2.0 + 1.0e-12])); c = DataFrame((; x = [1, 2]))
println("isequal float dtypes: ", isequal(a, c), "; ==: ", a == c, "; tiny difference isequal: ", isequal(a, b), "; isapprox: ", hasmethod(isapprox, Tuple{DataFrame, DataFrame}))
println("renamed column isequal: ", isequal(a, DataFrame((; y = [1.0, 2.0]))))
