defmodule SchemaloomTest do
  use ExUnit.Case, async: false

  alias Schemaloom.{Demo, Migration, SQLite, Store}

  setup do
    tmp = Path.join(System.tmp_dir!(), "schemaloom_test_#{System.unique_integer([:positive])}.db")
    Demo.seed!(tmp)
    on_exit(fn -> File.rm(tmp) end)
    {:ok, db: tmp}
  end

  test "demo database seeds expected relational tables and rows", %{db: db} do
    assert {:ok, schema} = SQLite.introspect(db)
    assert schema.table_count >= 7
    assert schema.total_rows > 150
    assert length(schema.edges) >= 5

    names = Enum.map(schema.tables, & &1.name)
    assert "users" in names
    assert "orders" in names
    assert "products" in names
    assert "order_items" in names
  end

  test "executes SQL queries and returns columns, rows, and timing", %{db: db} do
    assert {:ok, res} = SQLite.query(db, "SELECT plan, COUNT(*) AS cnt FROM users GROUP BY plan ORDER BY cnt DESC;")
    assert Enum.sort(res.columns) == ["cnt", "plan"]
    assert res.row_count == 4
    assert is_float(res.elapsed_ms)
  end

  test "returns clean human-readable error for invalid SQL", %{db: db} do
    assert {:error, msg} = SQLite.query(db, "SELECT * FROM nonexistent_table;")
    assert is_binary(msg)
    assert String.contains?(msg, "no such table")
  end

  test "explains query plans", %{db: db} do
    assert {:ok, plan} = SQLite.explain(db, "SELECT * FROM orders WHERE user_id = 1;")
    assert is_list(plan)
    assert plan != []
  end

  test "profiles table columns with null and distinct counts", %{db: db} do
    assert {:ok, profile} = SQLite.profile_table(db, "events")
    assert profile.table == "events"
    assert profile.row_count == 60
    user_col = Enum.find(profile.columns, &(&1.name == "user_id"))
    assert user_col.null_count == 6
    assert user_col.null_pct == 10.0
  end

  test "compiles reversible migrations with risk classification" do
    assert {:ok, mig} =
             Migration.compile(%{
               "type" => "create_table",
               "table" => "audit_logs",
               "columns" => [
                 %{"name" => "id", "data_type" => "INTEGER", "pk" => true},
                 %{"name" => "action", "data_type" => "TEXT", "notnull" => true}
               ]
             })

    assert mig.risk == "low"
    assert mig.up_sql =~ "CREATE TABLE \"audit_logs\""
    assert mig.down_sql =~ "DROP TABLE IF EXISTS \"audit_logs\""

    assert {:ok, drop} = Migration.compile(%{"type" => "drop_table", "table" => "audit_logs"})
    assert drop.risk == "high"
    assert drop.warnings != []

    assert {:error, msg} =
             Migration.compile(%{"type" => "add_column", "table" => "users", "column" => "bio", "notnull" => true})

    assert msg =~ "DEFAULT value"
  end

  test "applies migration transactionally and updates schema", %{db: db} do
    {:ok, mig} =
      Migration.compile(%{
        "type" => "add_column",
        "table" => "users",
        "column" => "role",
        "data_type" => "TEXT",
        "default" => "member"
      })

    assert :ok = SQLite.execute_transaction(db, mig.up_sql)
    {:ok, schema} = SQLite.introspect(db)
    users = Enum.find(schema.tables, &(&1.name == "users"))
    assert Enum.any?(users.columns, &(&1.name == "role"))
  end

  test "store undo/redo draft stack works cleanly" do
    Store.clear_drafts()
    assert %{undo_count: 1, redo_count: 0} = Store.push_draft(%{name: "m1"})
    assert {:ok, %{name: "m1"}, 0, 1} = Store.undo_draft()
    assert {:ok, %{name: "m1"}, 1, 0} = Store.redo_draft()
    Store.clear_drafts()
  end
end
