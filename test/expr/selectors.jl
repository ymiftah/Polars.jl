# `Polars.Selectors` (py-polars' `cs.*` / `polars.selectors`). `S` is a local alias for brevity, matching
# how `Lists`/`Strings`/`Structs` are used unqualified elsewhere via their top-level export --
# `Selectors` itself is exported, so `Selectors.numeric()` also works directly; `S` just saves
# typing in this file.
const S = Selectors

@testset "Selectors.by_name: strict vs non-strict, empty" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [7, 8, 9]))

    @test sort(names(select(df, S.by_name("a", "c")))) == ["a", "c"]
    @test names(select(df, S.by_name("b"))) == ["b"]

    # strict (default): a missing name raises
    @test_throws PolarsError select(df, S.by_name("a", "nonexistent"))
    @test_throws PolarsError select(df, S.by_name(["a", "nonexistent"]))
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

@testset "exclude: inverse of by_name, always non-strict (py-polars test_exprs.py::test_exclude / test_expansion.py::test_exclude_selection)" begin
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
end

@testset "exclude: dtype-based form (py-polars test_exprs.py::test_exclude dtype parametrizations)" begin
    # upstream's own fixture: {a: Int64, b: Int64, c: String}, parametrized over both name- and
    # dtype-based `exclude`/`Expr.exclude` input -- ported here as the equivalent top-level calls
    dfdt = DataFrame((; a = Int64[1], b = Int64[2], c = ["x"]))

    @test names(select(dfdt, exclude(Int64))) == ["c"]
    @test sort(names(select(dfdt, exclude(String, Float32)))) == ["a", "b"]

    # a dtype with zero matching columns is a legitimate selector matching every column, not an error
    @test sort(names(select(dfdt, exclude(Float64)))) == ["a", "b", "c"]

    # a name and a dtype in one call, which is a TypeError upstream
    @test names(select(dfdt, exclude("a", String))) == ["b"]
end

@testset "Selectors.by_index: from 0, negative, cross-checked against nth" begin
    df = DataFrame((; a = [1, 2, 3], b = [4, 5, 6], c = [7, 8, 9]))

    for (i, name) in (0 => "a", 1 => "b", 2 => "c", -1 => "c", -3 => "a")
        @test names(select(df, S.by_index(i))) == names(select(df, nth(i))) == [name]
    end

    @test names(select(df, S.by_index(0, 2))) == ["a", "c"]
    # `ByIndex` (like `ByName`) returns columns in call order, not schema order -- verified live,
    # not assumed (it would be an easy, wrong guess that these come back schema-sorted instead).
    @test names(select(df, S.by_index(2, 0))) == ["c", "a"]
    @test names(select(df, S.by_index(-1, 0))) == ["c", "a"]

    # strict (default): an out-of-range index raises
    @test_throws PolarsError select(df, S.by_index(3))
    @test_throws PolarsError select(df, nth(3))
    @test_throws PolarsError select(df, S.by_index([99]))

    # non-strict: an out-of-range index is silently skipped
    @test names(select(df, S.by_index(3; strict = false))) == String[]

    # zero indices is a legitimate selector matching zero columns, not an error
    @test size(select(df, S.by_index())) == (0, 0)
end

@testset "Selectors.matches/starts_with/ends_with/contains: regex-special and non-ASCII names" begin
    # Column names containing regex metacharacters that would change meaning if not escaped
    # (`.` as wildcard, `(`/`)`/`[`/`]` as groups/classes, `+` as quantifier).
    backslash_name = "e" * "\\" * "f" # unambiguous single-backslash literal, not a string escape
    df = DataFrame(
        (;
            Symbol("a.b") => [1, 2],
            Symbol("aXb") => [3, 4], # would spuriously match "a." if "." were treated as a wildcard
            Symbol("x+y") => [5, 6],
            Symbol("q(1)") => [7, 8],
            Symbol("z[0]") => [9, 10],
            Symbol(backslash_name) => [17, 18],
            plain = [15, 16],
        )
    )

    @test names(select(df, S.starts_with("a."))) == ["a.b"] # not ["a.b", "aXb"] -- "." is literal
    @test names(select(df, S.contains("("))) == ["q(1)"]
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

    # non-ASCII column names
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

    # Datetimes of any unit and time zone, lengths of time, lists and decimals
    times = select(
        DataFrame((; n = [1])), alias(cast_datetime(col("n"); time_unit = :ms), "ms"),
        alias(cast_datetime(col("n"); time_zone = "UTC"), "utc"), alias(cast_duration(col("n")), "us"),
        alias(cast_duration(col("n"); time_unit = :ns), "ns"), alias(implode(col("n")), "list"),
        alias(cast_decimal(col("n"), 10, 2), "decimal"), "n",
    )
    @test names(select(times, S.by_dtype(DateTime))) == ["ms", "utc"]
    @test names(select(times, S.by_dtype(DateTime, Int64))) == ["ms", "utc", "n"]
    @test names(select(times, S.by_dtype(Dates.Nanosecond))) == ["ns"]
    @test names(select(times, S.by_dtype(Vector{Int64}))) == ["list"]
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

