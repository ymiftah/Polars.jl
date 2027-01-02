module Binaries
    using ..Polars: @curry, @wrap_expr_method, API, Expr, ExprLike, OptionName, _DType, _column_or_value, _dtype_series, implode

    # A vector of bytes is one value here, like `b"ab"`, and not a column of numbers.
    _bytes(x::Vector{UInt8}) = convert(Expr, codeunits(String(copy(x))))
    _bytes(x) = convert(Expr, x)

    """
        contains(expr::Polars.Expr, literal)::Polars.Expr

    Check if binaries in `expr` contain a binary substring: `literal`, a vector of bytes such as `b"ab"`, or an expression.
    """
    contains(expr::ExprLike, literal) = Expr(API.polars_expr_bin_contains(expr, _bytes(literal)))
    @curry contains(literal)

    """
        starts_with(expr::Polars.Expr, prefix)::Polars.Expr

    Check if values in `expr` start with a binary substring: `prefix`, a vector of bytes such as `b"ab"`, or an expression.
    """
    starts_with(expr::ExprLike, prefix) = Expr(API.polars_expr_bin_starts_with(expr, _bytes(prefix)))
    @curry starts_with(prefix)

    """
        ends_with(expr::Polars.Expr, suffix)::Polars.Expr

    Check if values in `expr` end with a binary substring: `suffix`, a vector of bytes such as `b"ab"`, or an expression.
    """
    ends_with(expr::ExprLike, suffix) = Expr(API.polars_expr_bin_ends_with(expr, _bytes(suffix)))
    @curry ends_with(suffix)

    """
        find(expr::Polars.Expr, literal)::Polars.Expr

    Return the position of the first occurrence of a binary substring, in bytes and counting from 0, or `missing` if there is none:
    `literal`, a vector of bytes such as `b"ab"`, or an expression.
    """
    find(expr::ExprLike, literal) = Expr(API.polars_expr_bin_find(expr, _bytes(literal)))
    @curry find(literal)

    """
        find_many(expr::Polars.Expr, patterns; ascii_case_insensitive::Bool=false,
                  overlapping::Bool=false, leftmost::Bool=false)::Polars.Expr

    Use the Aho-Corasick algorithm to find many matches: a list of the positions where a match starts, in bytes and counting from 0.
    `patterns` is a vector of vectors of bytes, such as `[b"ab", b"c"]`, or an expression that evaluates to a list of them. The options are
    those of [`Strings.extract_many`](@ref Polars.Strings.extract_many).
    """
    function find_many(
            expr::ExprLike, patterns;
            ascii_case_insensitive::Bool = false, overlapping::Bool = false, leftmost::Bool = false
        )
        patterns isa AbstractVector && (patterns = implode(convert(Expr, Vector{UInt8}[Vector{UInt8}(x) for x in patterns])))
        return Expr(API.polars_expr_bin_find_many(expr, patterns, ascii_case_insensitive, overlapping, leftmost))
    end
    @curry find_many(patterns; ascii_case_insensitive::Bool = false, overlapping::Bool = false, leftmost::Bool = false)

    """
        size(expr::Polars.Expr, unit::Symbol=:b)::Polars.Expr

    Get the size (number of bytes) of each value of `expr`. With a `unit` of `:kb`, `:mb`, `:gb` or `:tb`, it is in units of 1024 bytes,
    their squares and so on.
    """
    function size(expr::ExprLike, unit::OptionName = :b)
        power = findfirst(==(Symbol(unit)), (:b, :kb, :mb, :gb, :tb))
        power === nothing && throw(ArgumentError("size: `unit` must be :b, :kb, :mb, :gb or :tb, got $(repr(unit))"))
        bytes = Expr(API.polars_expr_bin_size(expr))
        return power == 1 ? bytes : bytes / 1024.0^(power - 1)
    end
    @curry size(unit::OptionName = :b)

    """
        encode(expr::Polars.Expr, encoding::Symbol)::Polars.Expr

    Encode the bytes as text, in the `encoding` `:hex` or `:base64`.
    """
    encode(expr::ExprLike, encoding::OptionName) =
        Expr(_is_hex(encoding) ? API.polars_expr_bin_hex_encode(expr) : API.polars_expr_bin_base64_encode(expr))
    @curry encode(encoding::OptionName)

    """
        decode(expr::Polars.Expr, encoding::Symbol; strict::Bool=true)::Polars.Expr

    Decode the bytes, which are text in the `encoding` `:hex` or `:base64`. A value that isn't raises an error, or becomes
    `missing` if `strict` is `false`.
    """
    decode(expr::ExprLike, encoding::OptionName; strict::Bool = true) =
        Expr(_is_hex(encoding) ? API.polars_expr_bin_hex_decode(expr, strict) : API.polars_expr_bin_base64_decode(expr, strict))
    @curry decode(encoding::OptionName; strict::Bool = true)

    function _is_hex(encoding)
        encoding = Symbol(encoding)
        encoding in (:hex, :base64) || throw(ArgumentError("`encoding` must be :hex or :base64, got $(repr(encoding))"))
        return encoding === :hex
    end

    """
        slice(expr::Polars.Expr, offset, length=nothing)::Polars.Expr

    Slice the binary values. `offset` is the number of the first byte, counting from 0, or from the end if it is negative. Without
    `length`, the slice goes up to the end.
    """
    slice(expr::ExprLike, offset, length = nothing) =
        Expr(API.polars_expr_bin_slice(expr, _column_or_value(offset), _column_or_value(something(length, missing))))
    @curry slice(offset, length = nothing)

    @wrap_expr_method head(expr::Expr, n::ColumnOrValue = 5) polars_expr_bin_head "Take the first `n` bytes of the binary values. With a negative `n`, all but the last `-n`." curried = true
    @wrap_expr_method tail(expr::Expr, n::ColumnOrValue = 5) polars_expr_bin_tail "Take the last `n` bytes of the binary values. With a negative `n`, all but the first `-n`." curried = true

    """
        get(expr::Polars.Expr, index; null_on_oob::Bool=false)::Polars.Expr

    Get a byte of each value by its `index`, which counts from 0, or from the end if it is negative. An index that is out of
    bounds raises an error, or gives `missing` with `null_on_oob`.
    """
    @wrap_expr_method get(expr::Expr, index::ColumnOrValue; null_on_oob::Bool = false) polars_expr_bin_get curried = true

    """
        reinterpret(expr::Polars.Expr, dtype; endianness::Symbol=:little)::Polars.Expr

    Interpret the bytes as values of another type: each of them has as many bytes as a value of `dtype`, a number or
    time. The order of these bytes is `:little` or `:big` endian.
    """
    function reinterpret(expr::ExprLike, dtype::_DType; endianness::OptionName = :little)
        Symbol(endianness) in (:little, :big) || throw(ArgumentError("`endianness` must be :little or :big, got $(repr(endianness))"))
        return Expr(API.polars_expr_bin_reinterpret(expr, _dtype_series(dtype, "dtype"; option = "dtype"), Symbol(endianness) === :little))
    end
    @curry reinterpret(dtype::_DType; endianness::OptionName = :little)

    # Not exported, like those of `Strings` and `Lists` that `Base`, or `Polars`, has too: all but `encode` and `decode`, which
    # other packages have.

end # module Binaries

export Binaries
