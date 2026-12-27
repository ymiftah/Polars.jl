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

# The files foods1.csv and foods2.csv of py-polars' tests.
const FOODS1_CSV = """
category,calories,fats_g,sugars_g
vegetables,45,0.5,2
seafood,150,5,0
meat,100,5,0
fruit,60,0,11
seafood,140,5,1
meat,120,10,1
vegetables,20,0,2
fruit,30,0,5
seafood,130,5,0
fruit,50,4.5,0
meat,110,7,0
vegetables,25,0,2
fruit,30,0,3
vegetables,22,0,3
vegetables,25,0,4
seafood,100,5,0
seafood,200,10,0
seafood,200,7,2
fruit,60,0,11
meat,110,7,0
vegetables,25,0,3
seafood,200,7,2
seafood,130,1.5,0
fruit,130,0,25
meat,100,7,0
vegetables,30,0,5
fruit,50,0,11
"""
const FOODS2_CSV = """
category,calories,fats_g,sugars_g
meat,101,8,0
vegetables,44,0.3,3
seafood,129,4,1
fruit,49,4.4,0
meat,95,4,0
vegetables,24,0,1
fruit,123,0,24
fruit,59,0,9
fruit,27,0,2
vegetables,21,0,3
fruit,61,0,12
vegetables,26,0,4
seafood,146,6,2
vegetables,23,0,2
fruit,51,1,13
meat,111,8,2
seafood,104,4,1
meat,123,12,0
seafood,201,8,4
vegetables,35,1,7
vegetables,21,1,3
seafood,133,1.6,1
meat,110,5,0
seafood,192,6,0
seafood,142,4,0
fruit,31,0,4
seafood,194,12,1
"""

"""A new directory with `foods1.csv` and `foods2.csv`."""
function foods_dir()
    dir = mktempdir()
    write(joinpath(dir, "foods1.csv"), FOODS1_CSV)
    write(joinpath(dir, "foods2.csv"), FOODS2_CSV)
    return dir
end

"""Writes each text to its own CSV file in a new directory and returns the glob that scans them all."""
function csv_glob(texts...)
    dir = mktempdir()
    for (i, text) in enumerate(texts)
        write(joinpath(dir, "$i.csv"), text)
    end
    return joinpath(dir, "*.csv")
end

column_values(df) = [collect(df[name]) for name in names(df)]

@testset "scan_csv: foods files, globs and row limits" begin
    dir = foods_dir()
    one, both = joinpath(dir, "foods1.csv"), joinpath(dir, "foods*.csv")
    # py-polars: io/test_lazy_csv.py::test_scan_csv, ::test_csv_slice_offset_zero, ::test_scan_csv_slice_offset_zero
    path = joinpath(dir, "small.csv")
    write(path, "a,b,c\n1,i,16200126\n2,j,16250130\n3,k,17220012\n4,l,17290009\n")
    @test size(collect(scan_csv(path))) == (4, 3)
    @test collect(collect(slice(scan_csv(path), 0, 100))["a"]) == 1:4
    # py-polars: io/test_lazy_csv.py::test_scan_csv_no_cse_deadlock
    @test collect(collect(concat(fill(scan_csv(path), 9)))["a"]) == repeat(1:4, 9)
    # py-polars: io/test_lazy_csv.py::test_csv_list_arg
    df = collect(scan_csv(both))
    @test size(df) == (54, 4)
    @test [column[1] for column in column_values(df)] == ["vegetables", 45, 0.5, 2]
    @test [column[end] for column in column_values(df)] == ["seafood", 194, 12.0, 1]
    # py-polars: io/test_csv.py::test_csv_globbing
    df = collect(select(scan_csv(both), "category", "sugars_g"))
    @test size(df) == (54, 2)
    @test [column[1] for column in column_values(df)] == ["vegetables", 2]
    @test [column[end] for column in column_values(df)] == ["seafood", 1]
    overrides = Dict("category" => String, "calories" => Int32, "fats_g" => Float32, "sugars_g" => Int32)
    @test Polars.schema(read_csv(both; schema_overrides = overrides)).types == (String, Int32, Float32, Int32)
    # py-polars: io/test_lazy_csv.py::test_glob_n_rows
    df = collect(scan_csv(both; n_rows = 40))
    @test size(df) == (40, 4)
    @test [column[[1, 40]] for column in column_values(df)] == [["vegetables", "seafood"], [45, 146], [0.5, 6.0], [2, 2]]
    # py-polars: io/test_lazy_csv.py::test_lazy_n_rows
    df = collect(filter(scan_csv(one; n_rows = 4, row_index_name = "idx"), col("idx") > 2))
    @test names(df) == ["idx", "category", "calories", "fats_g", "sugars_g"]
    @test column_values(df) == [[3], ["fruit"], [60], [0.0], [11]]
    # py-polars: io/test_csv.py::test_csv_schema_offset
    df = collect(scan_csv(one; skip_rows = 4))
    @test names(df) == ["fruit", "60", "0", "11"]
    @test size(df) == (23, 4)
    @test Polars.schema(df).types == (String, Int64, Float64, Int64)
    for infer_schema_length in (100, 1)
        df = collect(scan_csv(one; skip_rows_after_header = 24, infer_schema_length))
        @test names(df) == ["category", "calories", "fats_g", "sugars_g"]
        @test column_values(df) == [["meat", "vegetables", "fruit"], [100, 30, 50], [7, 0, 0], [0, 5, 11]]
        @test Polars.schema(df).types == (String, Int64, Int64, Int64)
    end
    # py-polars: io/test_csv.py::test_skip_rows_after_header
    path = joinpath(dir, "a.csv")
    write(path, "a\n1\n2\n3\n4\n5\n")
    for engine in (:in_memory, :streaming)
        @test collect(collect(scan_csv(path; skip_rows_after_header = 2); engine)["a"]) == [3, 4, 5]
    end
