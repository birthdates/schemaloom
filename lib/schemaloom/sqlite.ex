defmodule Schemaloom.SQLite do
  @moduledoc """
  Safe, zero-dependency SQLite engine wrapper using the system `sqlite3` CLI
  with JSON output mode for schema introspection, querying, profiling, and
  atomic migration execution.
  """

  @type query_result :: %{
          columns: [String.t()],
          rows: [map()],
          row_count: non_neg_integer(),
          elapsed_ms: float()
        }

  @doc "Runs a SQL query and returns structured rows with timing metrics."
  @spec query(String.t(), String.t()) :: {:ok, query_result()} | {:error, String.t()}
  def query(db_path, sql) when is_binary(db_path) and is_binary(sql) do
    trimmed = String.trim(sql)

    if trimmed == "" do
      {:error, "Query cannot be empty."}
    else
      started = System.monotonic_time(:microsecond)

      case run_json(db_path, trimmed) do
        {:ok, rows} when is_list(rows) ->
          elapsed_ms = Float.round((System.monotonic_time(:microsecond) - started) / 1000, 2)
          columns = extract_columns(rows)

          {:ok,
           %{
             columns: columns,
             rows: rows,
             row_count: length(rows),
             elapsed_ms: elapsed_ms
           }}

        {:error, reason} ->
          {:error, humanize_error(reason)}
      end
    end
  end

  @doc "Executes one or more SQL statements without expecting JSON rows."
  @spec execute(String.t(), String.t()) :: :ok | {:error, String.t()}
  def execute(db_path, sql) when is_binary(db_path) and is_binary(sql) do
    File.mkdir_p!(Path.dirname(db_path))

    case System.cmd("sqlite3", ["-bail", db_path, sql], stderr_to_stdout: true) do
      {_out, 0} -> :ok
      {err, _code} -> {:error, humanize_error(err)}
    end
  end

  @doc "Executes SQL inside an explicit atomic transaction."
  @spec execute_transaction(String.t(), String.t()) :: :ok | {:error, String.t()}
  def execute_transaction(db_path, sql) do
    wrapped = "BEGIN IMMEDIATE;\n#{sql}\nCOMMIT;"
    execute(db_path, wrapped)
  end

  @doc "Returns full relational schema metadata for ER graph and migration studio."
  @spec introspect(String.t()) :: {:ok, map()} | {:error, String.t()}
  def introspect(db_path) do
    unless File.exists?(db_path) do
      {:error, "Database file not found: #{db_path}"}
    else
      with {:ok, %{rows: table_rows}} <-
             query(
               db_path,
               "SELECT name, sql FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name;"
             ) do
        tables =
          Enum.map(table_rows, fn %{"name" => name, "sql" => ddl} ->
            safe_name = escape_ident(name)
            columns = fetch_columns(db_path, safe_name)
            fks = fetch_foreign_keys(db_path, safe_name)
            indexes = fetch_indexes(db_path, safe_name)
            row_count = fetch_row_count(db_path, safe_name)

            %{
              name: name,
              sql: ddl || "",
              columns: columns,
              foreign_keys: fks,
              indexes: indexes,
              row_count: row_count
            }
          end)

        edges =
          Enum.flat_map(tables, fn table ->
            Enum.map(table.foreign_keys, fn fk ->
              %{
                from_table: table.name,
                from_column: fk.from,
                to_table: fk.table,
                to_column: fk.to,
                on_delete: fk.on_delete
              }
            end)
          end)

        stat = File.stat!(db_path)

        {:ok,
         %{
           db_path: db_path,
           db_name: Path.basename(db_path),
           size_bytes: stat.size,
           table_count: length(tables),
           total_rows: Enum.reduce(tables, 0, &(&1.row_count + &2)),
           tables: tables,
           edges: edges
         }}
      end
    end
  end

  @doc "Returns SQLite's EXPLAIN QUERY PLAN tree for a SQL statement."
  @spec explain(String.t(), String.t()) :: {:ok, [map()]} | {:error, String.t()}
  def explain(db_path, sql) do
    trimmed = String.trim(sql)

    if trimmed == "" do
      {:error, "Enter a SQL query to explain."}
    else
      case System.cmd("sqlite3", ["-bail", db_path, "EXPLAIN QUERY PLAN #{trimmed}"],
             stderr_to_stdout: true
           ) do
        {output, 0} ->
          rows =
            output
            |> String.split("\n", trim: true)
            |> Enum.reject(&(&1 == "QUERY PLAN"))
            |> Enum.with_index(1)
            |> Enum.map(fn {line, idx} ->
              %{"id" => idx, "detail" => String.trim(line)}
            end)

          {:ok, rows}

        {err, _code} ->
          {:error, humanize_error(err)}
      end
    end
  end

  @doc "Computes live column profiling metrics (nulls, distincts, min/max/avg, top values)."
  @spec profile_table(String.t(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def profile_table(db_path, table) do
    with {:ok, _} <- validate_table_exists(db_path, table) do
      safe = escape_ident(table)
      total = fetch_row_count(db_path, safe)
      columns = fetch_columns(db_path, safe)

      profiles =
        Enum.map(columns, fn col ->
          cname = escape_ident(col.name)

          stats_sql = """
          SELECT
            SUM(CASE WHEN "#{cname}" IS NULL THEN 1 ELSE 0 END) AS null_count,
            COUNT(DISTINCT "#{cname}") AS distinct_count,
            MIN("#{cname}") AS min_val,
            MAX("#{cname}") AS max_val
          FROM "#{safe}";
          """

          stats =
            case query(db_path, stats_sql) do
              {:ok, %{rows: [row | _]}} -> row
              _ -> %{"null_count" => 0, "distinct_count" => 0, "min_val" => nil, "max_val" => nil}
            end

          top_sql = """
          SELECT CAST("#{cname}" AS TEXT) AS value, COUNT(*) AS count
          FROM "#{safe}"
          WHERE "#{cname}" IS NOT NULL
          GROUP BY "#{cname}"
          ORDER BY count DESC
          LIMIT 6;
          """

          top_values =
            case query(db_path, top_sql) do
              {:ok, %{rows: rows}} -> rows
              _ -> []
            end

          null_count = stats["null_count"] || 0
          null_pct = if total > 0, do: Float.round(null_count / total * 100, 1), else: 0.0

          %{
            name: col.name,
            type: col.type,
            pk: col.pk,
            notnull: col.notnull,
            null_count: null_count,
            null_pct: null_pct,
            distinct_count: stats["distinct_count"] || 0,
            min: stats["min_val"],
            max: stats["max_val"],
            top_values: top_values
          }
        end)

      {:ok, %{table: table, row_count: total, columns: profiles}}
    end
  end

  @doc "Safely escapes a SQLite identifier for double-quoted usage."
  @spec escape_ident(String.t()) :: String.t()
  def escape_ident(name) when is_binary(name) do
    String.replace(name, "\"", "\"\"")
  end

  @doc "Validates a SQLite identifier matches safe naming conventions."
  @spec valid_ident?(String.t()) :: boolean()
  def valid_ident?(name) when is_binary(name) do
    Regex.match?(~r/^[A-Za-z_][A-Za-z0-9_]*$/, name)
  end

  defp fetch_columns(db_path, safe_name) do
    case query(db_path, "PRAGMA table_info(\"#{safe_name}\");") do
      {:ok, %{rows: rows}} ->
        Enum.map(rows, fn r ->
          %{
            cid: r["cid"],
            name: r["name"],
            type: if(r["type"] in [nil, ""], do: "ANY", else: String.upcase(r["type"])),
            notnull: r["notnull"] == 1,
            default: r["dflt_value"],
            pk: r["pk"] > 0
          }
        end)

      _ ->
        []
    end
  end

  defp fetch_foreign_keys(db_path, safe_name) do
    case query(db_path, "PRAGMA foreign_key_list(\"#{safe_name}\");") do
      {:ok, %{rows: rows}} ->
        Enum.map(rows, fn r ->
          %{
            from: r["from"],
            table: r["table"],
            to: r["to"] || "id",
            on_delete: r["on_delete"] || "NO ACTION"
          }
        end)

      _ ->
        []
    end
  end

  defp fetch_indexes(db_path, safe_name) do
    case query(db_path, "PRAGMA index_list(\"#{safe_name}\");") do
      {:ok, %{rows: rows}} ->
        Enum.map(rows, fn r ->
          idx_name = escape_ident(r["name"])

          cols =
            case query(db_path, "PRAGMA index_info(\"#{idx_name}\");") do
              {:ok, %{rows: col_rows}} -> Enum.map(col_rows, & &1["name"])
              _ -> []
            end

          %{
            name: r["name"],
            unique: r["unique"] == 1,
            origin: r["origin"],
            columns: cols
          }
        end)

      _ ->
        []
    end
  end

  defp fetch_row_count(db_path, safe_name) do
    case query(db_path, "SELECT COUNT(*) AS cnt FROM \"#{safe_name}\";") do
      {:ok, %{rows: [%{"cnt" => cnt} | _]}} when is_integer(cnt) -> cnt
      _ -> 0
    end
  end

  defp validate_table_exists(db_path, table) do
    safe = String.replace(table, "'", "''")

    case query(
           db_path,
           "SELECT name FROM sqlite_master WHERE type='table' AND name='#{safe}';"
         ) do
      {:ok, %{rows: [_ | _]}} -> {:ok, table}
      {:ok, %{rows: []}} -> {:error, "Table '#{table}' does not exist."}
      {:error, reason} -> {:error, reason}
    end
  end

  defp run_json(db_path, sql) do
    case System.cmd("sqlite3", ["-json", "-bail", db_path, sql], stderr_to_stdout: true) do
      {output, 0} ->
        trimmed = String.trim(output)

        if trimmed == "" do
          {:ok, []}
        else
          case JSON.decode(trimmed) do
            {:ok, decoded} when is_list(decoded) -> {:ok, decoded}
            {:ok, other} -> {:ok, [other]}
            {:error, _} -> {:error, trimmed}
          end
        end

      {err, _code} ->
        {:error, err}
    end
  end

  defp extract_columns([]), do: []
  defp extract_columns([first | _]) when is_map(first), do: Map.keys(first)

  defp humanize_error(raw) when is_binary(raw) do
    raw
    |> String.trim()
    |> String.replace(~r/^Error:\s*(in prepare,\s*)?/i, "")
    |> String.split("\n")
    |> List.first()
    |> case do
      nil -> "Unknown SQLite error."
      "" -> "SQLite command failed."
      msg -> msg
    end
  end
end
