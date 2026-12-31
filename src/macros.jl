# The macros that generate the wrappers of the C functions that build an expression.
#
#
# ## Which one do I use?
#
# | the polars method...                          | example                        | use                             |
# |:----------------------------------------------|:-------------------------------|:--------------------------------|
# | takes nothing but `self`, or one other        | `Expr::sum`, `.str.split(by)`  | an entry in `@wrap_simple_ops`  |
# | expression                                    |                                |                                 |
# | takes other arguments, or options             | `.str.contains(pat, strict)`   | `@wrap_expr_method`             |
# | is a function of any number of expressions    | `sum_horizontal(exprs)`        | `@wrap_expr_method f(exprs...)` |
# | needs some Julia code of its own              | `rolling_quantile`             | a function written by hand, and |
# |                                               |                                | `@curry` for its curried form   |
#
#
# ## Adding a function
#
#   1. Write the Rust function in the matching `c-polars/src/*.rs`, with one of the macros there if it fits.
#   2. Regenerate the header and `src/api/generated.jl` (see CLAUDE.md). Until then the macros here fail with
#      "no binding `API.polars_...`".
#   3. Add the wrapper to the file of its category: `src/expr/string.jl` for a `.str` method, and so on.
#   4. Build, restart Julia, and try it before writing tests.
#   5. Add tests in the matching `test/<category>/`. `test/macros.jl` checks what all wrappers have in common.
#
#
# ## How arguments are passed
#
# The type in the signature selects how an argument is passed (`_argument`):
#
# | type                                  | in the signature | passed to the C function  |
# |:--------------------------------------|:-----------------|:--------------------------|
# | `Expr`                                | without the type | `convert(Expr, x)`        |
# | `ColumnOrValue`                       | without the type | `_column_or_value(x)`     |
# | `AbstractString`, or it or `Nothing`  | as it is         | `_str(x)...`: two arguments |
# | any other `Union{Nothing, T}`         | as it is         | `Nullable(x)`             |
# | `Char`                                | or a string of one | `codepoint(x)`          |
# | anything else: numbers, `Symbol`s     | as it is         | `x`                       |
#
# `ccall` does the rest, see `src/arguments.jl`. An `Expr` loses its type so that a plain value can be given in
# its place: `clip(col("x"), 0, 10)`. The first one, `expr::Expr`, can be a `Selector` too (`ExprLike`).
#
# With `ColumnOrValue`, a string is the name of a column: `Lists.get(col("x"), "index")`. With `Expr`, it is a
# string: `Strings.starts_with(col("x"), "a")`. Which one it is has to be the same as in Python, where the first
# is `parse_into_expression(x)` and the second has `str_as_lit=True`.
#
# The C function must have its parameters in the order of the signature, positional arguments first. The macros
# check their *number* only. So write a function by hand if its order is another one.

# The generated code refers to the names of this module by `GlobalRef`, so that a submodule can use the macros
# without importing them.
_here(name::Symbol) = GlobalRef(@__MODULE__, name)

_is(node, head::Symbol) = node isa Base.Expr && node.head === head

"""
    _argument(node) -> (declaration, passed)

What an argument of a signature becomes in the generated signature, and in the call of the C function.
"""
function _argument(node)
    node isa Symbol && return node, node
    if _is(node, :kw)
        declaration, passed = _argument(node.args[1])
        return Base.Expr(:kw, declaration, node.args[2]), passed
    end
    _is(node, :(::)) && length(node.args) == 2 ||
        error("cannot generate a wrapper with the argument `$node`")
    x, type = node.args
    type === :Expr && return x, :($(_here(:convert))($(_here(:Expr)), $x))
    type === :ColumnOrValue && return x, :($(_here(:_column_or_value))($x))
    type === :Char && return :($x::Union{AbstractChar, AbstractString}), :($(_here(:codepoint))($(_here(:_only_char))($x)))
    optional = _is(type, :curly) && type.args[1] === :Union && :Nothing in type.args
    (type === :AbstractString || (optional && :AbstractString in type.args)) &&
        return node, :($(_here(:_str))($x)...)
    return node, optional ? :($(_here(:Nullable))($x)) : x
end

"""The name of an argument, given its declaration."""
_argument_name(node::Symbol) = node
_argument_name(node::Base.Expr) = _argument_name(node.args[1])

"""
    _split_signature(signature) -> (function, positional arguments, keyword arguments)
"""
function _split_signature(signature)
    _is(signature, :call) ||
        error("expected a signature, such as `clip(expr::Expr, min::Expr, max::Expr)`, got `$signature`")
    f, arguments... = signature.args
    has_keywords = !isempty(arguments) && _is(first(arguments), :parameters)
    return f, arguments[(1 + has_keywords):end], has_keywords ? first(arguments).args : []
