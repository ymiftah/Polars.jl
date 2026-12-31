# Bulk / zero-copy Rust -> Julia materialization via the Arrow C Data Interface.
#
# The opposite direction of arrow/write.jl. Ownership flips here: Rust/Arrow
# owns the exported buffers, so `ExportedArray` defers/guards the `release` callback instead of
# eagerly building one. See plans/zero_copy_rust_to_julia.md for the full design rationale.

using .API:
    ArrowArray as CArrowArray,
    ArrowSchema as CArrowSchema

"""
    ExportedArray

Wraps a Rust-owned `ArrowArray` obtained from `polars_series_export_carray`. The wrapped struct's
`release` callback is invoked at most once via `release!` -- either eagerly, once the caller has
copied the data out, or from this object's finalizer if the caller keeps borrowing the raw buffers
(the true zero-copy path, `borrowed = true`). `released` makes `release!` idempotent so eager
release followed by a GC-triggered finalizer call never double-frees. `borrowed` tells
`_dispatch_read` not to eagerly release a handle whose buffers a returned `Vector` still aliases
(see `_read_numeric`'s zero-copy branch) -- releasing eagerly there would free the buffers out from
under the very array being returned.
"""
mutable struct ExportedArray
    carray::CArrowArray
    released::Bool
    borrowed::Bool

    function ExportedArray(carray::CArrowArray)
        h = new(carray, false, false)
        finalizer(release!, h)
        return h
    end
end

function release!(h::ExportedArray)
    (h.released || ENDING[]) && return nothing
    h.released = true
    ref = Ref(h.carray)
    GC.@preserve ref _release_or_throw(h.carray.release, Base.unsafe_convert(Ptr{CArrowArray}, ref))
    return nothing
end

"""
Roots a zero-copy-borrowed `ExportedArray` (see `_read_numeric`'s zero-copy branch) for as long as
the `Vector` returned to the caller still aliases its buffers. A finalizer closure that merely
*references* `h` without otherwise using it is not a reliable keepalive: an unused capture has no
observable effect on the closure's behavior, so the compiler is free to (and in practice does)
elide it, letting `h` -- and the buffers it owns -- be collected and released while the returned
`Vector` is still alive and aliasing them. An explicit strong-reference table sidesteps this
entirely.
"""
const LIVE_BORROWED_ARRAYS = IdDict{ExportedArray, Nothing}()
"Guards `LIVE_BORROWED_ARRAYS` against concurrent root/unroot from separate Julia tasks."
const LIVE_BORROWED_ARRAYS_LOCK = ReentrantLock()

"""
    _borrow_owner(arr::Array)

The object whose collection means nothing aliases a zero-copy array's foreign buffer any more:
`arr`'s `Memory`, not `arr`. `reshape`, `vec` and friends build a new `Array` over the same
`Memory` without referencing `arr`, so a finalizer on `arr` could release the buffer while such an
alias is still alive.
"""
_borrow_owner(arr::Array) = getfield(getfield(arr, :ref), :mem)

"""
    _Unborrow(keepalive)

Finalizer for a zero-copy array's owner (see `_borrow_owner`): unroots `keepalive` from
`LIVE_BORROWED_ARRAYS` and releases its Rust buffers. It runs inside a GC finalizer, where waiting
on a contended lock throws ("task switch not allowed from inside gc finalizer"), so it only
`trylock`s and, if the registry is busy, re-registers itself to retry at a later collection.
"""
struct _Unborrow
    keepalive::ExportedArray
end

function (u::_Unborrow)(owner)
    if !trylock(LIVE_BORROWED_ARRAYS_LOCK)
        finalizer(u, owner)
        return nothing
    end
    try
        delete!(LIVE_BORROWED_ARRAYS, u.keepalive)
    finally
        unlock(LIVE_BORROWED_ARRAYS_LOCK)
    end
    release!(u.keepalive)
    return nothing
end

function _buffers(h::ExportedArray)
    return _buffers(h.carray)
end

