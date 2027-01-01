# Shared sample-data builders for the test suite, analogous to py-polars' conftest.py fixtures.
# Keep genuinely one-off/edge-case data inline in the test file that needs it instead of adding
# a fixture here.

"""Small dataframe mixing strings and numerics, for join/sort/group_by tests."""
fruits_cars_df() = DataFrame(
    (;
        fruits = ["banana", "banana", "apple", "apple", "banana"],
        cars = ["beetle", "audi", "beetle", "beetle", "beetle"],
        A = [1, 2, 3, 4, 5],
        B = [5, 4, 3, 2, 1],
    )
)

"""One column per major scalar dtype (with a null in each), for schema/round-trip coverage."""
kitchen_sink_df() = DataFrame(
    (;
        int = [1, 2, 3, missing],
        float = [1.5, 2.5, missing, 4.5],
        bool = [true, false, true, missing],
        str = ["a", "b", missing, "d"],
        date = [Date(2024, 1, 1), Date(2024, 1, 2), Date(2024, 1, 3), missing],
        datetime = [DateTime(2024, 1, 1, 0), DateTime(2024, 1, 1, 1), missing, DateTime(2024, 1, 1, 3)],
    )
)

"""24h hourly DateTime series across two stores, for dynamic/rolling group-by tests."""
hourly_store_df() = DataFrame(
    (;
        time = DateTime(2024, 1, 1) .+ Hour.(0:23),
        store = repeat(["a", "b"], 12),
        value = collect(1:24),
    )
)

# The files foods1 and foods2 of py-polars' tests, a row after the other.
const FOODS1 = """
vegetables,45,0.5,2 seafood,150,5,0 meat,100,5,0 fruit,60,0,11 seafood,140,5,1 meat,120,10,1
vegetables,20,0,2 fruit,30,0,5 seafood,130,5,0 fruit,50,4.5,0 meat,110,7,0 vegetables,25,0,2 fruit,30,0,3
vegetables,22,0,3 vegetables,25,0,4 seafood,100,5,0 seafood,200,10,0 seafood,200,7,2 fruit,60,0,11
meat,110,7,0 vegetables,25,0,3 seafood,200,7,2 seafood,130,1.5,0 fruit,130,0,25 meat,100,7,0
vegetables,30,0,5 fruit,50,0,11"""
const FOODS2 = """
meat,101,8,0 vegetables,44,0.3,3 seafood,129,4,1 fruit,49,4.4,0 meat,95,4,0 vegetables,24,0,1 fruit,123,0,24
fruit,59,0,9 fruit,27,0,2 vegetables,21,0,3 fruit,61,0,12 vegetables,26,0,4 seafood,146,6,2
vegetables,23,0,2 fruit,51,1,13 meat,111,8,2 seafood,104,4,1 meat,123,12,0 seafood,201,8,4 vegetables,35,1,7
vegetables,21,1,3 seafood,133,1.6,1 meat,110,5,0 seafood,192,6,0 seafood,142,4,0 fruit,31,0,4
seafood,194,12,1"""
function _foods(text)
    rows = split.(split(text), ',')
    return DataFrame(
        (;
            category = String.(getindex.(rows, 1)), calories = parse.(Int, getindex.(rows, 2)),
            fats_g = parse.(Float64, getindex.(rows, 3)), sugars_g = parse.(Int, getindex.(rows, 4)),
        )
    )
end
foods1() = _foods(FOODS1)
foods2() = _foods(FOODS2)

"""The values of `expr` on `df`."""
values_of(df, expr) = collect(select(df, alias(expr, "r"))["r"])

"""The columns of `df`, as a `NamedTuple` of vectors."""
columns_of(df) = NamedTuple(Symbol(name) => collect(df[name]) for name in names(df))

"""polars' names of the types of the columns."""
dtype_names(df) = String.(strip.(split(strip(split(Polars.native_repr(df), '\n')[5], '│'), '┆')))
first_dtype(df) = first(dtype_names(df))

"""Whether both have the same columns, with the same types of polars and the same values."""
same_frame(a, b) = names(a) == names(b) && dtype_names(a) == dtype_names(b) && isequal(columns_of(a), columns_of(b))

"""`path` as polars gives it back, which is with `/` on Windows too."""
polars_path(path) = Sys.iswindows() ? replace(path, '\\' => '/') : path

"""The URI of the file `path`. On Windows, a path has no slash at its start."""
file_uri(path) = (Sys.iswindows() ? "file:///" : "file://") * polars_path(path)

"""Writes `df` to a fresh temp parquet file and returns its path."""
function write_temp_parquet(df; name = "data.parquet")
    dir = mktempdir()
    path = joinpath(dir, name)
    write_parquet(path, df)
    return path
end

"""Writes `df` to a fresh temp CSV file and returns its path."""
function write_temp_csv(df; name = "data.csv")
    dir = mktempdir()
    path = joinpath(dir, name)
    write_csv(path, df)
    return path
end

"""Elementwise ≈ that treats missing==missing and NaN==NaN as equal (upstream py-polars fixtures mix all three)."""
approx_or_missing(actual, expected; kw...) =
    length(actual) == length(expected) && all(
    ismissing(a) || ismissing(e) || (a isa AbstractFloat && isnan(a)) || (e isa AbstractFloat && isnan(e)) ?
        isequal(a, e) : isapprox(a, e; kw...)
        for (a, e) in zip(actual, expected)
)

"""The message of the error that `f` throws, with the hints that the REPL shows."""
function error_text(f)
    try
        f()
    catch e
        return sprint(showerror, e)
    end
    return "no error"
end
