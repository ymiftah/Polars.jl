# Guide chapter 17: extending Polars (user-defined functions)
value("g17-01", string(Polars.version()), string(Polars.version()))
# TextBlob is a Python package; a lookup of its four scores stands in for it
scores = Dict("This product is great!" => 1.0, "Terrible service." => -1.0, "Okay, but not what I expected." => 0.2, "Excellent! I love it." => 0.75)
analyze_sentiment(review) = scores[review]
reviews = DataFrame((; reviews = ["This product is great!", "Terrible service.", "Okay, but not what I expected.", "Excellent! I love it."]))
check("g17-02", with_columns(reviews, map_elements(analyze_sentiment, col("reviews"); return_type = Float64) |> alias("sentiment_score")); note = "sentiment function replaced by a lookup")
ints = DataFrame((; x = [1, 2, 3, 4]))
add_one(x) = x + 1
check("g17-03", with_columns(ints, map_elements(add_one, col("x"); return_type = Int64) |> alias("x + 1")))
softmax(x) = (m = maximum(x); e = exp.(x .- m); e ./ sum(e))
ml_dataset = DataFrame((; feature1 = [0.3, 0.2, 0.4, 0.1, 0.2, 0.3, 0.5], feature2 = [32, 50, 70, 65, 0, 10, 15], label = [1, 0, 1, 0, 1, 0, 0]))
check("g17-04", select(ml_dataset, "label", map_batches(s -> softmax(collect(s)), Selectors.as_expr(Selectors.starts_with("feature")); return_type = Float64)))
temperatures = DataFrame((; country = ["USA", "USA", "USA", "USA", "NL", "NL", "NL"], temperature = [32, 50, 70, 65, 0, 10, 15]))
function scale(s)
    x = collect(s); m = mean(x); sd = std(x; corrected = false)
    return (x .- m) ./ sd
end
gap("g17-05", "group_by(...).map_groups"; workaround = "concat of what a loop over the groups gives, or map_batches inside over")
check("g17-05", concat([hstack(group, [Series("scaled_feature", scale(group["temperature"]))]) for (_, group) in group_by(temperatures, "country"; maintain_order = true)]))
check("g17-05", with_columns(temperatures, over(map_batches(scale, col("temperature"); return_type = Float64), "country") |> alias("scaled_feature")))
for (key, group) in group_by(temperatures, "country"; maintain_order = true)
    println(key.country, ":"); show(stdout, MIME"text/plain"(), group); println()
end
ran("g17-06")
cache = Dict{String, Float64}()
cache_lock = ReentrantLock()
cached_sentiment(r) = lock(() -> get!(() -> analyze_sentiment(r), cache, r), cache_lock)
check("g17-07", with_columns(reviews, map_elements(cached_sentiment, col("reviews"); return_type = Float64) |> alias("sentiment_score")); note = "lookup instead of TextBlob; map_elements runs on polars threads, so a shared cache needs a lock")
addresses = DataFrame((; address = ["Nieuwezijds Voorburgwal 147", "Museumstraat 1", "Oosterdok 2"]))
extract_house_number(e) = Strings.extract(e, raw"\d+", 0) |> cast(Int64)
check("g17-08", with_columns(addresses, col("address") |> extract_house_number |> alias("house_numbers")))
small_numbers = DataFrame((; ints = [2, 4, 6], floats = [10.0, 20.0, 30.0]))
try
    small_numbers * 5
catch e
    println("df * 5: ", first(sprint(showerror, e), 120))
end
gap("g17-09", "arithmetic on a DataFrame (df * 5)"; workaround = "select(df, col(\"*\") * 5)")
scale_the_input(df, k) = select(df, col("*") * k)
check("g17-09", scale_the_input(small_numbers, 5))
module Celsius
    to_fahrenheit(e) = (e * 9 / 5) + 32
    to_kelvin(e) = e + 273.15
end
ran("g17-10"; note = "a Julia module of functions takes the place of a registered namespace")
temps = DataFrame((; celsius = [0, 10, 20, 30, 40]))
check("g17-11", with_columns(temps, col("celsius") |> Celsius.to_fahrenheit |> alias("fahrenheit")))
for id in ["g17-12", "g17-13", "g17-14"]
    skip(id, "third party", "building a Rust plugin")
end
lots_of_strings = DataFrame((; a = repeat(["1", "2", "3", "4"], 100_000)))
out = with_columns(lots_of_strings, Strings.replace_all(col("a"), ".*", "Hello, world!"))
out2 = with_columns(lots_of_strings, map_elements(x -> "Hello, world!", col("a"); return_type = String))
println("native == map_elements: ", out[:a] == out2[:a])
gap("g17-15", "loading Rust expression plugins (register_plugin_function)"; workaround = "map_elements / map_batches in Julia")
for id in ["g17-16", "g17-17"]
    skip(id, "third party", "building a Rust plugin")
end
points_and_polygons = DataFrame(
    (;
        point = [[5.0, 5.0], [20.0, 20.0], [20.0, 20.0]], polygon = [
            [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]],
            [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0]],
            [[0.0, missing], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0], [0.0, 0.0]],
        ],
    )
)
show(stdout, MIME"text/plain"(), points_and_polygons); println()
ran("g17-18", points_and_polygons)
skip("g17-19", "third party", "polars_geo plugin")
