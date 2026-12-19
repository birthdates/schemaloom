defmodule Schemaloom.Server do
  @moduledoc """
  Zero-dependency HTTP/1.1 server built directly on Erlang `:gen_tcp`.
  Serves the interactive web UI from `priv/static/` and exposes the JSON API.
  """
  use GenServer
  require Logger

  alias Schemaloom.{Migration, SQLite, Store}

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    port = Keyword.get(opts, :port, 4040)

    case :gen_tcp.listen(port, [
           :binary,
           packet: :raw,
           active: false,
           reuseaddr: true,
           backlog: 64
         ]) do
      {:ok, socket} ->
        Logger.info("SchemaLoom listening on http://127.0.0.1:#{port}")
        parent = self()
        spawn_link(fn -> accept_loop(socket, parent) end)
        {:ok, %{socket: socket, port: port}}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  defp accept_loop(listen_socket, parent) do
    case :gen_tcp.accept(listen_socket) do
      {:ok, client} ->
        spawn(fn -> handle_client(client) end)
        accept_loop(listen_socket, parent)

      {:error, :closed} ->
        :ok

      {:error, _reason} ->
        accept_loop(listen_socket, parent)
    end
  end

  defp handle_client(socket) do
    case read_request(socket, "") do
      {:ok, method, raw_path, body} ->
        path = raw_path |> String.split("?") |> List.first() |> URI.decode()
        {status, content_type, payload} = route(method, path, body)
        response = build_response(status, content_type, payload)
        :gen_tcp.send(socket, response)

      {:error, _} ->
        :ok
    end

    :gen_tcp.close(socket)
  end

  defp read_request(socket, acc) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, chunk} ->
        data = acc <> chunk

        case String.split(data, "\r\n\r\n", parts: 2) do
          [header_part, body_part] ->
            [request_line | header_lines] = String.split(header_part, "\r\n")
            [method, path | _] = String.split(request_line, " ")
            content_length = parse_content_length(header_lines)
            full_body = read_remaining_body(socket, body_part, content_length)
            {:ok, method, path, full_body}

          [_incomplete] ->
            read_request(socket, data)
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp read_remaining_body(_socket, body, content_length) when byte_size(body) >= content_length do
    binary_part(body, 0, content_length)
  end

  defp read_remaining_body(socket, body, content_length) do
    case :gen_tcp.recv(socket, content_length - byte_size(body), 5_000) do
      {:ok, more} -> body <> more
      {:error, _} -> body
    end
  end

  defp parse_content_length(lines) do
    Enum.find_value(lines, 0, fn line ->
      case String.split(line, ":", parts: 2) do
        [k, v] ->
          if String.downcase(String.trim(k)) == "content-length" do
            String.trim(v) |> String.to_integer()
          end

        _ ->
          nil
      end
    end)
  end

  # ---- Routes ----

  defp route("GET", "/api/health", _body) do
    json(200, %{ok: true, version: Schemaloom.version(), state: Store.get_state()})
  end

  defp route("GET", "/api/schema", _body) do
    case SQLite.introspect(Store.db_path()) do
      {:ok, schema} -> json(200, schema)
      {:error, msg} -> json(400, %{error: msg})
    end
  end

  defp route("GET", "/api/history", _body) do
    json(200, %{history: Store.list_history()})
  end

  defp route("GET", "/api/themes", _body) do
    themes = [
      %{id: "slate", name: "Midnight Slate"},
      %{id: "paper", name: "Warm Paper"},
      %{id: "ocean", name: "Solarized Ocean"},
      %{id: "emerald", name: "Emerald Terminal"}
    ]

    json(200, %{themes: themes})
  end

  defp route("GET", "/api/migration/history", _body) do
    db = Store.db_path()
    ensure_migrations_table(db)

    case SQLite.query(
           db,
           "SELECT id, name, up_sql, down_sql, risk, applied_at FROM _schemaloom_migrations ORDER BY id DESC;"
         ) do
      {:ok, %{rows: rows}} -> json(200, %{migrations: rows})
      {:error, msg} -> json(400, %{error: msg})
    end
  end

  defp route("GET", "/api/profile/" <> table, _body) do
    case SQLite.profile_table(Store.db_path(), table) do
      {:ok, profile} -> json(200, profile)
      {:error, msg} -> json(404, %{error: msg})
    end
  end

  defp route("POST", "/api/query", body) do
    with {:ok, %{"sql" => sql}} <- decode_json(body),
         {:ok, result} <- SQLite.query(Store.db_path(), sql) do
      Store.record_query(sql, result.row_count, result.elapsed_ms)
      json(200, result)
    else
      {:error, msg} -> json(400, %{error: msg})
    end
  end

  defp route("POST", "/api/explain", body) do
    with {:ok, %{"sql" => sql}} <- decode_json(body),
         {:ok, plan} <- SQLite.explain(Store.db_path(), sql) do
      json(200, %{plan: plan})
    else
      {:error, msg} -> json(400, %{error: msg})
    end
  end

  defp route("POST", "/api/migration/preview", body) do
    with {:ok, payload} <- decode_json(body),
         {:ok, compiled} <- Migration.compile(payload) do
      json(200, compiled)
    else
      {:error, msg} -> json(400, %{error: msg})
    end
  end

  defp route("POST", "/api/migration/apply", body) do
    db = Store.db_path()
    ensure_migrations_table(db)

    with {:ok, payload} <- decode_json(body),
         {:ok, compiled} <- Migration.compile(payload) do
      safe_name = String.replace(compiled.name, "'", "''")
      safe_up = String.replace(compiled.up_sql, "'", "''")
      safe_down = String.replace(compiled.down_sql, "'", "''")

      tx = """
      #{compiled.up_sql}
      INSERT INTO _schemaloom_migrations (name, up_sql, down_sql, risk)
      VALUES ('#{safe_name}_#{System.system_time(:second)}', '#{safe_up}', '#{safe_down}', '#{compiled.risk}');
      """

      case SQLite.execute_transaction(db, tx) do
        :ok ->
          Store.push_draft(compiled)
          json(200, %{ok: true, migration: compiled})

        {:error, msg} ->
          json(400, %{error: msg})
      end
    else
      {:error, msg} -> json(400, %{error: msg})
    end
  end

  defp route("GET", "/", _body), do: serve_static("index.html", "text/html; charset=utf-8")
  defp route("GET", "/index.html", _body), do: serve_static("index.html", "text/html; charset=utf-8")
  defp route("GET", "/styles.css", _body), do: serve_static("styles.css", "text/css; charset=utf-8")
  defp route("GET", "/app.js", _body), do: serve_static("app.js", "application/javascript; charset=utf-8")

  defp route(_method, _path, _body) do
    json(404, %{error: "Not found"})
  end

  defp serve_static(filename, content_type) do
    path = Path.join([File.cwd!(), "priv", "static", filename])

    case File.read(path) do
      {:ok, content} -> {200, content_type, content}
      {:error, _} -> {404, "text/plain; charset=utf-8", "Asset not found: #{filename}"}
    end
  end

  defp ensure_migrations_table(db) do
    SQLite.execute(db, """
    CREATE TABLE IF NOT EXISTS _schemaloom_migrations (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      up_sql TEXT NOT NULL,
      down_sql TEXT NOT NULL,
      risk TEXT NOT NULL DEFAULT 'low',
      applied_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
    );
    """)
  end

  defp decode_json(body) do
    case JSON.decode(body) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> {:error, "Invalid JSON request body."}
    end
  end

  defp json(status, data) do
    {status, "application/json; charset=utf-8", JSON.encode!(data)}
  end

  defp build_response(status, content_type, body) do
    reason =
      case status do
        200 -> "OK"
        400 -> "Bad Request"
        404 -> "Not Found"
        _ -> "OK"
      end

    "HTTP/1.1 #{status} #{reason}\r\n" <>
      "Content-Type: #{content_type}\r\n" <>
      "Content-Length: #{byte_size(body)}\r\n" <>
      "Connection: close\r\n" <>
      "Cache-Control: no-store\r\n\r\n" <>
      body
  end
end
