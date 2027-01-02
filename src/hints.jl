# What to write instead, for the errors of code that is written as in py-polars or DataFrames.jl.

# ## `expr.sum()`, `df.shape`

const _NAMESPACES = (
    str = "Strings", dt = "Dt", list = "Lists", var"struct" = "Structs", meta = "Polars.Meta", name = nothing,
    arr = "Arrays", cat = "Categoricals", bin = "Binaries", map = "Maps",
)

const _FRAME_PROPERTIES = (
    shape = "size(df)", height = "size(df, 1)", width = "size(df, 2)", columns = "names(df)",
    schema = "Polars.schema(df)", dtypes = "Polars.schema(df).types",
)

# What to write for the methods of Python that have no function of their name here.
const _INSTEAD = (
    pipe = "`f(x)` or `x |> f`, for a function `f`", pipe_with_schema = "`f(lf, collect_schema(lf))`",
    eq = "`a == b`", ne = "`a != b`", lt = "`a < b`", le = "`a <= b`", gt = "`a > b`", ge = "`a >= b`",
    and_ = "`a & b`", or_ = "`a | b`", not_ = "`~a`", neg = "`-a`", truediv = "`a / b`", floordiv = "`fld(a, b)`",
    is_not_nan = "`~is_nan(expr)`", product = "`prod(expr)`", where = "`filter(expr, condition)`",
    map_rows = "`select(df, as_struct(col(\"*\")) |> map_elements(f))`", map_columns = "`with_columns(df, col(\"a\") |> map_batches(f))`",
    melt = "`unpivot(df, columns; index)`", with_row_count = "`with_row_index(df)`", extend = "`append(a, b)` or `concat([a, b])`",
    drop_in_place = "`drop(df, name)`", get_columns = "`[df[name] for name in names(df)]`", iter_columns = "`[df[name] for name in names(df)]`",
    get_column_index = "`findfirst(==(name), names(df))`", to_series = "`df[1]` or `df[name]`",
    to_list = "`collect(series)`", to_numpy = "`collect(series)`",
    row = "`df[i, :]`", rows = "`Tables.rowtable(df)`", iter_rows = "`Tables.rows(df)`",
    to_dict = "`Tables.columntable(df)`", to_arrow = "`Arrow.Table` of a file by `write_ipc`",
    to_pandas = "`DataFrames.DataFrame(df)`, or for a column `collect(series)`", corr = "`select(df, cor(col(\"a\"), col(\"b\")))`",
    with_columns_seq = "`with_columns`", select_seq = "`select`", show_graph = "`explain(lf)`",
    collect_async = "`Threads.@spawn collect(lf)`", serialize = "`sink_ipc` or `write_ipc` for the data",
    sql = "the functions of polars, or a query with DuckDB.jl", plot = "a package for plots, with `collect(series)` for its data",
    shrink_to_fit = "`rechunk(x)`", agg_groups = "`row_index()` in `agg`",
)

"""The error for a method of Python whose name isn't that of a function here, if it is one."""
function _no_function(name::Symbol)
    isdefined(Polars, name) && return nothing
    haskey(_INSTEAD, name) && throw(ArgumentError("Polars.jl has no `$name`: write $(_INSTEAD[name])"))
    throw(ArgumentError("Polars.jl has no function `$name`. See \"Differences from Python\" in the documentation for what there is instead"))
end

@noinline function _no_property(x::Union{Expr, Selector, Series}, name::Symbol)
    x, an_x = x isa Series ? ("series", "a Series") : ("expr", "an expression")
    haskey(_NAMESPACES, name) && throw(
        ArgumentError(
            _NAMESPACES[name] === nothing ?
                "Polars.jl has no `.$name` namespace, but plain functions: `prefix`, `suffix`, `keep_name`, `map_name`, `replace_name`, " *
                "`strip_name_prefix`, `strip_name_suffix`, `prefix_fields`, `suffix_fields`, `map_fields`, `to_uppercase` and `to_lowercase`" :
                "Polars.jl has modules for the namespaces of polars: write `$(_NAMESPACES[name]).f($x, ...)` " *
                "or `$x |> $(_NAMESPACES[name]).f(...)` for `$x.$name.f(...)`"
        )
    )
    _no_function(name)
    throw(
        ArgumentError(
            "$an_x has functions, not methods: write `$name($x, ...)` or `$x |> $name` for `$x.$name(...)`. " *
                "Some names differ from those of py-polars, see \"Differences from Python\" in the documentation"
        )
    )
