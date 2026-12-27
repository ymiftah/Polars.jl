# Runs one ported chapter: julia --project=. harness.jl <chapter>. Results go to build/jl, and compare.py reads them.
# Every top-level expression is evaluated on its own, so an error doesn't stop the rest of the chapter.
module Book
    using Polars, Dates, Statistics
    const HERE = @__DIR__
    const BASE = joinpath(HERE, "build")
    const RESULTS = Vector{NamedTuple}()
    const CURRENT = Ref("")
    record(id, kind, info = "") = (CURRENT[] = id; push!(RESULTS, (; id, kind, info = replace(string(info), r"\s+" => " "))); nothing)
    _frame(x::DataFrame, _) = x
    _frame(x::Polars.LazyFrame, _) = collect(x)
    _frame(x::Series, _) = DataFrame([x])
    "The table that the cell shows. It is compared with the one of Python Polars."
    function check(id, x; note = "")
        CURRENT[] = id
        write_ipc(joinpath(BASE, "jl", id * ".arrow"), _frame(x, id))
        return record(id, "table", note)
    end
    "A cell that shows a plain value: `got` is what Polars.jl gives, `expected` the output in Python."
    value(id, got, expected; note = "") = record(id, isequal(got, expected) || (got isa Number && expected isa Number && isapprox(got, expected)) ? "value ok" : "value differs", isequal(got, expected) ? note : "$got, expected $expected. $note")
    "A cell that only has to run (writes a file, prints a plan or schema, defines something)."
    ran(id, x = nothing; note = "") = record(id, "ran", note)
    "A cell that raises an error in the book, on purpose."
    function fails(f, id)
        CURRENT[] = id
        try
            f()
        catch e
            return record(id, "fails as in the book", first(sprint(showerror, e), 150))
        end
        return record(id, "should have failed")
    end
    "Polars.jl has nothing for `what`. `workaround` says what does the same, if anything does."
    gap(id, what; workaround = "") = record(id, "gap", what * (isempty(workaround) ? "" : " || workaround: " * workaround))
    "Not about Polars, or not reproducible here: `why` is plotting, python, third party, service, data or docs."
    skip(id, why, info = "") = record(id, "skip", "$why: $info")
end
function main(name)
    dir = joinpath(Book.BASE, startswith(name, "g") ? "work/$name" : "cookbook/Chapter$(name[2:end])")
    foreach(f -> startswith(f, name * "-") && rm(joinpath(Book.BASE, "jl", f)), readdir(joinpath(Book.BASE, "jl")))
    path = joinpath(Book.HERE, "port", name * ".jl"); src = read(path, String); cd(dir)
    m = Module(:Chapter); Core.eval(m, :(using Polars, Dates, Statistics; using Main.Book: check, value, ran, fails, gap, skip)); Core.eval(m, :(include(x) = Base.include($m, x)))
    line = 1
    for ex in Meta.parseall(src; filename = path).args
        ex isa LineNumberNode && (line = ex.line; continue)
        try
            Base.invokelatest(Core.eval, m, ex)
        catch e
            msg = first(replace(sprint(showerror, e), r"\s+" => " "), 400)
            push!(Book.RESULTS, (; id = "after " * Book.CURRENT[], kind = "error", info = "line $line: $msg")); println("ERROR $name.jl:$line (after $(Book.CURRENT[])): $msg")
        end
    end
    return open(joinpath(Book.BASE, "jl", name * ".tsv"), "w") do io
        foreach(r -> println(io, r.id, '\t', r.kind, '\t', r.info), Book.RESULTS)
    end
end
main(ARGS...)
