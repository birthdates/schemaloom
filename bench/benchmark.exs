# Reproducible SchemaLoom benchmark
alias Schemaloom.{Demo, Migration, SQLite}

db = Path.join(System.tmp_dir!(), "schemaloom_bench.db")
Demo.seed!(db)

measure = fn label, iterations, fun ->
  {us, _} = :timer.tc(fn -> for _ <- 1..iterations, do: fun.() end)
  avg_ms = Float.round(us / iterations / 1000, 2)
  ops_sec = Float.round(iterations / (us / 1_000_000), 1)
  IO.puts("#{String.pad_trailing(label, 34)} #{String.pad_leading("#{avg_ms} ms/op", 12)}  (#{ops_sec} ops/s)")
end

IO.puts("\nSchemaLoom Benchmark (Elixir #{System.version()} / OTP #{System.otp_release()})")
IO.puts(String.duplicate("-", 64))

measure.("SQLite.query (aggregation)", 25, fn ->
  {:ok, _} = SQLite.query(db, "SELECT status, COUNT(*) AS c, SUM(total_cents) AS s FROM orders GROUP BY status;")
end)

measure.("SQLite.introspect (full schema)", 10, fn ->
  {:ok, _} = SQLite.introspect(db)
end)

measure.("SQLite.profile_table (events)", 10, fn ->
  {:ok, _} = SQLite.profile_table(db, "events")
end)

measure.("Migration.compile (create_table)", 500, fn ->
  {:ok, _} =
    Migration.compile(%{
      "type" => "create_table",
      "table" => "bench_items",
      "columns" => [
        %{"name" => "id", "data_type" => "INTEGER", "pk" => true},
        %{"name" => "label", "data_type" => "TEXT", "notnull" => true}
      ]
    })
end)

File.rm(db)