end
@noinline function _no_property(df::Union{DataFrame, LazyFrame}, name::Symbol)
    frame = df isa DataFrame ? "DataFrame" : "LazyFrame"
    if haskey(_FRAME_PROPERTIES, name)
        instead = df isa DataFrame ? _FRAME_PROPERTIES[name] :
            replace(_FRAME_PROPERTIES[name], "Polars.schema(df)" => "collect_schema(lf)", "(df" => "(collect(lf)")
        throw(ArgumentError("a $frame has no property `$name`: write `$instead`"))
    end
    df isa DataFrame && String(name) in _column_names(df) &&
        throw(ArgumentError("a DataFrame has no property `$name`: write `df[\"$name\"]` for the column, or `col(\"$name\")` in a query"))
    _no_function(name)
    throw(
        ArgumentError(
            "a $frame has functions, not methods: write `$name(df, ...)` for `df.$name(...)`. " *
                "Some names differ from those of py-polars, see \"Differences from Python\" in the documentation"
        )
    )
end
@noinline _no_property(::Union{GroupBy, LazyGroupBy}, name::Symbol) = throw(
    ArgumentError("a group-by has functions, not methods: write `$name(group_by(df, ...), ...)` for `df.group_by(...).$name(...)`")
)

for T in (:Expr, :Selector, :DataFrame, :LazyFrame, :GroupBy, :LazyGroupBy, :Series)
    @eval @inline Base.getproperty(x::$T, name::Symbol) =
        hasfield(typeof(x), name) ? getfield(x, name) : _no_property(x, name)
end

# Without this, it would be a `MethodError`, for which Julia 1.12 looks for hints with `f == setindex!`. That `==` is
# ours if `f` is an expression, and throws, and showing its error showed the first one again, without an end.
(::ExprLike)(args...; options...) = throw(
    ArgumentError(
        "an expression isn't a function, and can't be called: write `a * (b + 1)` for a product, not `a(b + 1)`. And after " *
            "`|>`, a function can't take expressions as its arguments: write `over(x, col(\"g\"))`, or the name of the column, " *
            "`x |> over(\"g\")`, not `x |> over(col(\"g\"))`"
    )
)

# ## Functions of Base that polars has under another name, and arguments in the order or under the name of Python

