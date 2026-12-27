# `Polars.Selectors` (py-polars' `cs.*` / `polars.selectors`) -- see
# `plans/definitive_guide_gap_closure.md`'s Phase 2. `S` is a local alias for brevity, matching
# how `Lists`/`Strings`/`Structs` are used unqualified elsewhere via their top-level export --
# `Selectors` itself is exported, so `Selectors.numeric()` also works directly; `S` just saves
# typing in this file.
using TimeZones

const S = Selectors

@testset "Selectors.by_name: strict vs non-strict, empty" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [7, 8, 9]))

    @test sort(names(select(df, S.by_name("a", "c")))) == ["a", "c"]
    @test names(select(df, S.by_name("b"))) == ["b"]

    # strict (default): a missing name raises
    @test_throws PolarsError select(df, S.by_name("a", "nonexistent"))
    @test_throws PolarsError select(df, S.by_name("a", "nonexistent"; strict = true))

    # non-strict: a missing name is silently skipped
    @test names(select(df, S.by_name("a", "nonexistent"; strict = false))) == ["a"]

    # zero names is a legitimate selector matching zero columns, not an error
    @test size(select(df, S.by_name())) == (0, 0)

    # `by_name` preserves the ORDER given, not the frame's own column order (the `sort(...)` above
    # would silently pass either way -- this pins the order down explicitly, matching upstream's
    # own `require_all=True`/`False` producing the same order either way -- py-polars
    # test_by_name_order_19384)
    @test names(select(df, S.by_name("c", "a"))) == ["c", "a"]
end

@testset "exclude: inverse of by_name, always non-strict (API gap audit quick-win batch; py-polars test_exprs.py::test_exclude / test_expansion.py::test_exclude_selection)" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [7, 8, 9]))

    @test sort(names(select(df, exclude("a")))) == ["b", "c"]
    @test sort(names(select(df, exclude("a", "c")))) == ["b"]

    # unlike `by_name`, a name absent from the frame is silently ignored, not an error
    @test sort(names(select(df, exclude("nonexistent")))) == ["a", "b", "c"]
    @test sort(names(select(df, exclude("a", "nonexistent")))) == ["b", "c"]

    # excluding every column is a legitimate selector matching zero columns (same (0, 0) shape as
    # `S.by_name()`'s own zero-match case above)
    @test size(select(df, exclude("a", "b", "c"))) == (0, 0)

    # excluding nothing is the identity
    @test sort(names(select(df, exclude()))) == ["a", "b", "c"]

    # equivalent to the documented `Selectors.all() - Selectors.by_name(...; strict=false)` composition
    @test sort(names(select(df, exclude("a")))) == sort(names(select(df, S.all() - S.by_name("a"; strict = false))))
end

@testset "exclude: dtype-based form (py-polars test_exprs.py::test_exclude dtype parametrizations)" begin
    # upstream's own fixture: {a: Int64, b: Int64, c: String}, parametrized over both name- and
    # dtype-based `exclude`/`Expr.exclude` input -- ported here as the equivalent top-level calls
    dfdt = DataFrame((; a = Int64[1], b = Int64[2], c = ["x"]))

    @test names(select(dfdt, exclude(Int64))) == ["c"]
    @test sort(names(select(dfdt, exclude(String, Float32)))) == ["a", "b"]

    # a dtype with zero matching columns is a legitimate selector matching every column, not an error
    @test sort(names(select(dfdt, exclude(Float64)))) == ["a", "b", "c"]

    # mixing a name and a dtype in one call is a MethodError here (a TypeError upstream) --
    # documented on the docstring as the deliberate divergence
    @test_throws MethodError exclude("a", Int64)
end

@testset "Selectors.by_index: 1-based, negative, cross-checked against nth" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [7, 8, 9]))

    for i in (1, 2, 3, -1, -2, -3)
        @test names(select(df, S.by_index(i))) == names(select(df, nth(i)))
    end
    # there is no column 0 in 1-based indexing; it used to silently select the *last* column
    @test_throws ArgumentError nth(0)
    @test_throws ArgumentError S.by_index(0)
    @test_throws ArgumentError S.by_index(1, 0; strict = false)

    @test names(select(df, S.by_index(1, 3))) == ["a", "c"]
    # `ByIndex` (like `ByName`) returns columns in call order, not schema order -- verified live,
    # not assumed (it would be an easy, wrong guess that these come back schema-sorted instead).
    @test names(select(df, S.by_index(3, 1))) == ["c", "a"]
    @test names(select(df, S.by_index(-1, 1))) == ["c", "a"]

    # strict (default): an out-of-range index raises
    @test_throws PolarsError select(df, S.by_index(99))

    # non-strict: an out-of-range index is silently skipped
    @test names(select(df, S.by_index(99; strict = false))) == String[]

    # zero indices is a legitimate selector matching zero columns, not an error
    @test size(select(df, S.by_index())) == (0, 0)
end