"""Same as `_buffers(::ExportedArray)`, for a raw child `CArrowArray` value that isn't (and must
not be) wrapped in its own `ExportedArray` -- per the Arrow C Data Interface, only the top-level
array's `release` is ever called by the consumer; releasing it recursively frees every child."""
function _buffers(ca::CArrowArray)
    bufs = unsafe_wrap(Array, ca.buffers, Int(ca.n_buffers))
    return ca, bufs
end

"""
    isvalid(ptr::Ptr{UInt8}, i::Integer)::Bool

Bit-tests an Arrow validity/boolean bitmap (1 bit per value, 8 values per byte) at the *0-based*
logical position `i` -- one bit per value, least significant bit first.
"""
@inline function isvalid(ptr::Ptr{UInt8}, i::Integer)
    byte = unsafe_load(ptr, 1 + (i ÷ 8))
    return Bool((byte >> (i % 8)) & 0x01)
end

const _NUMERIC_FORMATS = Dict{String, DataType}(
    "c" => Int8, "C" => UInt8,
    "s" => Int16, "S" => UInt16,
    "i" => Int32, "I" => UInt32,
    "l" => Int64, "L" => UInt64,
    "_pli128" => Int128, "_plu128" => UInt128,
    "e" => Float16, "f" => Float32, "g" => Float64,
)

"""The type whose values a column of this format stores as they are, or `nothing`."""
_plain_type(fmt::String) = startswith(fmt, "d:") ? _decimal_type(fmt) : get(_NUMERIC_FORMATS, fmt, nothing)

"""Exports `series`' data via `polars_series_export_carray` and wraps the result as an
`ExportedArray`."""
_export_carray(series::Series) = ExportedArray(polars_series_export_carray(series))

"""
    read_series(series::Series; zerocopy::Bool = false)

Bulk-materializes `series` into a native Julia `Vector` via the Arrow C Data Interface, or returns
`nothing` if `series`'s type isn't (yet) supported by this path -- callers should fall back to
per-element `getindex` in that case.

By default this *copies* the underlying buffer once (still zero ccalls, just one Julia-side pass)
into a freshly Julia-owned, freely mutable `Vector`. Passing `zerocopy = true` additionally allows,
for fixed-width numeric columns with no nulls, returning a `Vector` that directly aliases the
polars `Series`' own memory with no copy at all -- the returned array **must then be treated as
read-only**: it borrows live polars data and mutating it corrupts the source `Series`. `zerocopy`
is silently not honored (falls back to the safe copy) whenever the true zero-copy precondition
(no nulls, fixed-width numeric) doesn't hold.
"""
function read_series(series::Series; zerocopy::Bool = false)
    return _dispatch_read(series.fmt, series, zerocopy)
end

"""Dispatches on a raw Arrow format string (`series.fmt`, cached at `Series` construction time --
see `load_series_schema`) to the matching bulk reader, or `nothing` if unsupported. Exports the
carray once (except for List/Struct, which do their own export -- see `_read_nested`) and releases it
exactly once after the leaf reader (`_read_view_dispatch`) returns -- *unless* that reader handed
back a `Vector` that still aliases `h`'s buffers (`h.borrowed`, set by `_read_numeric`'s zero-copy
branch), in which case releasing here would free the buffers out from under the very array being
returned; release is deferred to `h`'s own finalizer instead, once the returned array is no longer
reachable."""
function _dispatch_read(fmt::String, series::Series, zerocopy::Bool)
    isempty(fmt) && return nothing # dictionary-encoded -- see `load_series_schema`'s sentinel
    startswith(fmt, "+") && return _read_nested(series)

    h = _export_carray(series)
    ca, bufs = _buffers(h)
    out = _read_view_dispatch(fmt, ca, bufs, zerocopy, h)
    h.borrowed || release!(h)
    return out
end

