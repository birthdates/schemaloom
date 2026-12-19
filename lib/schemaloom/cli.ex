defmodule Schemaloom.CLI do
  @moduledoc """
  Command-line entry point for SchemaLoom.
  """

  def main(args \\ []) do
    {opts, _rest, _invalid} =
      OptionParser.parse(args,
        switches: [port: :integer, db: :string, demo: :boolean, version: :boolean, help: :boolean],
        aliases: [p: :port, d: :db, v: :version, h: :help]
      )

    cond do
      opts[:help] ->
        print_help()

      opts[:version] ->
        IO.puts("schemaloom #{Schemaloom.version()}")

      true ->
        port = opts[:port] || 4040
        db_path = opts[:db] || Schemaloom.Application.default_db_path()
        if opts[:demo], do: Schemaloom.Demo.seed!(db_path)

        Application.put_env(:schemaloom, :port, port)
        Application.put_env(:schemaloom, :db_path, db_path)
        Application.put_env(:schemaloom, :start_server, true)

        {:ok, _} = Application.ensure_all_started(:schemaloom)

        IO.puts("""
        SchemaLoom #{Schemaloom.version()} running at http://127.0.0.1:#{port}
        Database: #{Path.expand(db_path)}
        Press Ctrl+C to stop.
        """)

        Process.sleep(:infinity)
    end
  end

  defp print_help do
    IO.puts("""
    SchemaLoom — Local-first SQLite visual studio & schema migration designer

    Usage:
      schemaloom [options]

    Options:
      -p, --port PORT    HTTP server port (default: 4040)
      -d, --db PATH      Path to SQLite database file (default: priv/demo/commerce.db)
          --demo         Reset and re-seed the demo database on startup
      -v, --version      Print version
      -h, --help         Show this help
    """)
  end
end
