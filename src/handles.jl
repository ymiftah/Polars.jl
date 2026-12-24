# What every wrapper around a Rust-owned handle (`DataFrame`, `LazyFrame`, `LazyGroupBy`,
# `Series`, `Expr`, `Value`) shares: how its pointer is read and how it is destroyed. The Rust side
# dereferences handle arguments unchecked, so a null or dangling pointer reaching a ccall is a
# segfault, not an error -- these two functions are what keeps one from getting there.
#
# Each of those types also defines `Base.deepcopy_internal(x, ::IdDict) = x`. The default would
# copy the raw pointer into a second object that neither owns nor roots what it points to, and so
# dangles as soon as the original is collected. Returning `x` is a correct deep copy because a
# handle is immutable as far as any caller can observe: every verb returns a new one.

"""
    _handle_ptr(x)

The Rust pointer `x` owns, or an error if it does not own one any more. Always read a handle's
pointer through this (or through `unsafe_convert`, which calls it), never as `x.ptr`: the field is
null after `finalize(x)`, and also in a handle restored from a package image (a module-level
`const c = col("a")` in a precompiled package) or by `Serialization`, since Julia writes every
`Ptr` out as null.
"""
@inline function _handle_ptr(x)
    ptr = x.ptr
    ptr == C_NULL && _throw_empty_handle(x)
    return ptr
end

@noinline _throw_empty_handle(x) = error(
    "this $(nameof(typeof(x))) no longer holds any polars data: it was either finalized, or " *
        "restored from a precompiled package or by deserialization, neither of which can carry " *
        "polars data over. Create it at run time instead, e.g. inside a function or in the " *
        "module's `__init__` rather than as a module-level `const`."
)

"""
    _own_handle!(destroy, x)

Registers the finalizer that hands `x`'s pointer to `destroy`, and returns `x`. The field is nulled
first, so that using `x` after an explicit `finalize(x)` raises (see `_handle_ptr`) instead of
reading freed memory.
"""
function _own_handle!(destroy, x)
    return finalizer(x) do x
        ptr = x.ptr
        x.ptr = C_NULL
        destroy(ptr)
    end
end
