defmodule Schemaloom do
  @moduledoc """
  SchemaLoom: a local-first SQLite visual studio, ER graph explorer,
  column profiler, and schema migration designer built in pure Elixir/OTP.
  """

  @version "0.1.0"

  def version, do: @version

  defdelegate query(db_path, sql), to: Schemaloom.SQLite
  defdelegate introspect(db_path), to: Schemaloom.SQLite
  defdelegate explain(db_path, sql), to: Schemaloom.SQLite
  defdelegate profile_table(db_path, table), to: Schemaloom.SQLite
  defdelegate preview_migration(op), to: Schemaloom.Migration, as: :compile
  defdelegate ensure_demo_db(path), to: Schemaloom.Demo, as: :ensure!
end