end

@testset "scan_csv: row index" begin
    path = joinpath(foods_dir(), "foods1.csv")
    vegetables = col("category") == "vegetables"
    # py-polars: io/test_lazy_csv.py::test_row_index
    @test collect(read_csv(path; row_index_name = "row_index")["row_index"]) == 0:26
    lf = scan_csv(path; row_index_name = "row_index")
    @test collect(collect(filter(lf, vegetables))["row_index"]) == [0, 6, 11, 13, 14, 20, 25]
    df = collect(filter(with_row_index(lf, "foo"; offset = 10), vegetables))
    @test collect(df["foo"]) == [10, 16, 21, 23, 24, 30, 35]
    # py-polars: io/test_lazy_csv.py::test_lazy_row_index_no_push_down
    q = filter(filter(with_row_index(scan_csv(path), "index"), col("index") > 13), vegetables)
    @test !occursin("FILTER", explain(q))
    df = collect(q)
    @test Polars.schema(df).types == (UInt32, String, Int64, Float64, Int64)
    @test column_values(df) == [[14, 20, 25], fill("vegetables", 3), [25, 25, 30], [0.0, 0.0, 0.0], [4, 3, 5]]
    # py-polars: io/test_lazy_csv.py::test_scan_empty_csv_with_row_index
    empty = tempname()
    write_csv(empty, DataFrame((; a = String[])))
    df = collect(with_row_index(scan_csv(empty), "idx"))
    @test names(df) == ["idx", "a"]
    @test Polars.schema(df).types == (UInt32, String)
    @test size(df) == (0, 2)
end