@testset "Selectors.matches/starts_with/ends_with/contains: regex-special and non-ASCII names" begin
    # Column names containing regex metacharacters that would change meaning if not escaped
    # (`.` as wildcard, `^`/`$` as anchors, `(`/`)`/`[`/`]` as groups/classes, `+` as quantifier).
    backslash_name = "e" * "\\" * "f" # unambiguous single-backslash literal, not a string escape
    df = DataFrame(
        (;
            Symbol("a.b") => [1, 2],
            Symbol("aXb") => [3, 4], # would spuriously match "a." if "." were treated as a wildcard
            Symbol("x+y") => [5, 6],
            Symbol("q(1)") => [7, 8],
            Symbol("z[0]") => [9, 10],
            Symbol("a^b") => [11, 12],
            Symbol("c\$d") => [13, 14],
            Symbol(backslash_name) => [17, 18],
            plain = [15, 16],
        )
    )

    @test names(select(df, S.starts_with("a."))) == ["a.b"] # not ["a.b", "aXb"] -- "." is literal
    @test names(select(df, S.contains("+"))) == ["x+y"]
    @test names(select(df, S.contains("("))) == ["q(1)"]
    @test names(select(df, S.contains("["))) == ["z[0]"]
    @test names(select(df, S.contains("^"))) == ["a^b"]
    @test names(select(df, S.contains("\$"))) == ["c\$d"]
    @test names(select(df, S.contains("\\"))) == [backslash_name]
    @test names(select(df, S.ends_with(")"))) == ["q(1)"]
    @test names(select(df, S.ends_with("]"))) == ["z[0]"]

    # `matches` takes a real regex, unlike the other three
    @test names(select(df, S.matches("^[a-z]\\.[a-z]\$"))) == ["a.b"]
    @test sort(names(select(df, S.matches("^[a-z]\\(")))) == ["q(1)"]

    # multiple prefixes/suffixes/substrings behave as a union (match any)
    @test sort(names(select(df, S.starts_with("a.", "x+")))) == ["a.b", "x+y"]
    @test sort(names(select(df, S.ends_with(")", "]")))) == ["q(1)", "z[0]"]

    # at least one pattern is required
    @test_throws ArgumentError S.starts_with()
    @test_throws ArgumentError S.ends_with()
    @test_throws ArgumentError S.contains()

    # non-ASCII column names (this repo's string-marshaling history -- CLAUDE.md's `ncodeunits`
    # note -- makes this an important case to exercise, not a nice-to-have)
    dfu = DataFrame(
        (;
            Symbol("café") => [1, 2],
            Symbol("日本語") => [3, 4],
            plain = [5, 6],
        )
    )
    @test names(select(dfu, S.starts_with("café"))) == ["café"]
    @test names(select(dfu, S.contains("本"))) == ["日本語"]
    @test names(select(dfu, S.ends_with("語"))) == ["日本語"]
    @test names(select(dfu, S.by_name("café"))) == ["café"]
    @test names(select(dfu, S.matches("^日"))) == ["日本語"]

    # empty-match selector: a well-formed pattern that matches no column is 0 columns, not an error
    @test size(select(dfu, S.starts_with("zzz_nonexistent_prefix_xyz"))) == (0, 0)
    @test size(select(dfu, S.matches("^zzz_nonexistent_zzz\$"))) == (0, 0)
end

@testset "Selectors dtype families" begin
    df = DataFrame(
        (;
            i64 = Int64[1, 2],
            u32 = UInt32[1, 2],
            f64 = Float64[1.0, 2.0],
            s = ["a", "b"],
            b = [true, false],
            bin = [UInt8[1, 2], UInt8[3]],
            dt_ = [Date(2024, 1, 1), Date(2024, 1, 2)],
            tm = [Time(1, 2, 3), Time(2, 3, 4)],
            datetime_ = [DateTime(2024, 1, 1), DateTime(2024, 1, 2)],
        )
    )
    df = with_columns(lazy(df), col("i64") |> cast(Dates.Nanosecond) |> alias("dur")) |> collect

    @test sort(names(select(df, S.numeric()))) == ["f64", "i64", "u32"]
    @test sort(names(select(df, S.integer()))) == ["i64", "u32"]
    @test names(select(df, S.unsigned_integer())) == ["u32"]
    @test names(select(df, S.signed_integer())) == ["i64"]
    @test names(select(df, S.float())) == ["f64"]
    @test names(select(df, S.string())) == ["s"]
    @test names(select(df, S.boolean())) == ["b"]
    @test names(select(df, S.binary())) == ["bin"]
    @test names(select(df, S.date())) == ["dt_"]
    @test names(select(df, S.time())) == ["tm"]
    @test names(select(df, S.datetime())) == ["datetime_"]
    @test names(select(df, S.duration())) == ["dur"]
    @test sort(names(select(df, S.temporal()))) == ["datetime_", "dt_", "dur", "tm"]

    # Categorical
    dfc = DataFrame((; c = ["x", "y", "x"], n = [1, 2, 3]))
    dfc = select(dfc, cast_categorical(col("c")) |> alias("c"), col("n"))
    @test names(select(dfc, S.categorical())) == ["c"]

    # Decimal
    dfd = DataFrame((; x = [1, 2, 3]))
    dfd = select(dfd, cast_decimal(col("x"), 10, 2) |> alias("d"), col("x"))
    @test names(select(dfd, S.decimal())) == ["d"]
    @test names(select(dfd, S.numeric())) == ["d", "x"] # Decimal counts as numeric upstream too

    # Struct/List/nested
    dfs = DataFrame((; st = [(a = 1, b = "x"), (a = 2, b = "y")], n = [1, 2]))
    @test names(select(dfs, S.struct_())) == ["st"]
    @test names(select(dfs, S.nested())) == ["st"]

    dfl = DataFrame((; l = [[1, 2], [3]], n = [1, 2]))
    @test names(select(dfl, S.list())) == ["l"]
    @test names(select(dfl, S.nested())) == ["l"]

    # Array (fixed-size list): a genuine positive assertion, not just "doesn't throw" -- the
    # feature's own upstream matcher silently compiles to an unconditional `false` when
    # `dtype-array` is off, so a selector that merely fails to error could still be matching zero
    # columns. Uniform-width lists so `Lists.to_array` succeeds (it requires every row to already
    # be exactly `width` long).
    dfa = DataFrame((; a = [[1, 2], [3, 4]], n = [1, 2]))
    dfa = select(dfa, Lists.to_array(col("a"), 2) |> alias("a"), col("n"))
    @test names(select(dfa, S.array())) == ["a"]
    @test names(select(dfa, S.nested())) == ["a"]
    # and that it's not accidentally matching everything -- `list()` must not also see the Array
    # column. A zero-column selection collapses to (0, 0), not (2, 0) -- same convention already
    # established above by `S.by_name()`'s own zero-match case.
    @test size(select(dfa, S.list())) == (0, 0)
end

