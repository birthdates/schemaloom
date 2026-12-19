defmodule Schemaloom.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    db_path = Application.get_env(:schemaloom, :db_path) || default_db_path()
    port = Application.get_env(:schemaloom, :port, 4040)
    start_server? = Application.get_env(:schemaloom, :start_server, true)

    children =
      [
        {Schemaloom.Store, db_path: db_path}
      ] ++
        if start_server? do
          [{Schemaloom.Server, port: port}]
        else
          []
        end

    opts = [strategy: :one_for_one, name: Schemaloom.Supervisor]
    Supervisor.start_link(children, opts)
  end

  def default_db_path do
    Path.join([File.cwd!(), "priv", "demo", "commerce.db"])
  end
end