@testset "Selector composes with with_columns/sort, with a row filter too" begin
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
end

@testset "Selectors.empty: matches nothing, not exported (collides with Base.empty)" begin
    df = DataFrame((; a = Int64[1, 2], b = Float64[3.0, 4.0], x = ["p", "q"]))

    # Not exported -- `empty` collides with `Base.empty`, so only qualified `Selectors.empty()`
    # resolves to the selector constructor; a bare `empty()` still resolves to `Base.empty`.
    @test_throws MethodError empty()

    @test size(select(df, S.empty())) == (0, 0)
    @test sort(names(select(df, S.empty() | S.numeric()))) == ["a", "b"]
end

@testset "Selectors.by_index accepts any Integer width" begin
    # The varargs form collects to a concrete `Vector{Int}` (rather than a `Vector{Integer}`,
    # whose abstract element type boxes every index), so it still has to accept a narrower
    # `Integer` on the way in.
    df = DataFrame((; a = [1], b = [2], c = [3]))

    @test names(select(df, S.by_index(Int32(0), Int32(2)))) == ["a", "c"]
    @test names(select(df, S.by_index(Int8(1)))) == ["b"]
    @test names(select(df, S.by_index(UInt16(0)))) == ["a"]
    @test names(select(df, S.by_index(Int32(-1)))) == ["c"]

    # the vector form keeps working for any Integer element type
    @test names(select(df, S.by_index(Int32[0, 1]))) == ["a", "b"]
end

@testset "Selectors.as_expr: compute with the selected columns" begin
    df = DataFrame((; i = [1, 2], f = [0.5, 1.5], s = ["a", "b"]))
    r = select(df, S.as_expr(S.numeric()) * 2)
    @test names(r) == ["i", "f"]
    @test collect(r[:i]) == [2, 4]
    @test collect(r[:f]) == [1.0, 3.0]
    @test names(select(df, cast(S.as_expr(S.numeric() - S.integer()), String))) == ["f"]
end

# py-polars: test_selectors.py::test_selector_expr_dispatch, test_selector_ops
@testset "a selector is computed with like an expression" begin
    df = DataFrame((; i = [1, 2, 3], f = [0.5, 1.5, missing], s = ["a", "b", "c"], b = [true, false, true]))
    vals(e) = Dict(name => collect(select(df, e)[name]) for name in names(select(df, e)))
    n = S.numeric()

    # the same as for the columns by name
    named = col("i", "f")
    for f in (
            x -> x + 1, x -> x - 1, x -> x .* 2, x -> x^2, x -> -x, x -> x / 2, x -> x ÷ 2, x -> x % 2,
            x -> fld(x, 2), x -> mod(x, 2), x -> x > 1, x -> x <= 1, x -> x == 1, x -> x != 1, x -> x == missing,
            x -> x + col("i"), x -> x + x, x -> x * x, x -> x == x, x -> x - mean(x), x -> (x - Polars.min(x)) / std(x),
            sum, x -> std(x; ddof = 0), x -> fill_null(x, 0), fill_null(0), x -> cast(x, Float32), suffix("_x"),
            x -> over(sum(x), "b"), x -> filter(x, col("i") > 1), x -> sort(x; rev = true), sort_by("i"; rev = true),
            x -> is_in(cast(x, Int64), [1, 2]), x -> clip(x, 1, 2), x -> shift(x, 1), x -> rolling_mean(x, 2), x -> quantile(x, 0.5),
            x -> coalesce(x, 0), x -> when(x > 1, x, 0), lit, x -> (x > 1) | true,
        )
        @test isequal(vals(f(n)), vals(f(named)))
    end
    @test vals(col("i") + S.float())["i"][1:2] == [1.5, 3.5]
    @test vals(Strings.uppercase(S.string())) == Dict("s" => ["A", "B", "C"])
    @test vals(cor(S.integer(), S.integer()))["i"] ≈ [1.0]
    @test vals(Lists.first(implode(S.integer()))) == Dict("i" => [1])
    @test Polars.Meta.is_column(S.integer()) == false

    # two selectors make another one, except with an operator on numbers
    @test (n - S.integer()) isa Polars.Selector
    @test names(select(df, n - S.integer())) == ["f"]
    @test names(select(df, n - S.by_name("i") + 1)) == ["f"]

    # Next to an expression, `|`, `&` and `⊻` are the logical ones.
    @test vals(S.boolean() & (col("i") > 1)) == Dict("b" => [false, false, true])
    @test vals((col("i") > 1) & S.boolean()) == Dict("i" => [false, false, true])
    @test vals(S.boolean() ⊻ true) == vals(~S.as_expr(S.boolean())) == Dict("b" => [false, true, false])
    @test vals(true ⊻ S.boolean())["literal"] == [false, true, false]
    masked = DataFrame((; a = [1, 2], b = [3, 4], mask = [1, 0]))
    @test columns_of(select(masked, S.integer() & col("mask"))) == (a = [1, 0], b = [1, 0], mask = [1, 0])
    @test columns_of(select(masked, S.by_name("a", "b") | col("mask"))) == (a = [1, 2], b = [3, 4])
    @test names(select(masked, S.integer() & S.by_name("mask"))) == ["mask"]
