from bench import bench, pl
c = pl.col
events = pl.scan_ndjson("events/*.ndjson").select(
    c("id").cast(pl.Int64), "type", c("actor").struct.field("login"), c("repo").struct.field("name").alias("repo"),
    c("created_at").str.to_datetime("%Y-%m-%dT%H:%M:%SZ").alias("at"), c("payload").struct.field("commits"),
)
bench("ev_daily", events.group_by(c("at").dt.date().alias("day"), "type").agg(pl.len().alias("n"), c("login").n_unique().alias("people")).sort("day", "type"))

commits = events.filter(c("type") == "PushEvent").explode("commits", empty_as_null=True).unnest("commits")
repos = commits.group_by("repo").agg(c("sha").count().alias("commits"), c("size").sum().alias("lines"), c("login").n_unique().alias("people"))
bench("ev_commits", repos.sort("commits", "repo", descending=[True, False]).head(1000))

pause = c("at").diff().over("login").dt.total_minutes()
starts = events.sort("login", "at").with_columns((pause > 60).fill_null(True).alias("sessions"))
bench("ev_sessions", starts.group_by("login").agg(c("sessions").sum()).group_by("sessions").agg(pl.len().alias("people")).sort("sessions"))

latest = events.sort("at", "id").unique(["repo"], keep="last", maintain_order=True)
bench("ev_latest", latest.select("repo", "id", "at", "type").sort("repo").head(5000))
