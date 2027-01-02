# The functions of expressions for a `Series`. Each gives what it gives in a query, so what they compute is tested there.

@testset "every function of an expression takes a Series" begin
    # These make no sense without a frame, or for the name of a single column.
    without = (
        :exclude, :inspect, :keep_name, :map_batches, :map_fields, :map_name, :over, :prefix, :prefix_fields, :remove, :replace_name, :rolling,
        :strip_name_prefix, :strip_name_suffix, :suffix, :suffix_fields, :time, :to_lowercase, :to_uppercase, :when,
    )
    types_of(method) = Base.unwrap_unionall(method.sig).parameters[2:end]
    lacking = Symbol[]
    for mod in (Polars, Strings, Dt, Lists, Arrays, Structs, Categoricals, Binaries), name in names(mod; all = true)
        isdefined(mod, name) && !startswith(String(name), r"[_#]") || continue
        f = getfield(mod, name)
        f isa Function && parentmodule(f) === mod || continue
        takes(types...) = any(method -> any(in(types), types_of(method)), methods(f))
        takes(Polars.Expr, Polars.ExprLike) && !takes(Series) && name ∉ without && push!(lacking, name)
    end
    @test lacking == []
end

@testset "a Series of the results" begin
    s = Series("s", [3, 1, missing, 2])
    @test isequal(collect(cum_sum(s)), [3, 4, missing, 6])
    @test isequal(collect(rank(s, :min; descending = true)), [1, 3, missing, 2])
    @test collect(is_null(s)) == [false, false, true, false]
    @test isequal(collect(fill_null(s, 0)), [3, 1, 0, 2])
    @test isequal(collect(fill_null(s; strategy = :forward)), [3, 1, 1, 2])
    @test isequal(collect(clip(s, 2, 3)), [3, 2, missing, 2])
    @test isequal(collect(round(Series("f", [1.26, -2.5]), 1)), [1.3, -2.5])
    @test isequal(collect(abs(Series("f", [-1, missing]))), [1, missing])
    @test isequal(collect(log(2, Series("f", [8.0]))), [3.0])
    @test collect(replace_strict(s, [1, 2, 3, missing], ["a", "b", "c", "d"])) == ["c", "a", "d", "b"]
    @test isequal(collect(map_elements(x -> 2x, s; return_type = Int64)), [6, 2, missing, 4])
    @test isequal(collect(rolling_map(sum, s, 2)), [missing, 4, missing, missing])
    @test isequal(collect(filter(s, s .> 1)), [3, 2])
    @test isequal(collect(zip_with(s, [true, false, missing, true], Series("o", [7, 8, 9, 0]))), [3, 8, 9, 2])
    # the name stays, also if it is empty
    @test Polars.name(cum_sum(s)) == "s"
    @test Polars.name(cum_sum(Series("", [1, 2]))) == ""
    @test Polars.name(rename(s, "t")) == "t"
    @test cum_sum(Series("s", Int[])) |> length == 0
    # the modules
    @test collect(Strings.uppercase(Series("t", ["ab"]))) == ["AB"]
    @test collect(Series("t", ["ab"]) |> Strings.contains("b")) == [true]
    @test collect(Dt.year(Series("d", [Date(2024, 2, 1)]))) == [2024]
    @test collect(Lists.get(Series("l", [[1, 2], [3]]), 0)) == [1, 3]
    @test collect(Structs.field_by_name(Series("x", [(a = 1, b = "u")]), "b")) == ["u"]
    @test_throws PolarsError cum_sum(Series("t", ["a"]))
end

@testset "one value" begin
    s = Series("s", [3, 1, missing, 2])
    @test null_count(s) === 1
    @test n_unique(s) == 4
    @test approx_n_unique(s) === 4
    @test Polars.len(s) === 4
    @test has_nulls(s) === true
    @test is_empty(s) === false
    @test is_empty(Series("s", Int[])) === true
    @test is_empty(filter(s, is_null(s)); ignore_nulls = true) === true
    @test arg_max(s) == 0
    @test Polars.max(s) == 3
    @test search_sorted(Series("s", [1, 2, 2, 9]), 2) == 1
    @test collect(search_sorted(Series("s", [1, 2, 2, 9]), [2, 10])) == [1, 4]
    @test estimated_size(Series("s", [1, 2])) == 16
end