"""Format-string branch dispatch shared by the top-level `_dispatch_read` and the leaves of
`_read_tree`: reads a bulk value straight from an already-exported `(ca, bufs)` view, or
returns `nothing` if `fmt` isn't (yet) bulk-readable. Never called with a List/Struct/dictionary
`fmt` -- callers screen those out first. A function barrier: `fmt` is
dynamic (a runtime `String`), so keeping the big format-string comparison chain in its own small
function lets each branch's body still compile fully type-stable once inlined. `keepalive` is only
consulted by the zerocopy numeric fast path, which roots it in `LIVE_BORROWED_ARRAYS` for as long
as the returned array aliases its buffers (a finalizer on that array does the *unrooting*; the
table, not the closure, is what keeps it alive -- see `LIVE_BORROWED_ARRAYS`'s docstring). Pass
`nothing` for any call that never requests `zerocopy=true` (every `_read_tree` leaf) -- with
no owner to root, `zerocopy` is simply not honored and the safe copy is returned instead."""
function _read_view_dispatch(
        fmt::String, ca::CArrowArray, bufs::Vector, zerocopy::Bool,
        keepalive::Union{ExportedArray, Nothing}
    )
    T = _plain_type(fmt)
    if T !== nothing
        return _read_numeric(T, ca, bufs, zerocopy, keepalive)
    elseif fmt == "b"
        return _read_bool(ca, bufs)
    elseif fmt == "vu" # Utf8View -- what polars actually produces for every String series
        return _read_view(String, ca, bufs)
    elseif fmt == "vz" # BinaryView -- what polars actually produces for every Binary series
        return _read_view(Vector{UInt8}, ca, bufs)
    elseif fmt in ("u", "U") # classic Utf8/LargeUtf8 (Int32/Int64 offsets) -- not produced by
        # polars itself (it always exports "vu"), but a defensive fallback for any other Arrow
        # producer this path might see in the future.
        return _read_offset(String, fmt == "u" ? Int32 : Int64, ca, bufs)
    elseif fmt in ("z", "Z") # classic Binary/LargeBinary -- see the "u"/"U" note above.
        return _read_offset(Vector{UInt8}, fmt == "z" ? Int32 : Int64, ca, bufs)
    elseif fmt == "tdD"
        return _read_transformed(Date, Int32, ca, bufs, v -> Date(1970, 1, 1) + Dates.Day(v))
    elseif fmt in ("ttu", "ttn")
        # time64: nanoseconds ("ttn", what polars produces) or microseconds ("ttu"). The time32
        # encodings ("tts"/"ttm") are Int32-backed and fall through to the generic path below.
        NsPer = fmt == "ttn" ? 1 : 1000
        return _read_transformed(Dates.Time, Int64, ca, bufs, v -> Dates.Time(Dates.Nanosecond(v * NsPer)))
    elseif fmt in ("tDn", "tDu", "tDm")
        return _read_periods(_unit(fmt), ca, bufs)
    elseif startswith(fmt, "tsn:") || startswith(fmt, "tsu:") || startswith(fmt, "tsm:")
        tz = fmt[5:end]
        isempty(tz) || return nothing # tz-aware: needs the TimeZones extension, fall back for now
        return _read_datetimes(_unit(fmt), ca, bufs)
    else
        return nothing
    end
end

"""The `Period` that a "tDX" or "tsX:" format counts in."""
_unit(fmt::String) = fmt[3] == 'n' ? Dates.Nanosecond : fmt[3] == 'u' ? Dates.Microsecond : Dates.Millisecond

# The unit is only known at run time, so it is passed as a type parameter: a closure capturing it as
# a variable would dispatch dynamically, and allocate, for every single row.
_read_periods(::Type{P}, ca, bufs) where {P} = _read_transformed(P, Int64, ca, bufs, v -> P(v))
_read_datetimes(::Type{P}, ca, bufs) where {P} =
    _read_transformed(DateTime, Int64, ca, bufs, v -> _since_epoch(P(v)))