@testset "scan_csv: schema_overrides and renaming" begin
    dir = foods_dir()
    one, both = joinpath(dir, "foods1.csv"), joinpath(dir, "foods*.csv")
    new_names = ["category", "calories", "fats_g", "sugars_g"] .=> ["category_foo", "calories_foo", "fats_g_foo", "sugars_g_foo"]
    for path in (one, both)
        # py-polars: io/test_lazy_csv.py::test_scan_csv_schema_overwrite_and_dtypes_overwrite
        lf = rename(scan_csv(path; schema_overrides = Dict("calories" => String, "fats_g" => Float32)), new_names...)
        schema = Polars.collect_schema(lf)
        @test schema.names == Tuple(Symbol.(last.(new_names)))
        @test nonmissingtype.(schema.types) == (String, String, Float32, Int64)
        @test Polars.schema(collect(lf)).types == (String, String, Float32, Int64)
        # py-polars: io/test_lazy_csv.py::test_scan_csv_schema_overwrite_and_small_dtypes_overwrite
        for T in (Int8, UInt8, Int16, UInt16)
            lf = rename(scan_csv(path; schema_overrides = Dict("calories" => String, "sugars_g" => T)), new_names...)
            df = collect(lf)
            @test names(df) == last.(new_names)
            @test Polars.schema(df).types == (String, String, Float64, T)
            # py-polars: io/test_lazy_csv.py::test_scan_csv_schema_new_columns_dtypes
            renamed = rename(
                scan_csv(path; schema_overrides = Dict("calories" => String, "sugars_g" => T)),
                "fats_g" => "fats", "sugars_g" => "sugars"
            )
            @test names(collect(renamed)) == ["category", "calories", "fats", "sugars"]
            @test Polars.schema(collect(renamed)).types == (String, String, Float64, T)
        end
    end
    lf = rename(scan_csv(one), "category" => "colw", "calories" => "colx", "fats_g" => "coly", "sugars_g" => "colz")
    schema = Polars.collect_schema(lf)
    @test schema.names == (:colw, :colx, :coly, :colz)
    @test nonmissingtype.(schema.types) == (String, Int64, Float64, Int64)
    plain = read_csv(one)
    @test column_values(collect(select(lf, "colz", "colx"))) == [collect(plain["sugars_g"]), collect(plain["calories"])]
    # py-polars: io/test_lazy_csv.py::test_scan_csv_schema_overwrite_not_projected_8483
    lf = scan_csv(one; schema_overrides = Dict("calories" => String, "sugars_g" => Int8))
    df = collect(select(lf, Polars.len()))
    @test Polars.schema(df).types == (UInt32,)
    @test column_values(df) == [[27]]
    # py-polars: io/test_lazy_csv.py::test_scan_csv_count_rows_async_with_schema
    path = tempname()
    write_csv(path, DataFrame((; a = 0:9)))
    @test column_values(collect(select(scan_csv(path; schema_overrides = Dict("a" => Int64)), Polars.len()))) == [[10]]
    # py-polars: io/test_lazy_csv.py::test_scan_csv_schema_overrides_dtype_list_17813
    path = tempname()
    write(path, "a,b,c,d,e\n1,2,3,4,5\n6,7,8,9,10\n")
    lf = scan_csv(path; schema_overrides = Dict(name => String for name in ("a", "b", "c", "d")))
    @test Polars.schema(collect(lf)).types == (String, String, String, String, Int64)
    lf = scan_csv(path; schema_overrides = Dict("a" => Int64))
    @test Polars.schema(collect(lf)).types == (Int64, Int64, Int64, Int64, Int64)
    # py-polars: io/test_lazy_csv.py::test_scan_csv_schema_overrides_dtype_list_file_info_cache
    path = tempname()
    write(path, "a,b\n1,2\n3,4\n")
    strings = select(scan_csv(path; schema_overrides = Dict("a" => String)), alias(col("a"), "a_string"))
    floats = select(scan_csv(path; schema_overrides = Dict("a" => Float64)), alias(col("a"), "a_float"))
    df = collect(concat([strings, floats]; how = :horizontal))
    @test names(df) == ["a_string", "a_float"]
    @test Polars.schema(df).types == (String, Float64)
    @test column_values(df) == [["1", "3"], [1.0, 3.0]]
end