@testset "a Series as the second argument" begin
    df = DataFrame((; a = [1, 2, 3], l = [[1, 2], [2], [4]]))
    values = Series("v", [1, 3])
    @test values_of(df, col("a") |> is_in(values)) == [true, false, true]
    @test values_of(df, col("a") |> fill_null(Series("v", [7, 8, 9]))) == [1, 2, 3]
    @test collect(is_in(df["a"], values)) == [true, false, true]
    # A `Series` of lists has one for each row, and one of values is a single list.
    lists = Series("v", [[1, 9], [9], [3]])
    @test collect(is_in(df["a"], lists)) == [true, false, true]
    @test collect(Lists.union(df["l"], lists)) == [[1, 2, 9], [2, 9], [4, 3]]
    @test collect(Lists.set_intersection(df["l"], Series("v", [2, 4]))) == [[2], [2], [4]]
end

@testset "functions of a Series only" begin
    s = Series("s", [3, 1, missing, 2])
    @test isequal(collect(scatter(s, [0, -1], [7, missing])), [7, 1, missing, missing])
    @test isequal(collect(scatter(s, 2, 5)), [3, 1, 5, 2])
    @test isequal(collect(s), [3, 1, missing, 2])
    @test_throws "out of bounds" scatter(s, 4, 1)
    @test_throws "3 values for 2 indices" scatter(s, [0, 1], [1, 2, 3])
    @test_throws PolarsError scatter(s, 0, "x")
    @test isequal(collect(Polars.set(s, [true, false, missing, true], 9)), [9, 1, missing, 9])
    @test isequal(collect(Polars.set(s, is_null(s), 9)), [3, 1, 9, 2])
    @test_throws ArgumentError Polars.set(s, [true], 9)
    @test isequal(collect(new_from_index(s, 1, 3)), [1, 1, 1])
    @test names(to_frame(s)) == ["s"]
    @test names(to_frame(s, "t")) == ["t"]
    @test collect(append(s, Series("o", [1.5]))) |> last == 1.5
    @test_throws PolarsError append(s, Series("o", [1.5]); upcast = false)
    @test isequal(collect(Polars.clear(s, 2)), [missing, missing])
    @test length(Polars.clear(s)) == 0
    for (values, T) in (
            ([1, 127], Int8), ([1, 128], Int16), ([-129, missing], Int16), (UInt64[300], UInt16), (Int64[], Int8),
            ([1.5], Float32), (["a"], String), ([2^40], Int64),
        )
        @test nonmissingtype(eltype(shrink_dtype(Series("s", values)))) == T
    end
    @test collect(reinterpret(Series("s", [-1]); signed = false)) == [typemax(UInt64)]
    @test names(unnest(Series("s", [(a = 1, b = 2)]))) == ["a", "b"]
end

@testset "equals" begin
    s = Series("s", [3, 1, missing])
    @test equals(s, s)
    @test !equals(s, s; null_equal = false)
    @test equals(s, rename(s, "t"))
    @test !equals(s, rename(s, "t"); check_names = true)
    @test equals(s, cast(s, Int32))
    @test !equals(s, cast(s, Int32); check_dtypes = true)
    @test !equals(s, Series("s", [3, 1, 2]))
    @test !equals(s, Series("s", [3, 1]))
end

@testset "functions of a Series that Julia has for a vector too" begin
    s = Series("s", [3, 1, 2])
    @test shuffle(s; seed = 1) isa Series && collect(shuffle(s; seed = 1)) == values_of(DataFrame(s), shuffle(col("s"); seed = 1))
    @test sort(shuffle(s)) == 1:3
    @test max(s) == 3 && min(s) == 1
    @test max(s, [3, 2]) == [3, 2] # of two vectors, as in Julia
end

@testset "a Series next to the piped forms" begin
    s, by, t = Series("s", ["a", "b", "c"]), Series("o", [3, 1, 2]), Series("t", [1, 2, 4])
    @test sort_by(s, by) == ["b", "c", "a"]
    @test sort_by(s, Series("o", ["z", "y", "x"])) == ["c", "b", "a"]
    @test top_k_by(s, by, 1) == ["a"] && bottom_k_by(s, 1, by) == ["b"]
    @test rolling_sum_by(by, t, "2i") == rolling_sum_by(by, t; window_size = "2i") == [3, 4, 2]
    @test values_of(DataFrame(by), col("o") |> rolling_sum_by(t, "2i")) == [3, 4, 2]
    @test rolling_rank_by(by, t, "2i") == [1, 1, 1]
    @test map_elements(x -> x * "!", s) == map_elements(s, x -> x * "!") == ["a!", "b!", "c!"]
    @test Strings.extract(s, "([ab])", 1) |> collect |> first == "a"
end
