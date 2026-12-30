# What the generated wrappers have in common: `src/macros.jl`, and the conversions of `src/arguments.jl`.
# What each function computes is tested in the file of its category.

const API = Polars.API

# The error of a macro is wrapped in a `LoadError` by some versions of Julia only.
function expansion_error(code)
    return try
        macroexpand(@__MODULE__, code)
        ""
    catch e
        sprint(showerror, e isa LoadError ? e.error : e)
    end
end

@testset "strings are passed with their length in bytes" begin
    @test Polars._str("aé") == ("aé", 3)
    @test Polars._str("") == ("", 0)
    @test Polars._str(SubString("xaéy", 2, 3)) === ("aé", 3)
    @test Polars._str(nothing) == (Ptr{UInt8}(C_NULL), 0)
    @test Polars._names([:a, :é]) == (["a", "é"], [1, 2], 2)
    @test Polars._names(SubString{String}[]) == (String[], Csize_t[], 0)

    # Taken from the middle of a longer string, so a wrong length would add or cut characters.
    name = SubString("[é名]", 2, 4)
    df = DataFrame((; x = ["é名é", "b"]))
    @test names(select(df, alias(col("x"), name))) == ["é名"]
    @test select(df, Strings.extract_groups(col("x"), SubString("<(?<é>名)>", 2, 11)))[:x][1].é == "名"
    @test select(df, Strings.join(col("x"), SubString("<é>", 2, 2)))[:x][1] == "é名ééb"
end

@testset "optional numbers" begin
    passed(T, x) = (c = Base.cconvert(Ptr{T}, Polars.Nullable(x)); c isa Ptr ? c : c[])
    @test passed(UInt64, nothing) === Ptr{UInt64}(C_NULL)
    @test passed(UInt64, 3) === UInt64(3)
    @test passed(Bool, false) === false
    @test_throws InexactError passed(UInt32, -1)

    @test_throws InexactError head(col("x"), -1)
    @test_throws InexactError shuffle(col("x"); seed = -1)
    @test_throws InexactError std(col("x"); ddof = 256)
end

@testset "the `Symbol`s cover every value of an enum" begin
    tables = [
        m.sig.parameters[2].parameters[1] for m in methods(Base.cconvert)
            if m.module === Polars && m.sig <: Tuple{Any, Any, Symbol}
    ]
    @test length(tables) == 32
    for T in tables
        message = try
            Base.cconvert(T, :no_such_value)
        catch e
            e.msg
        end
        symbols = [Symbol(m[1]) for m in eachmatch(r":(\w+)", message)]
        values = [Base.cconvert(T, s) for s in symbols]
        @test values isa Vector{T} && allunique(values)
        without_symbol = setdiff(string.(instances(T)), string.(values))
        @test filter(!endswith("Invalid"), without_symbol) == []
    end
end

@testset "a signature that a macro can't generate is an error" begin
    wrap(signature, cname, options...) = Base.Expr(
        :macrocall, GlobalRef(Polars, Symbol("@wrap_expr_method")), LineNumberNode(1), signature, cname, options...
    )
    simple(entry) = Base.Expr(
        :macrocall, GlobalRef(Polars, Symbol("@wrap_simple_ops")), LineNumberNode(1), Base.Expr(:block, entry)
    )
    clip = :(clip(expr::Expr, min::Expr, max::Expr))
    @test expansion_error(wrap(clip, :polars_expr_clip)) == ""
    @test contains(expansion_error(wrap(clip, :polars_expr_clap)), "no binding `API.polars_expr_clap`")
    # The number of arguments, where a string counts twice.
    @test contains(expansion_error(wrap(clip, :polars_expr_clip_min)), "takes 2 arguments")
    @test contains(expansion_error(wrap(:(alias(expr::Expr, s)), :polars_expr_alias)), "takes 3 arguments")
    @test contains(expansion_error(wrap(:(clip(a::Expr)), :polars_expr_clip)), "must start with `expr::Expr`")
    @test contains(expansion_error(wrap(:clip, :polars_expr_clip)), "expected a signature")
    @test contains(expansion_error(wrap(:(clip(expr::Expr, x...)), :polars_expr_clip)), "the argument `x...`")
    @test contains(expansion_error(wrap(clip, :polars_expr_clip, :(curry = true))), "`curry = true`")
    @test contains(
        expansion_error(wrap(:(as_struct(exprs...)), :polars_expr_as_struct, :(curried = true))), "if it isn't curried"
    )
    in_polars = wrap(:(round(expr::Expr, decimals; mode)), :polars_expr_round)
    @test_throws r"write `Base.round`" macroexpand(Polars, in_polars)

    @test expansion_error(simple(:(gen_impl_expr!(polars_expr_sum, Expr::sum, "")))) == ""
    @test contains(expansion_error(simple(:(gen_impl_expr_curried!(polars_expr_sum, Expr::sum, "")))), "expected an entry")
    @test contains(expansion_error(simple(:(gen_impl_expr!(polars_expr_sum, Expr::sum)))), "expected an entry")
    @test contains(expansion_error(simple(:(gen_impl_expr_binary!(polars_expr_sum, Expr::sum, "")))), "takes 1 arguments")
    @test contains(
        expansion_error(simple(:(gen_impl_expr!(polars_expr_sum, Expr::sum, ""; curried = true)))), "only a `_binary` entry"
    )
    @test contains(
        expansion_error(simple(:(gen_impl_expr_binary!(polars_expr_eq, Expr::eq, ""; curry = true)))), "the only option"
    )