end

@testset "every function on expressions takes a selector" begin
    missing_methods = Method[]
    for mod in (Polars, Polars.Lists, Polars.Strings, Polars.Dt, Polars.Structs)
        for owner in (mod, Base, Polars.Statistics), name in names(owner; all = true)
            startswith(string(name), r"[#_]") && continue
            isdefined(owner, name) && getfield(owner, name) isa Function || continue
            f = getfield(owner, name)
            for m in methods(f, mod)
                types = Base.unwrap_unionall(m.sig).parameters[2:end]
                # one argument at a time, also of a function that takes any number of them
                for (i, T) in enumerate(types)
                    Base.unwrapva(T) === Polars.Expr || continue
                    hasmethod(f, Tuple{types[1:(i - 1)]..., Polars.Selector, types[(i + 1):end]...}) || push!(missing_methods, m)
                end
            end
        end
    end
    # what every object has, and `~` of a selector is another selector
    @test missing_methods == filter(m -> m.name in (:deepcopy_internal,), missing_methods)
end

@testset "~selector and !selector are the complement" begin
    df = DataFrame((; a = [1], b = ["x"], c = [1.5]))
    for f in (~, !)
        @test names(select(df, f(Selectors.numeric()))) == ["b"]
        @test names(select(df, f(f(Selectors.numeric())))) == ["a", "c"]
        @test names(select(df, f(Selectors.string() | Selectors.by_name("a")))) == ["c"]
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
    @test_throws ArgumentError S.by_dtype(999)

    py = DataFrame((; int = [1, 2, 3], float = [1.0, 2.0, 3.0], bool = [true, false, true], str = ["x", "y", "z"]))
    for (T, name) in [(Int64, "int"), (Float64, "float"), (Bool, "bool"), (String, "str")]
        @test selector_names(py, S.by_dtype(T)) == [name]
    end

    @test selector_names(df, S.by_index(0)) == ["abc"]
    @test selector_names(df, nth(0)) == ["abc"]
    @test names(select(df, nth(0), nth(1), nth(2))) == ["abc", "bbb", "cde"]
    @test selector_names(df, S.by_index(0, 1, 2)) == ["abc", "bbb", "cde"]
    @test selector_names(df, S.by_index(-1)) == ["qqR"]
    @test selector_names(df, S.by_index(-3, -2, -1)) == ["Lmn", "opp", "qqR"]
    @test selector_names(df, S.by_index(collect(0:2))) == ["abc", "bbb", "cde"]
    @test selector_names(df, S.by_index([0; -3:-1])) == ["abc", "Lmn", "opp", "qqR"]
    @test selector_names(df, ~S.by_index(collect(0:2:(length(names(df)) - 1)))) == ["bbb", "def", "fgg", "JJK", "opp"]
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
    # A plain `0.0` takes the type of the column it is combined with.
    r = with_columns(df, keep_name(when(is_finite(f), f, 0.0)))
    @test collect(r[:coly]) == [1.0, 0.0, 10.0, 0.0]
    @test eltype(r[:coly]) == Float32
end

