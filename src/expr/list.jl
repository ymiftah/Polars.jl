module Lists
    import ..Polars
    using ..Polars: @curry, @wrap_simple_ops, @wrap_expr_method, concat_list, element, implode, API, ColId, Expr, ExprLike, OptionName, Series, _as_expr, _list_of, _names

    @wrap_simple_ops begin
        gen_impl_expr_list!(polars_expr_list_lengths, ListNameSpace::lengths, "Length of each list in `expr` (`null` list entries count, and a `null` list itself gives a `null` length -- an empty list gives `0`).")
        gen_impl_expr_list!(polars_expr_list_max, ListNameSpace::max, "Maximum value within each list of `expr`.")
        gen_impl_expr_list!(polars_expr_list_min, ListNameSpace::min, "Minimum value within each list of `expr`.")
        gen_impl_expr_list!(polars_expr_list_arg_max, ListNameSpace::arg_max, "Index of the maximum value within each list of `expr`, counting from 0.")
        gen_impl_expr_list!(polars_expr_list_arg_min, ListNameSpace::arg_min, "Index of the minimum value within each list of `expr`, counting from 0.")
        gen_impl_expr_list!(polars_expr_list_sum, ListNameSpace::sum, "Sum of the values within each list of `expr`.")
        gen_impl_expr_list!(polars_expr_list_mean, ListNameSpace::mean, "Mean of the values within each list of `expr`.")
        gen_impl_expr_list!(polars_expr_list_reverse, ListNameSpace::reverse, "Reverses the element order within each list of `expr` (the list count/row order is unchanged -- compare the top-level [`reverse`](@ref), which reverses row order).")
        gen_impl_expr_list!(polars_expr_list_unique_stable, ListNameSpace::unique_stable, "Like [`unique`](@ref), but preserves each element's first-occurrence order within the list (more expensive).")
        gen_impl_expr_list!(polars_expr_list_first, ListNameSpace::first, "First element of each list in `expr`.")
        gen_impl_expr_list!(polars_expr_list_last, ListNameSpace::last, "Last element of each list in `expr`.")
        gen_impl_expr_list!(polars_expr_list_median, ListNameSpace::median, "Median of the values within each list of `expr`.")
        gen_impl_expr_list!(polars_expr_list_drop_nulls, ListNameSpace::drop_nulls, "Removes `null` elements from each list of `expr`, shortening the lists.")
        gen_impl_expr_list!(polars_expr_list_n_unique, ListNameSpace::n_unique, "Counts the number of distinct elements within each list of `expr` (`null` counts as one distinct value).")

        gen_impl_expr_binary_list!(polars_expr_list_union, ListNameSpace::union, "Set union between each row's list in `a` and the corresponding list in `b`."; curried = true)
        gen_impl_expr_binary_list!(polars_expr_list_set_difference, ListNameSpace::set_difference, "Set difference (elements in `a`'s list but not `b`'s) between each row's lists."; curried = true)
        gen_impl_expr_binary_list!(polars_expr_list_set_intersection, ListNameSpace::set_intersection, "Set intersection between each row's list in `a` and the corresponding list in `b`."; curried = true)
        gen_impl_expr_binary_list!(polars_expr_list_set_symmetric_difference, ListNameSpace::set_symmetric_difference, "Set symmetric difference (elements in exactly one of the two lists) between each row's lists."; curried = true)
    end

    # A vector is one list, the same for every row. `convert(Expr, ::AbstractVector)` has a row for each value.
    for f in (:union, :set_difference, :set_intersection, :set_symmetric_difference)
        @eval $f(a::ExprLike, b::Union{AbstractVector, AbstractSet}) = $f(a, implode(convert(Expr, collect(b))))
        @eval $f(a::ExprLike, b::Series) = $f(a, _list_of(b))
        @eval $f(a::ExprLike, b::ColId) = $f(a, _as_expr(b))
    end

    """
        concat(expr::Polars.Expr, others...)::Polars.Expr
        concat(others...)::Base.Callable

    Concat the lists of several columns, row by row, as [`concat_list`](@ref) does. `others` are expressions or names of columns, a
    vector of them, or a vector of values, which is one list for every row.

    Note: after `|>`, there are no expressions: write `Lists.concat(a, b)` for these.
    """
    concat(expr::ExprLike, others...) = concat_list(expr, others...)
    concat(expr::ExprLike, others::AbstractVector{<:Union{ColId, ExprLike, Series}}) = concat_list(expr, others...)
    concat(expr::ExprLike, other::AbstractVector) = concat_list(expr, _list_of(other))
    concat(expr::ExprLike, other::Series) = concat_list(expr, other)
    concat(other::Union{ColId, AbstractVector}, others...) = expr -> concat(expr, other, others...)

    # Not in the block above, which would export them: `Polars` itself has a `head`, a `tail` and a `shift`.
    """
        head(expr::Polars.Expr, n=5)::Polars.Expr

    First `n` elements of each list in `expr` (fewer if the list is shorter than `n`).
    """
    @wrap_expr_method head(expr::Expr, n::ColumnOrValue = 5) polars_expr_list_head curried = true

    """
        tail(expr::Polars.Expr, n=5)::Polars.Expr

    Last `n` elements of each list in `expr` (fewer if the list is shorter than `n`). Complements
    [`head`](@ref).
    """
    @wrap_expr_method tail(expr::Expr, n::ColumnOrValue = 5) polars_expr_list_tail curried = true

    """
        shift(expr::Polars.Expr, n=1)::Polars.Expr

    Shifts each list's elements by `n` (negative shifts up), filling vacated positions with
    `null` -- the per-list analogue of the top-level [`shift`](@ref).
    """
    @wrap_expr_method shift(expr::Expr, n::ColumnOrValue = 1) polars_expr_list_shift curried = true

    @wrap_expr_method get(expr::Expr, index::ColumnOrValue; null_on_oob::Bool = false) polars_expr_list_get "Get items in every sublist by index, which counts from 0, and from the end if it is negative. If `null_on_oob` is `false` (default), an out-of-bounds index raises an error; if `true`, it returns `null` instead (more expensive, per the polars documentation)." curried = true

    """
        gather(expr::Polars.Expr, index; null_on_oob::Bool=false)::Polars.Expr

    Gathers each list's elements at the (per-list) positions in `index`. Distinct from the top-level
    [`gather`](@ref) (row-level gather across the whole column) -- this indexes *within* each row's
    own list.

    `index` is an integer or a vector of integers, which apply to every list, or a List-typed expression
    with the positions of each row (another `Lists`-namespace result, say). Passing a non-list expression
    like `lit([0, -1])` still works but prints an upstream deprecation warning (`list.gather with a flat
    datatype is deprecated`).
    """
    @wrap_expr_method gather(expr::Expr, index::ColumnOrValue; null_on_oob::Bool = false) polars_expr_list_gather curried = true
    gather(expr::ExprLike, index::AbstractVector{<:Union{Missing, Integer}}; kw...) =
        gather(expr, implode(convert(Expr, index)); kw...)
    gather(expr::ExprLike, index::Integer; kw...) = gather(expr, [index]; kw...)

    @wrap_expr_method gather_every(expr::Expr, n::ColumnOrValue; offset::ColumnOrValue = 0) polars_expr_list_gather_every "Within each list of `expr`, keeps every `n`-th element starting at `offset`. Distinct from the top-level [`gather_every`](@ref) (row-level, across the whole column)." curried = true
    gather_every(expr::ExprLike, n, offset) = gather_every(expr, n; offset)
    gather_every(n::Union{Integer, ColId}, offset) = gather_every(n; offset)

    """
        sample_n(expr::Polars.Expr, n; with_replacement::Bool=false, shuffle::Bool=false,
                  seed::Union{Nothing,Integer}=nothing)::Polars.Expr

    Randomly samples `n` elements from each list of `expr`.
    """
    @wrap_expr_method sample_n(
        expr::Expr, n::ColumnOrValue; with_replacement::Bool = false, shuffle::Bool = false,
        seed::Union{Nothing, Integer} = nothing
    ) polars_expr_list_sample_n curried = true

    """
        sample_fraction(expr::Polars.Expr, fraction; with_replacement::Bool=false, shuffle::Bool=false,
                         seed::Union{Nothing,Integer}=nothing)::Polars.Expr

    Randomly samples a `fraction` of each list's elements from `expr`.
    """
    @wrap_expr_method sample_fraction(
        expr::Expr, fraction::ColumnOrValue; with_replacement::Bool = false, shuffle::Bool = false,
        seed::Union{Nothing, Integer} = nothing
    ) polars_expr_list_sample_fraction curried = true
    export sample_fraction

    @wrap_expr_method contains(expr::Expr, other::Expr; nulls_equal::Bool = true) polars_expr_list_contains "Check if the list array contains an element. If `nulls_equal` is `true` (default), `null` values are considered equal for the containment check." curried = true

    @wrap_expr_method count_matches(expr::Expr, element::Expr) polars_expr_list_count_matches "Counts occurrences of `element` within each list of `expr`." curried = true
    export count_matches

    """
        sort(expr::Polars.Expr; descending::Bool=false, nulls_last::Bool=false)::Polars.Expr
        sort(; descending::Bool=false, nulls_last::Bool=false)::Base.Callable

    Sorts the elements within each list of `expr` independently (list order/row count is unchanged -- compare the top-level `sort` (see [DataFrame](@ref)/[LazyFrame](@ref)), which reorders whole rows instead). `descending` can also be called `rev`.
    """
    sort(expr::ExprLike; rev::Bool = false, descending::Bool = rev, nulls_last::Bool = false) =
        Expr(API.polars_expr_list_sort(expr, descending, nulls_last))
    sort(; options...) = expr -> sort(expr; options...)

    @wrap_expr_method join(expr::Expr, separator::Expr; ignore_nulls::Bool = true) polars_expr_list_join "Joins the string elements of each list in `expr` into a single string, separated by `separator`. If `ignore_nulls` is `true` (default), `null` elements are skipped; if `false`, a `null` element makes that list's whole result `null` instead. Distinct from [`Strings.join`](@ref Polars.Strings.join) (an aggregation across *all* rows into one value) -- this joins each row's own list independently." curried = true

    @wrap_expr_method slice(expr::Expr, offset::ColumnOrValue, length::ColumnOrValue = missing) polars_expr_list_slice "Extracts a sublist of each list in `expr`, starting at `offset` (0-indexed; negative indexes from the end of the list) with the given `length`, or up to the end of the list without one. See [`Lists.head`](@ref Polars.Lists.head) and `Lists.tail` for the fixed-endpoint special cases.\n\nNote: with `|>`, `offset` can't be an expression. What comes first in `slice(col(\"n\"), 2)` is the column to slice." curried = true
    export slice

    """
        diff(expr::Polars.Expr, n=1; null_behavior::Symbol=:ignore)::Polars.Expr

    Computes the first discrete difference between shifted elements within each list of `expr`
    (`expr[i] - expr[i - n]`, per list). `null_behavior` is one of `:ignore` (default, pads the
    first `n` elements of each list with `null`) or `:drop` (drops the first `n` elements instead,
    shortening each list).
    """
    @wrap_expr_method diff(expr::Expr, n::Integer = 1; null_behavior::OptionName = :ignore) polars_expr_list_diff curried = true

    # `n_unique` and the four set operations are exported by `@wrap_simple_ops` itself (generated in
    # the block at the top of this file), so they are deliberately absent from the manual lists here;
    # `slice` is already exported above.

    @wrap_expr_method any(expr::Expr; ignore_nulls::Bool = true) polars_expr_list_any "Whether any element within each list of `expr` is `true`. If `ignore_nulls` is `true` (default), `null` elements are skipped; if `false`, three-valued (Kleene) logic applies: a list with no `true` element but at least one `null` gives `null` instead of `false`." curried = true

    @wrap_expr_method all(expr::Expr; ignore_nulls::Bool = true) polars_expr_list_all "Whether every element within each list of `expr` is `true`. If `ignore_nulls` is `true` (default), `null` elements are skipped; if `false`, three-valued (Kleene) logic applies: a list with no `false` element but at least one `null` gives `null` instead of `true`." curried = true

    """
        unique(expr::Polars.Expr; maintain_order::Bool=false)::Polars.Expr
        unique(; maintain_order::Bool=false)::Base.Callable

    Distinct elements within each list of `expr`, in any order. With `maintain_order`, they are in the order of their
    first occurrences, as with [`unique_stable`](@ref), which takes longer.
    """
    unique(expr::ExprLike; maintain_order::Bool = false) =
        maintain_order ? unique_stable(expr) : Expr(API.polars_expr_list_unique(expr))
    @curry unique(; maintain_order::Bool = false)

    """
        std(expr::Polars.Expr; ddof::Integer=1)::Polars.Expr

    Standard deviation of the values within each list of `expr`, with `ddof` degrees of freedom
    subtracted.
    """
    @wrap_expr_method std(expr::Expr; ddof::Integer = 1) polars_expr_list_std curried = true

    """
        var(expr::Polars.Expr; ddof::Integer=1)::Polars.Expr

    Variance of the values within each list of `expr`, with `ddof` degrees of freedom subtracted.
    """
    @wrap_expr_method var(expr::Expr; ddof::Integer = 1) polars_expr_list_var curried = true

    # Named `apply` rather than upstream's `eval` -- `eval`/`include` are reserved per-module names
    # in Julia and cannot be redefined. `reverse`/`unique`/`unique_stable` above are built from this
    # internally.
    @wrap_expr_method apply(expr::Expr, evaluation::Expr) polars_expr_list_eval "Runs `evaluation` once per row, with [`element`](@ref) bound to that row's list values, staying list-shaped -- e.g. `col(\"x\") |> Lists.apply(element() |> unique)`. For a per-row *reduction* to a single scalar, prefer a dedicated function ([`any`](@ref)/[`all`](@ref)/[`n_unique`](@ref)) or [`agg`](@ref Polars.Lists.agg) instead -- `apply` always keeps the list shape even when `evaluation` itself produces one value per row (e.g. `x |> Lists.apply(element() |> all)` gives a length-1 list per row, not a bare `Bool`)." curried = true

    @wrap_expr_method agg(expr::Expr, evaluation::Expr) polars_expr_list_agg "Like [`apply`](@ref Polars.Lists.apply), but `evaluation` is expected to reduce to a single scalar per row and the result is unwrapped to that scalar. `any`/`all`/`n_unique` above are the dedicated form of this for their own reducers; `agg` is for anything else that doesn't have one." curried = true

    """
        filter(expr::Polars.Expr, predicate::Polars.Expr)::Polars.Expr

    Filter elements in each list by a boolean expression, in which [`element`](@ref) stands for them:
    `col("x") |> Lists.filter(element() > 2)`.
    """
    filter(expr::ExprLike, predicate::ExprLike) = apply(expr, Base.filter(element(), predicate))
    filter(predicate::ExprLike) = expr -> filter(expr, predicate)

    """
        item(expr::Polars.Expr; allow_empty::Bool=false)::Polars.Expr

    Get the single value of each list. A list with several values is an error, and so is an empty one, unless
    `allow_empty` is `true`, which gives `null` for it.
    """
    item(expr::ExprLike; allow_empty::Bool = false) = agg(expr, Polars.item(element(); allow_empty))
    item(; allow_empty::Bool = false) = expr -> item(expr; allow_empty)

    """
        explode(expr::Polars.Expr; empty_as_null::Bool=false, keep_nulls::Bool=true)::Polars.Expr

    Returns a column with a separate row for every list element. This is [`Polars.explode`](@ref), which says what the options do.
    """
    explode(expr::ExprLike; options...) = Polars.explode(expr; options...)
    explode(; options...) = Polars.explode(; options...)

    """
        to_array(expr::Polars.Expr, width::Integer)::Polars.Expr

    Converts a `List`-typed `expr` to a fixed-width `Array` column of the given `width` (every row's
    list must have exactly `width` elements).

    Note: each value of an `Array` column is read as a `Vector`, like that of a `List` column.
    """
    @wrap_expr_method to_array(expr::Expr, width::Integer) polars_expr_list_to_array curried = true
    export to_array

    """
        to_struct(expr::Polars.Expr, fields)::Polars.Expr
        to_struct(expr::Polars.Expr; fields)::Polars.Expr
        to_struct(expr::Polars.Expr; upper_bound::Integer, fields=nothing)::Polars.Expr

    Converts a `List`-typed `expr` to a `Struct` column, one field per list position. `fields` are their names, or a
    function that returns the name for a position, counting from 0. Without them, the names are `field_0`, `field_1`, ...
    for the first `upper_bound` positions. The number of fields has to be known before the query runs: a row whose list is
    shorter gets `missing` for the missing trailing fields; the extra elements of a longer one are dropped.
    """
    to_struct(expr::ExprLike, names::AbstractVector{<:ColId}) = Expr(API.polars_expr_list_to_struct(expr, _names(names)...))
    function to_struct(expr::ExprLike; fields = nothing, upper_bound::Union{Nothing, Integer} = nothing)
        fields isa AbstractVector && return to_struct(expr, fields)
        upper_bound === nothing && throw(
            ArgumentError("to_struct: the names of the `fields` or their number, `upper_bound`, are needed before the query runs")
        )
        name = something(fields, i -> "field_$i")
        return to_struct(expr, String[String(name(i)) for i in 0:(upper_bound - 1)])
    end
    to_struct(names::AbstractVector{<:ColId}) = expr -> to_struct(expr, names)
    to_struct(; options...) = expr -> to_struct(expr; options...)
    @wrap_expr_method to_map(expr::Expr) polars_expr_list_to_map "Convert the list of structs with the fields `key` and `value`, and no others, to a map, for the functions of [`Maps`](@ref expr-map). Keys must not be `missing`. Of several with the same one in a list, the value of the last one is taken. The inverse is [`Maps.entries`](@ref Polars.Maps.entries)."
    export to_map

    export to_struct

    # `get`/`contains`/`head` are intentionally not exported -- they collide with
    # `Base.get`/`Base.contains`/`Polars.head` respectively, and are designed for qualified use
    # (`Lists.get`, etc.); `using Polars.Lists` would otherwise clash with those. `tail`/`shift`/
    # `sample_n`/`sort`/`join`/`union`/`std`/`var`/`apply`/`agg`/`gather`/`gather_every` follow the
    # same rule (each collides with either `Base` or a top-level `Polars` export of the same name).
end # module Lists

export Lists