function _read_numeric(
        ::Type{T}, ca::CArrowArray, bufs::Vector, zerocopy::Bool,
        keepalive::Union{ExportedArray, Nothing}
    ) where {T}
    n = Int(ca.length)

    n == 0 && return T[]

    data_ptr = Ptr{T}(bufs[2]) + Int(ca.offset) * sizeof(T)

    if ca.null_count == 0
        # `keepalive === nothing` means nobody owns the exported buffers on this path (the
        # `_read_tree` leaf read), so there is nothing to root and no way to defer the release --
        # treat it like any other unmet zero-copy precondition and fall through to the copy below,
        # rather than borrowing buffers that would be freed out from under the result.
        if zerocopy && keepalive !== nothing
            keepalive.borrowed = true # tells `_dispatch_read` not to eagerly release `keepalive`
            arr = unsafe_wrap(Array, data_ptr, n; own = false)
            # Root only once `arr` -- the object whose finalizer is the *sole* thing that ever
            # unroots `keepalive` again -- actually exists. Rooting before this point would leave
            # `keepalive` permanently rooted if anything in between threw.
            lock(LIVE_BORROWED_ARRAYS_LOCK) do
                LIVE_BORROWED_ARRAYS[keepalive] = nothing
            end
            # Unroot and release `keepalive` once the memory `arr` aliases is unreachable -- not
            # before. See `_borrow_owner` for which object that is.
            finalizer(_Unborrow(keepalive), _borrow_owner(arr))
            return arr
        end
        out = Vector{T}(undef, n)
        unsafe_copyto!(pointer(out), data_ptr, n)
        return out
    end

    validity_ptr = Ptr{UInt8}(bufs[1])
    offset = Int(ca.offset)
    out = Vector{Union{T, Missing}}(undef, n)
    for i in 0:(n - 1)
        out[i + 1] = isvalid(validity_ptr, offset + i) ? unsafe_load(data_ptr, i + 1) : missing
    end
    return out
end

function _read_bool(ca::CArrowArray, bufs::Vector)
    n = Int(ca.length)
    offset = Int(ca.offset)

    n == 0 && return Bool[]

    data_ptr = Ptr{UInt8}(bufs[2])

    if ca.null_count == 0
        out = Vector{Bool}(undef, n)
        for i in 0:(n - 1)
            out[i + 1] = isvalid(data_ptr, offset + i)
        end
        return out
    end

    validity_ptr = Ptr{UInt8}(bufs[1])
    out = Vector{Union{Bool, Missing}}(undef, n)
    for i in 0:(n - 1)
        out[i + 1] = isvalid(validity_ptr, offset + i) ? isvalid(data_ptr, offset + i) : missing
    end
    return out
end

"""
    _read_transformed(::Type{OutT}, ::Type{RawT}, ca, bufs, transform)

Shared bulk-copy loop for columns whose physical (`RawT`) representation needs an elementwise
transform into the logical Julia type `OutT` -- e.g. Arrow's "days/ns since epoch" ints into
`Date`/`DateTime`/`Period`. Always copies (no zero-copy variant: the logical and physical
representations differ in width/shape).
"""
function _read_transformed(::Type{OutT}, ::Type{RawT}, ca::CArrowArray, bufs::Vector, transform) where {OutT, RawT}
    n = Int(ca.length)

    n == 0 && return OutT[]

    data_ptr = Ptr{RawT}(bufs[2]) + Int(ca.offset) * sizeof(RawT)

    if ca.null_count == 0
        out = Vector{OutT}(undef, n)
        for i in 1:n
            out[i] = transform(unsafe_load(data_ptr, i))
        end
        return out
    end

    validity_ptr = Ptr{UInt8}(bufs[1])
    offset = Int(ca.offset)
    out = Vector{Union{OutT, Missing}}(undef, n)
    for i in 0:(n - 1)
        out[i + 1] = isvalid(validity_ptr, offset + i) ? transform(unsafe_load(data_ptr, i + 1)) : missing
    end
    return out
end

"""
    _materialize(::Type{String}, ptr::Ptr{UInt8}, len::Integer)
    _materialize(::Type{Vector{UInt8}}, ptr::Ptr{UInt8}, len::Integer)

Copies `len` raw bytes starting at `ptr` into an owned Julia `String`/`Vector{UInt8}`. Shared by
both the view-array (`_read_view`) and classic offset-array (`_read_offset`) bulk readers below.
"""
_materialize(::Type{String}, ptr::Ptr{UInt8}, len::Integer) = unsafe_string(ptr, len)
function _materialize(::Type{Vector{UInt8}}, ptr::Ptr{UInt8}, len::Integer)
    out = Vector{UInt8}(undef, len)
    unsafe_copyto!(pointer(out), ptr, len)
    return out
end

