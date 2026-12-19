defmodule Schemaloom.Demo do
  @moduledoc """
  Creates and seeds a rich, realistic commerce SQLite database so SchemaLoom
  feels alive on first launch with interconnected ER relationships, time-series
  data, and interesting column distributions for profiling and charts.
  """

  alias Schemaloom.SQLite

  @doc "Ensures the demo database exists and is seeded."
  @spec ensure!(String.t()) :: String.t()
  def ensure!(path) do
    File.mkdir_p!(Path.dirname(path))

    unless File.exists?(path) do
      seed!(path)
    end

    path
  end

  @doc "Recreates and seeds the demo database at `path`."
  @spec seed!(String.t()) :: :ok | {:error, String.t()}
  def seed!(path) do
    File.mkdir_p!(Path.dirname(path))
    if File.exists?(path), do: File.rm!(path)

    sql = """
    PRAGMA foreign_keys = ON;
    BEGIN TRANSACTION;

    CREATE TABLE _schemaloom_migrations (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      up_sql TEXT NOT NULL,
      down_sql TEXT NOT NULL,
      risk TEXT NOT NULL DEFAULT 'low',
      applied_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
    );

    CREATE TABLE categories (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      slug TEXT NOT NULL UNIQUE,
      description TEXT
    );

    CREATE TABLE users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      email TEXT NOT NULL UNIQUE,
      full_name TEXT NOT NULL,
      plan TEXT NOT NULL CHECK (plan IN ('free', 'pro', 'team', 'enterprise')),
      country TEXT NOT NULL,
      created_at TEXT NOT NULL
    );

    CREATE TABLE products (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      category_id INTEGER NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
      sku TEXT NOT NULL UNIQUE,
      name TEXT NOT NULL,
      price_cents INTEGER NOT NULL,
      stock_qty INTEGER NOT NULL DEFAULT 0,
      rating REAL,
      active INTEGER NOT NULL DEFAULT 1
    );

    CREATE TABLE orders (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      status TEXT NOT NULL CHECK (status IN ('paid', 'shipped', 'delivered', 'refunded')),
      total_cents INTEGER NOT NULL,
      ordered_at TEXT NOT NULL
    );

    CREATE TABLE order_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      order_id INTEGER NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
      product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
      quantity INTEGER NOT NULL,
      unit_price_cents INTEGER NOT NULL
    );

    CREATE TABLE reviews (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE CASCADE,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      score INTEGER NOT NULL CHECK (score BETWEEN 1 AND 5),
      title TEXT NOT NULL,
      created_at TEXT NOT NULL
    );

    CREATE TABLE events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
      event_name TEXT NOT NULL,
      channel TEXT NOT NULL,
      latency_ms INTEGER NOT NULL,
      occurred_at TEXT NOT NULL
    );

    CREATE INDEX idx_products_category ON products(category_id);
    CREATE INDEX idx_orders_user_status ON orders(user_id, status);
    CREATE INDEX idx_orders_ordered_at ON orders(ordered_at);
    CREATE INDEX idx_events_name_date ON events(event_name, occurred_at);

    INSERT INTO _schemaloom_migrations (name, up_sql, down_sql, risk, applied_at) VALUES
      ('001_initial_schema', 'CREATE TABLE categories (...); CREATE TABLE users (...); CREATE TABLE products (...);', 'DROP TABLE products; DROP TABLE users; DROP TABLE categories;', 'low', '2026-10-01 09:00:00'),
      ('002_orders_and_items', 'CREATE TABLE orders (...); CREATE TABLE order_items (...);', 'DROP TABLE order_items; DROP TABLE orders;', 'low', '2026-10-14 14:22:00'),
      ('003_reviews_and_events', 'CREATE TABLE reviews (...); CREATE TABLE events (...);', 'DROP TABLE events; DROP TABLE reviews;', 'low', '2026-11-02 18:05:00'),
      ('004_performance_indexes', 'CREATE INDEX idx_orders_ordered_at ON orders(ordered_at);', 'DROP INDEX idx_orders_ordered_at;', 'low', '2026-11-19 11:40:00');

    INSERT INTO categories (name, slug, description) VALUES
      ('Developer Tools', 'dev-tools', 'Compilers, editors, and local-first utilities'),
      ('Hardware Kits', 'hardware', 'Keyboards, microcontrollers, and bench gear'),
      ('Cloud Add-ons', 'cloud', 'Backups, sync relays, and observability packs'),
      ('Books & Zines', 'books', 'Printed guides on databases and distributed systems'),
      ('Audio Gear', 'audio', 'Studio monitors, DACs, and desk microphones');

    INSERT INTO users (email, full_name, plan, country, created_at) VALUES
      ('maya@example.com', 'Maya Lin', 'enterprise', 'US', '2026-07-02'),
      ('jonas@example.com', 'Jonas Lind', 'pro', 'SE', '2026-07-11'),
      ('priya@example.com', 'Priya Nair', 'team', 'IN', '2026-07-19'),
      ('diego@example.com', 'Diego Cruz', 'free', 'MX', '2026-07-28'),
      ('claire@example.com', 'Claire Morel', 'pro', 'FR', '2026-08-03'),
      ('kenji@example.com', 'Kenji Sato', 'enterprise', 'JP', '2026-08-12'),
      ('nora@example.com', 'Nora Hansen', 'team', 'NO', '2026-08-21'),
      ('omar@example.com', 'Omar Farooq', 'pro', 'GB', '2026-09-01'),
      ('sofia@example.com', 'Sofia Rossi', 'free', 'IT', '2026-09-09'),
      ('lucas@example.com', 'Lucas Meyer', 'team', 'DE', '2026-09-18'),
      ('tessa@example.com', 'Tessa Park', 'pro', 'KR', '2026-10-02'),
      ('eli@example.com', 'Eli Brooks', 'free', 'CA', '2026-10-15');

    INSERT INTO products (category_id, sku, name, price_cents, stock_qty, rating, active) VALUES
      (1, 'DEV-001', 'SchemaLoom Pro License', 4900, 999, 4.9, 1),
      (1, 'DEV-002', 'QueryTrace Profiler', 7900, 999, 4.7, 1),
      (1, 'DEV-003', 'ByteDiff Desktop', 3900, 999, 4.5, 1),
      (2, 'HW-101', 'Split Ortho Keyboard', 24900, 42, 4.8, 1),
      (2, 'HW-102', 'RP2350 Logic Probe', 8900, 75, 4.6, 1),
      (2, 'HW-103', 'E-Ink Desk Ticker', 12900, 18, 4.4, 1),
      (3, 'CLD-201', 'Encrypted Sync Relay', 1500, 999, 4.6, 1),
      (3, 'CLD-202', 'WAL Snapshot Vault', 2900, 999, 4.8, 1),
      (4, 'BK-301', 'SQLite Internals Zine', 2400, 160, 4.9, 1),
      (4, 'BK-302', 'Crafting Reliable CLIs', 3200, 95, 4.7, 1),
      (5, 'AUD-401', 'Nearfield Reference Pair', 34900, 14, 4.8, 1),
      (5, 'AUD-402', 'Compact USB-C DAC', 11900, 58, 4.5, 1);

    #{seed_orders_sql()}
    #{seed_reviews_sql()}
    #{seed_events_sql()}

    COMMIT;
    """

    SQLite.execute(path, sql)
  end

  defp seed_orders_sql do
    months = ["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"]
    statuses = ["paid", "shipped", "delivered", "delivered", "delivered", "refunded"]
    prices = [4900, 7900, 3900, 24900, 8900, 12900, 1500, 2900, 2400, 3200, 34900, 11900]

    orders =
      for i <- 1..48 do
        user_id = rem(i * 5, 12) + 1
        prod_id = rem(i * 7, 12) + 1
        qty = rem(i, 3) + 1
        price = Enum.at(prices, prod_id - 1)
        total = price * qty
        month = Enum.at(months, div(i - 1, 8))
        day = String.pad_leading(Integer.to_string(rem(i * 3, 27) + 1), 2, "0")
        status = Enum.at(statuses, rem(i, length(statuses)))

        """
        INSERT INTO orders (id, user_id, status, total_cents, ordered_at) VALUES (#{i}, #{user_id}, '#{status}', #{total}, '#{month}-#{day}');
        INSERT INTO order_items (order_id, product_id, quantity, unit_price_cents) VALUES (#{i}, #{prod_id}, #{qty}, #{price});
        """
      end

    Enum.join(orders, "\n")
  end

  defp seed_reviews_sql do
    titles = [
      "Rock solid and super fast",
      "Clean design, zero bloat",
      "Saved our team hours",
      "Great value for daily work",
      "Worth every penny"
    ]

    for i <- 1..24 do
      prod_id = rem(i * 3, 12) + 1
      user_id = rem(i * 4, 12) + 1
      score = Enum.at([5, 5, 4, 5, 4, 3], rem(i, 6))
      title = Enum.at(titles, rem(i, length(titles)))
      month = String.pad_leading(Integer.to_string(7 + rem(i, 6)), 2, "0")
      day = String.pad_leading(Integer.to_string(rem(i * 2, 27) + 1), 2, "0")

      "INSERT INTO reviews (product_id, user_id, score, title, created_at) VALUES (#{prod_id}, #{user_id}, #{score}, '#{title}', '2026-#{month}-#{day}');"
    end
    |> Enum.join("\n")
  end

  defp seed_events_sql do
    names = ["query_run", "schema_diff", "migration_applied", "profile_opened", "chart_exported"]
    channels = ["studio", "cli", "shortcut", "palette"]

    for i <- 1..60 do
      user_id = if rem(i, 10) == 0, do: "NULL", else: Integer.to_string(rem(i, 12) + 1)
      name = Enum.at(names, rem(i, length(names)))
      channel = Enum.at(channels, rem(i * 3, length(channels)))
      latency = 4 + rem(i * 17, 68)
      day = String.pad_leading(Integer.to_string(rem(i, 28) + 1), 2, "0")
      month = if i <= 30, do: "11", else: "12"

      "INSERT INTO events (user_id, event_name, channel, latency_ms, occurred_at) VALUES (#{user_id}, '#{name}', '#{channel}', #{latency}, '2026-#{month}-#{day}');"
    end
    |> Enum.join("\n")
  end
end
