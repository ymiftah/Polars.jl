# JET looks for errors that the types already show, such as a call without a method. The results change with the version
# of Julia and of JET, so this has its own job in Tests.yml, with a fixed one of both, and isn't part of `runtests.jl`:
#
#   julia +1.13 --project=test/jet -e 'import Pkg; Pkg.instantiate()'
#   julia +1.13 --project=test/jet test/jet/jet.jl
using JET, Polars, Test

# Only what is wrong in our code. Without `target_modules`, it is also what happens inside other packages.
@testset "JET" begin
    JET.test_package(Polars; target_modules = (Polars,))
end
