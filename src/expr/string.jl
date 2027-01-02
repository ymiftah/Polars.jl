module Strings
    using ..Polars: @wrap_simple_ops, @wrap_expr_method, @curry, API, CharLike, ColId, Expr, ExprLike, OptionName, _as_expr, _column_or_value, _dtype_series, _str, implode,
        _plain_value_type_code

    @wrap_simple_ops begin
        gen_impl_expr_str!(polars_expr_str_to_uppercase, StringNameSpace::uppercase, "Converts each string of `expr` to uppercase.")
        gen_impl_expr_str!(polars_expr_str_to_lowercase, StringNameSpace::lowercase, "Converts each string of `expr` to lowercase.")
        gen_impl_expr_str!(polars_expr_str_to_titlecase, StringNameSpace::titlecase, "Converts each string of `expr` to titlecase.")
        gen_impl_expr_str!(polars_expr_str_len_bytes, StringNameSpace::len_bytes, "Length of each string of `expr`, in bytes. Differs from [`len_chars`](@ref) for non-ASCII text (a multi-byte UTF-8 character counts as more than one byte but one char).")
        gen_impl_expr_str!(polars_expr_str_len_chars, StringNameSpace::len_chars, "Length of each string of `expr`, in Unicode characters. Differs from [`len_bytes`](@ref) for non-ASCII text.")
        gen_impl_expr_str!(polars_expr_str_reverse, StringNameSpace::reverse, "Reverse each string.")
        gen_impl_expr_str!(polars_expr_str_escape_regex, StringNameSpace::escape_regex, "Escapes every regex metacharacter in each string, so the result matches itself literally when used as a pattern.")
        # gen_impl_expr_str!(polars_expr_str_explode, StringNameSpace::explode)

        gen_impl_expr_binary_str!(polars_expr_str_starts_with, StringNameSpace::starts_with, "Row-wise boolean flag: `true` where `a` starts with the literal (non-regex) substring `b`.\n\n!!! note \"Has a curried form\"\n    `starts_with(pat)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
        gen_impl_expr_binary_str!(polars_expr_str_ends_with, StringNameSpace::ends_with, "Row-wise boolean flag: `true` where `a` ends with the literal (non-regex) substring `b`.\n\n!!! note \"Has a curried form\"\n    `ends_with(pat)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
        gen_impl_expr_binary_str!(polars_expr_str_json_path_match, StringNameSpace::json_path_match, "Extract the first match from a JSON string using the JSONPath `b`, such as `\"\$.a\"`, as a String: `null` if there is none, or if the string is not valid JSON.\n\n!!! note \"Has a curried form\"\n    `json_path_match(json_path)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
        gen_impl_expr_binary_str!(polars_expr_str_contains_literal, StringNameSpace::contains_literal, "Row-wise boolean flag: `true` where `a` contains the literal (non-regex) substring `b`. For a regex match, use [`contains`](@ref).\n\n!!! note \"Has a curried form\"\n    `contains_literal(pat)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)

        gen_impl_expr_binary_str!(polars_expr_str_strip_prefix, StringNameSpace::strip_prefix, "Removes the literal prefix `b` from `a` if present (no-op otherwise).\n\n!!! note \"Has a curried form\"\n    `strip_prefix(prefix)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
        gen_impl_expr_binary_str!(polars_expr_str_strip_suffix, StringNameSpace::strip_suffix, "Removes the literal suffix `b` from `a` if present (no-op otherwise).\n\n!!! note \"Has a curried form\"\n    `strip_suffix(suffix)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
        gen_impl_expr_binary_str!(polars_expr_str_extract_all, StringNameSpace::extract_all, "Extracts every non-overlapping match of the regex `b` from `a`, returning a `List` of matches per row (see [List](@ref expr-list)).\n\n!!! note \"Has a curried form\"\n    `extract_all(pat)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
        gen_impl_expr_binary_str!(polars_expr_str_zfill, StringNameSpace::zfill, "Left-pads each string of `a` with `'0'` up to a total width of `b` (a leading `+`/`-` sign, if present, stays before the padding).\n\nNote: the width is in bytes of UTF-8, not characters, so a string with non-ASCII characters is padded less. Use `pad_start` with `'0'` to pad by characters.\n\n!!! note \"Has a curried form\"\n    `zfill(width)` -- see [Curried forms for pipe-based composition](@ref)."; curried = true)
    end

    """
        strip_chars(expr::Polars.Expr, characters=missing)::Polars.Expr
        strip_chars(characters=missing)

    Removes leading and trailing characters of each string: any of those in the string `characters`, in any order,
    or whitespace without `characters`. See [`strip_prefix`](@ref) and [`strip_suffix`](@ref) for a whole word.

    Note: with `|>`, `characters` can't be an expression. What comes first in `strip_chars(col("x"))` is the
    column to strip.
    """
    @wrap_expr_method strip_chars(expr::Expr, characters::Expr = missing) polars_expr_str_strip_chars curried = true

    """
        strip_chars_start(expr::Polars.Expr, characters=missing)::Polars.Expr
        strip_chars_start(characters=missing)

    Like [`strip_chars`](@ref), but only removes leading characters.
    """
    @wrap_expr_method strip_chars_start(expr::Expr, characters::Expr = missing) polars_expr_str_strip_chars_start curried = true

    """
        strip_chars_end(expr::Polars.Expr, characters=missing)::Polars.Expr
        strip_chars_end(characters=missing)

    Like [`strip_chars`](@ref), but only removes trailing characters.
    """
    @wrap_expr_method strip_chars_end(expr::Expr, characters::Expr = missing) polars_expr_str_strip_chars_end curried = true
    export strip_chars, strip_chars_start, strip_chars_end

    zfill(a::ExprLike, b::ColId) = zfill(a, _column_or_value(b))

    # Not in the block above, which would export them: `Polars` itself has a `head` and a `tail`.
    """
        head(expr::Polars.Expr, n)::Polars.Expr

    First `n` characters of each string in `expr` (negative `n` keeps all but the last `|n|`
    characters; fewer than `n` characters if the string is shorter).
    """
    @wrap_expr_method head(expr::Expr, n::ColumnOrValue) polars_expr_str_head curried = true

    """
        tail(expr::Polars.Expr, n)::Polars.Expr

    Last `n` characters of each string in `expr` (negative `n` skips the first `|n|` characters
    instead; fewer than `n` characters if the string is shorter).
    """
    @wrap_expr_method tail(expr::Expr, n::ColumnOrValue) polars_expr_str_tail curried = true

    """
        contains(expr::Polars.Expr, pat; literal::Bool=false, strict::Bool=true)::Polars.Expr
        contains(pat; literal::Bool=false, strict::Bool=true)::Base.Callable

    Check if the string contains a match for the regex `pat`, or `pat` itself if `literal`, as
    [`contains_literal`](@ref) does. If `strict` is `true` (default), an invalid regex raises an error; if `false`, it
    returns `null` instead.
    """
    function contains(expr::ExprLike, pat; literal::Bool = false, strict::Bool = true)
        literal && return contains_literal(expr, pat)
        return Expr(API.polars_expr_str_contains(expr, convert(Expr, pat), strict))
    end
    contains(pat; options...) = expr -> contains(expr, pat; options...)


    """
        find(expr::Polars.Expr, pat; literal::Bool=false, strict::Bool=true)::Polars.Expr

    Offset of the start of the first match of `pat` in each string of `expr` (`null` if there is no match), counted in
    bytes from 0. That is the number of characters before the match only if they are all ASCII, so it does not go with
    [`slice`](@ref Polars.Strings.slice) for other text.

    `pat` is a regex, or the text itself if `literal` is `true`. If `strict` is `true` (default), an invalid regex raises an
    error; if `false`, it returns `null` instead.
    """
    function find(expr::ExprLike, pat; literal::Bool = false, strict::Bool = true)
        pat = convert(Expr, pat)
        return Expr(literal ? API.polars_expr_str_find_literal(expr, pat) : API.polars_expr_str_find(expr, pat, strict))
    end
    @curry find(pat; literal::Bool = false, strict::Bool = true)

    @wrap_expr_method slice(expr::Expr, offset::ColumnOrValue, length::ColumnOrValue = missing) polars_expr_str_slice "Extracts a substring starting at `offset` (0-indexed; negative indexes from the end) with the given `length`, or up to the end of the string without one.\n\nNote: with `|>`, `offset` can't be an expression. What comes first in `slice(col(\"n\"), 2)` is the column to slice." curried = true


    """
        pad_start(expr::Polars.Expr, length, fill_char=' ')::Polars.Expr
        pad_start(length, fill_char=' ')::Base.Callable

    Pads each string of `expr` on the left with `fill_char` until it reaches `length` characters (no-op for a string already at least that long). `length` is an integer literal or an expression (e.g. another column), giving a per-row target length. `fill_char`, a `Char` or a string of one, can also be a keyword.
    """
    pad_start(expr::ExprLike, length, fill::CharLike = ' '; fill_char::CharLike = fill) =
        Expr(API.polars_expr_str_pad_start(expr, _column_or_value(length), only(fill_char)))
    pad_start(length::Union{Integer, ColId}; fill_char::CharLike = ' ') = expr -> pad_start(expr, length; fill_char)
    pad_start(length::Integer, fill_char::CharLike) = expr -> pad_start(expr, length; fill_char)

    """
        pad_end(expr::Polars.Expr, length, fill_char=' ')::Polars.Expr
        pad_end(length, fill_char=' ')::Base.Callable

    Pads each string of `expr` on the right with `fill_char` until it reaches `length` characters (no-op for a string already at least that long). `length` is an integer literal or an expression (e.g. another column), giving a per-row target length. `fill_char`, a `Char` or a string of one, can also be a keyword.
    """
    pad_end(expr::ExprLike, length, fill::CharLike = ' '; fill_char::CharLike = fill) =
        Expr(API.polars_expr_str_pad_end(expr, _column_or_value(length), only(fill_char)))
    pad_end(length::Union{Integer, ColId}; fill_char::CharLike = ' ') = expr -> pad_end(expr, length; fill_char)
    pad_end(length::Integer, fill_char::CharLike) = expr -> pad_end(expr, length; fill_char)

    """
        replace(expr::Polars.Expr, pat, value; literal::Bool=false, n::Integer=1)::Polars.Expr
        replace(pat, value; literal::Bool=false, n::Integer=1)::Base.Callable

    Replaces the first match of `pat` with `value`, or the first `n` matches. If `literal` is `true`, `pat` is treated as
    a plain substring rather than a regex.
    """
    function replace(expr::ExprLike, pat, value; literal::Bool = false, n::Integer = 1)
        n == 1 || return replace_n(expr, pat, value, n; literal)
        return Expr(API.polars_expr_str_replace(expr, convert(Expr, pat), convert(Expr, value), literal))
    end
    @curry replace(pat, value; literal::Bool = false, n::Integer = 1)

    @wrap_expr_method replace_all(expr::Expr, pat::Expr, value::Expr; literal::Bool = false) polars_expr_str_replace_all "Replaces all matches of `pat` with `value`. If `literal` is `true`, `pat` is treated as a plain substring rather than a regex." curried = true

    @wrap_expr_method extract(expr::Expr, pat::Expr, group_index::Integer = 1) polars_expr_str_extract "Extracts the capture group numbered `group_index` (0 = the whole match) from the first match of the regex `pat`." curried = true
    extract(pat::ExprLike, group_index::Integer) = expr -> extract(expr, pat, group_index) # not a pattern that is a number

    @wrap_expr_method count_matches(expr::Expr, pat::Expr; literal::Bool = false) polars_expr_str_count_matches "Counts the number of non-overlapping matches of `pat`. If `literal` is `true`, `pat` is treated as a plain substring rather than a regex." curried = true

    """
        to_date(expr::Polars.Expr, format=nothing; strict::Bool=true, exact::Bool=true)::Polars.Expr
        to_date(format; kwargs...)::Base.Callable

    Convert a String column into a Date column.

    - `format`: a [`chrono`](https://docs.rs/chrono/latest/chrono/format/strftime/index.html) format string, e.g.
      `"%Y-%m-%d"`, which can also be a keyword. If it is `nothing`, polars attempts to infer it.
    - `strict`: raise an error if a value can't be converted. Otherwise it becomes `null`.
    - `exact`: require an exact match of the format. Otherwise it can match anywhere in the string.
    """
    @wrap_expr_method to_date(
        expr::Expr; format::Union{Nothing, AbstractString} = nothing, strict::Bool = true, exact::Bool = true
    ) polars_expr_str_to_date curried = true

    """
        to_datetime(expr::Polars.Expr, format=nothing; time_unit::Union{Nothing,Symbol}=nothing,
                    time_zone::Union{Nothing,AbstractString}=nothing, strict::Bool=true, exact::Bool=true,
                    ambiguous="raise")::Polars.Expr
        to_datetime(format; kwargs...)::Base.Callable

    Convert a String column into a Datetime column. See [`to_date`](@ref) for `format`, `strict` and `exact`.

    - `time_unit`: one of `:us`, `:ns` and `:ms`. If it is `nothing`, it is that of the fractional second in
      `format`, such as `"%.3f"` for `:ms`, or `:us`.
    - `time_zone`: the time zone of the result. Without an offset (`%z`) in `format`, the times are local times
      there.
    - `ambiguous`: what to do with a time that `time_zone` has twice, when its clocks go back: `"raise"` an error,
      take the `"earliest"` or the `"latest"` one, or `"null"`. It can also be an expression with one of these for
      each row.
    """
    function to_datetime(
            expr::ExprLike; format::Union{Nothing, AbstractString} = nothing, time_unit::Union{Nothing, OptionName} = nothing,
            time_zone::Union{Nothing, AbstractString} = nothing, strict::Bool = true, exact::Bool = true,
            ambiguous = "raise"
        )
        unit = something(time_unit, _unit_of_format(format))
        time_zone === nothing && ambiguous isa AbstractString && ambiguous == "raise" &&
            return Expr(API.polars_expr_str_to_datetime(expr, _str(format)..., unit, strict, exact))
        return Expr(
            API.polars_expr_str_to_datetime_in_zone(
                expr, _str(format)..., unit, _str(time_zone)..., strict, exact, convert(Expr, ambiguous)
            )
        )
    end
    to_datetime(; options...) = expr -> to_datetime(expr; options...)

    _unit_of_format(::Nothing) = :us
    _unit_of_format(format) = occursin(r"%\.?9f", format) ? :ns : occursin(r"%\.?3f", format) ? :ms : :us

    """
        to_time(expr::Polars.Expr, format=nothing; strict::Bool=true)::Polars.Expr
        to_time(format; kwargs...)::Base.Callable

    Convert a String column into a Time column. See [`to_date`](@ref) for `format` and `strict`.
    """
    @wrap_expr_method to_time(
        expr::Expr; format::Union{Nothing, AbstractString} = nothing, strict::Bool = true
    ) polars_expr_str_to_time curried = true

    for f in (:to_date, :to_datetime, :to_time)
        @eval $f(expr::ExprLike, format::AbstractString; options...) = $f(expr; format, options...)
        @eval $f(format::AbstractString; options...) = expr -> $f(expr; format, options...)
    end

    """
        json_decode(expr::Polars.Expr, dtype::Type)::Polars.Expr

    Parse string values as JSON, into the type `dtype`: a Julia type such as `Vector{Int64}`, or the type
    of a `NamedTuple` for a `Struct` column (see [Struct](@ref expr-struct)), whose fields are the keys
    to read. A key that is not a field is ignored, and a field that is not a key is `missing`. A string
    that is not valid JSON is an error.

    ```julia
    select(df, col("json") |> Strings.json_decode(@NamedTuple{a::Int64, b::Vector{String}}))
    ```

    A length of time in `dtype` is the type of the number that the strings have for it: `Millisecond`, `Microsecond`
    or `Nanosecond`.

    Note: `dtype` is required, as the type of a column has to be known before the strings are read.
    """
    function json_decode(expr::ExprLike, dtype::Type)
        return Expr(API.polars_expr_str_json_decode(expr, _dtype_series(dtype, "dtype"; option = "dtype")))
    end
    @curry json_decode(dtype::Type)

    """
        contains_any(expr::Polars.Expr, patterns; ascii_case_insensitive::Bool=false)::Polars.Expr

    Uses aho-corasick to find many patterns: `true` where the string contains any of `patterns`, which
    are plain substrings and not regular expressions.

    - `patterns`: a vector of strings, or an expression that evaluates to a list of them, such as
      `col("patterns") |> implode`.
    - `ascii_case_insensitive`: Enable ASCII-aware case insensitive matching. When this option is
      enabled, searching will be performed without respect to case for ASCII letters (a-z and A-Z) only.
    """
    function contains_any(expr::ExprLike, patterns; ascii_case_insensitive::Bool = false)
        return Expr(API.polars_expr_str_contains_any(expr, _patterns(patterns), ascii_case_insensitive))
    end
    @curry contains_any(patterns; ascii_case_insensitive::Bool = false)

    """
        replace_many(expr::Polars.Expr, patterns, replace_with; ascii_case_insensitive::Bool=false,
                     leftmost::Bool=false)::Polars.Expr
        replace_many(expr::Polars.Expr, "old" => "new", ...; options...)::Polars.Expr
        replace_many(expr::Polars.Expr, replacements::AbstractDict; options...)::Polars.Expr

    Uses aho-corasick to replace many patterns, which are plain substrings and not regular expressions.

    - `patterns`: a vector of strings, or an expression with one list of them for all rows, such as
      `col("old") |> implode`.
    - `replace_with`: as many strings, or one string for all patterns.
    - `ascii_case_insensitive`: Enable ASCII-aware case-insensitive matching. When this option is
      enabled, searching will be performed without respect to case for ASCII letters (a-z and A-Z) only.
    - `leftmost`: if several patterns match at the same place, take the first one of `patterns`, instead
      of the one whose match ends first. The patterns can't come from a `Dict` then, which has no order.
    """
    function replace_many(
            expr::ExprLike, patterns, replace_with; ascii_case_insensitive::Bool = false, leftmost::Bool = false
        )
        replace_with = replace_with isa AbstractString ? implode(convert(Expr, replace_with)) : _patterns(replace_with)
        return Expr(API.polars_expr_str_replace_many(expr, _patterns(patterns), replace_with, ascii_case_insensitive, leftmost))
    end
    replace_many(expr::ExprLike, replacements::Pair...; options...) = replace_many(expr, collect(Pair, replacements); options...)
    function replace_many(
            expr::ExprLike, replacements::Union{AbstractDict, AbstractVector{<:Pair}}; leftmost::Bool = false, options...
        )
        isempty(replacements) && return convert(Expr, expr)
        leftmost && replacements isa Dict && throw(
            ArgumentError(
                "`leftmost` takes the first pattern that matches, but a `Dict` has no order: give the replacements " *
                    "as pairs, such as `replace_many(expr, \"a\" => \"b\", \"c\" => \"d\"; leftmost = true)`"
            )
        )
        patterns, replace_with = [old for (old, _) in replacements], [new for (_, new) in replacements]
        return replace_many(expr, patterns, replace_with; leftmost, options...)
    end
    @curry replace_many(patterns, replace_with; ascii_case_insensitive::Bool = false, leftmost::Bool = false)
    replace_many(replacements::Union{AbstractDict, AbstractVector{<:Pair}}; options...) =
        expr -> replace_many(expr, replacements; options...)
    replace_many(replacement::Pair, others::Pair...; options...) = expr -> replace_many(expr, replacement, others...; options...)

    """
        extract_many(expr::Polars.Expr, patterns; ascii_case_insensitive::Bool=false,
                     overlapping::Bool=false, leftmost::Bool=false)::Polars.Expr

    Uses aho-corasick to extract many patterns: a list of the matches in each string.

    - `patterns`: a vector of strings, or an expression that evaluates to a list of them. They are plain
      substrings and not regular expressions.
    - `ascii_case_insensitive`: Enable ASCII-aware case-insensitive matching. When this option is
      enabled, searching will be performed without respect to case for ASCII letters (a-z and A-Z) only.
    - `overlapping`: Whether matches may overlap.
    - `leftmost`: if several patterns match at the same place, take the first one of `patterns`, instead
      of the one whose match ends first. Not together with `overlapping`.
    """
    function extract_many(
            expr::ExprLike, patterns;
            ascii_case_insensitive::Bool = false, overlapping::Bool = false, leftmost::Bool = false
        )
        return Expr(API.polars_expr_str_extract_many(expr, _patterns(patterns), ascii_case_insensitive, overlapping, leftmost))
    end
    @curry extract_many(patterns; ascii_case_insensitive::Bool = false, overlapping::Bool = false, leftmost::Bool = false)

    """
        find_many(expr::Polars.Expr, patterns; ascii_case_insensitive::Bool=false,
                  overlapping::Bool=false, leftmost::Bool=false)::Polars.Expr

    Uses aho-corasick to find many patterns: a list of the positions in each string where a match starts,
    in bytes and counting from 0. The arguments are those of [`extract_many`](@ref).
    """
    function find_many(
            expr::ExprLike, patterns;
            ascii_case_insensitive::Bool = false, overlapping::Bool = false, leftmost::Bool = false
        )
        return Expr(API.polars_expr_str_find_many(expr, _patterns(patterns), ascii_case_insensitive, overlapping, leftmost))
    end
    @curry find_many(patterns; ascii_case_insensitive::Bool = false, overlapping::Bool = false, leftmost::Bool = false)

    """
        encode(expr::Polars.Expr, encoding::Symbol)::Polars.Expr

    Encodes the bytes of each string as text, with `encoding` `:hex` or `:base64`.
    """
    @wrap_expr_method encode(expr::Expr, encoding::OptionName) polars_expr_str_encode curried = true

    """
        decode(expr::Polars.Expr, encoding::Symbol; strict::Bool=true)::Polars.Expr

    Decodes strings that [`encode`](@ref) made, with `encoding` `:hex` or `:base64`. The result is a
    `Binary` column, whose values are `Vector{UInt8}`: `cast` it to `String` if the bytes are text.

    `strict`: if `true` (default), a string that can't be decoded raises an error. If `false`, it becomes
    `missing`.
    """
    @wrap_expr_method decode(expr::Expr, encoding::OptionName; strict::Bool = true) polars_expr_str_decode curried = true

    """
        normalize(expr::Polars.Expr, form::Symbol=:NFC)::Polars.Expr

    Normalize each string to a Unicode normal form: `:NFC`, `:NFKC`, `:NFD` or `:NFKD`, as `normalize` of
    Julia's `Unicode` does. Strings that look the same, such as an `"é"` of one or of two characters, are
    equal afterwards.
    """
    @wrap_expr_method normalize(expr::Expr, form::OptionName = :NFC) polars_expr_str_normalize curried = true

    # A list of all patterns in one value, which is what polars wants. It only still accepts a column of them.
    _patterns(patterns::AbstractVector{<:Union{Missing, AbstractString}}) =
        implode(convert(Expr, collect(Union{Missing, String}, patterns)))
    _patterns(patterns::Union{ExprLike, ColId}) = _as_expr(patterns)
    _patterns(patterns) = throw(
        ArgumentError(
            "expected the patterns as a vector of strings, such as `[\"a\", \"b\"]`, or as a column of them, " *
                "such as `col(\"patterns\")`, got $(repr(patterns))"
        )
    )

    """
        replace_n(expr::Polars.Expr, pat, value, n::Integer; literal::Bool=false)::Polars.Expr

    Replaces the first `n` matches of `pat` with `value` (a negative `n` behaves like
    [`replace_all`](@ref)). If `literal` is `true`, `pat` is treated as a plain substring rather than
    a regex.
    """
    function replace_n(expr::ExprLike, pat, value, n::Integer; literal::Bool = false)
        pat, value = convert(Expr, pat), convert(Expr, value)
        return Expr(API.polars_expr_str_replace_n(expr, pat, value, literal, n)) # in another order
    end
    @curry replace_n(pat, value, n::Integer; literal::Bool = false)

    """
        split(expr::Polars.Expr, by; inclusive::Bool=false, literal::Bool=true, strict::Bool=true)::Polars.Expr
        split(by; kwargs...)::Base.Callable

    Split the string by a substring: a [List](@ref expr-list) of the pieces. If `inclusive`, they include `by`.

    With `literal = false`, `by` is a regex. An invalid one raises an error, or gives `null` with `strict = false`.
    """
    function split(expr::ExprLike, by; inclusive::Bool = false, literal::Bool = true, strict::Bool = true)
        by = convert(Expr, by)
        literal || return Expr(API.polars_expr_str_split_regex(expr, by, strict, inclusive))
        return Expr(inclusive ? API.polars_expr_str_split_inclusive(expr, by) : API.polars_expr_str_split(expr, by))
    end
    split(by; options...) = expr -> split(expr, by; options...)

    """
        splitn(expr::Polars.Expr, by, n::Integer)::Polars.Expr

    Splits each string of `expr` on the literal substring `by` into a `Struct` (see
    [Struct](@ref expr-struct)) of exactly `n` fields -- if more than `n-1` splits are possible, the
    remainder of the string is kept intact in the final field. Distinct from the `List`-returning
    [`split`](@ref), which returns a variable number of pieces.
    """
    @wrap_expr_method splitn(expr::Expr, by::Expr, n::Integer) polars_expr_str_splitn curried = true

    """
        split_exact(expr::Polars.Expr, by, n::Integer; inclusive::Bool=false)::Polars.Expr

    Splits each string of `expr` on the literal substring `by` into a `Struct` (see
    [Struct](@ref expr-struct)) of exactly `n + 1` fields, from exactly `n` split points -- if fewer
    than `n` splits are possible, the missing trailing fields get `missing` (unlike [`splitn`](@ref),
    which instead keeps the remainder intact in its final field and produces `n` fields total, not
    `n + 1`). If `inclusive`, the pieces include `by`.
    """
    function split_exact(expr::ExprLike, by, n::Integer; inclusive::Bool = false)
        f = inclusive ? API.polars_expr_str_split_exact_inclusive : API.polars_expr_str_split_exact
        return Expr(f(expr, convert(Expr, by), n))
    end
    @curry split_exact(by, n::Integer; inclusive::Bool = false)

    @wrap_expr_method join(expr::Expr, delimiter::AbstractString = ""; ignore_nulls::Bool = true) polars_expr_str_join "Aggregates every string value of `expr` (across *all* rows, or per group inside `agg`) into a single value, joined by `delimiter`. If `ignore_nulls` is `true` (default), `null` values are skipped; if `false`, any `null` poisons the whole result to `null`. Distinct from [`Lists.join`](@ref Polars.Lists.join) (joins each row's own list independently, not an aggregation across rows)." curried = true

    """
        to_integer(expr::Polars.Expr; base=10, dtype::Type{<:Integer}=Int64, strict::Bool=true)::Polars.Expr

    Parse string in base radix into decimal: `"ff"` in base 16 is 255. `base` is a number from 2 to 36, or
    an expression or the name of a column with one for each row. The resulting dtype is `dtype`.

    `strict`: if `true` (default), a string that isn't such a number raises an error. If `false`, it
    becomes `missing`.
    """
    function to_integer(expr::ExprLike; base = 10, dtype::Type{<:Integer} = Int64, strict::Bool = true)
        dtype in (Int128, UInt128) && return Expr(
            API.polars_expr_str_to_integer_of(expr, _column_or_value(base), _dtype_series(dtype, "dtype"; option = "dtype"), strict)
        )
        code = _plain_value_type_code(dtype)
        (code === nothing || dtype === Bool) &&
            throw(ArgumentError("to_integer: `dtype` must be an integer type such as `Int64`, got `$dtype`"))
        return Expr(API.polars_expr_str_to_integer(expr, _column_or_value(base), code, strict))
    end
    @curry to_integer(; base = 10, dtype::Type{<:Integer} = Int64, strict::Bool = true)

    @wrap_expr_method to_decimal(expr::Expr; scale::Integer) polars_expr_str_to_decimal "Convert a String column into a Decimal column with 38 digits, `scale` of them after the decimal point. Further decimals are rounded, and a string that isn't a number becomes `missing`." curried = true

    @wrap_expr_method extract_groups(expr::Expr, pat::AbstractString) polars_expr_str_extract_groups "Extracts every named capture group of the regex `pat` from the first match within each string of `expr`, into a `Struct` (see [Struct](@ref expr-struct)) with one field per named group. `pat` must be a plain string (not an `Expr`): the regex is compiled once, at plan time, to determine the output `Struct`'s field names." curried = true

    @wrap_expr_method from_code_point(expr::Expr) polars_expr_str_from_code_point "Convert integer Unicode code points to strings of one character. It is an error if one isn't valid."
    export from_code_point

    # `encode`, `decode` and `normalize` aren't exported either, as other packages have functions of these names.
    # `contains`/`replace`/`join`/`reverse` are intentionally not exported -- they collide with
    # `Base.contains`/`Base.replace`/`Base.join`/`Base.reverse` and are designed for qualified use
    # (`Strings.contains`, etc.); `using Polars.Strings` would otherwise clash with those.
    export slice, replace_all, extract, count_matches, to_date, to_datetime,
        pad_start, pad_end, find, replace_n, splitn, split_exact, extract_groups,
        to_time, to_integer, to_decimal, json_decode, contains_any, replace_many, extract_many, find_many
end # module Strings

export Strings