@testset "Selectors.by_dtype: explicit dtypes and the parametrized-dtype error path" begin
    df = DataFrame((; i = Int64[1, 2], f = Float64[1.0, 2.0], s = ["a", "b"]))

    @test sort(names(select(df, S.by_dtype(Int64, Float64)))) == ["f", "i"]
    @test names(select(df, S.by_dtype(Int64))) == ["i"]
    @test size(select(df, S.by_dtype())) == (0, 0)

    # Datetime/Duration/Decimal/List/Struct need parameters a plain dtype code can't carry --
    # `to_dtype` rejects them, surfacing a real `PolarsError`, not a bug (see `by_dtype`'s
    # docstring and `polars_value_type_t::to_dtype` on the Rust side).
    @test_throws PolarsError S.by_dtype(DateTime)
    @test_throws PolarsError S.by_dtype(DateTime, Int64)
    @test_throws PolarsError S.by_dtype(Dates.Nanosecond)
end

@testset "Selectors combinators: |, &, -, xor" begin
    df = DataFrame((; a = Int64[1, 2], b = Float64[3.0, 4.0], x = ["p", "q"], y = [true, false]))

    @test sort(names(select(df, S.numeric() | S.boolean()))) == ["a", "b", "y"]
    @test names(select(df, S.numeric() & S.starts_with("a"))) == ["a"]
    @test sort(names(select(df, S.all() - S.numeric()))) == ["x", "y"]
    @test sort(names(select(df, xor(S.numeric(), S.starts_with("a"))))) == ["b"]

    # nested/chained combinators
    @test sort(names(select(df, (S.numeric() | S.string()) & (S.all() - S.by_name("b"))))) ==
        ["a", "x"]

    # `all()` is the identity for `-`'s complement and matches everything on its own
    @test sort(names(select(df, S.all()))) == ["a", "b", "x", "y"]
end

@testset "Selector composes with with_columns/sort, and mixing Selector/Expr is a MethodError" begin
    df = DataFrame((; a = Int64[3, 1, 2], b = Float64[30.0, 10.0, 20.0], x = ["p", "q", "r"]))

    # inside with_columns (a Selector flows through `_as_expr` exactly like a column-name string)
    r = with_columns(lazy(df), S.numeric()) |> collect
    @test sort(names(r)) == ["a", "b", "x"]

    # inside sort
    r2 = sort(df, S.numeric())
    @test collect(r2[:a]) == [1, 2, 3]

    # `Selector` composes with `select` too (a boolean-dtype selector picks out which *column* is
    # returned, not which *rows* -- that's `filter`'s job, exercised separately right below)
    dfb = DataFrame((; a = [1, 2, 3], flag = [true, false, true]))
    only_flag = select(dfb, S.boolean())
    @test names(only_flag) == ["flag"]

    # inside filter: `_as_expr` composes a `Selector` there too, so a boolean-dtype selector can be
    # passed directly as the row predicate (regression test for the `filter` docs' claim that it
    # supports `Selector` like `select`/`with_columns`/`sort` do)
    r3 = filter(dfb, S.boolean())
    @test collect(r3[:a]) == [1, 3]
    @test collect(r3[:flag]) == [true, true]

    # regression: filter still works normally with a plain Expr/String/Symbol predicate (all three
    # go through the same `_as_expr` coercion the `Selector` case above just started using)
    @test collect(filter(dfb, col(:a) .> 1)[:a]) == [2, 3]
    @test collect(filter(dfb, "flag")[:a]) == [1, 3]
    @test collect(filter(dfb, :flag)[:a]) == [1, 3]

    # Mixing a plain Expr with a Selector via |/&/-/xor is a decided, deliberate `MethodError` in
    # both operand orders -- not a silent (and possibly wrong) promotion of `col("x")` to a
    # selector. Verified live, not assumed: this exercises the actual dispatch, not just a read
    # of the source.
    @test_throws MethodError S.numeric() | col("x")
    @test_throws MethodError col("x") | S.numeric()
    @test_throws MethodError S.numeric() & col("x")
    @test_throws MethodError col("x") & S.numeric()
    @test_throws MethodError S.numeric() - col("x")
    @test_throws MethodError col("x") - S.numeric()
    @test_throws MethodError xor(S.numeric(), col("x"))
    @test_throws MethodError xor(col("x"), S.numeric())
end

@testset "Selectors: Enum/Object have no public constructor" begin
    # First-cut scope: the Rust primitive supports a strict superset of `DataTypeSelector` kinds
    # (including Enum/Object), neither of which is meant to be reachable as a public
    # `Selectors.*` constructor.

    # No binding of either name exists in the `Selectors` module at all -- a plain `isdefined`
    # check is real proof here, not just "not exported", genuinely absent.
    @test !isdefined(Selectors, :enum_)
    @test !isdefined(Selectors, :object)

    @test hasmethod(Selectors.by_dtype, Tuple{}) # sanity: by_dtype() itself IS a valid call
end

@testset "Selectors.empty: identity for |, annihilator for &, not exported (collides with Base.empty)" begin
    df = DataFrame((; a = Int64[1, 2], b = Float64[3.0, 4.0], x = ["p", "q"]))

    # Not exported -- `empty` collides with `Base.empty`, so only qualified `Selectors.empty()`
    # resolves to the selector constructor; a bare `empty()` still resolves to `Base.empty`.
    @test_throws MethodError empty()

    @test size(select(df, S.empty())) == (0, 0)

    # identity element for `|`
    @test sort(names(select(df, S.empty() | S.numeric()))) == ["a", "b"]
    @test sort(names(select(df, S.numeric() | S.empty()))) == ["a", "b"]

    # annihilator for `&`
    @test size(select(df, S.empty() & S.numeric())) == (0, 0)
    @test size(select(df, S.numeric() & S.empty())) == (0, 0)

    # `-` and `xor` against empty() are no-ops on the non-empty side
    @test sort(names(select(df, S.numeric() - S.empty()))) == ["a", "b"]
    @test sort(names(select(df, xor(S.numeric(), S.empty())))) == ["a", "b"]
end

