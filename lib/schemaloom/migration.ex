defmodule Schemaloom.Migration do
  @moduledoc """
  Compiles structured schema operations into reversible SQLite Up/Down
  migrations with risk analysis and safety warnings.
  """

  alias Schemaloom.SQLite

  @valid_types ~w(INTEGER TEXT REAL BLOB NUMERIC BOOLEAN DATETIME)

  @spec compile(map()) :: {:ok, map()} | {:error, String.t()}
  def compile(%{"type" => "create_table"} = op) do
    table = String.trim(op["table"] || "")
    columns = op["columns"] || []

    cond do
      not SQLite.valid_ident?(table) ->
        {:error, "Invalid table name '#{table}'. Use letters, digits, and underscores."}

      columns == [] ->
        {:error, "Add at least one column to create '#{table}'."}

      true ->
        with {:ok, col_defs} <- build_column_defs(columns) do
          up_sql = "CREATE TABLE \"#{table}\" (\n  #{Enum.join(col_defs, ",\n  ")}\n);"
          down_sql = "DROP TABLE IF EXISTS \"#{table}\";"

          {:ok,
           %{
             name: "create_table_#{table}",
             up_sql: up_sql,
             down_sql: down_sql,
             risk: "low",
             warnings: []
           }}
        end
    end
  end

  def compile(%{"type" => "drop_table"} = op) do
    table = String.trim(op["table"] || "")

    if SQLite.valid_ident?(table) do
      {:ok,
       %{
         name: "drop_table_#{table}",
         up_sql: "DROP TABLE IF EXISTS \"#{table}\";",
         down_sql: "-- Irreversible: restore '#{table}' from backup or schema snapshot.",
         risk: "high",
         warnings: [
           "Destructive operation: all rows in '#{table}' will be permanently deleted.",
           "Foreign key references pointing to '#{table}' may break."
         ]
       }}
    else
      {:error, "Invalid table name '#{table}'."}
    end
  end

  def compile(%{"type" => "rename_table"} = op) do
    from = String.trim(op["from"] || "")
    to = String.trim(op["to"] || "")

    cond do
      not SQLite.valid_ident?(from) -> {:error, "Invalid source table name '#{from}'."}
      not SQLite.valid_ident?(to) -> {:error, "Invalid target table name '#{to}'."}
      from == to -> {:error, "New table name must differ from '#{from}'."}
      true ->
        {:ok,
         %{
           name: "rename_#{from}_to_#{to}",
           up_sql: "ALTER TABLE \"#{from}\" RENAME TO \"#{to}\";",
           down_sql: "ALTER TABLE \"#{to}\" RENAME TO \"#{from}\";",
           risk: "medium",
           warnings: ["Views, triggers, or application queries referencing '#{from}' should be updated."]
         }}
    end
  end

  def compile(%{"type" => "add_column"} = op) do
    table = String.trim(op["table"] || "")
    col = String.trim(op["column"] || "")
    col_type = normalize_type(op["data_type"] || "TEXT")
    notnull? = op["notnull"] == true
    default_val = op["default"]

    cond do
      not SQLite.valid_ident?(table) -> {:error, "Invalid table name '#{table}'."}
      not SQLite.valid_ident?(col) -> {:error, "Invalid column name '#{col}'."}
      notnull? and (is_nil(default_val) or String.trim(to_string(default_val)) == "") ->
        {:error, "NOT NULL columns added to an existing SQLite table require a DEFAULT value."}
      true ->
        parts = ["\"#{col}\"", col_type]
        parts = if notnull?, do: parts ++ ["NOT NULL"], else: parts

        parts =
          case default_val do
            val when is_binary(val) and val != "" -> parts ++ ["DEFAULT #{format_default(val, col_type)}"]
            val when is_number(val) -> parts ++ ["DEFAULT #{val}"]
            _ -> parts
          end

        {:ok,
         %{
           name: "add_#{col}_to_#{table}",
           up_sql: "ALTER TABLE \"#{table}\" ADD COLUMN #{Enum.join(parts, " ")};",
           down_sql: "ALTER TABLE \"#{table}\" DROP COLUMN \"#{col}\";",
           risk: "low",
           warnings: []
         }}
    end
  end

  def compile(%{"type" => "drop_column"} = op) do
    table = String.trim(op["table"] || "")
    col = String.trim(op["column"] || "")

    cond do
      not SQLite.valid_ident?(table) -> {:error, "Invalid table name '#{table}'."}
      not SQLite.valid_ident?(col) -> {:error, "Invalid column name '#{col}'."}
      true ->
        {:ok,
         %{
           name: "drop_#{col}_from_#{table}",
           up_sql: "ALTER TABLE \"#{table}\" DROP COLUMN \"#{col}\";",
           down_sql: "-- Irreversible: re-add column '#{col}' and backfill values manually.",
           risk: "high",
           warnings: [
             "Destructive operation: all data in '#{table}.#{col}' will be lost.",
             "Requires SQLite >= 3.35.0; fails if the column is indexed or a PRIMARY KEY."
           ]
         }}
    end
  end

  def compile(%{"type" => "create_index"} = op) do
    table = String.trim(op["table"] || "")
    columns = List.wrap(op["columns"] || []) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
    unique? = op["unique"] == true
    idx_name = String.trim(op["index_name"] || "idx_#{table}_#{Enum.join(columns, "_")}")

    cond do
      not SQLite.valid_ident?(table) -> {:error, "Invalid table name '#{table}'."}
      columns == [] -> {:error, "Select at least one column for the index."}
      not Enum.all?(columns, &SQLite.valid_ident?/1) -> {:error, "Invalid column name in index."}
      not SQLite.valid_ident?(idx_name) -> {:error, "Invalid index name '#{idx_name}'."}
      true ->
        uniq = if unique?, do: "UNIQUE ", else: ""
        col_list = Enum.map_join(columns, ", ", &"\"#{&1}\"")

        {:ok,
         %{
           name: idx_name,
           up_sql: "CREATE #{uniq}INDEX IF NOT EXISTS \"#{idx_name}\" ON \"#{table}\" (#{col_list});",
           down_sql: "DROP INDEX IF EXISTS \"#{idx_name}\";",
           risk: "low",
           warnings: if(unique?, do: ["Fails if duplicate values already exist in (#{Enum.join(columns, ", ")})."], else: [])
         }}
    end
  end

  def compile(%{"type" => "drop_index"} = op) do
    idx_name = String.trim(op["index_name"] || "")

    if SQLite.valid_ident?(idx_name) do
      {:ok,
       %{
         name: "drop_#{idx_name}",
         up_sql: "DROP INDEX IF EXISTS \"#{idx_name}\";",
         down_sql: "-- Re-create index '#{idx_name}' manually.",
         risk: "medium",
         warnings: ["Queries relying on '#{idx_name}' may fall back to a full table scan."]
       }}
    else
      {:error, "Invalid index name '#{idx_name}'."}
    end
  end

  def compile(%{"type" => "raw_sql"} = op) do
    sql = String.trim(op["sql"] || "")
    name = String.trim(op["name"] || "custom_migration")

    if sql == "" do
      {:error, "Migration SQL cannot be empty."}
    else
      upper = String.upcase(sql)

      risk =
        cond do
          String.contains?(upper, "DROP ") or String.contains?(upper, "TRUNCATE ") -> "high"
          String.contains?(upper, "ALTER ") or String.contains?(upper, "DELETE ") -> "medium"
          true -> "low"
        end

      {:ok,
       %{
         name: name,
         up_sql: sql,
         down_sql: String.trim(op["down_sql"] || "-- Custom SQL migration: provide down SQL if needed."),
         risk: risk,
         warnings: if(risk == "high", do: ["Custom SQL contains potentially destructive statements."], else: [])
       }}
    end
  end

  def compile(_), do: {:error, "Unsupported migration operation type."}

  defp build_column_defs(columns) do
    Enum.reduce_while(columns, {:ok, []}, fn col, {:ok, acc} ->
      name = String.trim(col["name"] || "")
      type = normalize_type(col["data_type"] || "TEXT")

      if not SQLite.valid_ident?(name) do
        {:halt, {:error, "Invalid column name '#{name}'."}}
      else
        parts = ["\"#{name}\"", type]
        parts = if col["pk"] == true, do: parts ++ ["PRIMARY KEY"], else: parts
        parts = if col["notnull"] == true and col["pk"] != true, do: parts ++ ["NOT NULL"], else: parts
        parts = if col["unique"] == true and col["pk"] != true, do: parts ++ ["UNIQUE"], else: parts

        parts =
          case col["default"] do
            val when is_binary(val) and val != "" -> parts ++ ["DEFAULT #{format_default(val, type)}"]
            val when is_number(val) -> parts ++ ["DEFAULT #{val}"]
            _ -> parts
          end

        {:cont, {:ok, acc ++ [Enum.join(parts, " ")]}}
      end
    end)
  end

  defp normalize_type(raw) do
    up = raw |> to_string() |> String.trim() |> String.upcase()
    if up in @valid_types, do: up, else: "TEXT"
  end

  defp format_default(val, type) do
    trimmed = String.trim(val)

    cond do
      String.upcase(trimmed) in ["CURRENT_TIMESTAMP", "CURRENT_DATE", "NULL", "TRUE", "FALSE"] ->
        String.upcase(trimmed)

      type in ["INTEGER", "REAL", "NUMERIC"] and Regex.match?(~r/^-?\d+(\.\d+)?$/, trimmed) ->
        trimmed

      String.starts_with?(trimmed, "'") and String.ends_with?(trimmed, "'") ->
        trimmed

      true ->
        "'" <> String.replace(trimmed, "'", "''") <> "'"
    end
  end
end