end

# The line where a method is defined, and which method that is.
function _definitions(mod)
    sources = Dict{Symbol, Vector{String}}()
    definitions = Tuple{String, Method}[]
    for owner in (mod, Base, Polars.Statistics), name in names(owner; all = true)
        startswith(string(name), '#') && continue # what Julia makes for keywords, and anonymous functions
        isdefined(owner, name) && getfield(owner, name) isa Function || continue
        for m in methods(getfield(owner, name), mod)
            source = get!(() -> isfile(string(m.file)) ? readlines(string(m.file)) : String[], sources, m.file)
            push!(definitions, (get(source, m.line, ""), m))
        end
    end
    return definitions
end

@testset "every generated method has a docstring, and the place where it is written" begin
    generated, undocumented = 0, Method[]
    for mod in (Polars, Polars.Lists, Polars.Strings, Polars.Dt, Polars.Structs)
        docs = Dict{Symbol, Vector{Any}}()
        for (binding, multidoc) in Base.Docs.meta(mod)
            append!(get!(Vector{Any}, docs, binding.var), keys(multidoc.docs))
        end
        for (line, m) in _definitions(mod)
            endswith(string(m.file), "macros.jl") && @test startswith(string(m.name), r"_|@")
            # A generated method has the line of the macro, or of the entry in a block.
            contains(line, r"^\s*(@wrap_expr_method|@curry|gen_impl_expr)") || continue
            generated += 1
            arguments = Tuple{m.sig.parameters[2:end]...}
            any(documented -> documented <: arguments || arguments <: documented, get(docs, m.name, [])) ||
                push!(undocumented, m)
        end
    end
    @test isempty(undocumented)
    @test generated > 300 # or this finds none of them, and tests nothing
end

@testset "curried forms" begin
    df = DataFrame((; x = [3, 1, 2], s = ["a-b", "c", "d-e"], y = [1.25, missing, 3.75]))
    run(e) = collect(select(df, alias(e, "out"))[:out])
    x, s, y = col("x"), col("s"), col("y")

    # A single argument: a `Base.Fix2`, which holds what it was given.
    @test Strings.starts_with("-") isa Base.Fix2
    @test sprint(show, MIME("text/plain"), top_k(2)) |> startswith("(::Base.Fix2{typeof(top_k), Int64})")
    @test run(x |> is_in([1, 2])) == [false, true, true]
    @test isequal(run(x |> is_in(implode(y))), run(is_in(x, implode(y))))
    @test run(y |> fill_null(1)) == [1.25, 1.0, 3.75]
    @test run(x |> top_k(2)) == run(top_k(x, 2))
    @test run(s |> Strings.head(1)) == ["a", "c", "d"]
    @test names(select(df, x |> suffix("_é"))) == ["x_é"]

    # Others, with keywords, defaults, and an argument that isn't named like the C parameter.
    @test run(x |> clip(2, 3)) == [3, 2, 2] == run(clip(x, 2, 3))
    @test run(x |> is_between(1, 3; closed = :none)) == [false, false, true]
    @test run(x |> rank(; descending = true)) == [1, 3, 2]
    @test isequal(run(y |> fill_null(; strategy = :forward, limit = 1)), [1.25, 1.25, 3.75])
    @test isequal(run(s |> Strings.splitn("-", 2)), run(Strings.splitn(s, "-", 2)))
    @test run(s |> Strings.replace_n("-", "+", 1; literal = true)) == ["a+b", "c", "d+e"]
    @test_throws UndefKeywordError Dt.cast_time_unit()
