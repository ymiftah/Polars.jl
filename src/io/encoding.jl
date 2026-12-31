# Text in other encodings than UTF-8, which is the only one that polars reads. As in Python, `read_csv` converts the
# whole file first.

# What the bytes from 0x80 on stand for, where `\0` is for those that mean nothing. The others are ASCII.
const _LATIN1 = Char.(0x80:0xff)
const _CP1252 = [collect("€\0‚ƒ„…†‡ˆ‰Š‹Œ\0Ž\0\0‘’“”•–—˜™š›œ\0žŸ"); Char.(0xa0:0xff)]
const _LATIN9 = replace(_LATIN1, '¤' => '€', '¦' => 'Š', '¨' => 'š', '´' => 'Ž', '¸' => 'ž', '¼' => 'Œ', '½' => 'œ', '¾' => 'Ÿ')

const _ENCODINGS = Dict{String, Any}(
    "utf8" => :utf8, "utf8sig" => :utf8, "utf8lossy" => :utf8_lossy,
    "ascii" => fill('\0', 128), "usascii" => fill('\0', 128),
    "latin1" => _LATIN1, "l1" => _LATIN1, "iso88591" => _LATIN1,
    "cp1252" => _CP1252, "windows1252" => _CP1252,
    "latin9" => _LATIN9, "l9" => _LATIN9, "iso885915" => _LATIN9,
    "utf16" => nothing, "utf16le" => ltoh, "utf16be" => ntoh,
)

"""What `encoding` is: `:utf8` or `:utf8_lossy`, which polars reads itself, or how to decode it."""
function _encoding(encoding::Union{Symbol, AbstractString})
    name = replace(lowercase(String(encoding)), r"[-_ ]" => "")
    return get(_ENCODINGS, name) do
        throw(
            ArgumentError(
                "unknown encoding $(repr(encoding)), expected one of \"utf8\", \"utf8-lossy\", \"ascii\", \"latin1\", \"windows-1252\", " *
                    "\"iso-8859-15\", \"utf-16\", \"utf-16-le\" and \"utf-16-be\". For others, StringEncodings.jl can decode the " *
                    "file: `read_csv(StringDecoder(open(path), \"SHIFT_JIS\"))`"
            )
        )
    end
end

"""The contents of `source`, a file or its bytes, in UTF-8."""
function _decoded(source, encoding)
    source isa Union{InMemory, AbstractString} ||
        throw(ArgumentError("a file in the encoding $(repr(encoding)) can only be read on its own, not as one of several"))
    bytes = if source isa AbstractString
        path = _path(source)
        isfile(path) || throw(
            ArgumentError("there is no local file $(repr(path)). In the encoding $(repr(encoding)), only a single one can be read, by its path")
        )
        read(path)
    else
        _bytes(source)
    end
    # Those of gzip and of zstd. The bytes of a compressed file would make some text in most encodings.
    any(start -> length(bytes) >= length(start) && view(bytes, eachindex(start)) == start, ([0x1f, 0x8b], [0x28, 0xb5, 0x2f, 0xfd])) &&
        throw(ArgumentError("a compressed file can only be read in UTF-8: decompress it first"))
    return _decode(bytes, _encoding(encoding), encoding)
end

function _decode(bytes, table::Vector{Char}, encoding)
    isascii(bytes) && return bytes
    out = IOBuffer(; sizehint = length(bytes) + length(bytes) ÷ 8)
    for (i, byte) in enumerate(bytes)
        if byte < 0x80
            write(out, byte)
        else
            char = table[byte - 0x7f]
            char == '\0' && _undecodable(encoding, i)
            print(out, char)
        end
    end
    return take!(out)
end
function _decode(bytes, order::Function, encoding)
    iseven(length(bytes)) || _undecodable(encoding, length(bytes))
    units = UInt16[order(unit) for unit in reinterpret(UInt16, bytes)]
    text = transcode(String, units)::String
    Base.isvalid(text) || throw(ArgumentError("the file isn't valid in the encoding $(repr(encoding))"))
    return Vector{UInt8}(chopprefix(text, "\ufeff"))
end
function _decode(bytes, ::Nothing, encoding)
    isempty(bytes) && return bytes
    start = first(bytes, 2)
    order = start == [0xff, 0xfe] ? ltoh : start == [0xfe, 0xff] ? ntoh : throw(
            ArgumentError("a file in UTF-16 starts with a byte order mark, and this one doesn't: use \"utf-16-le\" or \"utf-16-be\" for one without")
        )
    return _decode(bytes, order, encoding)
end

_undecodable(encoding, i) = throw(ArgumentError("byte $i of the file isn't valid in the encoding $(repr(encoding))"))
