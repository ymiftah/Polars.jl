@testset "scan_csv / read_csv / write_csv" begin
    df = DataFrame((; category = ["a", "b", "a", "b"], amount = [10, 20, 30, 40]))
    path = write_temp_csv(df)

    lf = scan_csv(path)
    @test lf isa Polars.LazyFrame

    all_rows = collect(lf)
    @test size(all_rows) == (4, 2)
    @test all_rows[:category] == df[:category]
    @test all_rows[:amount] == df[:amount]

    # read_csv is the eager entry point (collect ∘ scan_csv)
    eager = read_csv(path)
    @test eager isa Polars.DataFrame
    @test eager[:category] == df[:category]
    @test eager[:amount] == df[:amount]

    result = lf |>
        x -> group_by(x, "category") |>
        x -> agg(x, Polars.sum(col("amount"))) |>
        collect

    by_category = Dict(zip(result[:category], result[:amount]))
    @test by_category["a"] == 40
    @test by_category["b"] == 60
end

@testset "scan_csv options" begin
    dir = mktempdir()

    @testset "n_rows / row_index_name / row_index_offset" begin
        path = joinpath(dir, "basic.csv")
        write_csv(path, DataFrame((; a = [1, 2, 3])))
        @test size(read_csv(path; n_rows = 2)) == (2, 1)
        idx = read_csv(path; row_index_name = "idx", row_index_offset = 10)
        @test Tables.columnnames(idx)[1] == :idx
        @test Vector(idx[:idx]) == [10, 11, 12]
    end

    @testset "separator / quote_char / comment_prefix" begin
        path = joinpath(dir, "opts.csv")
        write(path, "# a comment\na;b\n1;\"has;semicolon\"\n2;plain\n")
        df = read_csv(path; separator = ';', comment_prefix = "#")
        @test collect(df[:b]) == ["has;semicolon", "plain"]

        no_quote_path = joinpath(dir, "noquote.csv")
        write(no_quote_path, "a\n\"literal\"\n")
        df2 = read_csv(no_quote_path; quote_char = nothing)
        @test collect(df2[:a]) == ["\"literal\""]
    end

    @testset "skip_rows / has_header" begin
        path = joinpath(dir, "skip.csv")
        write(path, "junk\na,b\n1,2\n")
        df = read_csv(path; skip_rows = 1)
        @test Tables.columnnames(df) == (:a, :b)

        path2 = joinpath(dir, "noheader.csv")
        write(path2, "1,x\n2,y\n")
        df2 = read_csv(path2; has_header = false)
        @test collect(df2[Symbol("column_1")]) == [1, 2]
    end

    @testset "null_value / missing_is_null" begin
        path = joinpath(dir, "nulls.csv")
        write(path, "a,b\n1,NA\n2,20\n")
        df = read_csv(path; null_value = "NA")
        @test isequal(collect(df[:b]), [missing, 20])

        # missing_is_null: default true means an empty field is null; false keeps it as ""
        empty_path = joinpath(dir, "empty_field.csv")
        write(empty_path, "a,b\n1,\n2,x\n")
        default_df = read_csv(empty_path)
        @test isequal(collect(default_df[:b]), [missing, "x"])
        kept_df = read_csv(empty_path; missing_is_null = false)
        @test collect(kept_df[:b]) == ["", "x"]
    end

    @testset "skip_rows_after_header" begin
        path = joinpath(dir, "skip_after_header.csv")
        write(path, "a,b\n1,x\n2,y\n3,z\n")
        df = read_csv(path; skip_rows_after_header = 1)
        @test collect(df[:a]) == [2, 3]
        @test collect(df[:b]) == ["y", "z"]
    end

    @testset "truncate_ragged_lines" begin
        path = joinpath(dir, "ragged.csv")
        write(path, "a,b\n1,2,3\n4,5\n")
        @test_throws Exception collect(scan_csv(path))
        df = read_csv(path; truncate_ragged_lines = true)
        @test collect(df[:a]) == [1, 4]
        @test collect(df[:b]) == [2, 5]
    end

    @testset "infer_schema_length" begin
        # first 2 rows look like small integers; a later row has a string value -- a short
        # infer_schema_length can miss the true (String) dtype and error/mis-parse, while
        # scanning the full file (infer_schema_length = nothing) infers String correctly
        path = joinpath(dir, "infer.csv")
        write(path, "a\n1\n2\nnot_a_number\n")
        df_full = read_csv(path; infer_schema_length = nothing)
        @test collect(df_full[:a]) == ["1", "2", "not_a_number"]
    end

    @testset "ignore_errors" begin
        path = joinpath(dir, "type_errors.csv")
        write(path, "a\n1\n2\n")
        # sanity: with a schema/dtype conflict avoided, ignore_errors just doesn't break a
        # well-formed parse
        df = read_csv(path; ignore_errors = true)
        @test collect(df[:a]) == [1, 2]
    end

    @testset "try_parse_dates" begin
        path = joinpath(dir, "dates.csv")
        write(path, "d\n2024-01-01\n2024-01-02\n")
        df = read_csv(path; try_parse_dates = true)
        @test eltype(df[:d]) == Date
    end

    @testset "allow_missing_columns" begin
        multi = mkpath(joinpath(dir, "multi"))
        write_csv(joinpath(multi, "f1.csv"), DataFrame((; x = [1, 2], y = [3, 4])))
        write_csv(joinpath(multi, "f2.csv"), DataFrame((; x = [5, 6])))
        @test_throws Exception collect(scan_csv(joinpath(multi, "*.csv")))
        df = read_csv(joinpath(multi, "*.csv"); allow_missing_columns = true)
        @test size(df) == (4, 2)
    end