const _OTHER_NAMES = Dict{Any, String}(
    isnan => "`is_nan(expr)`", isfinite => "`is_finite(expr)`", isinf => "`is_infinite(expr)`",
    length => "`len()` for the number of rows, and `count(expr)` for the number of values that aren't null",
    uppercase => "`Strings.uppercase(expr)`", lowercase => "`Strings.lowercase(expr)`",
    startswith => "`Strings.starts_with(expr, prefix)`", endswith => "`Strings.ends_with(expr, suffix)`",
    occursin => "`Strings.contains(expr, pattern)`", contains => "`Strings.contains(expr, pattern)`",
    strip => "`Strings.strip_chars(expr)`", split => "`Strings.split(expr, by)`",
    replace => "`Strings.replace(expr, pattern, value)` for text, and `Polars.replace(expr, old, new)` for values",
    (//) => "`fld(a, b)` for the floor division that is `//` in Python, and `a ÷ b` for the one that rounds towards zero",
    ismissing => "`is_null(expr)`", ifelse => "`when(condition, then, otherwise)`", clamp => "`clip(expr, low, high)`",
    getindex => "`get(expr, 0)` for the first value, and `gather(expr, [0, 2])` or `slice(expr, 0, 2)` for several. " *
        "`Lists.get(expr, 0)` is the first value of each list. These functions count from 0",
)

# For these, Julia gets further than it should, and fails with an error about something else, or not at all.
for (m, f, instead) in (
        [(Dates, f, "`Dt.$f(expr)`") for f in (:year, :quarter, :month, :week, :day, :hour, :minute, :second, :millisecond, :microsecond, :nanosecond)]...,
        (Dates, :dayofweek, "`Dt.weekday(expr)`"), (Dates, :dayofyear, "`Dt.ordinal_day(expr)`"),
        (Dates, :daysinmonth, "`Dt.days_in_month(expr)`"), (Dates, :isleapyear, "`Dt.is_leap_year(expr)`"),
        (Base, :cumsum, "`cum_sum(expr)`"), (Base, :cumprod, "`cum_prod(expr)`"),
        (Base, :lpad, "`Strings.pad_start(expr, length, fill)`"), (Base, :rpad, "`Strings.pad_end(expr, length, fill)`"),
    )
    # `lpad` and `rpad` of Julia have types for the length and the text.
    for args in (f in (:lpad, :rpad) ? ([:(n::Integer)], [:(n::Integer), :(p::Union{AbstractChar, AbstractString})]) : ([:(args...)],))
        @eval $m.$f(::ExprLike, $(args...); options...) =
            throw(ArgumentError($("`$f` is a function of Julia for values. For an expression, it is $instead")))
    end
end

"""What to write for a keyword that `f` doesn't have, or `nothing`."""
function _instead_of_keyword(f, keyword::Symbol)
    name = f isa Function ? nameof(f) : :f
    keyword in (:subset, :columns) && return "the columns as arguments: `$name(df, \"a\", \"b\")`"
    keyword === :how && f ∉ (concat, unstack, update) && return "one function for each kind of join: `innerjoin`, `leftjoin`, `rightjoin`, " *
        "`outerjoin`, `semijoin`, `antijoin` and `crossjoin`"
    keyword === :min_periods && return "`min_samples`"
    keyword === :corrected && return "`ddof`, which is 1 by default, and 0 for `corrected = false`"
    keyword === :aggregate_function && return "`agg`, as in `agg = :sum`"
    keyword === :return_dtype && return "`return_type`, a Julia type such as `Int64`"
    keyword === :interpolation && return "`method`, as in `method = :linear`"
    keyword === :allow_missing_columns && return "`missing_columns = :insert`"
    keyword === :allow_extra_columns && return "`extra_columns = :ignore`"
    keyword in (:missing_is_null, :missing_utf8_is_empty_string) && return "`empty_string_is_null`, which is `true` by default"
    keyword in (:rechunk, :cache) && return "the result is the same without it"
    return nothing
end

"""Whether `f` has this keyword for such arguments, so that it is something else about the call that is wrong."""
_has_keyword(f, argtypes, keyword::Symbol) = any(m -> keyword in Base.kwarg_decl(m), methods(f, Tuple{argtypes...}))

"""Whether we have a method `f(expr, args...; keywords...)`, for the `args` of a call without an expression."""
function _is_for_an_expression(f, argtypes, keywords)
    signature = Tuple{Expr, argtypes...}
    return hasmethod(f, signature, Tuple(keywords)) && Base.moduleroot(which(f, signature).module) === Polars
end

"""An argument as in the call that is suggested, or `...` if it is long."""
function _short(x)
    text = x isa Union{Number, AbstractString, Symbol, Pair, AbstractVector} ? repr(x; context = :limit => true) : "..."
    return length(text) > 40 ? "..." : text
end

_is_polars_type(T) = T isa Type && T <: Union{ExprLike, DataFrame, LazyFrame, GroupBy, LazyGroupBy}
_is_frame_type(T) = T isa Type && T <: Union{DataFrame, LazyFrame}

function _method_hint(io::IO, exc, argtypes, kwargs)
    f = exc.f
    argtypes = collect(Any, argtypes)
    # `eval` is a name that each module of Julia has already.
    (f === Lists.eval || f === Arrays.eval || f === Structs.eval) && return print(io, "\n\nThe `eval` of polars is called `apply` here: `Lists.apply(expr, element() * 2)`.")
    if f isa Union{Number, AbstractString, Missing} && length(argtypes) == 1 && argtypes[1] isa Type && argtypes[1] <: ExprLike
        return print(
            io, "\n\nWhat comes after `|>` has to be a function, and this is the value `$(_short(f))`. Functions of Julia, such as " *
                "`round` and `trunc`, have no piped form with arguments: write `round(expr, 2)`, not `expr |> round(2)`."
        )
    end
    f isa Function && nameof(f) === :promote_valuetype && isempty(argtypes) && # which `replace(pair)` of `Base` calls
        return print(io, "\n\n`replace` has no piped form, as it is a function of Julia. For an expression, write `replace(expr, old => new)`.")
    if f === Base.time && !isempty(argtypes) && !any(_is_polars_type, argtypes)
        call = exc.args isa Tuple ? join(map(_short, exc.args), ", ") : "9, 30"
        return print(
            io, "\n\n`time` is the clock of Julia, and only takes the parts of a time if one of them is an expression. " *
                "Without any, write `Polars.time($call)`."
        )
    end
    # `filter` of `Base`, which takes any kind of vector that ours doesn't, calls the frame with each value.
    f isa Union{DataFrame, LazyFrame} && length(argtypes) == 1 && argtypes[1] isa Type && argtypes[1] <: Union{Missing, Bool} &&
        return print(io, "\n\nThe condition for `filter` is an expression. For a vector with a `Bool` for each row, write `filter(df, lit(mask))`.")
    # Not an object that was called by mistake, such as a frame.
    f isa Union{Function, Type} || return nothing
    if f isa Function && exc.args isa Tuple && !any(_is_polars_type, argtypes) && _is_for_an_expression(f, argtypes, first.(collect(kwargs)))
        # There are only the types of the keywords here.
        name, options = nameof(f), join(("$keyword = ..." for (keyword, _) in kwargs), ", ")
        call = "$name(expr" * join(", " * _short(x) for x in exc.args) * (isempty(options) ? "" : "; $options") * ")"
        return print(
            io, "\n\n", isempty(argtypes) && isempty(options) ? "For an expression, write `expr |> $name`, without `()`." :
                "`$name` has no piped form with these arguments. For an expression, write `$call`."
        )
    end
    in_polars = f isa Function && parentmodule(f) in (Polars, Strings, Dt, Lists, Arrays, Structs, Categoricals, Binaries, Maps, Selectors, Meta)
    any(_is_polars_type, argtypes) || in_polars || return nothing
    hints = String[]
    for (keyword, _) in kwargs
        instead = _instead_of_keyword(f, keyword)
        instead === nothing || _has_keyword(f, argtypes, keyword) || push!(hints, "Polars.jl has no `$keyword`, but $instead.")
    end
    is_expr(i) = checkbounds(Bool, argtypes, i) && argtypes[i] isa Type && argtypes[i] <: ExprLike
    if f === log && is_expr(1)
        push!(hints, "The base comes first, as for numbers in Julia: `log(10, expr)`, or `log(expr; base = 10)`.")
    elseif f === isless && (is_expr(1) || is_expr(2))
        push!(hints, "For expressions, it is `max_horizontal(a, b)` and `min_horizontal(a, b)`.")
    elseif any(is_expr, eachindex(argtypes)) && haskey(_OTHER_NAMES, f)
        push!(hints, "For an expression, it is $(_OTHER_NAMES[f]).")
    elseif any(_is_frame_type, argtypes)
        if DataFrame in argtypes && LazyFrame in argtypes
            push!(hints, "The frames have to be of the same kind: `lazy(df)` makes a `LazyFrame` of a `DataFrame`, and `collect(lf)` the reverse.")
        elseif f === length || f === iterate || f === eachrow || f === isempty || f === first || f === last
            push!(
                hints, "A frame isn't a collection of its rows: `size(df, 1)` is their number, `head(df, n)` and " *
                    "`tail(df, n)` the first and the last, and `Tables.rows(df)` loops over them. What `sum`, `maximum` and " *
                    "others compute of each column is `select(df, col(\"*\") |> maximum)`."
            )
        elseif f === join
            push!(hints, "The joins of frames are `innerjoin(left, right, \"key\")`, `leftjoin`, `rightjoin`, `outerjoin`, `semijoin`, `antijoin` and `crossjoin`.")
        elseif f === Base.rename
            push!(
                hints, "The new names are pairs, `rename(df, \"a\" => \"x\", \"b\" => \"y\")`, a dictionary, or a function, " *
                    "which comes first: `rename(uppercase, df)`."
            )
        elseif f === filter
            push!(hints, "A condition is an expression, and comes after the frame: `filter(df, col(\"a\") == 1)`.")
        elseif f === setindex! || endswith(string(nameof(f)), '!')
            push!(
                hints, "A frame doesn't change. Each function returns a new one: `df = with_columns(df; c = col(\"a\") * 2)` or " *
                    "`df = with_columns(df, Series(\"c\", values))` for another column, and `df = concat([df, other])` for more rows."
            )
        end
    elseif in_polars && f in (select, with_columns, agg, group_by, drop, drop_nulls, explode, unpivot, pivot)
        push!(
            hints, "What `$(nameof(f))` works on is its first argument: `$(nameof(f))(x, ...)`. A pipeline is " *
                "`x |> x -> $(nameof(f))(x, ...)`, or `@chain x begin $(nameof(f))(...) end` with Chain.jl."
        )
    elseif f === col && any(T -> T isa Type && T <: Integer, argtypes)
        push!(hints, "`nth(0)` is the first column.")
    elseif is_expr(1) && f isa Function && _is_for_an_expression(f, argtypes, first.(collect(kwargs))) &&
            !hasmethod(f, Tuple{Nothing, argtypes...}) # `join_asof` takes anything, to say what is wrong itself
        name, options = nameof(f), join(("$keyword = ..." for (keyword, _) in kwargs), ", ")
        options = isempty(options) ? "" : "; $options"
        arguments = join((is_expr(i) ? "col(...)" : "..." for i in eachindex(argtypes)), ", ")
        push!(
            hints, "After `|>`, a function can't take expressions as its arguments: write `$name(expr, $arguments$options)`, " *
                "not `expr |> $name($arguments$options)`, or give the name of the column there."
        )
    elseif f === len
        push!(hints, "`len()` is the number of rows, and `count(expr)` the number of values of a column that aren't null.")
    end
    for hint in hints
        print(io, "\n\n", hint)
    end
    return nothing
end
