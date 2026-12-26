# Guide chapter 15: reshaping
value("g15-01", string(Polars.version()), string(Polars.version()))
grades_wide = DataFrame((; student = ["Jeroen", "Thijs", "Ritchie"], math = [85, 78, 92], science = [90, 82, 85], history = [88, 80, 87]))
check("g15-02", grades_wide)
students = repeat(["Jeroen", "Thijs", "Ritchie"]; inner = 3)
subjects = repeat(["Math", "Science", "History"], 3)
grades_long = DataFrame((; student = students, subject = subjects, grade = [85, 90, 88, 78, 82, 80, 92, 85, 87]))
check("g15-03", grades_long)
grades = DataFrame((; student = students, subject = subjects, grade = [85, 90, 88, 78, 82, 80, 92, 85, 87]))
check("g15-04", grades)
check("g15-05", pivot(grades, "subject", "student", "grade"))
multiple_grades = DataFrame(
    (;
        student = repeat(["Jeroen", "Thijs"]; inner = 6), subject = repeat(["Math", "Science"]; inner = 3, outer = 2),
        grade = [85, 88, 85, 60, 66, 63, 51, 79, 62, 82, 85, 82],
    )
)
check("g15-06", multiple_grades)
check("g15-07", pivot(multiple_grades, "subject", "student", "grade"; agg = mean(element())))
check("g15-08", pivot(multiple_grades, "subject", "student", "grade"; agg = max(element()) - min(element())))
lf = lazy(DataFrame((; col1 = ["a", "a", "a", "b", "b", "b"], col2 = ["x", "x", "x", "x", "y", "y"], col3 = [6, 7, 3, 2, 5, 7])))
aggregate_function = c -> mean(tanh(c))
check("g15-09", collect(agg(group_by(lf, col("col1")), [aggregate_function(filter(col("col3"), col("col2") == v)) |> alias(v) for v in ["x", "y"]]...)))
check("g15-10", grades_wide)
check("g15-11", unpivot(grades_wide, ["student"]; on = ["math", "science", "history"], variable_name = "subject", value_name = "grade"))
df = DataFrame(
    (;
        student = ["Jeroen", "Thijs", "Ritchie", "Jeroen", "Thijs", "Ritchie"], class = ["Math101", "Math101", "Math101", "Math102", "Math102", "Math102"],
        age = [20, 21, 22, 20, 21, 22], semester = ["Fall", "Fall", "Fall", "Spring", "Spring", "Spring"],
        math = [85, 78, 92, 88, 79, 95], science = [90, 82, 85, 92, 81, 87], history = [88, 80, 87, 85, 82, 89],
    )
)
check("g15-12", df)
check("g15-13", unpivot(df, ["student", "class", "age", "semester"]; on = ["math", "science", "history"], variable_name = "subject", value_name = "grade"))
check("g15-14", grades_wide)
check("g15-15", Polars.transpose(grades_wide; keep_names_as = "original_headers", new_col_names = ["report_$i" for i in 1:size(grades_wide, 1)]))
try
    println("lazy/short names: ", names(Polars.transpose(grades_wide; keep_names_as = "h", new_col_names = ["report_$i" for i in 1:4])))
catch e
    println("too many new_col_names: ", first(sprint(showerror, e), 200))
end
grades_nested = DataFrame((; student = ["Jeroen", "Thijs", "Ritchie"], math = [[85, 90, 88], [78, 82, 80], [92, 85, 87]]))
check("g15-16", grades_nested)
check("g15-17", explode(grades_nested, ["math"]))
grades_nested = DataFrame(
    (;
        student = ["Jeroen", "Thijs", "Ritchie"], math = [[85, 90, 88], [78, 82, 80], [92, 85, 87]],
        science = [[85, 90, 88], [78, 82], [92, 85, 87]], history = [[85, 90, 88], [78, 82], [92, 85, 87]],
    )
)
check("g15-18", grades_nested)
fails("g15-19") do
    explode(grades_nested, ["math", "science", "history"])
end
grades_nested_long = unpivot(grades_nested, ["student"]; variable_name = "subject", value_name = "grade")
check("g15-20", grades_nested_long)
check("g15-21", explode(grades_nested_long, ["grade"]))
nested_lists = DataFrame((; id = [1, 2], nested_value = [[["a", "b"]], [["c"], ["d", "e"]]]))
check("g15-22", nested_lists)
check("g15-23", explode(nested_lists, ["nested_value"]))
check("g15-24", explode(explode(nested_lists, ["nested_value"]), ["nested_value"]))
sales = DataFrame((; OrderID = [1, 2, 3, 4, 5, 6], Product = ["A", "B", "A", "C", "B", "A"], Quantity = [10, 5, 8, 7, 3, 12], Region = ["North", "South", "North", "West", "South", "West"]))
ran("g15-25")
regions = collect(select(sales, unique(col("Region"); maintain_order = true))[:Region])
gap("g15-26", "partition_by"; workaround = "one filter per value of unique(Region)")
value("g15-26", size.([filter(sales, col("Region") == r) for r in regions]), [(2, 4), (2, 4), (2, 4)])
gap("g15-27", "partition_by(include_key=false)"; workaround = "filter and drop")
value("g15-27", size.([drop(filter(sales, col("Region") == r), ["Region"]) for r in regions]), [(2, 3), (2, 3), (2, 3)])
gap("g15-28", "partition_by(as_dict=true)"; workaround = "Dict comprehension with filter")
sales_dict = Dict(r => filter(sales, col("Region") == r) for r in regions)
value("g15-28", sort(collect(keys(sales_dict))), ["North", "South", "West"])
gap("g15-29", "partition_by"; workaround = "lookup in that Dict")
check("g15-29", sales_dict["North"])