@testset "scan_csv: several files" begin
    # py-polars: io/test_lazy_csv.py::test_glob_skip_rows
    text(i) = "\nmetadata goes here\nfile number $i\nfoo,bar,baz\n1,2,3\n4,5,6\n7,8,9\n"
    df = read_csv(csv_glob(text(0), text(1)); skip_rows = 2)
    @test names(df) == ["foo", "bar", "baz"]
    @test column_values(df) == [[1, 4, 7, 1, 4, 7], [2, 5, 8, 2, 5, 8], [3, 6, 9, 3, 6, 9]]
    for engine in (:in_memory, :streaming)
        # py-polars: io/test_lazy_csv.py::test_file_list_schema_mismatch
        for second in ("b\n4\n5\n6\n", "b,c\n4,7\n5,8\n6,9\n")
            lf = scan_csv(csv_glob("a\n1\n2\n3\n", second))
            @test_throws PolarsError collect(lf; engine)
        end
        # py-polars: io/test_lazy_csv.py::test_file_list_schema_supertype
        df = collect(scan_csv(csv_glob("a\n1\n2\n", "a\nb\nc\n")); engine)
        @test collect(df["a"]) == ["1", "2", "b", "c"]
        # py-polars: io/test_lazy_csv.py::test_file_list_comment_skip_rows_16327
        df = collect(scan_csv(csv_glob("# comment\na\nb\nc\n", "a\nb\nc\n"); comment_prefix = "#"); engine)
        @test collect(df["a"]) == ["b", "c", "b", "c"]
    end
    # py-polars: io/test_lazy_csv.py::test_scan_csv_missing_columns_insert
    df = collect(scan_csv(csv_glob("x,y\n1,2", "x,z\n3,4"); allow_missing_columns = true))
    @test names(df) == ["x", "y", "z"]
    @test isequal(column_values(df), [[1, 3], [2, missing], [missing, 4]])
    # py-polars: io/test_csv.py::test_scan_csv_missing_columns_27268
    df = collect(scan_csv(csv_glob("b\nb1\n", "a,b\na1,b2\n"); allow_missing_columns = true))
    @test names(df) == ["b", "a"]
    @test isequal(column_values(df), [["b1", "b2"], [missing, "a1"]])
    # py-polars: io/test_lazy_csv.py::test_csv_negative_slice_comment_char_22996
    df = collect(tail(scan_csv(csv_glob("a,b\n1,1\n", "a,b\n1,1\n"); comment_prefix = "#"), 100))
    @test column_values(df) == [[1, 1], [1, 1]]
    # py-polars: io/test_lazy_csv.py::test_scan_csv_multiple_files_skip_rows_overflow_26127
    file = "foo,bar,baz\n1,2,3\n4,5,6"
    df = collect(scan_csv(csv_glob(file, file); n_rows = 4, skip_rows = 2))
    @test names(df) == ["4", "5", "6"]
    @test Polars.schema(df).types == (String, String, String)
    @test size(df) == (0, 3)
    # py-polars: io/test_lazy_csv.py::test_scan_csv_infer_schema_files
    df = collect(scan_csv(csv_glob("a\n1\n", "a\nA\n")))
    @test collect(df["a"]) == ["1", "A"]
end

@testset "scan_csv: values, errors and inference" begin
    # py-polars: io/test_lazy_csv.py::test_csv_null_values_with_projection_15515
    path = tempname()
    write(path, "IndCode,SireCode,BirthDate,Flag\nID00316,.,19940315,\n")
    lf = with_columns(scan_csv(path; null_value = "."), alias(col("SireCode"), "SireKey"))
    df = collect(select(lf, "SireKey", "BirthDate"))
    @test names(df) == ["SireKey", "BirthDate"]
    @test isequal(column_values(df), [[missing], [19940315]])
    # py-polars: io/test_lazy_csv.py::test_csv_io_object_utf8_23629
    for (a, b) in (("é,è", "c,d"), ("Ú;и", "c;d"), ("a,b", "c,d"), ("é,"^10_000 * "è", "c,"^10_000 * "d"))
        path = tempname()
        write_csv(path, DataFrame((; a = [a], b = [b])))
        @test column_values(read_csv(path)) == [[a], [b]]
    end
    # py-polars: io/test_lazy_csv.py::test_scan_empty_csv
    path = tempname()
    write(path, "")
    lf = scan_csv(path)
    @test_throws PolarsError collect(lf)
    # py-polars: io/test_lazy_csv.py::test_scan_csv_with_column_names_nonexistent_file, ::test_scan_csv_new_columns_resolves_at_ir_22334
    lf = scan_csv(joinpath(mktempdir(), "my-nonexistent-data.csv"))
    @test lf isa Polars.LazyFrame
    @test_throws PolarsError collect(lf)
    # py-polars: io/test_lazy_csv.py::test_select_nonexistent_column
    write(path, "a\n1")
    lf = select(scan_csv(path), "b")
    @test_throws PolarsError collect(lf)
    # py-polars: io/test_lazy_csv.py::test_scan_csv_progressive_infer_schema_length
    n = 60_000
    df = DataFrame((; a = 0:(n - 1), b = Float64.(0:(n - 1))))
    for compression in (:uncompressed, :zstd, :gzip)
        path = tempname()
        sink_csv(df, path; compression)
        for infer_schema_length in (1, 2, 100, n - 1, n, n + 1, nothing)
            @test Polars.schema(read_csv(path; infer_schema_length)).types == (Int64, Float64)
        end
    end
end

@testset "scan_csv: cache, low_memory and rechunk don't change the result" begin
    path = joinpath(mktempdir(), "options.csv")
    write(path, "a,b\n1,x\n,y\n3,\n")
    want = scan_csv(path) |> collect
    for flag in (false, true), kw in ((; cache = flag), (; low_memory = flag), (; rechunk = flag))
        @test isequal(collect(scan_csv(path; kw...)), want)
    end
end
