@testset "sink_ndjson" begin
    df = DataFrame((; g = ["a", "a", "b", "b", "b"], x = [1, 2, 10, 20, 30]))
    dir = mktempdir()

    pipeline(lf) = filter(lf, col("x") .> 1) |> x -> select(x, col("g"), (col("x") * 2) |> alias("x2"))

    # reference: eager collect -> write -> read
    ref_path = joinpath(dir, "ref.jsonl")
    write_ndjson(ref_path, collect(pipeline(lazy(df))))
    ref = read_ndjson(ref_path)

    # sink_ndjson: same pipeline, out-of-core write
    sink_path = joinpath(dir, "sunk.jsonl")
    sink_ndjson(pipeline(lazy(df)), sink_path)
    sunk = read_ndjson(sink_path)

    @test size(sunk) == size(ref)
    @test sunk[:g] == ref[:g]
    @test sunk[:x2] == ref[:x2]

    # DataFrame entry point agrees
    sink_path2 = joinpath(dir, "sunk_eager.jsonl")
    sink_ndjson(df, sink_path2)
    @test read_ndjson(sink_path2)[:g] == df[:g]
    @test read_ndjson(sink_path2)[:x] == df[:x]
end

@testset "sink_ndjson options" begin
    df = DataFrame((; x = collect(1:50), y = ["v$i" for i in 1:50]))
    dir = mktempdir()

    @testset "maintain_order preserves row order; false doesn't break correctness" begin
        path_ordered = joinpath(dir, "ordered.jsonl")
        sink_ndjson(df, path_ordered; maintain_order = true)
        @test read_ndjson(path_ordered)[:x] == df[:x]

        path_unordered = joinpath(dir, "unordered.jsonl")
        sink_ndjson(df, path_unordered; maintain_order = false)
        @test Set(collect(read_ndjson(path_unordered)[:x])) == Set(collect(df[:x]))
    end

    @testset "mkdir creates missing parent directories" begin
        nested = joinpath(dir, "a", "b", "c", "out.jsonl")
        @test !isdir(dirname(nested))
        sink_ndjson(df, nested; mkdir = true)
        @test isfile(nested)
        @test read_ndjson(nested)[:x] == df[:x]
    end

    @testset "mkdir=false (default) errors into a missing directory" begin
        missing_dir_path = joinpath(dir, "does", "not", "exist", "out.jsonl")
        @test_throws Exception sink_ndjson(df, missing_dir_path)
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