@testset "selectors of a data type with its parameters" begin
    x = col("x")
    zoned(unit, zone) = cast(x, DateTime) |> Dt.cast_time_unit(unit) |> Dt.replace_time_zone(zone)
    df = select(
        DataFrame((; x = [1])), alias(zoned(:ms, nothing), "naive"), alias(zoned(:us, "UTC"), "utc"), alias(zoned(:ns, "Europe/Paris"), "paris"),
        alias(cast(x, Millisecond), "ms"), alias(cast(x, Microsecond), "us"),
        alias(implode(x), "ints"), alias(implode(lit("a")), "strings"), alias(implode(implode(x)), "lists"),
        alias(Lists.to_array(implode(x), 1), "one"), alias(concat_arr(lit(1.5), lit(2.5)), "two"),
    )
    S = Selectors
    for (selector, expected) in (
            S.datetime() => ["naive", "utc", "paris"], S.datetime("ms") => ["naive"], S.datetime([:ms, :us]) => ["naive", "utc"],
            S.datetime(; time_zone = "*") => ["utc", "paris"], S.datetime(nothing, nothing) => ["naive"],
            S.datetime(; time_zone = "UTC") => ["utc"], S.datetime(; time_zone = ["UTC", nothing]) => ["naive", "utc"],
            S.datetime(:us, "UTC") => ["utc"], S.datetime(:us, ("*", nothing)) => ["utc"], S.datetime(:ns, "UTC") => String[],
            S.datetime(; time_zone = ["UTC", "Europe/Paris"]) => ["utc", "paris"],
            S.duration() => ["ms", "us"], S.duration(:ms) => ["ms"], S.duration(; time_unit = ["ms", "us"]) => ["ms", "us"], S.duration(:ns) => String[],
            S.list() => ["ints", "strings", "lists"], S.list(S.integer()) => ["ints"], S.list(S.list()) => ["lists"],
            S.list(~S.string()) => ["ints", "lists"], S.list(S.integer() | S.string()) => ["ints", "strings"],
            S.array() => ["one", "two"], S.array(S.integer()) => ["one"], S.array(; width = 2) => ["two"], S.array(S.integer(); width = 2) => String[],
        )
        @test names(select(df, selector)) == expected
    end
    @test_throws PolarsError S.datetime(; time_zone = "nope")
    @test_throws ArgumentError S.duration("s")
    @test_throws PolarsError S.list(S.by_name("a"))
end

@testset "first, last, enum, alpha, alphanumeric, digit" begin
    names_of = ["abc", "12", "a1", "é", "a b", "_", "٣", "e"]
    df = DataFrame([name => [i] for (i, name) in enumerate(names_of)])
    selected(selector; df = df) = names(select(df, selector))
    @test selected(Selectors.first()) == ["abc"]
    @test selected(Selectors.last()) == ["e"]
    @test selected(~Selectors.first()) == names_of[2:end]
    @test_throws PolarsError select(DataFrame(), Selectors.first())
    @test isempty(selected(Selectors.last(; strict = false); df = DataFrame()))

    @test selected(Selectors.alpha()) == ["abc", "é", "e"]
    @test selected(Selectors.alpha(true)) == ["abc", "e"]
    @test selected(Selectors.alpha(; ignore_spaces = true)) == ["abc", "é", "a b", "e"]
    @test selected(Selectors.alphanumeric()) == ["abc", "12", "a1", "é", "٣", "e"]
    @test selected(Selectors.alphanumeric(true; ignore_spaces = true)) == ["abc", "12", "a1", "a b", "e"]
    @test selected(Selectors.digit()) == ["12", "٣"]
    @test selected(Selectors.digit(true)) == ["12"] == selected(Selectors.digit(ascii_only = true))
    @test selected(Selectors.alpha(ascii_only = true)) == ["abc", "e"]
    @test selected(Selectors.alphanumeric(ascii_only = true)) == ["abc", "12", "a1", "e"]

    kinds = select(DataFrame((; s = ["x"])), cast_enum(col("s"), ["x", "y"]) |> alias("e"), cast_categorical(col("s")) |> alias("c"), col("s"))
    @test selected(Selectors.enum(); df = kinds) == ["e"]
end

@testset "exclude: a column whose name is a pattern" begin
    @test names(select(DataFrame("*" => [1], "a" => [2]), Selectors.exclude("*"))) == ["a"]
    @test names(select(DataFrame("^a\$" => [1], "a" => [2]), Selectors.exclude("^a\$"))) == ["^a\$"]
end