end

@testset "CSV separator / quote_char must be ASCII" begin
    # polars takes these as one byte. A character from U+0080 to U+00FF used to pass as its
    # Latin-1 code, a byte that never appears alone in UTF-8: a scan silently found no separator
    # and a write produced invalid UTF-8.
    dir = mktempdir()
    path = joinpath(dir, "x.csv")
    df = DataFrame((; a = [1, 2], b = ["x", "y"]))
    write_csv(path, df)
    @test_throws ArgumentError scan_csv(path; separator = '§')
    @test_throws ArgumentError scan_csv(path; quote_char = 'é')
    @test_throws ArgumentError write_csv(joinpath(dir, "y.csv"), df; separator = '¦')
    @test_throws ArgumentError write_csv(joinpath(dir, "y.csv"), df; quote_char = '¦')
    @test_throws ArgumentError sink_csv(lazy(df), joinpath(dir, "z.csv"); separator = '§')
    # ASCII still works
    @test size(collect(scan_csv(path; separator = ','))) == (2, 2)
end

@testset "CSV schema_overrides" begin
    path = joinpath(mktempdir(), "x.csv")
    write(
        path, """
        i,f,b,s,d,t,c
        1,1.5,true,007,2024-01-02,2024-01-02T03:04:05,03:04:05
        ,2,false,010,2024-02-03,2024-02-03T04:05:06,
        """
    )
    column(name, T; options...) = read_csv(path; schema_overrides = Dict(name => T), options...)[name]

    @test eltype(read_csv(path)["s"]) == Int64
    @test collect(column("s", String)) == ["007", "010"]
    @testset "$T" for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64, Float32, Float64, String)
        i = column("i", T)
        @test eltype(i) == Union{Missing, T}
        @test isequal(collect(i), [T == String ? "1" : T(1), missing])
    end
    @test eltype(column("i", Union{Missing, Int32})) == Union{Missing, Int32}
    @test collect(column("b", String)) == ["true", "false"]
    @test collect(column("d", Date)) == [Date(2024, 1, 2), Date(2024, 2, 3)]
    @test collect(column("t", DateTime)) == [DateTime(2024, 1, 2, 3, 4, 5), DateTime(2024, 2, 3, 4, 5, 6)]
    @test isequal(collect(column("c", Time)), [Time(3, 4, 5), missing])

    # the other columns are still inferred
    df = read_csv(path; try_parse_dates = true, schema_overrides = Dict(:s => String, "d" => String))
    @test [eltype(df[name]) for name in names(df)] ==
        [Union{Missing, Int64}, Float64, Bool, String, String, DateTime, Union{Missing, Time}]
    @test Polars.collect_schema(scan_csv(path; schema_overrides = Dict("i" => Float32))).types[1] == Union{Missing, Float32}
    @test size(read_csv(path; schema_overrides = Dict{String, DataType}())) == (2, 7)
    # a name the file doesn't have changes nothing, as in the other bindings of polars
    @test names(read_csv(path; schema_overrides = Dict("nope" => String))) == names(df)
    # without a header
    @test eltype(read_csv(path; has_header = false, skip_rows = 1, schema_overrides = Dict("column_4" => String))["column_4"]) == String

    # a value that isn't of the type
    @test_throws PolarsError column("f", Int64)
    @test isequal(collect(column("f", Int64; ignore_errors = true)), [missing, 2])
    # types that can't be read from a CSV file, or aren't one column type
    @test_throws PolarsError column("i", Vector{Int64})
    for T in (Any, Real, Int128)
        err = try
            column("i", T)
        catch err
            err
        end
        @test err isa ArgumentError
        @test contains(err.msg, "schema_overrides[\"i\"]")
    end
    @test_throws TypeError read_csv(path; schema_overrides = ["i" => Int64])
end
