# `Polars.Meta` (`Expr.meta()` introspection namespace) -- see
# `plans/definitive_guide_gap_closure.md`'s Phase 3. Unlike `Lists`/`Strings`/`Dt`/`Structs`/
# `Selectors`, `Meta` is NOT exported from `Polars` (it would collide with `Base.Meta`, itself an
# *exported* Base submodule -- `using Polars` would otherwise ambiguous-error on the bare name).
# Always reached fully qualified, `Polars.Meta.output_name(...)` etc. -- `M` is a local alias for
# brevity, matching `Selectors.jl`'s own `S` alias convention.
const M = Polars.Meta

@testset "Meta.output_name: plain/aliased/arithmetic/error paths" begin
    @test M.output_name(col("x")) == "x"
    @test M.output_name(col("x") |> alias("y")) == "y"
    # arithmetic: output name follows the left/first root column
    @test M.output_name(col("x") + col("y")) == "x"

    # wildcard/selector-expanded expr has no single well-defined output name -- must error
    # cleanly (a PolarsError, not a crash), not silently pick one column.
    @test_throws PolarsError M.output_name(col("*"))
    @test_throws PolarsError M.output_name(Selectors.numeric())
end

@testset "Meta.is_column" begin
    @test M.is_column(col("x"))
    @test !M.is_column(col("x") |> alias("y"))
    @test !M.is_column(lit(1))
    @test !M.is_column(col("x") + col("y"))
end

@testset "Meta.is_literal: allow_aliasing both ways" begin
    @test M.is_literal(lit(1))
    @test !M.is_literal(col("x"))
    @test !M.is_literal(col("x") + col("y"))

    aliased_literal = lit(1) |> alias("y")
    @test !M.is_literal(aliased_literal) # allow_aliasing defaults to false
    @test !M.is_literal(aliased_literal; allow_aliasing = false)
    @test M.is_literal(aliased_literal; allow_aliasing = true)
end

@testset "Meta.has_multiple_outputs" begin
    @test M.has_multiple_outputs(Selectors.numeric())
    @test !M.has_multiple_outputs(col("x"))
    @test !M.has_multiple_outputs(col("x") + col("y"))
end

@testset "Meta.root_names: simple/binary/literal-only, empty-vs-non-empty" begin
    @test M.root_names(col("x")) == ["x"]
    @test M.root_names(col("x") + col("y")) == ["x", "y"]
    # A literal-only expr has no column reference at all -- an empty Vector{String}, not an
    # error. The Rust-side `_len`/`_get` pair handles this fine; the hazard is on the Julia side,
    # where a naive `0:(n - 1)` loop underflows for `n::Csize_t == 0` -- `Csize_t` is unsigned, so
    # `0 - 1` wraps around to a huge range instead of the intended empty one.
    names = M.root_names(lit(1))
    @test names == String[]
    @test names isa Vector{String}
end

@testset "Meta.undo_aliases: round trip" begin
    aliased = col("x") |> alias("y")
    @test M.output_name(aliased) == "y"
    unaliased = M.undo_aliases(aliased)
    @test M.output_name(unaliased) == "x"

    # multiple aliases in a row all get undone
    double_aliased = col("z") |> alias("a") |> alias("b")
    @test M.output_name(M.undo_aliases(double_aliased)) == "z"
end

@testset "Meta.tree_format / Meta.show_graph: smoke tests" begin
    expr = col("x") + col("y")

    tf = M.tree_format(expr)
    @test tf isa String
    @test !isempty(tf)

    sg = M.show_graph(expr)
    @test sg isa String
    @test !isempty(sg)
    # Graphviz output starts with a `graph { ... }` block (undirected -- upstream's own
    # `tree_fmt_dot` emits `graph`, not `digraph`); check for the marker rather than asserting an
    # exact string.
    @test occursin("graph", sg)
end

@testset "Meta on a deeply chained expr (.dt()/.str()/arithmetic mixed)" begin
    chained = (col("x") |> Dt.truncate("1d")) + (col("y") |> Strings.uppercase |> alias("_ignored"))

    # `alias("_ignored")` is nested inside the right-hand operand of `+`, not at the top of the
    # tree, so it must NOT affect the overall output name/root names -- confirms no choking (and
    # no silent misattribution) on a non-trivial tree.
    @test M.output_name(chained) == "x"
    @test sort(M.root_names(chained)) == ["x", "y"]
    @test !M.has_multiple_outputs(chained)
    @test !M.is_column(chained)
    @test !M.is_literal(chained)

    tf = M.tree_format(chained)
    @test tf isa String
    @test !isempty(tf)
end

