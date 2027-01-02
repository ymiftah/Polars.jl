"""
    module Maps

The functions of Map columns, whose values are dictionaries with keys of one type and values of one type: `expr.map` in Python.

A value is read as a `Dict`. A vector of dictionaries becomes such a column if their keys aren't names, as in `[Dict(1 => "a")]`.
With names as keys they would be a struct, as in Python, unless `schema_overrides` of [`DataFrame`](@ref Polars.DataFrame)
says otherwise, or [`Lists.to_map`](@ref Polars.Lists.to_map) makes the column:

```julia
df = DataFrame((; m = [Dict("a" => 1, "b" => 2), Dict("b" => 3)]); schema_overrides = ["m" => Dict{String, Int64}])
select(df, col("m") |> Maps.get("a"))
```

Note: a `Dict` of Julia has no order. The functions here, and the files that polars writes, keep that of the column.
"""
module Maps
    using ..Polars: @wrap_expr_method, API, Expr, ExprLike

    @wrap_expr_method entries(expr::Expr) polars_expr_map_entries "Convert the map to a list of structs with the fields `key` and `value`, in the order of the entries. The inverse is [`Lists.to_map`](@ref Polars.Lists.to_map)."
    @wrap_expr_method keys(expr::Expr) polars_expr_map_keys "Get the keys of every map as a list, in the order of the entries."
    @wrap_expr_method values(expr::Expr) polars_expr_map_values "Get the values of every map as a list, in the order of the entries."
    @wrap_expr_method lengths(expr::Expr) polars_expr_map_lengths "Get the number of entries of every map."
    @wrap_expr_method contains_key(expr::Expr, key::Expr) polars_expr_map_contains_key "Check whether every map holds `key`, a value, which can be a string, or an expression. It is cast to the type of the keys, and a key that this can't represent exactly is absent." curried = true
    @wrap_expr_method get(expr::Expr, key::Expr) polars_expr_map_get "Look up `key`, a value, which can be a string, or an expression, in every map. Maps that don't hold it give `missing`. [`contains_key`](@ref Polars.Maps.contains_key) tells these from a key whose value is `missing`." curried = true

    # The rest has names of `Base`.
    export entries, lengths, contains_key
end # module Maps

export Maps
