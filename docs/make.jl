using Documenter
using DocumenterVitepress
using Polars

makedocs(;
    sitename = "Polars.jl",
    format = DocumenterVitepress.MarkdownVitepress(
        repo = "https://github.com/ymiftah/Polars.jl",
        devbranch = "main",
    ),
    modules = [Polars],
    checkdocs = :exports,
    linkcheck = false,
    # `:missing_docs` alone stays non-fatal: `checkdocs = :exports` currently reports ~200
    # exported symbols whose docstring isn't pulled into any reference page's `@docs`/`@autodocs`
    # block (a pre-existing reference-page curation gap) -- every other Documenter error category
    # (broken cross-refs, doctests, footnotes, ...) fails the build.
    warnonly = [:missing_docs],
    pages = [
        "Home" => "index.md",
        "User Guide" => [
            "Getting started" => "user-guide/getting-started.md",
            "Concepts" => [
                "Data types and structures" => "user-guide/concepts/data-types-and-structures.md",
                "Expressions and contexts" => "user-guide/concepts/expressions-and-contexts.md",
                "Lazy API" => "user-guide/concepts/lazy-api.md",
            ],
            "Expressions" => [
                "Basic operations" => "user-guide/expressions/basic-operations.md",
                "Aggregation" => "user-guide/expressions/aggregation.md",
                "Window functions" => "user-guide/expressions/window-functions.md",
                "Strings, lists, and structs" => "user-guide/expressions/strings-lists-structs.md",
            ],
            "Transformations" => [
                "Joins and concatenation" => "user-guide/transformations/joins-and-concatenation.md",
                "Time series" => "user-guide/transformations/time-series.md",
            ],
            "IO" => "user-guide/io.md",
            "Coming from Python" => "user-guide/coming-from-python.md",
            "Differences from Python" => "user-guide/differences-from-python.md",
            "Coming from DataFrames.jl" => "user-guide/coming-from-dataframes.md",
        ],
        "Reference" => [
            "reference/index.md",
            "reference/dataframe.md",
            "reference/lazyframe.md",
            "reference/series.md",
            "reference/expressions.md",
            "reference/functions.md",
            "reference/selectors.md",
            "reference/udfs.md",
            "reference/expr-list.md",
            "reference/expr-array.md",
            "reference/expr-categorical.md",
            "reference/expr-string.md",
            "reference/expr-datetime.md",
            "reference/expr-struct.md",
            "reference/expr-map.md",
            "reference/expr-binary.md",
            "reference/expr-meta.md",
            "reference/io.md",
            "reference/datatypes.md",
            "reference/metadata.md",
            "reference/exceptions.md",
        ],
        "Limitations" => "limitations.md",
        "Developer" => "developer.md",
    ],
)

DocumenterVitepress.deploydocs(;
    repo = "github.com/ymiftah/Polars.jl",
    devbranch = "main",
    push_preview = false,
)
