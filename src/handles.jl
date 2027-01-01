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

# `ccall` turns any array into a pointer to its values, and a string into one to its text. The Rust side would take these
# for a handle, and crash.
for (handle, T) in (
        :polars_expr_t => "Polars.Expr", :polars_dataframe_t => "DataFrame", :polars_lazy_frame_t => "LazyFrame",
        :polars_lazy_group_by_t => "LazyGroupBy", :polars_series_t => "Series", :polars_value_t => "Polars.Value",
    )
    for V in (
            :Array, :GenericMemory, :AbstractArray, :AbstractString, :(Base.RefValue),
            # `Base` and LinearAlgebra have methods for these. Without ours, the call would be ambiguous.
            :(Base.CodeUnits{$handle}), :(Base.ReinterpretArray{$handle}), :(Base.ReshapedArray{$handle}), :(PermutedDimsArray{$handle}),
            :(LinearAlgebra.Adjoint{<:Real, <:AbstractVecOrMat}), :(LinearAlgebra.Transpose{<:Any, <:AbstractVecOrMat}),
        )
        @eval Base.cconvert(::Type{Ptr{$handle}}, x::$V) = _throw_no_handle(x, $T)
    end
end
@noinline _throw_no_handle(x, T) = throw(ArgumentError("expected a `$T`, not a value of type `$(typeof(x))`"))

@noinline _throw_empty_handle(x) = error(
    "this $(nameof(typeof(x))) no longer holds any polars data: it was either finalized, or " *
        "restored from a precompiled package or by deserialization, neither of which can carry " *
        "polars data over. Create it at run time instead, e.g. inside a function or in the " *
        "module's `__init__` rather than as a module-level `const`."
)

# Whether Julia is ending, so that nothing is freed any more. It then runs the finalizers of all objects, also of those
# that other tasks go on using. And after a signal, such as Ctrl-C in a script, it runs them wherever its main thread was,
# also inside of `free`, where freeing anything can wait for a lock that this thread has itself.
const ENDING = Threads.Atomic{Bool}(false)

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
        ENDING[] || destroy(ptr)
    end
end

const LIBRARY = Base.OncePerProcess{Ptr{Cvoid}}(() -> Libdl.dlopen(API.libpolars))
"""
Whether libpolars has the function `name`. `main` runs with the released library, which can be older, and what worked
with it has to go on working.
"""
_in_library(name::Symbol) = Libdl.dlsym(LIBRARY(), name; throw_error = false) !== nothing

# The memory polars held after the last garbage collection asked for below, in bytes.
const MEMORY_AFTER_GC = Threads.Atomic{Int}(0)
# Whether a task is in the function below. Not a lock, because holding one keeps Julia from running
# finalizers, and it is these that free the memory.
const CHECKING_MEMORY = Threads.Atomic{Bool}(false)
# How many more bytes are worth a collection. Asking for the memory of the machine reads files.
const MEMORY_STEP = Base.OncePerProcess{Int}(() -> min(2^29, Int(Sys.total_memory() ÷ 16)))

"""
    _collect_garbage_if_memory_grew()

Collects garbage if polars has come to hold a lot more memory than after the last time. To Julia's
garbage collector a frame is a few bytes, however much memory polars holds for it. A loop that
computes one large frame after another would run out of memory without a single collection.
"""
function _collect_garbage_if_memory_grew()
    Threads.atomic_xchg!(CHECKING_MEMORY, true) && return
    try
        used = _memory_in_use()
        before = MEMORY_AFTER_GC[] = min(MEMORY_AFTER_GC[], used)
        # Growing in proportion as well keeps this rare for a program that needs the memory.
        limit = before + max(before ÷ 2, MEMORY_STEP())
        used > limit || return
        _collect_garbage(; full = false)
        # What has survived a few of those takes a full collection.
        _memory_in_use() > limit && _collect_garbage(; full = true)
        MEMORY_AFTER_GC[] = _memory_in_use()
    finally
        CHECKING_MEMORY[] = false
    end
    return
end

"""
    _collect_garbage(; full)

`GC.gc(full)`, during which a Ctrl-C waits. Freeing large frames takes a while, and Julia only prints what is thrown in
a finalizer, so a Ctrl-C from meanwhile would do nothing.
"""
_collect_garbage(; full::Bool) = disable_sigint(() -> GC.gc(full))

"""The memory polars holds at the moment, in bytes."""
_memory_in_use() = Int(API.polars_memory_in_use())
