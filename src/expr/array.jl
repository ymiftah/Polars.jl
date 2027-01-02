module Arrays
    import ..Polars
    using ..Polars: @curry, @wrap_simple_ops, @wrap_expr_method, API, Expr, ExprLike, _column_or_value, _names, cast, implode, Lists

    @wrap_simple_ops begin
        gen_impl_expr_arr!(polars_expr_arr_max, ArrayNameSpace::max, "Compute the maximum of the items in every subarray.")
        gen_impl_expr_arr!(polars_expr_arr_min, ArrayNameSpace::min, "Compute the minimum of the items in every subarray.")
        gen_impl_expr_arr!(polars_expr_arr_sum, ArrayNameSpace::sum, "Compute the sum of the items in every subarray.")
        gen_impl_expr_arr!(polars_expr_arr_to_list, ArrayNameSpace::to_list, "Cast the Array column to List column with the same inner data type. The functions of [`Lists`](@ref expr-list) take such a column.")
    end

    # Not in the block above, which would export them: these have names of `Polars` itself.
    @wrap_expr_method mean(expr::Expr) polars_expr_arr_mean "Compute the mean of the items in every subarray."
    @wrap_expr_method median(expr::Expr) polars_expr_arr_median "Compute the median of the items in every subarray."
    @wrap_expr_method arg_max(expr::Expr) polars_expr_arr_arg_max "Index of the maximum value in every subarray, counting from 0."
    @wrap_expr_method arg_min(expr::Expr) polars_expr_arr_arg_min "Index of the minimum value in every subarray, counting from 0."

    @wrap_expr_method lengths(expr::Expr) polars_expr_arr_len "Compute the length of every subarray. It is the same for all, and `missing` for a `missing` one."
    export lengths

    @wrap_expr_method std(expr::Expr; ddof::Integer = 1) polars_expr_arr_std "Compute the std of the items in every subarray, with `ddof` degrees of freedom subtracted." curried = true
    @wrap_expr_method var(expr::Expr; ddof::Integer = 1) polars_expr_arr_var "Compute the var of the items in every subarray, with `ddof` degrees of freedom subtracted." curried = true

    @wrap_expr_method first(expr::Expr) polars_expr_arr_first "First item of every subarray."
    @wrap_expr_method last(expr::Expr) polars_expr_arr_last "Last item of every subarray."
    @wrap_expr_method reverse(expr::Expr) polars_expr_arr_reverse "Reverse the items of every subarray."

    """
        unique(expr::Polars.Expr; maintain_order::Bool=false)::Polars.Expr
        unique(; maintain_order::Bool=false)::Base.Callable

    The unique items of every subarray, as a list, in any order. With `maintain_order`, they are in the order of their
    first occurrences, as with [`unique_stable`](@ref Polars.Arrays.unique_stable), which takes longer.
    """
    unique(expr::ExprLike; maintain_order::Bool = false) =
        maintain_order ? unique_stable(expr) : Expr(API.polars_expr_arr_unique(expr))
    @curry unique(; maintain_order::Bool = false)
    @wrap_expr_method unique_stable(expr::Expr) polars_expr_arr_unique_stable "Like [`unique`](@ref Polars.Arrays.unique), in the order of the first occurrences, which takes longer."
    @wrap_expr_method n_unique(expr::Expr) polars_expr_arr_n_unique "The number of unique items in every subarray."
    export unique_stable

    @wrap_expr_method any(expr::Expr; ignore_nulls::Bool = true) polars_expr_arr_any "Whether any item of every subarray is `true`. If `ignore_nulls` is `true` (default), nulls are skipped; if `false`, three-valued (Kleene) logic applies: the result is null if no item is `true` and one is null." curried = true
    @wrap_expr_method all(expr::Expr; ignore_nulls::Bool = true) polars_expr_arr_all "Whether all items of every subarray are `true`. If `ignore_nulls` is `true` (default), nulls are skipped; if `false`, three-valued (Kleene) logic applies: the result is null if no item is `false` and one is null." curried = true

    """
        sort(expr::Polars.Expr; descending::Bool=false, nulls_last::Bool=false)::Polars.Expr
        sort(; descending::Bool=false, nulls_last::Bool=false)::Base.Callable

    Sort the items of every subarray. `descending` can also be called `rev`.
    """
    sort(expr::ExprLike; rev::Bool = false, descending::Bool = rev, nulls_last::Bool = false) =
        Expr(API.polars_expr_arr_sort(expr, descending, nulls_last))
    sort(; options...) = expr -> sort(expr; options...)

    @wrap_expr_method get(expr::Expr, index::ColumnOrValue; null_on_oob::Bool = false) polars_expr_arr_get "Get items in every sub-array by index, which counts from 0, and from the end if it is negative. If `null_on_oob` is `false` (default), an index that is out of bounds raises an error; if `true`, it gives `missing`." curried = true

    @wrap_expr_method shift(expr::Expr, n::ColumnOrValue = 1) polars_expr_arr_shift "Shift the items of every sub-array by `n` (to the front if it is negative), filling the vacated positions with `missing`." curried = true

    @wrap_expr_method join(expr::Expr, separator::Expr; ignore_nulls::Bool = true) polars_expr_arr_join "Join all string items in a sub-array and place a separator between them. If `ignore_nulls` is `true` (default), nulls are skipped; if `false`, one null makes the whole result null. It is an error if the items aren't strings." curried = true

    @wrap_expr_method contains(expr::Expr, item::Expr; nulls_equal::Bool = true) polars_expr_arr_contains "Check if the sub-array contains specific element. If `nulls_equal` is `true` (default), an `item` that is null is found where a sub-array has a null." curried = true

    @wrap_expr_method count_matches(expr::Expr, element::Expr) polars_expr_arr_count_matches "Count how often the value produced by `element` occurs." curried = true
    export count_matches

    """
        dot(expr::Polars.Expr, other)::Polars.Expr

    Compute row-wise dot product with another Array: an expression or the name of a column, or a vector of numbers, which is the same for
    every row. Pairs in which an item is `missing` don't count. The result is `missing` if one of the arrays is.

    Note: integers wrap around if a product doesn't fit into their type. Cast both to a wider one first if it might not.
    """
    dot(expr::ExprLike, other) = Expr(API.polars_expr_arr_dot(expr, _column_or_value(other)))
    dot(expr::ExprLike, other::AbstractVector) = dot(expr, implode(convert(Expr, other)) |> Lists.to_array(length(other)))
    @curry dot(other)
    export dot

    """
        slice(expr::Polars.Expr, offset, length=nothing; as_array::Bool=false)::Polars.Expr
        slice(offset, length=nothing; as_array::Bool=false)::Base.Callable

    Slice every subarray: `length` items from `offset` on, which counts from 0, and from the end if it is
    negative. Without a `length`, these are all items up to the end. Both can be numbers, or expressions or
    names of columns with one for each row.

    The result is a list. With `as_array`, it is an array, and `offset` and `length` have to be numbers.

    Note: with `|>`, give the name of a column instead of an expression. What comes first in
    `slice(col("n"), 2)` is the column to slice.

    Note: with `as_array`, polars 0.55 raises an error if a subarray is `missing`. `Lists.to_array` works then:
    `expr |> Arrays.slice(1, 2) |> Lists.to_array(2)`.
    """
    function slice(expr::ExprLike, offset, length = nothing; as_array::Bool = false)
        length = something(length, typemax(Int64))
        return Expr(API.polars_expr_arr_slice(expr, _column_or_value(offset), _column_or_value(length), as_array))
    end
    slice(offset; as_array::Bool = false) = expr -> slice(expr, offset, nothing; as_array)
    slice(offset, length; as_array::Bool = false) = expr -> slice(expr, offset, length; as_array)

    """
        head(expr::Polars.Expr, n=5; as_array::Bool=false)::Polars.Expr
        head(n=5; as_array::Bool=false)::Base.Callable

    Get the head of every subarray: its first `n` items, as a list, or, with `as_array`, as an array. `n`
    has to be a number then. See the notes of [`slice`](@ref Polars.Arrays.slice).
    """
    head(expr::ExprLike, n = 5; as_array::Bool = false) = slice(expr, 0, n; as_array)
    head(n = 5; as_array::Bool = false) = expr -> head(expr, n; as_array)

    """
        tail(expr::Polars.Expr, n=5; as_array::Bool=false)::Polars.Expr
        tail(n=5; as_array::Bool=false)::Base.Callable

    Get the tail of every subarray: its last `n` items, as a list, or, with `as_array`, as an array. `n`
    has to be a number then. See the notes of [`slice`](@ref Polars.Arrays.slice).
    """
    tail(expr::ExprLike, n = 5; as_array::Bool = false) = slice(expr, _from_end(n), n; as_array)
    tail(n = 5; as_array::Bool = false) = expr -> tail(expr, n; as_array)

    # As a number, `as_array` can use it. An expression can be of an unsigned type, which has no negative.
    _from_end(n::Integer) = -Int64(n)
    _from_end(n) = 0 - cast(_column_or_value(n), Int64)

    """
        explode(expr::Polars.Expr; empty_as_null::Bool=false, keep_nulls::Bool=true)::Polars.Expr

    Returns a column with a separate row for every array element. This is [`Polars.explode`](@ref), which says what the options do.
    """
    explode(expr::ExprLike; options...) = Polars.explode(expr; options...)
    explode(; options...) = Polars.explode(; options...)

    """
        to_struct(expr::Polars.Expr, names=nothing)::Polars.Expr

    Convert every subarray into a `Struct` with one field for each item, called `names[i]`, or `field_0`,
    `field_1`, ... without `names`.
    """
    to_struct(expr::ExprLike, names::AbstractVector{<:AbstractString}) =
        Expr(API.polars_expr_arr_to_struct(expr, _names(names)...))
    to_struct(expr::ExprLike, ::Nothing = nothing) = to_struct(expr, String[])
    @curry to_struct(names::AbstractVector{<:AbstractString})
    export to_struct

    """
        apply(expr::Polars.Expr, evaluation; as_list::Bool=false)::Polars.Expr

    Run `evaluation` on the items of every subarray, which are [`element`](@ref Polars.element) in it. The
    result has as many items for every row, unless `as_list` is `true`, which gives lists:
    `col("x") |> Arrays.apply(element() |> drop_nulls; as_list = true)`. This is `arr.eval` of polars.

    Use [`Arrays.agg`](@ref Polars.Arrays.agg) if there is a single result for every subarray.
    """
    @wrap_expr_method apply(expr::Expr, evaluation::Expr; as_list::Bool = false) polars_expr_arr_eval curried = true

    """
        agg(expr::Polars.Expr, evaluation)::Polars.Expr

    Run `evaluation` on the items of every subarray, which are [`element`](@ref Polars.element) in it, and
    give its single result as it is, or a list if there are several.
    """
    @wrap_expr_method agg(expr::Expr, evaluation::Expr) polars_expr_arr_agg curried = true

    # What has the name of a function of `Base` or `Polars` isn't exported.
end # module Arrays

export Arrays