"""
    _view_bytes(views_ptr::Ptr{UInt8}, i::Integer, data_ptrs::Vector{Ptr{UInt8}})

Decodes the 16-byte Arrow "view" struct at 0-based logical position `i`: an `Int32` length,
followed either by 12 bytes of inline data (`length <= 12`) or by a 4-byte prefix (ignored here
-- the real bytes are read from the referenced data buffer instead), an `Int32` buffer index, and
an `Int32` offset (`length > 12`). Returns `(len, ptr)`, where `ptr` points at the actual byte
data -- either into the view struct itself (inline case) or into
`data_ptrs[buffer_index + 1]` (out-of-line case).
"""
@inline function _view_bytes(views_ptr::Ptr{UInt8}, i::Integer, data_ptrs::Vector{Ptr{UInt8}})
    base = views_ptr + 16 * i
    len = unsafe_load(Ptr{Int32}(base))
    len <= 12 && return Int(len), base + 4
    buf_idx = unsafe_load(Ptr{Int32}(base + 8))
    off = unsafe_load(Ptr{Int32}(base + 12))
    return Int(len), data_ptrs[buf_idx + 1] + off
end

"""
    _read_view(::Type{T}, ca, bufs) where {T <: Union{String, Vector{UInt8}}}

Bulk reader for Arrow's view-array formats ("vu" Utf8View / "vz" BinaryView) -- what polars
actually exports for every String/Binary series (confirmed live: `polars_series_schema` reports
"vu"/"vz" even for a `Series` built from this package's own classic-offset ("U"/"Z") write path,
since polars re-encodes to its native view representation on import). Replaces materializing
string/binary columns one element at a time through `polars_series_get` + `polars_value_*_get` +
an `IOBuffer` -- 2 ccalls and an allocation per row -- with a single bulk pass directly over the
exported Arrow buffers.

The C Data Interface's convention for a variadic buffer count: `buffers[0]` = validity,
`buffers[1]` = views, `buffers[2..end-1]` = the data buffers (zero or more, each up to ~2 GiB),
`buffers[end]` = a required trailing sizes buffer (one `Int64` per data buffer) that this reader
doesn't need to consult -- each view's `(buffer_index, offset, length)` is self-contained and
never crosses a buffer boundary.
"""
function _read_view(::Type{T}, ca::CArrowArray, bufs::Vector) where {T <: Union{String, Vector{UInt8}}}
    n = Int(ca.length)

    n == 0 && return T[]

    views_ptr = Ptr{UInt8}(bufs[2])
    n_data_buffers = Int(ca.n_buffers) - 3 # validity + views + the trailing sizes buffer
    data_ptrs = Ptr{UInt8}[Ptr{UInt8}(bufs[2 + k]) for k in 1:n_data_buffers]
    offset = Int(ca.offset)

    if ca.null_count == 0
        out = Vector{T}(undef, n)
        for i in 0:(n - 1)
            len, ptr = _view_bytes(views_ptr, offset + i, data_ptrs)
            out[i + 1] = _materialize(T, ptr, len)
        end
        return out
    end

    validity_ptr = Ptr{UInt8}(bufs[1])
    out = Vector{Union{T, Missing}}(undef, n)
    for i in 0:(n - 1)
        if isvalid(validity_ptr, offset + i)
            len, ptr = _view_bytes(views_ptr, offset + i, data_ptrs)
            out[i + 1] = _materialize(T, ptr, len)
        else
            out[i + 1] = missing
        end
    end
    return out
end