end

_signature(f, positional, keywords) =
    Base.Expr(:call, f, (isempty(keywords) ? () : (Base.Expr(:parameters, keywords...),))..., positional...)

# The line number in the body makes the method say where the macro is used, rather than this file.
_definition(line, signature, body...) = Base.Expr(:function, signature, Base.Expr(:block, line, body...))

_documented(line, docstring, definition) =
    Base.Expr(:macrocall, GlobalRef(Core, Symbol("@doc")), line, docstring, definition)

"""The docstring of a method, which has its signature at the top."""
_docstring(signature, type, description) = """
    $(replace(string(signature), "Expr" => "Polars.Expr", "OptionName" => "Symbol"))::$type

$description
"""

"""
    _call(cname, passed)

`Expr(API.cname(passed...))`. It is an error if there is no such binding, or if it takes another number of
arguments.
"""
function _call(cname, passed)
    isdefined(API, cname) || error(
        "no binding `API.$cname`: check the name in c-polars/include/polars.h, and that the header and " *
            "src/api/generated.jl have both been regenerated"
    )
    n = sum(_is(x, :...) ? 2 : 1 for x in passed)
    n_parameters = only(methods(getfield(API, cname))).nargs - 1
    n == n_parameters ||
        error("`API.$cname` takes $n_parameters arguments, but the signature given makes $n of them")
    return :($(_here(:Expr))($(_here(:API)).$cname($(passed...))))
end

"""
    _curried(line, f, positional, keywords)

The method `f(args...; kwargs...) = expr -> f(expr, args...; kwargs...)`, with its docstring. It is a
`Base.Fix2` if there is a single argument, as that prints better than an anonymous function.
"""
function _curried(line, f, positional, keywords)
    names = _argument_name.(positional)
    body = if length(positional) == 1 && isempty(keywords)
        :($(_here(:Base)).Fix2($f, $(only(names))))
    else
        :(expr -> $(_signature(f, Any[:expr, names...], _argument_name.(keywords))))
    end
    name = last(split(string(f), '.'))
    docstring = _docstring(
        _signature(Symbol(name), positional, keywords), "Base.Callable",
        "Curried form of [`$name`](@ref) for use with `|>`."
    )
    return _documented(line, docstring, _definition(line, _signature(f, positional, keywords), :(return $body)))
end

"""
    @curry f(args...; kwargs...)

Generates the curried form of a function `f(expr, args...; kwargs...)` that is written by hand, and its
docstring:

    f(args...; kwargs...) = expr -> f(expr, args...; kwargs...)

The signature is that of `f` without the first argument. Write the curried form by hand too if it accepts
fewer types than `f`, as that of `over` does, or takes any number of arguments.
"""
macro curry(signature)
    return esc(_curried(__source__, _split_signature(signature)...))
end

"""
    @wrap_expr_method f(expr::Expr, args...; kwargs...) cname ["description"] [curried = true]
    @wrap_expr_method f(exprs...; kwargs...) cname ["description"]

Generates a function that passes its arguments to the C function `cname` and returns the expression it makes:

    f(expr::Expr, args...; kwargs...) = Expr(API.cname(expr, args..., kwargs...))

See "How arguments are passed" at the top of this file. The second form takes any number of columns, given as
expressions or names, or of values.

The docstring is either written above the call, or made from the signature and a `"description"`.
`curried = true` generates `f(args...; kwargs...)` as well, for use with `|>`.

A function that `Base` or another package exports needs its full name, such as `Base.round`.
"""
macro wrap_expr_method(signature, cname, options...)
    f, positional, keywords = _split_signature(signature)
    f isa Symbol && __module__ === (@__MODULE__) && Base.isexported(Base, f) &&
        error("@wrap_expr_method: Base exports `$f`, so write `Base.$f`")
    curried = :(curried = true) in options
    description = filter(!=(:(curried = true)), options)
    all(x -> x isa String || _is(x, :string), description) && length(description) <= 1 ||
        error("@wrap_expr_method: expected a description or `curried = true`, got `$(join(description, ' '))`")

    self = isempty(positional) ? nothing : popfirst!(positional)
    if self == :(expr::Expr)
        first_lines, passed = [], Any[:expr]
    elseif self == :(exprs...) && !curried
        first_lines = [:(exprs = $(_here(:_expr_vector))(exprs, $(_here(:_operand))))]
        passed = Any[:exprs, :($(_here(:length))(exprs))]
    else
        error("@wrap_expr_method: `$signature` must start with `expr::Expr`, or `exprs...` if it isn't curried")
    end
    positional, keywords = _argument.(positional), _argument.(keywords)
    append!(passed, last.(positional), last.(keywords))
    documented = _signature(f, Any[self, first.(positional)...], first.(keywords))
    self == :(expr::Expr) && (self = :(expr::$(_here(:ExprLike))))
    generated = _signature(f, Any[self, first.(positional)...], first.(keywords))
    definition = _definition(__source__, generated, first_lines..., :(return $(_call(cname, passed))))

    out = Base.Expr(:block)
    push!(
        out.args, isempty(description) ? :(Core.@__doc__ $definition) :
            _documented(__source__, _docstring(documented, "Polars.Expr", only(description)), definition)
    )
    curried && push!(out.args, _curried(__source__, f, first.(positional), first.(keywords)))
    return esc(out)
