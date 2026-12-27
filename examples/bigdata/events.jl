# Nested JSON event logs, like those of GitHub
include("bench.jl")
import Polars: Dt, Strings, Structs
part(column, name) = Structs.field_by_name(col(column), name)

events = select(
    scan_ndjson("events/*.ndjson"), cast(col("id"), Int64), "type",
    part("actor", "login") |> alias("login"), part("repo", "name") |> alias("repo"),
    Strings.to_datetime(col("created_at"); format = "%Y-%m-%dT%H:%M:%SZ") |> alias("at"), part("payload", "commits") |> alias("commits"),
)
bench("ev_daily", sort(agg(group_by(events, Dt.date(col("at")) |> alias("day"), "type"), len() |> alias("n"), n_unique(col("login")) |> alias("people")), "day", "type"))

# One row for each commit in the lists
commits = unnest(explode(filter(events, col("type") == "PushEvent"), ["commits"]), ["commits"])
repos = agg(group_by(commits, "repo"), count(col("sha")) |> alias("commits"), sum(col("size")) |> alias("lines"), n_unique(col("login")) |> alias("people"))
bench("ev_commits", head(sort(repos, "commits", "repo"; rev = [true, false]), 1000))

# A session ends after an hour without an event
pause = Dt.total_minutes(over(diff(col("at")), "login"))
starts = with_columns(sort(events, "login", "at"), fill_null(pause > 60, true) |> alias("sessions"))
bench("ev_sessions", sort(agg(group_by(agg(group_by(starts, "login"), sum(col("sessions"))), "sessions"), len() |> alias("people")), "sessions"))

latest = unique(sort(events, "at", "id"), ["repo"]; keep = :last, maintain_order = true)
bench("ev_latest", head(sort(select(latest, "repo", "id", "at", "type"), "repo"), 5000))
