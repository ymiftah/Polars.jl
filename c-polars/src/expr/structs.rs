use super::*;

try_expr_fn!(polars_expr_struct_field_by_name(a: Expr, name: *const u8, len: usize) => {
    let name = read_str(name, len)?;
    a.struct_().field_by_name(name)
});

try_expr_fn!(
    /// Stands for several columns, one for each of the fields. A name can be a regex, or `*` for all of them.
    polars_expr_struct_field_by_names(
        a: Expr,
        names: *const *const u8,
        lens: *const usize,
        n: usize,
    ) => {
        a.struct_().field_by_names(read_names(names, lens, n)?)
    }
);

try_expr_fn!(
    /// The fields with these names of the struct whose fields `polars_expr_struct_with_fields` changes.
    polars_expr_field(names: *const *const u8, lens: *const usize, n: usize) => {
        Expr::Field(read_names(names, lens, n)?.into())
    }
);

expr_fn!(polars_expr_struct_field_by_index(a: Expr, fieldidx: i64) => {
    a.struct_().field_by_index(fieldidx)
});

try_expr_fn!(polars_expr_struct_rename_fields(
    a: Expr,
    names: *const *const u8,
    lens: *const usize,
    num_names: usize,
) => {
    // `read_names` validates UTF-8 and returns the same error every peer function does;
    // `from_utf8_unchecked` in its place is UB on invalid input.
    let names = read_names(names, lens, num_names)?;
    a.struct_().rename_fields(names)
});

expr_fn!(polars_expr_struct_json_encode(expr: Expr) => expr.struct_().json_encode());

expr_fn!(
    /// Applies each of `fields` to the struct's selected field(s) in place (via `pl.field("x")...`
    /// inside each expression), leaving other fields untouched -- upstream `struct.with_fields`.
    polars_expr_struct_with_fields(
        a: Expr,
        fields: *const *const polars_expr_t,
        n_fields: usize,
    ) => {
        let fields = read_exprs(fields, n_fields);
        a.struct_().with_fields(fields)
    }
);

try_expr_fn!(polars_expr_struct_drop(
    a: Expr,
    names: *const *const u8,
    lens: *const usize,
    n: usize,
    strict: bool,
) => {
    a.struct_().drop(read_names(names, lens, n)?, strict)
});

expr_fn!(
    /// `polars_expr_struct_with_fields`, but the result only has the fields that `fields` makes.
    polars_expr_struct_eval(a: Expr, fields: *const *const polars_expr_t, n_fields: usize) => {
        a.struct_().eval(read_exprs(fields, n_fields))
    }
);