# py-polars: operations/namespaces/test_meta.py::test_root_and_output_names
@testset "Meta.output_name/root_names of filter, over, slice and len" begin
    for (expr, roots) in [
            (col("foo") * col("bar"), ["foo", "bar"]),
            (filter(col("foo"), col("bar") == 13), ["foo", "bar"]),
            (over(Polars.sum(col("foo")), "groups"), ["foo", "groups"]),
            (Polars.slice(Polars.sum(col("foo")), len() - 10, col("bar")), ["foo", "bar"]),
        ]
        @test M.output_name(expr) == "foo"
        @test M.root_names(expr) == roots
    end
    @test M.output_name(len()) == "len"
    @test_throws PolarsError M.output_name(suffix(Selectors.as_expr(Selectors.all()), "_"))
end

# Meta has no `eq`; the rendered trees stand for the expressions.
# py-polars: operations/namespaces/test_meta.py::test_undo_aliases
@testset "Meta.undo_aliases: after keep_name, suffix and a window" begin
    same(a, b) = M.tree_format(a) == M.tree_format(b)
    @test !same(col("foo"), col("bar"))
    @test same(M.undo_aliases(alias(col("foo"), "bar")), col("foo"))
    expr = over(Polars.sum(col("foo")), "bar")
    @test same(M.undo_aliases(keep_name(expr)), expr)
    @test same(M.undo_aliases(expr), expr)
    @test same(M.undo_aliases(suffix(expr, "ham")), expr)
end

# py-polars: operations/namespaces/test_meta.py::test_meta_has_multiple_outputs, ::test_is_column,
# ::test_meta_is_regex_projection
@testset "Meta.has_multiple_outputs/is_column of several columns and regexes" begin
    @test M.has_multiple_outputs(suffix(col("a", "b"), "_foo"))
    @test M.is_column(col("foo"))
    @test !M.is_column(alias(col("foo"), "bar"))
    @test !M.is_column(col("foo") * col("bar"))
    @test M.has_multiple_outputs(suffix(col("^.*\$"), "_foo"))
    # no trailing `$`, so a plain column name
    @test !M.has_multiple_outputs(col("^.*"))
    @test M.is_column(col("^.*"))
end

# py-polars: operations/namespaces/test_meta.py::test_is_literal
@testset "Meta.is_literal: each kind of value" begin
    function flags(value)
        aliased = alias(lit(value), "foo")
        return (M.is_literal(lit(value)), M.is_literal(aliased), M.is_literal(aliased; allow_aliasing = true))
    end
    for value in Any[
            missing, 1234, 567.89, Inf, ["x", "y", "z"], [missing, missing], [[10, 20], [30, 40]],
            "this is the way",
        ]
        @test flags(value) == (true, false, true)
    end
    # temporal literals are casts of integers here (docs/src/limitations.md)
    for value in (Date(2024, 1, 1), DateTime(2024, 1, 1, 12), Time(10, 30, 45))
        @test flags(value) == (false, false, false)
    end
    # a Duration literal is built the same way, which the limitations don't mention: py-polars says true
    @test_broken flags(Hour(-24)) == (true, false, true)
end

# py-polars: operations/namespaces/test_meta.py::test_literal_output_name,
# ::test_struct_field_output_name_24003, ::test_selector_by_name_single, ::test_selector_by_name_multiple
@testset "Meta.output_name of literals, struct fields and by_name" begin
    @test M.output_name(lit(1)) == "literal"
    series = DataFrame((; abc = [1, 2, 3]))[:abc]
    @test M.output_name(lit(series)) == "abc"
    # a Julia vector has no name, unlike py-polars' unnamed Series whose output name is ""
    @test M.output_name(lit([1, 2, 3])) == "literal"
    @test M.output_name(Structs.field_by_name(col("ball"), "radius")) == "radius"
    @test M.output_name(Selectors.by_name("foo")) == "foo"
    @test_throws PolarsError M.output_name(Selectors.by_name("foo", "bar"))
end

# py-polars: operations/namespaces/test_meta.py::test_meta_tree_format, ::test_meta_show_graph
@testset "Meta.tree_format: the nodes of upstream's trees" begin
    nodes(expr) = [String(m[1]) for m in eachmatch(r"│ ([a-z][^│╭╰]*?) │", M.tree_format(expr))]
    product = Polars.sum(col("foo") * col("bar"))
    # Julia integers are typed literals, so upstream's `lit(dyn int: 2)` is `lit(2)` here
    @test nodes(over(product, "ham", "ham2") / 2) ==
        ["binary: /", "lit(2)", "window", "col(ham2)", "col(ham)", "sum", "binary: *", "col(bar)", "col(foo)"]
    @test nodes(over(product, col("ham")) / 2) ==
        ["binary: /", "lit(2)", "window", "col(ham)", "sum", "binary: *", "col(bar)", "col(foo)"]
    @test nodes((col("a") + col("b"))^2 + int_range(0, 3)) == [
        "binary: +", "function: int_range", "function: pow", "lit(3)", "lit(0)", "lit(2)", "binary: +",
        "col(b)", "col(a)",
    ]
    @test !isempty(M.show_graph(over(product, col("ham")) / 2))
end