@testset "Selectors.by_index accepts any Integer width" begin
    # The varargs form collects to a concrete `Vector{Int}` (rather than a `Vector{Integer}`,
    # whose abstract element type boxes every index), so it still has to accept a narrower
    # `Integer` on the way in.
    df = DataFrame((; a = [1], b = [2], c = [3]))

    @test names(select(df, S.by_index(Int32(1), Int32(3)))) == ["a", "c"]
    @test names(select(df, S.by_index(Int8(2)))) == ["b"]
    @test names(select(df, S.by_index(UInt16(1)))) == ["a"]
    @test names(select(df, S.by_index(Int32(-1)))) == ["c"]

    # the vector form keeps working for any Integer element type
    @test names(select(df, S.by_index(Int32[1, 2]))) == ["a", "b"]
end

@testset "Selectors.as_expr: compute with the selected columns" begin
    df = DataFrame((; i = [1, 2], f = [0.5, 1.5], s = ["a", "b"]))
    r = select(df, S.as_expr(S.numeric()) * 2)
    @test names(r) == ["i", "f"]
    @test collect(r[:i]) == [2, 4]
    @test collect(r[:f]) == [1.0, 3.0]
    @test names(select(df, cast(S.as_expr(S.numeric() - S.integer()), String))) == ["f"]
end

@testset "~selector and !selector are the complement" begin
    df = DataFrame((; a = [1], b = ["x"], c = [1.5]))
    for f in (~, !)
        @test names(select(df, f(Selectors.numeric()))) == ["b"]
        @test names(select(df, f(f(Selectors.numeric())))) == ["a", "c"]
        @test names(select(df, f(Selectors.string() | Selectors.by_name("a")))) == ["c"]
        @test f(Selectors.numeric()) isa Polars.Selector
        @test isempty(names(select(df, f(Selectors.all()))))
    end
end

# The fixture of py-polars' test_selectors.py: one column per dtype and no rows.
function selector_schema_df()
    types = [
        "abc" => UInt16, "bbb" => UInt32, "cde" => Float64, "def" => Float32, "eee" => Bool,
        "fgg" => Bool, "ghi" => Dates.Time, "JJK" => Date,
    ]
    nul(T) = cast(lit(missing), T)
    df = select(
        DataFrame((; x = Int64[])),
        [alias(nul(T), n) for (n, T) in types]...,
        alias(nul(Dates.Microsecond), "Lmn"),
        alias(cast_datetime(lit(missing); time_unit = :ms), "opp"),
        alias(nul(String), "qqR"),
    )
    return filter(df, lit(false))
end

selector_names(df, selector) = names(select(df, selector))

# py-polars: operations/test_selectors.py::test_selector_all, ::test_selector_first_last, ::test_selector_float,
# ::test_selector_integer, ::test_selector_numeric, ::test_selector_temporal, ::test_selector_matches,
# ::test_selector_miscellaneous, ::test_selector_expand
@testset "Selectors on a frame of every dtype" begin
    df = selector_schema_df()
    all_names = names(df)
    without(cols...) = filter(n -> !(n in cols), all_names)

    @test collect_schema(lazy(select(df, S.all()))) == collect_schema(lazy(df))
    @test selector_names(df, ~S.all()) == String[]
    @test collect_schema(lazy(select(df, ~(~S.all())))) == collect_schema(lazy(df))
    @test selector_names(df, S.all() & S.by_name("abc")) == ["abc"]
    @test eltype(select(df, S.all() & S.by_name("abc"))[:abc]) == UInt16

    # py-polars' cs.first()/cs.last() are by_index(1)/by_index(-1) here
    @test selector_names(df, S.by_index(1)) == ["abc"]
    @test selector_names(df, S.by_index(-1)) == ["qqR"]
    @test selector_names(df, ~S.by_index(1)) == without("abc")
    @test selector_names(df, ~S.by_index(-1)) == without("qqR")

    @test selector_names(df, S.float()) == ["cde", "def"]
    @test selector_names(df, ~S.float()) == without("cde", "def")
    @test selector_names(df, S.integer()) == ["abc", "bbb"]
    @test selector_names(df, ~S.integer()) == without("abc", "bbb")
    @test selector_names(df, S.numeric()) == ["abc", "bbb", "cde", "def"]
    @test selector_names(df, S.numeric() - S.by_dtype(UInt16)) == ["bbb", "cde", "def"]
    @test selector_names(df, ~S.numeric()) == without("abc", "bbb", "cde", "def")

    r = select(df, S.temporal())
    @test names(r) == ["ghi", "JJK", "Lmn", "opp"]
    @test eltype(r[:ghi]) == Dates.Time && eltype(r[:JJK]) == Date
    @test selector_names(df, ~S.temporal()) == without("ghi", "JJK", "Lmn", "opp")
    @test selector_names(df, S.time()) == ["ghi"]
    @test selector_names(df, S.date() | S.time()) == ["ghi", "JJK"]

    @test selector_names(df, S.matches("^(?i)[E-N]{3}\$")) == ["eee", "fgg", "ghi", "JJK", "Lmn"]
    @test selector_names(df, ~S.matches("^(?i)[E-N]{3}\$")) == ["abc", "bbb", "cde", "def", "opp", "qqR"]

    @test selector_names(df, S.string()) == ["qqR"]
    @test selector_names(df, S.categorical()) == String[]
    misc = DataFrame((; abc = ["x"], mno = [UInt8[1]], xyz = ["y"]))
    misc = with_columns(misc, cast_categorical(col("xyz")))
    @test selector_names(misc, S.binary()) == ["mno"]
    @test selector_names(misc, ~S.binary()) == ["abc", "xyz"]
    @test selector_names(misc, S.categorical()) == ["xyz"]
    @test selector_names(misc, ~S.categorical()) == ["abc", "mno"]

    # py-polars' expand_selector is `names(select(frame, selector))`
    ex = DataFrame((; id = Int64[], desc = String[], count = UInt32[], value = Float64[]))
    @test selector_names(ex, S.numeric() - S.unsigned_integer()) == ["id", "value"]
    @test selector_names(ex, exclude("id", "count")) == ["desc", "value"]
    @test selector_names(ex, S.numeric() - S.by_name("id")) == ["count", "value"]
end