end

"""
    @wrap_simple_ops begin
        gen_impl_expr!(polars_expr_sum, Expr::sum, "Sums the non-null values of `expr`...")
        gen_impl_expr_binary_str!(polars_expr_str_split, StringNameSpace::split, "..."; curried = true)
    end

One line for each function that takes nothing but an expression, or an expression and another one. It
generates the function with its docstring, and exports it, unless `Base` exports the same name. In `Polars`
itself, such a function is a method of the one in `Base`. In a submodule it is another function, called by its
full name, such as `Lists.get`.

An entry is the line that defines the C function in `c-polars/src/expr.rs`, plus a description:

  - `_binary` makes it `f(a::Expr, b::Expr)`, where `b` can also be a plain value, instead of `f(expr::Expr)`.
  - `_list`, `_arr`, `_str`, `_cat` and `_dt` change nothing here. The module that the block is in is what counts.
  - The method, `StringNameSpace::split`, is the name of the function, and makes the link to the documentation
    of polars.
  - `curried = true`, which Rust doesn't have, generates `f(b)` as well, for use with `|>`.
"""
macro wrap_simple_ops(block)
    _is(block, :block) || error("@wrap_simple_ops: expected a `begin ... end` block")
    out = Base.Expr(:block)
    line = __source__
    for entry in block.args
        if entry isa LineNumberNode
            line = entry
        else
            append!(out.args, _simple_op(__module__, line, entry))
        end
    end
    return esc(out)
end

"""The definitions for the `entry` of [`@wrap_simple_ops`](@ref) at `line` of the module `mod`."""
function _simple_op(mod::Module, line, entry)
    kind, arguments, options = _split_signature(entry)
    kind = match(r"^gen_impl_expr(_binary)?(_list|_arr|_str|_cat|_dt)?!$", string(kind))
    kind !== nothing && length(arguments) == 3 && _is(arguments[2], :(::)) ||
        error("@wrap_simple_ops: expected an entry such as `gen_impl_expr!(polars_expr_sum, Expr::sum, \"...\")`, got `$entry`")
    options in ([], [Base.Expr(:kw, :curried, true)]) ||
        error("@wrap_simple_ops: the only option is `curried = true`, got `$(join(options, ", "))`")
    is_binary, is_curried = kind[1] !== nothing, !isempty(options)
    is_curried && !is_binary && error("@wrap_simple_ops: only a `_binary` entry can be `curried`, not `$entry`")

    cname, method, description = arguments
    namespace, name = method.args
    in_base = Base.isexported(Base, name)
    f = in_base && mod === (@__MODULE__) ? :(Base.$name) : name
    signature = is_binary ? :($f(a::Expr, b::Expr)) : :($f(expr::Expr))
    page = namespace === :Expr ? "enum.Expr" : "struct.$namespace"
    docstring = _docstring(
        signature, "Polars.Expr", """
        $description

        See also [the polars documentation](https://docs.rs/polars/latest/polars/prelude/$page.html#method.$name)."""
    )

    call = _call(cname, is_binary ? Any[:a, :b] : Any[:expr])
    like, as_expr = _here(:ExprLike), x -> :($(_here(:convert))($(_here(:Expr)), $x))
    is_binary || (signature = :($f(expr::$like)))
    out = Any[_documented(line, docstring, _definition(line, signature, :(return $call)))]
    is_binary && push!(out, _definition(line, :($f(a::$like, b)), :(return $f($(as_expr(:a)), $(as_expr(:b))))))
    is_curried && push!(out, _curried(line, f, [:b], []))
    in_base || push!(out, :(export $name))
    return out
end