"""
    _read_offset(::Type{T}, ::Type{OffT}, ca, bufs) where {T <: Union{String, Vector{UInt8}}, OffT <: Union{Int32, Int64}}

Bulk reader for Arrow's classic offset-array formats (Utf8/LargeUtf8/Binary/LargeBinary):
`buffers[0]` = validity, `buffers[1]` = `length(v)+1` cumulative `OffT` offsets, `buffers[2]` =
the single concatenated data buffer. Not reachable from polars itself (it always exports the view
formats `_read_view` handles -- see that docstring), but kept for robustness against any other
Arrow C Data Interface producer this path might one day see.
"""
function _read_offset(::Type{T}, ::Type{OffT}, ca::CArrowArray, bufs::Vector) where {T <: Union{String, Vector{UInt8}}, OffT}
    n = Int(ca.length)

    n == 0 && return T[]

    offsets_ptr = Ptr{OffT}(bufs[2]) + Int(ca.offset) * sizeof(OffT)
    data_ptr = Ptr{UInt8}(bufs[3])

    if ca.null_count == 0
        out = Vector{T}(undef, n)
        for i in 1:n
            lo = unsafe_load(offsets_ptr, i)
            hi = unsafe_load(offsets_ptr, i + 1)
            out[i] = _materialize(T, data_ptr + lo, Int(hi - lo))
        end
        return out
    end

    validity_ptr = Ptr{UInt8}(bufs[1])
    offset = Int(ca.offset)
    out = Vector{Union{T, Missing}}(undef, n)
    for i in 0:(n - 1)
        if isvalid(validity_ptr, offset + i)
            lo = unsafe_load(offsets_ptr, i + 1)
            hi = unsafe_load(offsets_ptr, i + 2)
            out[i + 1] = _materialize(T, data_ptr + lo, Int(hi - lo))
        else
            out[i + 1] = missing
        end
    end
    return out
end

"""
    _read_nested(series::Series)

Bulk reader for List, Array and Struct columns, nested to any depth, or `nothing` if a leaf has no bulk
reader (see `_bulk_readable`), in which case the whole column goes through per-element `getindex`.

Always copies: each list row must be its own `Vector`, and a struct row is assembled from its
separate child columns.
"""
function _read_nested(series::Series)
    schema = polars_series_schema(series)
    # Everything below borrows from both structures, hence the releases in `finally`.
    return try
        _bulk_readable(schema) || return nothing
        h = _export_carray(series)
        try
            return _read_tree(schema, h.carray)
        finally
            release!(h)
        end
    finally
        _release_imported_schema(schema)
    end
end

"""
Whether `_read_tree` can read a column of this schema. It cannot read a dictionary-encoded leaf
(polars' Categorical: the exported array holds the bare indices, without the categories) nor a
timezone-aware one (which needs the TimeZones extension).
"""
function _bulk_readable(schema::CArrowSchema)
    schema.dictionary == C_NULL || return false
    fmt = unsafe_string(schema.format)
    (fmt in ("+l", "+L", "+s") || startswith(fmt, "+w:")) && return all(_bulk_readable, _children(schema))
    startswith(fmt, "ts") && return length(fmt) == 4 # "tsX:", nothing after the colon
    return fmt == "b" || fmt == "n" || _plain_type(fmt) !== nothing ||
        fmt in ("vu", "vz", "u", "U", "z", "Z", "tdD", "ttu", "ttn", "tDn", "tDu", "tDm")
end

"""
    _read_tree(schema::CArrowSchema, ca::CArrowArray)::Vector

Reads an exported array of any `_bulk_readable` schema, recursively. As everywhere in this file, the
element type of the result allows `missing` only if this level has nulls.
"""
function _read_tree(schema::CArrowSchema, ca::CArrowArray)
    fmt = unsafe_string(schema.format)
    if fmt == "+l"
        return _read_list(Int32, schema, ca)
    elseif fmt == "+L"
        return _read_list(Int64, schema, ca)
    elseif startswith(fmt, "+w:")
        return _read_array(parse(Int, fmt[4:end]), schema, ca)
    elseif fmt == "+s"
        NT = nomissing(parse_format(schema))
        return _read_struct(NT, Tuple(_read_children(schema, ca, Int(ca.offset), Int(ca.length))), ca)
    elseif fmt == "n" # has no buffers at all, not even a validity bitmap
        return Vector{Missing}(missing, Int(ca.length))
    end
    ca, bufs = _buffers(ca)
    return _read_view_dispatch(fmt, ca, bufs, false, nothing)
end