# py-polars: operations/test_selectors.py::test_selector_alpha, ::test_selector_digit
@testset "Selectors.matches with the regexes of cs.alpha/cs.alphanumeric/cs.digit" begin
    df = DataFrame(NamedTuple(Symbol(n) => [1] for n in ["Hello 123", "こんにちは (^_^)", "مرحبا", "你好!", "World"]))
    alpha = S.matches("^\\p{Alphabetic}+\$")
    @test selector_names(df, alpha) == ["مرحبا", "World"]
    @test selector_names(df, S.matches("^[a-zA-Z]+\$")) == ["World"]
    @test selector_names(df, ~alpha) == ["Hello 123", "こんにちは (^_^)", "你好!"]
    @test selector_names(df, ~S.matches("^[ \\p{Alphabetic}]+\$")) == ["Hello 123", "こんにちは (^_^)", "你好!"]
    @test selector_names(df, S.matches("^[a-zA-Z0-9]+\$")) == ["World"]
    @test selector_names(df, ~S.matches("^[\\p{Alphabetic}\\d]+\$")) == ["Hello 123", "こんにちは (^_^)", "你好!"]
    @test selector_names(df, ~S.matches("^[ a-zA-Z0-9]+\$")) == ["こんにちは (^_^)", "مرحبا", "你好!"]
    @test selector_names(df, S.matches("^[ \\p{Alphabetic}\\d]+\$")) == ["Hello 123", "مرحبا", "World"]
    @test selector_names(df, ~S.matches("^[ \\p{Alphabetic}\\d]+\$")) == ["こんにちは (^_^)", "你好!"]

    d = DataFrame(NamedTuple(Symbol(n) => Int[] for n in ["Portfolio", "Year", "2000", "2010", "2020", "✌️"]))
    @test selector_names(d, S.matches("^\\d+\$")) == ["2000", "2010", "2020"]
    @test selector_names(d, ~S.matches("^\\d+\$")) == ["Portfolio", "Year", "✌️"]
    d = DataFrame((; Symbol("১৯৯৯") => [1999], Symbol("২০৭৭") => [2077], Symbol("3000") => [3000]))
    @test selector_names(d, S.matches("^\\d+\$")) == ["১৯৯৯", "২০৭৭", "3000"]
    @test selector_names(d, S.matches("^[0-9]+\$")) == ["3000"]
    @test selector_names(d, S.matches("^\\d+\$") - S.matches("^[0-9]+\$")) == ["১৯৯৯", "২০৭৭"]
end

