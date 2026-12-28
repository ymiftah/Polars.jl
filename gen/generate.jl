using Clang.Generators

cd(@__DIR__)

include_dir = normpath(joinpath(@__DIR__, "../c-polars/include"))
headers = [joinpath(include_dir, "polars.h")]

options = load_options(joinpath(@__DIR__, "generator.toml"))

args = get_default_args()
push!(args, "-I$include_dir")

ctx = create_context(headers, args, options)

build!(ctx)

# Clang.jl has no option for either of the two changes below, so they are made in the text it wrote.

# With `gc_safe`, Julia's garbage collector does not wait for a call to return. Without it, one long
# query stops every other Julia thread at its next collection, and the process hangs if the query itself
# needs one of those threads to go on.
gc_safe(bindings) = replace(bindings, "@ccall libpolars." => "@ccall gc_safe = true libpolars.")

# A function that returns a `polars_error_t` and has a last parameter `out` becomes one that takes
# everything but `out`, and returns what the library wrote there or throws the error. So no caller can
# forget to check. The others report through a callback, which `_write_through` in src/Polars.jl takes
# care of, or have a second result.
function check_errors(bindings)
    fallible = r"""
    ^function[ ](\w+)\((?:(.*),[ ])?out\)\n
    \s+(@ccall[ ].*[ (]out::Ptr\{(.+)\}\)::Ptr\{polars_error_t\})\n
    end$"""mx
    for (; match, captures) in collect(eachmatch(fallible, bindings))
        name, args, call, type = captures
        occursin("IOCallback", call) && continue
        inputs, all = args === nothing ? ("", "out") : (args, "$args, out")
        checked = """
        function $name($inputs)
            out = Ref{$type}()
            polars_error($call)
            return out[]
        end"""
        bindings = replace(bindings, "    $name($all)\n\n" => "    $name($inputs)\n\n", match => checked)
    end
    return bindings
end

output = joinpath(@__DIR__, options["general"]["output_file_path"])
write(output, check_errors(gc_safe(read(output, String))))