"""
Rows `first + 1` to `first + n` of every child column of a List or Struct array, each with exactly the
element type `parse_format` declares for it. The rest isn't read, since the array may be a small part of
one that has many more. The type always allows `missing`, since the schema alone cannot say whether there
are nulls, while the data as read may not have any; `Vector` being invariant, a row built from the
narrower data would not be an instance of the `Series`' own element type.
"""
function _read_children(schema::CArrowSchema, ca::CArrowArray, first::Int, n::Int)
    return map(enumerate(_children(schema))) do (i, child_schema)
        data = _read_tree(child_schema, _rows(unsafe_load(unsafe_load(ca.children, i)), first, n))
        convert(Vector{parse_format(child_schema)}, data)
    end
end

"""
The array for rows `first + 1` to `first + n` of `ca`, over the same buffers. Its null count is that of
`ca`, so it may be too high, but it is zero only if there are no nulls.
"""
_rows(ca::CArrowArray, first::Int, n::Int) = CArrowArray(
    n, ca.null_count, ca.offset + first, ca.n_buffers, ca.n_children, ca.buffers, ca.children,
    ca.dictionary, ca.release, ca.private_data,
)

"""The validity bitmap of a List or Struct array, null if every row is valid."""
_validity(ca::CArrowArray) =
    ca.null_count == 0 ? Ptr{UInt8}(C_NULL) : Ptr{UInt8}(unsafe_load(ca.buffers, 1))

"""
    _read_rows(row, ::Type{T}, ca::CArrowArray)

One `row(i)::T` for each logical row of `ca`, `i` being its 0-based position in `ca`. `missing` for
null rows, for which `row` isn't called.
"""
function _read_rows(row::F, ::Type{T}, ca::CArrowArray) where {F, T}
    n, offset, validity = Int(ca.length), Int(ca.offset), _validity(ca)
    validity == C_NULL && return T[row(i) for i in 0:(n - 1)]
    out = Vector{Union{T, Missing}}(undef, n)
    for i in 0:(n - 1)
        out[i + 1] = isvalid(validity, offset + i) ? row(i) : missing
    end
    return out
end

"""Arrow's List/LargeList: row `i` is `data[offsets[i]:offsets[i + 1]]`, end excluded, 0-based."""
function _read_list(::Type{OffT}, schema::CArrowSchema, ca::CArrowArray) where {OffT}
    # An empty array may come without any offsets.
    ca.length == 0 && return Vector{parse_format(only(_children(schema)))}[]
    offsets = Ptr{OffT}(unsafe_load(ca.buffers, 2)) + Int(ca.offset) * sizeof(OffT)
    first = Int(unsafe_load(offsets))
    n = Int(unsafe_load(offsets, Int(ca.length) + 1)) - first
    return _read_list_rows(offsets, first, only(_read_children(schema, ca, first, n)), ca)
end
function _read_list_rows(offsets::Ptr, first::Int, data::Vector{T}, ca::CArrowArray) where {T}
    return _read_rows(Vector{T}, ca) do i
        data[(Int(unsafe_load(offsets, i + 1)) - first + 1):(Int(unsafe_load(offsets, i + 2)) - first)]
    end
end

"""Arrow's FixedSizeList: row `i` is the `width` values that follow those of the rows before it."""
function _read_array(width::Int, schema::CArrowSchema, ca::CArrowArray)
    values = only(_read_children(schema, ca, Int(ca.offset) * width, Int(ca.length) * width))
    return _read_array_rows(width, values, ca)
end
_read_array_rows(width::Int, values::Vector{T}, ca::CArrowArray) where {T} =
    _read_rows(i -> values[(i * width + 1):((i + 1) * width)], Vector{T}, ca)

"""Arrow's Struct: row `i` is made of row `i` of each child. The struct array's own offset applies to
its children, on top of theirs."""
_read_struct(::Type{NT}, columns::Tuple, ca::CArrowArray) where {NT <: NamedTuple} =
    _read_rows(i -> NT(map(column -> column[i + 1], columns)), NT, ca)

function Base.collect(series::Series)
    out = read_series(series)
    out !== nothing && return out
    # A Categorical or an Enum, which is exported without its categories.
    nonmissingtype(eltype(series)) === String && return read_series(select(DataFrame([series]), cast(col("*"), String))[1])
    return eltype(series)[series[i] for i in eachindex(series)]
end

Base.Vector(series::Series) = collect(series)
