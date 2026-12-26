using Clang.Generators

cd(@__DIR__)

include_dir = normpath(joinpath(@__DIR__, "../c-polars/include"))
headers = [joinpath(include_dir, "polars.h")]

options = load_options(joinpath(@__DIR__, "generator.toml"))

args = get_default_args()
push!(args, "-I$include_dir")

ctx = create_context(headers, args, options)

build!(ctx)

# Clang.jl has no option for this. With `gc_safe`, Julia's garbage collector does not wait for a call
# to return. Without it, one long query stops every other Julia thread at its next collection, and
# the process hangs if the query itself needs one of those threads to go on.
output = joinpath(@__DIR__, options["general"]["output_file_path"])
bindings = replace(read(output, String), "@ccall libpolars." => "@ccall gc_safe = true libpolars.")
write(output, bindings)
