import Polars as Pl
using Test

@testset "scan_parquet cast_policy" begin
    @testset "cast_policy accepts a Dict" begin
        dir = mktempdir()
        Pl.write_parquet("$dir/a.parquet", Pl.DataFrame((; x = Float32[1])))
        Pl.write_parquet("$dir/b.parquet", Pl.DataFrame((; x = [2.0])))
        # fails to read unless the flag of the Dict is applied
        result = Pl.collect(Pl.scan_parquet(dir; cast_policy = Dict(:float_downcast => true)))
        @test collect(result[:x]) == Float32[1, 2]
    end

    @testset "CastPolicy defaults match upstream ERROR_ON_MISMATCH" begin
        p = Pl.CastPolicy()
        @test p.integer_upcast == false
        @test p.null_upcast == true
        @test p.missing_struct_fields_raise == true
        @test p.extra_struct_fields_raise == true
    end

    @testset "_dict_to_cast_policy rejects unknown keys" begin
        @test_throws MethodError Pl._dict_to_cast_policy(Dict(:not_a_real_field => true))
    end
end