# py-polars: operations/test_selectors.py::test_selector_by_dtype, ::test_selector_python_dtypes,
# ::test_selector_by_index, ::test_selector_by_name, ::test_selector_contains, ::test_selector_ends_with,
# ::test_selector_startswith
@testset "Selectors by dtype, index and name on a frame of every dtype" begin
    df = selector_schema_df()

    r = select(df, S.boolean() | S.by_dtype(UInt16))
    @test names(r) == ["abc", "eee", "fgg"]
    @test eltype.([r[:abc], r[:eee], r[:fgg]]) == [UInt16, Bool, Bool]
    ints = (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
    @test selector_names(df, ~(S.by_dtype(ints...) | S.temporal())) == ["cde", "def", "eee", "fgg", "qqR"]
    @test selector_names(df, S.by_dtype(Float32, UInt32, Date)) == ["bbb", "def", "JJK"]
    # py-polars' `int`/`float`/`datetime`/`timedelta` stand for every width and unit
    @test selector_names(df, S.integer() | S.float()) == ["abc", "bbb", "cde", "def"]
    @test selector_names(df, S.boolean() | S.datetime() | S.duration()) == ["eee", "fgg", "Lmn", "opp"]
    dfx = select(
        DataFrame((; x = Int64[])),
        alias(cast_decimal(col("x"), 24, 0), "idx"), alias(cast_datetime(col("x"); time_unit = :ms), "dt1"),
        alias(cast_datetime(col("x"); time_zone = "Asia/Tokyo"), "dt2"),
    )
    @test selector_names(dfx, S.decimal()) == ["idx"]
    @test selector_names(dfx, S.datetime()) == ["dt1", "dt2"]
    @test selector_names(df, S.by_dtype()) == String[]
    @test_throws ErrorException S.by_dtype(999)

    py = DataFrame((; int = [1, 2, 3], float = [1.0, 2.0, 3.0], bool = [true, false, true], str = ["x", "y", "z"]))
    for (T, name) in [(Int64, "int"), (Float64, "float"), (Bool, "bool"), (String, "str")]
        @test selector_names(py, S.by_dtype(T)) == [name]
    end

    @test selector_names(df, S.by_index(1)) == ["abc"]
    @test selector_names(df, nth(1)) == ["abc"]
    @test names(select(df, nth(1), nth(2), nth(3))) == ["abc", "bbb", "cde"]
    @test selector_names(df, S.by_index(1, 2, 3)) == ["abc", "bbb", "cde"]
    @test selector_names(df, S.by_index(-1)) == ["qqR"]
    @test selector_names(df, S.by_index(-3, -2, -1)) == ["Lmn", "opp", "qqR"]
    @test selector_names(df, S.by_index(collect(1:3))) == ["abc", "bbb", "cde"]
    @test selector_names(df, S.by_index([1; -3:-1])) == ["abc", "Lmn", "opp", "qqR"]
    @test selector_names(df, ~S.by_index(collect(1:2:length(names(df))))) == ["bbb", "def", "fgg", "JJK", "opp"]
    @test_throws PolarsError select(df, S.by_index(1000))
    @test_throws MethodError S.by_index("one")
    @test_throws MethodError S.by_index(["two", "three"])

    @test selector_names(df, S.by_name("abc", "cde")) == ["abc", "cde"]
    @test selector_names(df, S.by_name("abc") | S.by_name("cde")) == ["abc", "cde"]
    @test selector_names(df, ~S.by_name("abc", "cde", "ghi", "Lmn", "opp", "eee")) == ["bbb", "def", "fgg", "JJK", "qqR"]
    @test selector_names(df, S.by_name()) == String[]
    @test selector_names(df, S.by_name(String[])) == String[]
    @test selector_names(df, S.by_name("???", "fgg", "!!!"; strict = false)) == ["fgg"]
    for missing_column in ("missing", "???")
        @test selector_names(df, S.by_name(missing_column; strict = false)) == String[]
    end
    @test selector_names(df, S.by_name("abc", "cde") & S.by_name("ghi")) == String[]
    @test selector_names(df, S.by_name("abc", "cde") & S.by_name("cde")) == ["cde"]
    @test selector_names(df, S.by_name("cde") & S.by_name("cde", "abc")) == ["cde"]
    @test selector_names(df, S.by_name("abc", "cde", "def", "eee") & S.by_name("cde", "eee", "fgg")) == ["cde", "eee"]
    rx = DataFrame((; Symbol("*") => [1], :xxx => [2], Symbol("^x+\$") => [3]))
    @test selector_names(rx, S.by_name("*")) == ["*"]
    @test selector_names(rx, S.by_name("^x+\$")) == ["^x+\$"]
    @test_throws PolarsError select(df, S.by_name("xxx", "fgg", "!!!"))
    @test_throws PolarsError select(df, S.by_name("stroopwafel"))
    @test_throws MethodError S.by_name(999)

    @test selector_names(df, S.contains("b")) == ["abc", "bbb"]
    @test selector_names(df, S.contains("e", "g")) == ["cde", "def", "eee", "fgg", "ghi"]
    @test selector_names(df, ~S.contains("b", "e", "g")) == ["JJK", "Lmn", "opp", "qqR"]
    @test selector_names(df, S.contains("ee", "x")) == ["eee"]
    @test_throws MethodError S.contains(999)

    @test selector_names(df, S.ends_with("e")) == ["cde", "eee"]
    @test selector_names(df, S.ends_with("ee")) == ["eee"]
    @test selector_names(df, S.ends_with("e", "g", "i", "n", "p")) == ["cde", "eee", "fgg", "ghi", "Lmn", "opp"]
    @test selector_names(df, ~S.ends_with("b", "e", "g", "i", "n", "p")) == ["abc", "def", "JJK", "qqR"]
    @test_throws MethodError S.ends_with(999)

    @test selector_names(df, S.starts_with("a")) == ["abc"]
    @test selector_names(df, S.starts_with("ee")) == ["eee"]
    @test selector_names(df, S.starts_with("d", "e", "f", "g", "h", "i", "j")) == ["def", "eee", "fgg", "ghi"]
    @test selector_names(df, ~S.starts_with("d", "e", "f", "g", "h", "i", "j")) ==
        ["abc", "bbb", "cde", "JJK", "Lmn", "opp", "qqR"]
    @test_throws MethodError S.starts_with(999)
end

# py-polars: operations/test_selectors.py::test_selector_datetime, ::test_selector_duration,
# ::test_datetime_selectors_23767, ::test_select_decimal, ::test_selector_drop
@testset "Selectors.datetime/duration/decimal, and drop with a selector" begin
    df = selector_schema_df()
    r = select(df, S.datetime())
    @test names(r) == ["opp"]
    @test eltype(r[:opp]) == DateTime
    @test selector_names(df, ~S.datetime()) == filter(!=("opp"), names(df))
    @test selector_names(df, S.duration()) == ["Lmn"]

    z = DataFrame((; z = [DateTime(2001, 1, 1)]))
    dts = select(
        z,
        alias(Dt.replace_time_zone(cast_datetime(col("z"); time_unit = :ns), "Asia/Tokyo"), "d1"),
        alias(Dt.replace_time_zone(cast_datetime(col("z"); time_unit = :ns), "UTC"), "d2"),
        alias(Dt.replace_time_zone(cast_datetime(col("z"); time_unit = :us), "UTC"), "d3"),
        alias(cast_datetime(col("z"); time_unit = :us), "d4"),
        alias(cast_datetime(col("z"); time_unit = :ms), "d5"),
    )
    @test selector_names(dts, S.datetime()) == ["d1", "d2", "d3", "d4", "d5"]
    @test selector_names(dts, ~S.datetime()) == String[]

    dur = select(
        z, [alias(cast_duration(lit(1); time_unit = u), "d$i") for (i, u) in enumerate((:ns, :us, :ms))]...
    )
    @test selector_names(dur, S.duration()) == ["d1", "d2", "d3"]

    @test selector_names(df, S.decimal()) == String[]
    dec = select(
        z, alias(lit(1.0), "zz0"), alias(cast_decimal(lit(1), 38, 5), "zz1"),
        alias(cast_decimal(lit(0), 10, 10), "zz2"),
    )
    @test selector_names(dec, S.numeric()) == ["zz0", "zz1", "zz2"]
    @test selector_names(dec, S.decimal()) == ["zz1", "zz2"]
    @test selector_names(dec, ~S.decimal()) == ["zz0"]

    # `drop` takes names, so the selector is expanded first
    @test names(drop(df, selector_names(df, S.numeric() | S.temporal()))) == ["eee", "fgg", "qqR"]
    right = DataFrame((; foo = ["x"], foo_right = Int8[1]))
    r = drop(right, selector_names(right, S.ends_with("_right")))
    @test names(r) == ["foo"] && collect(r[:foo]) == ["x"]
end

# py-polars: operations/test_selectors.py::test_selector_temporal_13665
@testset "temporal selectors keep the values of timezone-aware columns" begin
    df = DataFrame((; utc = [DateTime(1950, 7, 5), DateTime(2099, 12, 31)]))
    df = with_columns(df, Dt.replace_time_zone(col("utc"), "UTC"))
    df = with_columns(
        df, Dt.replace_time_zone(col("utc"), nothing),
        alias(Dt.convert_time_zone(col("utc"), "Asia/Tokyo"), "tokyo"),
        alias(Dt.convert_time_zone(col("utc"), "Pacific/Honolulu"), "hawaii"),
    )
    tz(dt, zone) = ZonedDateTime(dt, TimeZone(zone))
    for selector in (S.datetime(), S.temporal())
        r = select(df, selector)
        @test names(r) == ["utc", "tokyo", "hawaii"]
        @test collect(r[:utc]) == [DateTime(1950, 7, 5), DateTime(2099, 12, 31)]
        @test collect(r[:tokyo]) == tz.([DateTime(1950, 7, 5, 10), DateTime(2099, 12, 31, 9)], "Asia/Tokyo")
        @test collect(r[:hawaii]) == tz.([DateTime(1950, 7, 4, 14), DateTime(2099, 12, 30, 14)], "Pacific/Honolulu")
    end
end

# py-polars: operations/test_selectors.py::test_selector_expansion, ::test_selector_sets,
# ::test_selector_or, ::test_selector_result_order, ::test_by_name_order_19384, ::test_pickle_selector_11425,
# ::test_is_selector
@testset "selector set operations" begin
    ex = DataFrame(NamedTuple(Symbol(c) => Int[] for c in "abcde"))
    s = S.all() - S.by_name("a", "b")
    @test selector_names(ex, s) == ["c", "d", "e"]
    s = S.matches("^a|b\$") | S.by_name("d", "e")
    @test selector_names(ex, s) == ["a", "b", "d", "e"]
    s = s - S.by_name("d")
    @test selector_names(ex, s) == ["a", "b", "e"]
    @test selector_names(ex, s | S.by_name("a")) == ["a", "b", "e"]
    @test selector_names(ex, S.by_name("a", "b", "c") & S.by_name("b", "c", "d")) == ["b", "c"]

    df = selector_schema_df()
    r = select(df, S.temporal() | S.string() | S.starts_with("e"))
    @test names(r) == ["eee", "ghi", "JJK", "Lmn", "opp", "qqR"]
    @test eltype.([r[:eee], r[:ghi], r[:JJK], r[:qqR]]) == [Bool, Dates.Time, Date, String]
    @test selector_names(df, S.temporal() & S.matches("opp|JJK")) == ["JJK", "opp"]
    @test selector_names(df, S.temporal() - S.matches("opp|JJK")) == ["ghi", "Lmn"]
    @test selector_names(df, ~(~S.temporal() | S.matches("opp|JJK"))) == ["ghi", "Lmn"]
    @test selector_names(df, ~S.by_dtype(Dates.Time) - S.duration()) ==
        ["abc", "bbb", "cde", "def", "eee", "fgg", "JJK", "opp", "qqR"]
    for selector in (S.matches("e|g") ⊻ S.numeric(), S.contains("b", "g") ⊻ S.by_name("eee"))
        @test selector_names(df, selector) == ["abc", "bbb", "eee", "fgg", "ghi"]
    end

    # a selector minus a column is arithmetic in py-polars; here that needs `as_expr`, and
    # mixing the two without it is a MethodError (documented on `Selector`)
    frame = DataFrame((; colx = [0, 1, 2], coly = [3, 4, 5], colz = [6, 7, 8]))
    r = select(frame, S.as_expr(S.matches("[yz]\$")) - col("colx"))
    @test collect(r[:coly]) == [3, 3, 3] && collect(r[:colz]) == [6, 6, 6]
    @test_throws MethodError col("colx") - S.matches("[yz]\$")

    orred = with_row_index(DataFrame((; int = [1, 2, 3], float = [1.0, 2.0, 3.0], str = ["x", "y", "z"])), "idx")
    r = select(orred, S.by_name("idx") | ~S.numeric())
    @test names(r) == ["idx", "str"]
    @test eltype(r[:idx]) == UInt32
    @test collect(r[:idx]) == [0, 1, 2] && collect(r[:str]) == ["x", "y", "z"]

    # schema order, whatever the order of the operands
    for selector in (
            S.string() | S.numeric(), S.numeric() | S.string(), ~(~S.numeric() & ~S.string()),
            ~(~S.string() & ~S.numeric()),
            (S.signed_integer() ⊻ S.contains("b", "e", "q")) - S.starts_with("e"),
        )
        @test selector_names(df, selector) == ["abc", "bbb", "cde", "def", "qqR"]
    end

    ab = DataFrame((; a = [1, 1, 4, 4], b = [4, 3, 2, 1]))
    for strict in (true, false)
        r = select(ab, S.by_name("b", "a"; strict))
        @test names(r) == ["b", "a"]
        @test collect(r[:b]) == [4, 3, 2, 1] && collect(r[:a]) == [1, 1, 4, 4]
    end
    @test selector_names(ab, S.by_name("a") | S.by_name("b")) == ["a", "b"]

    @test S.numeric() isa Polars.Selector
    @test (S.by_dtype(UInt32) | S.by_name("xyz")) isa Polars.Selector
    @test !(col("xyz") isa Polars.Selector)
    @test_throws MethodError suffix(S.numeric(), ":num")
    @test_throws MethodError S.date() + col("time")
end

# py-polars: operations/test_selectors.py::test_selector_dispatch_default_operator, ::test_expand_more_than_one_22567,
# ::test_selectors_radd_21978, ::test_arithmetic_expansion_21174, ::test_selector_arith_dtypes_12850,
# ::test_multiple_regexes_8282, ::test_regex_expansion_exclude_10002, ::test_regex_expansion_group_by_9947,
# ::test_matches_selector_22816, ::test_exclude_when_then_21352
@testset "selectors in arithmetic and other expressions" begin
    a = DataFrame((; a = [1, 1], b = [2, 2], abc = [3, 3]))
    r = select(a, S.as_expr(S.numeric() & ~S.by_name("abc")) + 1)
    @test names(r) == ["a", "b"]
    @test collect(r[:a]) == [2, 2] && collect(r[:b]) == [3, 3]

    one = DataFrame((; x = [1], y = [2]))
    @test Polars.item(select(one, S.as_expr(S.by_name("x")) + S.as_expr(S.by_name("y")))) == 3

    sales = DataFrame((; sales = ["94.71 billion", "134.19 billion", "76.66 billion"]))
    usd = ["94.71 billion USD", "134.19 billion USD", "76.66 billion USD"]
    for expr in (S.as_expr(S.by_name("sales")) + " USD", col("sales") + " USD")
        got = select(sales, expr)
        @test names(got) == ["sales"] && collect(got[:sales]) == usd
    end
    # with the string on the left the column is named after it
    for expr in ("\$" + S.as_expr(S.by_name("sales")), "\$" + col("sales"))
        got = select(sales, expr)
        @test names(got) == ["literal"]
        @test collect(got[:literal]) == ["\$94.71 billion", "\$134.19 billion", "\$76.66 billion"]
    end

    x = DataFrame((; x = [1], y = [2], z = ["tree"]))
    r = select(x, cast(S.as_expr(S.by_dtype(Int64)), String) + S.as_expr(S.string()))
    @test names(r) == ["x", "y"]
    @test collect(r[:x]) == ["1tree"] && collect(r[:y]) == ["2tree"]

    ab = DataFrame((; a = [2.0], b = [1]))
    f = S.as_expr(S.float())
    @test Polars.item(select(ab, f - S.as_expr(S.integer()))) == 1.0
    @test Polars.item(select(ab, f + S.as_expr(S.integer()))) == 3.0
    @test Polars.item(select(ab, f - S.as_expr(S.by_index(-1)))) == 1.0
    @test Polars.item(select(ab, f - S.as_expr(S.by_name("b")))) == 1.0

    m = DataFrame((; Symbol("a-col") => [1, 2, 3], Symbol("b-col") => [3, 5, 2]))
    r = with_columns(
        m, alias(col("^a-\\w*\$") - col("b-col"), "diff1"), alias(col("^a-\\w*\$") - col("^b-\\w*\$"), "diff2")
    )
    @test names(r) == ["a-col", "b-col", "diff1", "diff2"]
    @test collect(r[:diff1]) == collect(r[:diff2]) == [-2, -3, 1]

    c = DataFrame((; col_1 = [1, 2, 3], col_2 = [2, 4, 3]))
    rx = S.matches("^col_.*\$")
    r = select(c, S.as_expr(rx - S.by_name("col_2")) * 10, S.as_expr(rx - S.by_name("col_1")) / 10)
    @test names(r) == ["col_1", "col_2"]
    @test collect(r[:col_1]) == [10, 20, 30]
    @test collect(r[:col_2]) ≈ [0.2, 0.4, 0.3]

    g = DataFrame((; g = [3], abc = [1], abcd = [3]))
    @test names(collect(agg(group_by(lazy(g), "g"), col("^ab.*\$")))) == ["g", "abc", "abcd"]

    h = DataFrame((; ham = [1, 2, 3], hamburger = [11, 22, 33], foo = [3, 2, 1], bar = ["a", "b", "c"]))
    @test selector_names(h, col("^ham.*\$")) == ["ham", "hamburger"]
    @test selector_names(h, S.matches(".*burger")) == ["hamburger"]

    ex = DataFrame((; A = [1], B = [2]))
    @test selector_names(ex, exclude("B")) == ["A"]
    r = select(ex, when(lit(true), S.as_expr(S.all()), S.as_expr(exclude("B"))))
    @test names(r) == ["A", "B"]
    @test collect(r[:A]) == [1] && collect(r[:B]) == [2]
end

# py-polars: operations/test_selectors.py::test_selector_expr_dispatch
@testset "when/then/otherwise over a selector" begin
    df = DataFrame((; colx = [Inf, -1.0, NaN, 25.0], coly = Float32[1, -Inf, 10, NaN]))
    f = S.as_expr(S.float())
    for expr in (when(is_finite(f), f, lit(0.0f0)), when(!is_finite(f), lit(0.0f0), f))
        r = with_columns(df, keep_name(expr))
        @test collect(r[:colx]) == [0.0, -1.0, 0.0, 25.0]
        @test collect(r[:coly]) == [1.0, 0.0, 10.0, 0.0]
        @test eltype(r[:colx]) == Float64 && eltype(r[:coly]) == Float32
    end
    # A plain `0.0` is a Float64 literal here, so the Float32 column is widened. py-polars' `0.0` takes
    # the type of the column it is combined with, and `coly` stays Float32.
    r = with_columns(df, keep_name(when(is_finite(f), f, 0.0)))
    @test collect(r[:coly]) == [1.0, 0.0, 10.0, 0.0]
    @test_broken eltype(r[:coly]) == Float32
end

# py-polars: operations/test_selectors.py::test_list_selector, ::test_array_selector, ::test_struct_selector,
# ::test_select_list_with_dtype_22200, ::test_select_struct_with_dtype_11067, ::test_list_eval_selector_23667,
# ::test_selector_list_of_lists_18499, ::test_multiline_colname_matches
@testset "nested selectors, and names with newlines" begin
    df = DataFrame((; a = Int32[1], b = [Int32[1]], c = [UInt32[1]], e = [["x"]], f = [(; x = Int32(1))]))
    df = with_columns(df, alias(Lists.to_array(implode(col("a")), 1), "d"))
    @test selector_names(df, S.list()) == ["b", "c", "e"]
    @test selector_names(df, S.array()) == ["d"]
    @test selector_names(df, S.struct_()) == ["f"]

    lists = DataFrame((; a = [[1, 2], [3, 4]]))
    @test selector_names(lists, S.list()) == ["a"]
    structs = DataFrame((; struct_series = [(a = [1], b = [2], c = [3]), (a = [4], b = [5], c = [6])]))
    @test selector_names(structs, S.struct_()) == ["struct_series"]

    r = select(DataFrame((; x = [[1, 2], [3]])), Lists.apply(S.as_expr(S.all()), element()))
    @test names(r) == ["x"]
    @test collect(r[:x]) == [[1, 2], [3]]

    u = DataFrame((; foo = [1, 2, 3, 1], bar = fill("a", 4), ham = fill("b", 4)))
    @test_throws MethodError unique(lazy(u); subset = [["bar", "ham"]])

    colname = "Abc \nmisc\n xyz"
    ml = DataFrame(NamedTuple{(Symbol(colname),)}(([0],)))
    r = select(
        ml, alias(S.as_expr(S.starts_with("Abc")), "starts_with"),
        alias(S.as_expr(S.ends_with("xyz")), "ends_with"), alias(S.as_expr(S.contains("Abc")), "contains"),
    )
    @test names(r) == ["starts_with", "ends_with", "contains"]
end
