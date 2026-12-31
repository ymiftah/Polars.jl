@testset "sink_ndjson options" begin
    df = DataFrame((; x = collect(1:50), y = ["v$i" for i in 1:50]))
    dir = mktempdir()

    @testset "maintain_order=false still writes every row" begin
        path_unordered = joinpath(dir, "unordered.jsonl")
        sink_ndjson(df, path_unordered; maintain_order = false)
        @test Set(collect(read_ndjson(path_unordered)[:x])) == Set(collect(df[:x]))
    end
end

@testset "sink_ndjson of nulls inside of lists" begin
    # Enough rows for the sink to cut the columns up, after which polars 0.55 mixed up the nulls of
    # lists of structs, and panicked for lists of categoricals.
    n = 60_000
    word(i) = i % 3 == 0 ? missing : "w,\"$(i % 5)\"\n"
    words = [i % 7 == 0 ? missing : [word(i + j) for j in 1:(i % 4)] for i in 1:n]
    structs = [w === missing ? missing : [x === missing ? missing : (; x) for x in w] for w in words]
    df = with_columns(
        DataFrame((; i = 1:n, words, structs, inside = [(; l = coalesce(s, eltype(s)[])) for s in structs])),
        alias(Lists.apply(col("words"), cast_categorical(element())), "categories")
    )
    json(::Missing) = "null"
    json(x::Int) = string(x)
    json(x::String) = "\"" * replace(x, "\"" => "\\\"", "\n" => "\\n") * "\""
    json(x::AbstractVector) = "[" * join(json.(x), ",") * "]"
    json(x::NamedTuple) = "{" * join(("\"$k\":$(json(v))" for (k, v) in pairs(x)), ",") * "}"
    want(i) = json(
        (; i, words = words[i], structs = structs[i], inside = (; l = coalesce(structs[i], [])), categories = words[i])
    )
    path = joinpath(mktempdir(), "f")
    sink_ndjson(df, path)
    lines = readlines(path)
    @test length(lines) == n
    @test all(i -> lines[i] == want(i), eachindex(lines))
    sink_ndjson(filter(df, col("i") < 0), path)
    @test filesize(path) == 0
end

@testset "sink_ndjson of a list masked out by when" begin
    # py-polars: io/test_json.py::test_write_masked_out_list_22202
    df = DataFrame((; x = [1, 2], y = [missing, 3]))
    grouped = agg(group_by(lazy(df), "x"; maintain_order = true), col("y"))
    query = select(grouped, when(Lists.sum(col("y")) > 0, col("y"), missing))
    io = IOBuffer()
    write_ndjson(io, collect(query))
    path = tempname()
    sink_ndjson(query, path)
    @test String(take!(io)) == "{\"y\":null}\n{\"y\":[3]}\n"
    @test read(path, String) == "{\"y\":null}\n{\"y\":[3]}\n"
end
