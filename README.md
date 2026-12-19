# SchemaLoom

[![CI](https://github.com/birthdates/schemaloom/actions/workflows/ci.yml/badge.svg)](https://github.com/birthdates/schemaloom/actions/workflows/ci.yml)
[![Elixir](https://img.shields.io/badge/Elixir-1.20+-4B275F?logo=elixir&logoColor=white)](https://elixir-lang.org)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

**A local-first SQLite visual studio, interactive ER graph explorer, column profiler, and schema migration designer — built in zero-dependency pure Elixir/OTP.**

> **Zero external Hex deps · Zero `node_modules` · Instant launch with preloaded commerce demo DB**

---

## Why I built this

Most SQLite GUIs are either heavy Electron bundles, cloud-connected SaaS tools, or bare CLI prompts that make it hard to *see* how your schema, indexes, and data distributions actually behave. I built **SchemaLoom** to combine the reliability and simplicity of an OTP-supervised Elixir backend with a fast, offline-first visual studio that runs anywhere Elixir and `sqlite3` are installed.

## Features

| Feature | Description |
| --- | --- |
| **Interactive ER Graph** | Draggable SVG entity-relationship diagram with smooth Bezier foreign-key edges, PK badges, row counts, zoom/pan, and auto-layout. |
| **Visual SQL Studio** | Execute queries (`⌘↵` / `Ctrl+↵`) with live timing, sortable result tables, CSV export, `EXPLAIN QUERY PLAN` visualization, and persisted query history. |
| **Instant Interactive Charts** | Auto-inferred **Bar**, **Line**, and **Donut** SVG charts directly from any query result. |
| **Schema Migration Designer** | Design `CREATE TABLE`, `ADD COLUMN`, `CREATE INDEX`, `RENAME TABLE`, `DROP COLUMN`, `DROP TABLE`, or raw SQL migrations with live **Up/Down SQL diffs**, risk badges, safety warnings, undo/redo drafts, and atomic transactions. |
| **Live Column Profiler** | Inspect null percentages, distinct cardinality, min/max values, and horizontal frequency distributions per column. |
| **Themes & Shortcuts** | 4 built-in themes (**Midnight Slate**, **Warm Paper**, **Solarized Ocean**, **Emerald Terminal**) plus keyboard shortcuts (`1`-`4`, `⌘↵`, `?`, `Esc`). |
| **Zero-Dependency Core** | Pure Elixir/OTP using `:gen_tcp`, built-in `JSON`, and `sqlite3 -json`. No `mix deps.get` or npm build step required. |

## Quick Start

```bash
# Run with preloaded demo database (http://127.0.0.1:4040)
make start

# Or run with your own SQLite database
mix run -e 'Schemaloom.CLI.main(["--db", "path/to/your.db", "--port", "4040"])'

# Build standalone escript binary
make build
./schemaloom --port 4040
```

## Benchmarks

Reproducible benchmark via `make bench` (Elixir 1.20.5 / Erlang/OTP 29):

| Operation | Latency | Throughput |
| --- | ---: | ---: |
| `Migration.compile (create_table)` | `0.01 ms/op` | `156,789.0 ops/s` |
| `SQLite.query (aggregation)` | `4.83 ms/op` | `207.0 ops/s` |
| `SQLite.profile_table (events)` | `76.72 ms/op` | `13.0 ops/s` |
| `SQLite.introspect (full schema)` | `204.39 ms/op` | `4.9 ops/s` |

## Keyboard Shortcuts

- `1` / `2` / `3` / `4` — Switch between ER Graph, SQL Studio, Migrations, and Profiler
- `⌘ + Enter` / `Ctrl + Enter` — Run SQL query
- `?` — Toggle keyboard shortcuts overlay
- `Esc` — Close modal

## Testing

```bash
make test
```

## License

Licensed under the [GNU General Public License v3.0](LICENSE).