end

@testset "the order of the arguments" begin
    df = DataFrame((; a = [7.0], b = [2.0], s = ["abcdef"], l = [[10, 20, 30, 40]]))
    value(e) = only(select(df, alias(e, "out"))[:out])
    a, b, s, l = col("a"), col("b"), col("s"), col("l")
    @test value(sub(a, b)) == 5
    @test value(pow(a, b)) == 49
    @test value(arctan2(a, b)) == atan(7.0, 2.0)
    @test value(gt(a, b)) && !value(gt(b, a))
    @test value(Base.lt(b, a)) && !value(Base.lt(a, 2))
    @test value(clip(a, 1, 2)) == 2
    @test value(Strings.slice(s, 1, 2)) == "bc"
    @test value(Strings.replace(s, "b", "X")) == "aXcdef"
    @test value(Lists.slice(l, 1, 2)) == [20, 30]
    @test value(Lists.gather_every(l, 2; offset = 1)) == [20, 40]
    @test value(concat_str(s, lit("é"); separator = "-", ignore_nulls = true)) == "abcdef-é"
end

# A literal string in place of a number is a null for polars, often without an error.
@testset "a string is the name of a column in place of a number" begin
    df = DataFrame((; l = [[1, 2, 3], [4, 5, 6]], s = ["hello", "world"], x = [10, 20], n = [1, 2], m = [1, 0]))
    df = with_columns(df, alias(Lists.to_array(col("l"), 3), "a"))
    x, l, s, a = col("x"), col("l"), col("s"), col("a")
    values(e) = collect(select(df, e)[:, 1])
    for (f, expected) in (
            (n -> Lists.get(l, n)) => [2, 6], (n -> l |> Lists.get(n)) => [2, 6],
            (n -> Lists.shift(l, n)) => [[missing, 1, 2], [missing, missing, 4]],
            (n -> Lists.head(l, n)) => [[1], [4, 5]], (n -> Lists.tail(l, n)) => [[3], [5, 6]],
            (n -> Lists.slice(l, n, n)) => [[2], [6]], (n -> Lists.gather_every(l, n; offset = n)) => [[2, 3], [6]],
            (n -> Lists.sample_n(l, n; seed = 1)) => nothing,
            (n -> Arrays.get(a, n)) => [2, 6], (n -> Arrays.shift(a, n)) => [[missing, 1, 2], [missing, missing, 4]],
            (n -> Arrays.head(a, n)) => [[1], [4, 5]], (n -> Arrays.tail(a, n)) => [[3], [5, 6]],
            (n -> Arrays.slice(a, n, n)) => [[2], [6]], (n -> Arrays.slice(a, n)) => [[2, 3], [6]],
            (n -> Strings.head(s, n)) => ["h", "wo"], (n -> Strings.tail(s, n)) => ["o", "ld"],
            (n -> Strings.slice(s, n, n)) => ["e", "rl"], (n -> Strings.zfill(s, n)) => ["hello", "world"],
            (n -> Strings.pad_start(s, n)) => ["hello", "world"], (n -> Strings.pad_end(s, n)) => ["hello", "world"],
            (n -> clip(x, 0, n)) => [1, 2], (n -> clip_min(x, n)) => [10, 20], (n -> clip_max(x, n)) => [1, 2],
            (n -> dot(x, n)) => [50], (n -> arctan2(x, n)) => atan.([10, 20], [1, 2]),
        )
        result = values(f("n"))
        @test isequal(result, values(f(:n))) && isequal(result, values(f(col("n"))))
        expected === nothing || @test isequal(result, expected)
    end
    @test values(gather(x, "m")) == [20, 10] && values(get(x, "m")) == [20, 10]
    # These need a single number, which a column isn't. It was a null, and the result as well.
    for f in (
            n -> shift(x, n), n -> x |> shift(n), n -> shift_and_fill(x, n, 5), n -> shift_and_fill(x, n, lit(5)),
            n -> diff(x, n), n -> pct_change(x, n), n -> sample_n(x, n), n -> extend_constant(x, 5, n),
        )
        @test_throws r"must be a (scalar|single) value" values(f("n"))
    end
end
