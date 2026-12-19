defmodule Schemaloom.Store do
  @moduledoc """
  Stateful OTP process holding the active SQLite database path, query history,
  and migration draft undo/redo stacks with local JSON persistence.
  """
  use GenServer

  alias Schemaloom.Demo

  @max_history 100

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def get_state, do: GenServer.call(__MODULE__, :get_state)
  def db_path, do: GenServer.call(__MODULE__, :db_path)
  def record_query(sql, row_count, elapsed_ms), do: GenServer.cast(__MODULE__, {:record_query, sql, row_count, elapsed_ms})
  def push_draft(migration), do: GenServer.call(__MODULE__, {:push_draft, migration})
  def undo_draft, do: GenServer.call(__MODULE__, :undo_draft)
  def redo_draft, do: GenServer.call(__MODULE__, :redo_draft)
  def clear_drafts, do: GenServer.call(__MODULE__, :clear_drafts)
  def list_history, do: GenServer.call(__MODULE__, :list_history)

  @impl true
  def init(opts) do
    db_path = Keyword.fetch!(opts, :db_path) |> Path.expand()
    Demo.ensure!(db_path)

    state_file = Path.join(Path.dirname(db_path), ".schemaloom_state.json")
    persisted = load_persisted(state_file)

    state = %{
      db_path: db_path,
      state_file: state_file,
      query_history: persisted["query_history"] || [],
      undo_stack: [],
      redo_stack: []
    }

    {:ok, state}
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    reply = %{
      db_path: state.db_path,
      db_name: Path.basename(state.db_path),
      query_history_count: length(state.query_history),
      undo_count: length(state.undo_stack),
      redo_count: length(state.redo_stack)
    }

    {:reply, reply, state}
  end

  def handle_call(:db_path, _from, state), do: {:reply, state.db_path, state}
  def handle_call(:list_history, _from, state), do: {:reply, state.query_history, state}

  def handle_call({:push_draft, migration}, _from, state) do
    new_undo = [migration | state.undo_stack]
    {:reply, %{undo_count: length(new_undo), redo_count: 0}, %{state | undo_stack: new_undo, redo_stack: []}}
  end

  def handle_call(:undo_draft, _from, %{undo_stack: []} = state) do
    {:reply, {:error, "Nothing to undo."}, state}
  end

  def handle_call(:undo_draft, _from, %{undo_stack: [top | rest]} = state) do
    new_redo = [top | state.redo_stack]
    {:reply, {:ok, top, length(rest), length(new_redo)}, %{state | undo_stack: rest, redo_stack: new_redo}}
  end

  def handle_call(:redo_draft, _from, %{redo_stack: []} = state) do
    {:reply, {:error, "Nothing to redo."}, state}
  end

  def handle_call(:redo_draft, _from, %{redo_stack: [top | rest]} = state) do
    new_undo = [top | state.undo_stack]
    {:reply, {:ok, top, length(new_undo), length(rest)}, %{state | undo_stack: new_undo, redo_stack: rest}}
  end

  def handle_call(:clear_drafts, _from, state) do
    {:reply, :ok, %{state | undo_stack: [], redo_stack: []}}
  end

  @impl true
  def handle_cast({:record_query, sql, row_count, elapsed_ms}, state) do
    entry = %{
      "sql" => String.trim(sql),
      "row_count" => row_count,
      "elapsed_ms" => elapsed_ms,
      "ran_at" => DateTime.utc_now() |> DateTime.to_iso8601()
    }

    history =
      [entry | Enum.reject(state.query_history, &(&1["sql"] == entry["sql"]))]
      |> Enum.take(@max_history)

    save_persisted(state.state_file, %{"query_history" => history})
    {:noreply, %{state | query_history: history}}
  end

  defp load_persisted(path) do
    with {:ok, raw} <- File.read(path),
         {:ok, data} <- JSON.decode(raw) do
      data
    else
      _ -> %{}
    end
  end

  defp save_persisted(path, data) do
    File.mkdir_p!(Path.dirname(path))
    File.write(path, JSON.encode!(data))
  end
end
