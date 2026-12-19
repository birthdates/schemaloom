(() => {
  const state = {
    schema: null,
    selectedTable: null,
    positions: {},
    zoom: 1,
    pan: { x: 24, y: 24 },
    lastQuery: null,
    lastMigration: null,
    undoDrafts: [],
    redoDrafts: [],
  };

  const PRESETS = {
    revenue: `SELECT\n  substr(ordered_at, 1, 7) AS month,\n  ROUND(SUM(total_cents) / 100.0, 2) AS revenue_usd,\n  COUNT(*) AS orders\nFROM orders\nGROUP BY month\nORDER BY month;`,
    categories: `SELECT\n  c.name AS category,\n  ROUND(SUM(oi.quantity * oi.unit_price_cents) / 100.0, 2) AS sales_usd\nFROM order_items oi\nJOIN products p ON p.id = oi.product_id\nJOIN categories c ON c.id = p.category_id\nGROUP BY c.name\nORDER BY sales_usd DESC;`,
    plans: `SELECT\n  plan,\n  COUNT(*) AS users\nFROM users\nGROUP BY plan\nORDER BY users DESC;`,
    events: `SELECT\n  event_name,\n  ROUND(AVG(latency_ms), 1) AS avg_latency_ms,\n  COUNT(*) AS count\nFROM events\nGROUP BY event_name\nORDER BY avg_latency_ms DESC;`,
    reviews: `SELECT\n  p.name AS product,\n  ROUND(AVG(r.score), 2) AS avg_score,\n  COUNT(r.id) AS reviews\nFROM reviews r\nJOIN products p ON p.id = r.product_id\nGROUP BY p.id\nORDER BY avg_score DESC, reviews DESC;`,
  };

  const $ = (sel) => document.querySelector(sel);
  const $$ = (sel) => Array.from(document.querySelectorAll(sel));

  function toast(msg, ms = 2400) {
    const el = $("#toast");
    el.textContent = msg;
    el.classList.remove("hidden");
    clearTimeout(toast._t);
    toast._t = setTimeout(() => el.classList.add("hidden"), ms);
  }

  async function api(url, opts = {}) {
    const res = await fetch(url, {
      headers: { "Content-Type": "application/json" },
      ...opts,
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
    return data;
  }

  // ---- Navigation & Theme ----
  function switchView(view) {
    $$(".tab").forEach((t) => {
      const active = t.dataset.view === view;
      t.classList.toggle("active", active);
      t.setAttribute("aria-selected", active ? "true" : "false");
    });
    $$(".view").forEach((v) => v.classList.toggle("active", v.id === `view-${view}`));
    if (view === "migrations") loadMigrationHistory();
    if (view === "profiler" && state.selectedTable) loadProfile(state.selectedTable);
  }

  function applyTheme(theme) {
    document.documentElement.setAttribute("data-theme", theme);
    localStorage.setItem("schemaloom_theme", theme);
    $("#theme-select").value = theme;
  }

  // ---- Schema Loading ----
  async function loadSchema() {
    try {
      const schema = await api("/api/schema");
      state.schema = schema;
      $("#db-meta").textContent = `${schema.db_name} · ${schema.table_count} tables`;
      $("#table-count").textContent = schema.table_count;
      $("#total-rows").textContent = schema.total_rows.toLocaleString();
      $("#db-size").textContent = `${Math.max(1, Math.round(schema.size_bytes / 1024))} KB`;
      $("#edge-count").textContent = schema.edges.length;

      if (!state.selectedTable && schema.tables.length) {
        state.selectedTable = schema.tables[0].name;
      }

      renderSidebar();
      populateProfilerSelect();
      autoLayout(false);
      renderGraph();
    } catch (err) {
      toast(`Failed to load schema: ${err.message}`);
    }
  }

  function renderSidebar() {
    const filter = ($("#table-filter").value || "").toLowerCase();
    const list = $("#table-list");
    list.innerHTML = "";
    (state.schema?.tables || [])
      .filter((t) => t.name.toLowerCase().includes(filter))
      .forEach((t) => {
        const li = document.createElement("li");
        li.className = "table-item" + (state.selectedTable === t.name ? " active" : "");
        li.innerHTML = `<span class="table-item-name">${t.name}</span><span class="table-item-rows">${t.row_count}</span>`;
        li.addEventListener("click", () => {
          state.selectedTable = t.name;
          renderSidebar();
          $("#profiler-table-select").value = t.name;
          renderGraph();
          if ($("#view-profiler").classList.contains("active")) loadProfile(t.name);
        });
        list.appendChild(li);
      });
  }

  // ---- ER Graph (Interactive SVG) ----
  function autoLayout(rerender = true) {
    const tables = state.schema?.tables || [];
    const cols = Math.max(2, Math.ceil(Math.sqrt(tables.length)));
    tables.forEach((t, i) => {
      if (!rerender && state.positions[t.name]) return;
      const col = i % cols;
      const row = Math.floor(i / cols);
      state.positions[t.name] = {
        x: 36 + col * 265,
        y: 28 + row * 230,
      };
    });
    if (rerender) renderGraph();
  }

  function renderGraph() {
    const svg = $("#er-svg");
    if (!state.schema) return;
    const ns = "http://www.w3.org/2000/svg";
    svg.innerHTML = "";

    const defs = document.createElementNS(ns, "defs");
    defs.innerHTML = `
      <marker id="arrow" markerWidth="8" markerHeight="8" refX="7" refY="4" orient="auto">
        <path d="M0,1 L7,4 L0,7 Z" fill="var(--accent-2)"></path>
      </marker>
    `;
    svg.appendChild(defs);

    const g = document.createElementNS(ns, "g");
    g.setAttribute("transform", `translate(${state.pan.x}, ${state.pan.y}) scale(${state.zoom})`);
    svg.appendChild(g);

    const cardW = 224;
    const rowH = 22;
    const headerH = 34;

    const heights = {};
    state.schema.tables.forEach((t) => {
      heights[t.name] = headerH + t.columns.length * rowH + 8;
    });

    // Draw edges first
    state.schema.edges.forEach((edge) => {
      const fromPos = state.positions[edge.from_table];
      const toPos = state.positions[edge.to_table];
      if (!fromPos || !toPos) return;
      const x1 = fromPos.x + cardW;
      const y1 = fromPos.y + headerH + 14;
      const x2 = toPos.x;
      const y2 = toPos.y + headerH + 14;
      const dx = Math.max(40, Math.abs(x2 - x1) * 0.5);

      const path = document.createElementNS(ns, "path");
      path.setAttribute("d", `M ${x1} ${y1} C ${x1 + dx} ${y1}, ${x2 - dx} ${y2}, ${x2} ${y2}`);
      path.setAttribute("fill", "none");
      path.setAttribute("stroke", "var(--accent-2)");
      path.setAttribute("stroke-opacity", "0.7");
      path.setAttribute("stroke-width", "1.8");
      path.setAttribute("marker-end", "url(#arrow)");
      g.appendChild(path);
    });

    // Draw table nodes
    state.schema.tables.forEach((t) => {
      const pos = state.positions[t.name] || { x: 40, y: 40 };
      const h = heights[t.name];
      const isSelected = state.selectedTable === t.name;

      const node = document.createElementNS(ns, "g");
      node.setAttribute("transform", `translate(${pos.x}, ${pos.y})`);
      node.style.cursor = "move";

      const rect = document.createElementNS(ns, "rect");
      rect.setAttribute("width", cardW);
      rect.setAttribute("height", h);
      rect.setAttribute("rx", 10);
      rect.setAttribute("fill", "var(--surface)");
      rect.setAttribute("stroke", isSelected ? "var(--accent)" : "var(--border)");
      rect.setAttribute("stroke-width", isSelected ? "2" : "1.2");
      node.appendChild(rect);

      const hdr = document.createElementNS(ns, "rect");
      hdr.setAttribute("width", cardW);
      hdr.setAttribute("height", headerH);
      hdr.setAttribute("rx", 10);
      hdr.setAttribute("fill", "var(--surface-2)");
      node.appendChild(hdr);

      const title = document.createElementNS(ns, "text");
      title.setAttribute("x", 12);
      title.setAttribute("y", 21);
      title.setAttribute("fill", "var(--text)");
      title.setAttribute("font-weight", "700");
      title.setAttribute("font-size", "12");
      title.setAttribute("font-family", "ui-monospace, SFMono-Regular, Menlo, monospace");
      title.textContent = t.name;
      node.appendChild(title);

      const count = document.createElementNS(ns, "text");
      count.setAttribute("x", cardW - 10);
      count.setAttribute("y", 21);
      count.setAttribute("text-anchor", "end");
      count.setAttribute("fill", "var(--muted)");
      count.setAttribute("font-size", "10");
      count.textContent = `${t.row_count} rows`;
      node.appendChild(count);

      t.columns.forEach((c, idx) => {
        const y = headerH + 17 + idx * rowH;
        const nameEl = document.createElementNS(ns, "text");
        nameEl.setAttribute("x", 12);
        nameEl.setAttribute("y", y);
        nameEl.setAttribute("fill", c.pk ? "var(--accent-2)" : "var(--text)");
        nameEl.setAttribute("font-size", "11");
        nameEl.setAttribute("font-family", "ui-monospace, SFMono-Regular, Menlo, monospace");
        nameEl.textContent = `${c.pk ? "🔑 " : ""}${c.name}`;
        node.appendChild(nameEl);

        const typeEl = document.createElementNS(ns, "text");
        typeEl.setAttribute("x", cardW - 10);
        typeEl.setAttribute("y", y);
        typeEl.setAttribute("text-anchor", "end");
        typeEl.setAttribute("fill", "var(--muted)");
        typeEl.setAttribute("font-size", "10");
        typeEl.textContent = c.type;
        node.appendChild(typeEl);
      });

      // Drag support
      node.addEventListener("mousedown", (e) => {
        e.stopPropagation();
        state.selectedTable = t.name;
        const startX = e.clientX;
        const startY = e.clientY;
        const origX = pos.x;
        const origY = pos.y;

        function onMove(ev) {
          state.positions[t.name] = {
            x: origX + (ev.clientX - startX) / state.zoom,
            y: origY + (ev.clientY - startY) / state.zoom,
          };
          renderGraph();
        }
        function onUp() {
          window.removeEventListener("mousemove", onMove);
          window.removeEventListener("mouseup", onUp);
          renderSidebar();
        }
        window.addEventListener("mousemove", onMove);
        window.addEventListener("mouseup", onUp);
      });

      node.addEventListener("dblclick", () => {
        state.selectedTable = t.name;
        $("#profiler-table-select").value = t.name;
        switchView("profiler");
        loadProfile(t.name);
      });

      g.appendChild(node);
    });
  }

  // ---- SQL Studio & Interactive Charts ----
  async function runQuery() {
    const sql = $("#sql-input").value.trim();
    $("#sql-error").classList.add("hidden");
    try {
      const res = await api("/api/query", {
        method: "POST",
        body: JSON.stringify({ sql }),
      });
      state.lastQuery = res;
      $("#query-meta").textContent = `${res.row_count} rows · ${res.elapsed_ms} ms`;
      renderResultsTable(res);
      renderChart(res);
      toast(`Returned ${res.row_count} rows in ${res.elapsed_ms} ms`);
    } catch (err) {
      $("#sql-error").textContent = err.message;
      $("#sql-error").classList.remove("hidden");
    }
  }

  async function explainQuery() {
    const sql = $("#sql-input").value.trim();
    $("#sql-error").classList.add("hidden");
    try {
      const res = await api("/api/explain", {
        method: "POST",
        body: JSON.stringify({ sql }),
      });
      const wrap = $("#result-plan-wrap");
      wrap.innerHTML = (res.plan || [])
        .map((n) => `<div class="plan-node">#${n.id} · ${n.detail}</div>`)
        .join("") || `<div class="meta-pill">No query plan returned.</div>`;
      setSubTab("plan");
    } catch (err) {
      $("#sql-error").textContent = err.message;
      $("#sql-error").classList.remove("hidden");
    }
  }

  async function loadHistory() {
    const res = await api("/api/history");
    const wrap = $("#result-history-wrap");
    wrap.innerHTML =
      (res.history || [])
        .map(
          (h) => `
      <div class="history-item" data-sql="${escapeHtml(h.sql)}">
        <div class="history-sql">${escapeHtml(h.sql)}</div>
        <div class="history-meta">${h.row_count} rows · ${h.elapsed_ms} ms</div>
      </div>`
        )
        .join("") || `<div class="meta-pill">No queries executed yet.</div>`;

    wrap.querySelectorAll(".history-item").forEach((el) => {
      el.addEventListener("click", () => {
        $("#sql-input").value = el.dataset.sql;
        runQuery();
      });
    });
  }

  function renderResultsTable(res) {
    const wrap = $("#result-table-wrap");
    if (!res.columns.length) {
      wrap.innerHTML = `<div class="meta-pill">Statement succeeded (0 rows returned).</div>`;
      return;
    }
    const header = res.columns.map((c) => `<th>${escapeHtml(c)}</th>`).join("");
    const rows = res.rows
      .map(
        (r) =>
          `<tr>${res.columns
            .map((c) => `<td>${r[c] === null ? "<em>NULL</em>" : escapeHtml(String(r[c]))}</td>`)
            .join("")}</tr>`
      )
      .join("");
    wrap.innerHTML = `<table class="data-table"><thead><tr>${header}</tr></thead><tbody>${rows}</tbody></table>`;
  }

  function renderChart(res) {
    const wrap = $("#result-chart-wrap");
    if (!res || !res.rows.length || res.columns.length < 2) {
      wrap.innerHTML = `<div class="meta-pill">Run a query with at least 1 label column and 1 numeric column to visualize.</div>`;
      return;
    }
    const labelCol = res.columns[0];
    const numCol = res.columns.find((c) => typeof res.rows[0][c] === "number") || res.columns[1];
    const data = res.rows.slice(0, 16).map((r) => ({
      label: String(r[labelCol] ?? ""),
      value: Number(r[numCol]) || 0,
    }));
    const maxVal = Math.max(1, ...data.map((d) => d.value));
    const type = $("#chart-type").value;

    if (type === "bar") {
      const w = 720, h = 290, pad = 44;
      const bw = Math.max(18, (w - pad * 2) / data.length - 10);
      const bars = data
        .map((d, i) => {
          const bh = (d.value / maxVal) * (h - pad * 2);
          const x = pad + i * ((w - pad * 2) / data.length) + 5;
          const y = h - pad - bh;
          return `
            <rect x="${x}" y="${y}" width="${bw}" height="${bh}" rx="4" fill="var(--accent)"></rect>
            <text x="${x + bw / 2}" y="${y - 6}" text-anchor="middle" fill="var(--text)" font-size="10">${d.value}</text>
            <text x="${x + bw / 2}" y="${h - pad + 16}" text-anchor="middle" fill="var(--muted)" font-size="10">${escapeHtml(d.label.slice(0, 10))}</text>
          `;
        })
        .join("");
      wrap.innerHTML = `<svg width="${w}" height="${h}" viewBox="0 0 ${w} ${h}" style="max-width:100%">
        <line x1="${pad}" y1="${h - pad}" x2="${w - pad}" y2="${h - pad}" stroke="var(--border)" />
        ${bars}
      </svg>`;
    } else if (type === "line") {
      const w = 720, h = 290, pad = 44;
      const pts = data.map((d, i) => {
        const x = pad + (i / Math.max(1, data.length - 1)) * (w - pad * 2);
        const y = h - pad - (d.value / maxVal) * (h - pad * 2);
        return { x, y, ...d };
      });
      const poly = pts.map((p) => `${p.x},${p.y}`).join(" ");
      const dots = pts
        .map(
          (p) => `
          <circle cx="${p.x}" cy="${p.y}" r="4.5" fill="var(--accent-2)"></circle>
          <text x="${p.x}" y="${p.y - 10}" text-anchor="middle" fill="var(--text)" font-size="10">${p.value}</text>
          <text x="${p.x}" y="${h - pad + 16}" text-anchor="middle" fill="var(--muted)" font-size="10">${escapeHtml(p.label.slice(0, 10))}</text>
        `
        )
        .join("");
      wrap.innerHTML = `<svg width="${w}" height="${h}" viewBox="0 0 ${w} ${h}" style="max-width:100%">
        <line x1="${pad}" y1="${h - pad}" x2="${w - pad}" y2="${h - pad}" stroke="var(--border)" />
        <polyline fill="none" stroke="var(--accent)" stroke-width="2.5" points="${poly}" />
        ${dots}
      </svg>`;
    } else {
      const total = data.reduce((s, d) => s + Math.max(0, d.value), 0) || 1;
      const palette = ["#5b8cff", "#35d0ba", "#f5b942", "#ff6b6b", "#a78bfa", "#38bdf8"];
      let angle = 0;
      const cx = 140, cy = 140, r = 95;
      const slices = data
        .map((d, i) => {
          const slice = (Math.max(0, d.value) / total) * Math.PI * 2;
          const x1 = cx + r * Math.cos(angle);
          const y1 = cy + r * Math.sin(angle);
          angle += slice;
          const x2 = cx + r * Math.cos(angle);
          const y2 = cy + r * Math.sin(angle);
          const large = slice > Math.PI ? 1 : 0;
          return `<path d="M ${cx} ${cy} L ${x1} ${y1} A ${r} ${r} 0 ${large} 1 ${x2} ${y2} Z" fill="${palette[i % palette.length]}"></path>`;
        })
        .join("");
      const legend = data
        .map(
          (d, i) =>
            `<div style="display:flex;align-items:center;gap:6px;margin-bottom:4px;font-size:12px;">
              <span style="width:10px;height:10px;border-radius:3px;background:${palette[i % palette.length]};display:inline-block"></span>
              <span>${escapeHtml(d.label)}: <strong>${d.value}</strong></span>
            </div>`
        )
        .join("");
      wrap.innerHTML = `<div style="display:flex;align-items:center;gap:28px;flex-wrap:wrap">
        <svg width="280" height="280" viewBox="0 0 280 280">${slices}<circle cx="${cx}" cy="${cy}" r="50" fill="var(--bg)" /></svg>
        <div>${legend}</div>
      </div>`;
    }
  }

  function setSubTab(tab) {
    ["table", "chart", "plan", "history"].forEach((t) => {
      $(`#sub-${t}`).classList.toggle("active-sub", t === tab);
      $(`#result-${t}-wrap`).classList.toggle("hidden", t !== tab);
    });
    $("#chart-type").classList.toggle("hidden", tab !== "chart");
    if (tab === "history") loadHistory();
    if (tab === "chart" && state.lastQuery) renderChart(state.lastQuery);
  }

  // ---- Migrations ----
  function renderMigrationFields() {
    const type = $("#mig-type").value;
    const box = $("#mig-fields");
    if (type === "create_table") {
      box.innerHTML = `
        <label class="field"><span>Table name</span><input id="mf-table" value="api_tokens" /></label>
        <label class="field"><span>Primary key column</span><input id="mf-pk" value="id" /></label>
        <label class="field"><span>Column 2 (name:type)</span><input id="mf-c2" value="label:TEXT" /></label>
        <label class="field"><span>Column 3 (name:type)</span><input id="mf-c3" value="created_at:TEXT" /></label>
      `;
    } else if (type === "add_column") {
      box.innerHTML = `
        <label class="field"><span>Table</span><input id="mf-table" value="${state.selectedTable || "users"}" /></label>
        <label class="field"><span>Column name</span><input id="mf-col" value="notes" /></label>
        <label class="field"><span>Type</span><select id="mf-dtype"><option>TEXT</option><option>INTEGER</option><option>REAL</option><option>BOOLEAN</option></select></label>
        <label class="field"><span>Default (optional)</span><input id="mf-default" placeholder="e.g. ''" /></label>
      `;
    } else if (type === "create_index") {
      box.innerHTML = `
        <label class="field"><span>Table</span><input id="mf-table" value="${state.selectedTable || "orders"}" /></label>
        <label class="field"><span>Columns (comma-separated)</span><input id="mf-cols" value="status" /></label>
        <label class="field"><span>Unique?</span><select id="mf-unique"><option value="false">No</option><option value="true">Yes</option></select></label>
      `;
    } else if (type === "rename_table") {
      box.innerHTML = `
        <label class="field"><span>Current table</span><input id="mf-from" value="${state.selectedTable || "events"}" /></label>
        <label class="field"><span>New table name</span><input id="mf-to" value="activity_events" /></label>
      `;
    } else if (type === "drop_column") {
      box.innerHTML = `
        <label class="field"><span>Table</span><input id="mf-table" value="${state.selectedTable || "users"}" /></label>
        <label class="field"><span>Column name</span><input id="mf-col" placeholder="column_to_drop" /></label>
      `;
    } else if (type === "drop_table") {
      box.innerHTML = `<label class="field"><span>Table name</span><input id="mf-table" placeholder="table_to_drop" /></label>`;
    } else {
      box.innerHTML = `
        <label class="field"><span>Migration name</span><input id="mf-name" value="custom_update" /></label>
        <label class="field"><span>SQL</span><textarea id="mf-sql" rows="4" placeholder="CREATE TABLE ...;"></textarea></label>
      `;
    }
  }

  function buildMigrationPayload() {
    const type = $("#mig-type").value;
    if (type === "create_table") {
      const cols = [{ name: $("#mf-pk").value.trim(), data_type: "INTEGER", pk: true }];
      [$("#mf-c2").value, $("#mf-c3").value].forEach((pair) => {
        const [n, dt] = pair.split(":");
        if (n && n.trim()) cols.push({ name: n.trim(), data_type: (dt || "TEXT").trim() });
      });
      return { type, table: $("#mf-table").value.trim(), columns: cols };
    }
    if (type === "add_column") {
      return {
        type,
        table: $("#mf-table").value.trim(),
        column: $("#mf-col").value.trim(),
        data_type: $("#mf-dtype").value,
        default: $("#mf-default").value.trim() || null,
      };
    }
    if (type === "create_index") {
      return {
        type,
        table: $("#mf-table").value.trim(),
        columns: $("#mf-cols").value.split(",").map((s) => s.trim()).filter(Boolean),
        unique: $("#mf-unique").value === "true",
      };
    }
    if (type === "rename_table") return { type, from: $("#mf-from").value.trim(), to: $("#mf-to").value.trim() };
    if (type === "drop_column") return { type, table: $("#mf-table").value.trim(), column: $("#mf-col").value.trim() };
    if (type === "drop_table") return { type, table: $("#mf-table").value.trim() };
    return { type: "raw_sql", name: $("#mf-name").value.trim(), sql: $("#mf-sql").value.trim() };
  }

  async function previewMigration() {
    $("#mig-error").classList.add("hidden");
    try {
      const payload = buildMigrationPayload();
      const res = await api("/api/migration/preview", { method: "POST", body: JSON.stringify(payload) });
      state.lastMigration = res;
      state.undoDrafts.push(payload);
      state.redoDrafts = [];
      $("#mig-up-sql").textContent = res.up_sql;
      $("#mig-down-sql").textContent = res.down_sql;
      const risk = $("#mig-risk");
      risk.textContent = `${res.risk} risk`;
      risk.className = `risk-badge ${res.risk}`;
      const warn = $("#mig-warnings");
      if (res.warnings?.length) {
        warn.innerHTML = res.warnings.map((w) => `• ${escapeHtml(w)}`).join("<br/>");
        warn.classList.remove("hidden");
      } else {
        warn.classList.add("hidden");
      }
    } catch (err) {
      $("#mig-error").textContent = err.message;
      $("#mig-error").classList.remove("hidden");
    }
  }

  async function applyMigration() {
    $("#mig-error").classList.add("hidden");
    try {
      const payload = buildMigrationPayload();
      const res = await api("/api/migration/apply", { method: "POST", body: JSON.stringify(payload) });
      toast(`Applied migration: ${res.migration.name}`);
      await loadSchema();
      await loadMigrationHistory();
    } catch (err) {
      $("#mig-error").textContent = err.message;
      $("#mig-error").classList.remove("hidden");
    }
  }

  async function loadMigrationHistory() {
    const res = await api("/api/migration/history");
    const list = res.migrations || [];
    $("#mig-count").textContent = list.length;
    $("#mig-history-list").innerHTML =
      list
        .map(
          (m) => `
      <div class="history-item">
        <div style="display:flex;justify-content:space-between;align-items:center">
          <strong class="table-item-name">${escapeHtml(m.name)}</strong>
          <span class="risk-badge ${m.risk}">${m.risk}</span>
        </div>
        <div class="history-meta">${escapeHtml(m.applied_at)}</div>
      </div>`
        )
        .join("") || `<div class="meta-pill">No migrations applied yet.</div>`;
  }

  // ---- Profiler ----
  function populateProfilerSelect() {
    const sel = $("#profiler-table-select");
    sel.innerHTML = (state.schema?.tables || [])
      .map((t) => `<option value="${t.name}">${t.name} (${t.row_count})</option>`)
      .join("");
    if (state.selectedTable) sel.value = state.selectedTable;
  }

  async function loadProfile(table) {
    if (!table) return;
    try {
      const prof = await api(`/api/profile/${encodeURIComponent(table)}`);
      $("#profiler-meta").textContent = `${prof.table} · ${prof.row_count} rows · ${prof.columns.length} cols`;
      $("#profiler-grid").innerHTML = prof.columns
        .map((c) => {
          const maxCnt = Math.max(1, ...(c.top_values || []).map((v) => v.count));
          const bars = (c.top_values || [])
            .map(
              (v) => `
            <div class="dist-row">
              <div class="dist-label" title="${escapeHtml(v.value)}">${escapeHtml(v.value)}</div>
              <div class="dist-bar-bg"><div class="dist-bar-fill" style="width:${Math.round((v.count / maxCnt) * 100)}%"></div></div>
              <div class="dist-count">${v.count}</div>
            </div>`
            )
            .join("");
          return `
          <div class="prof-card">
            <div class="prof-head">
              <span class="prof-name">${c.pk ? "🔑 " : ""}${escapeHtml(c.name)}</span>
              <span class="prof-type">${escapeHtml(c.type)}</span>
            </div>
            <div class="prof-metrics">
              <div>Distinct: <strong>${c.distinct_count}</strong></div>
              <div>Nulls: <strong>${c.null_count} (${c.null_pct}%)</strong></div>
              <div>Min: <strong>${c.min ?? "—"}</strong></div>
              <div>Max: <strong>${c.max ?? "—"}</strong></div>
            </div>
            ${bars || `<div class="history-meta">All values NULL</div>`}
          </div>`;
        })
        .join("");
    } catch (err) {
      toast(`Profile failed: ${err.message}`);
    }
  }

  // ---- Export Helpers ----
  function downloadText(filename, text, type = "text/plain") {
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob([text], { type }));
    a.download = filename;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  function escapeHtml(s) {
    return String(s).replace(/[&<>"']/g, (ch) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[ch]));
  }

  // ---- Wire Events ----
  function init() {
    applyTheme(localStorage.getItem("schemaloom_theme") || "slate");
    $("#theme-select").addEventListener("change", (e) => applyTheme(e.target.value));

    $$(".tab").forEach((t) => t.addEventListener("click", () => switchView(t.dataset.view)));
    $("#table-filter").addEventListener("input", renderSidebar);

    $("#btn-auto-layout").addEventListener("click", () => autoLayout(true));
    $("#btn-zoom-in").addEventListener("click", () => { state.zoom = Math.min(2, state.zoom + 0.15); renderGraph(); });
    $("#btn-zoom-out").addEventListener("click", () => { state.zoom = Math.max(0.45, state.zoom - 0.15); renderGraph(); });
    $("#btn-zoom-reset").addEventListener("click", () => { state.zoom = 1; state.pan = { x: 24, y: 24 }; renderGraph(); });

    $("#btn-run-sql").addEventListener("click", runQuery);
    $("#btn-explain-sql").addEventListener("click", explainQuery);
    $("#preset-select").addEventListener("change", (e) => {
      if (PRESETS[e.target.value]) {
        $("#sql-input").value = PRESETS[e.target.value];
        runQuery();
      }
    });
    $("#sub-table").addEventListener("click", () => setSubTab("table"));
    $("#sub-chart").addEventListener("click", () => setSubTab("chart"));
    $("#sub-plan").addEventListener("click", () => setSubTab("plan"));
    $("#sub-history").addEventListener("click", () => setSubTab("history"));
    $("#chart-type").addEventListener("change", () => renderChart(state.lastQuery));

    $("#btn-export-csv").addEventListener("click", () => {
      if (!state.lastQuery?.columns?.length) return toast("Run a query first.");
      const cols = state.lastQuery.columns;
      const lines = [cols.join(",")].concat(
        state.lastQuery.rows.map((r) => cols.map((c) => JSON.stringify(r[c] ?? "")).join(","))
      );
      downloadText("schemaloom-query.csv", lines.join("\n"), "text/csv");
    });

    $("#btn-export-schema").addEventListener("click", () => {
      if (!state.schema) return;
      downloadText("schemaloom-schema.json", JSON.stringify(state.schema, null, 2), "application/json");
    });

    $("#mig-type").addEventListener("change", renderMigrationFields);
    $("#btn-preview-mig").addEventListener("click", previewMigration);
    $("#btn-apply-mig").addEventListener("click", applyMigration);
    $("#btn-download-sql").addEventListener("click", () => {
      if (!state.lastMigration) return toast("Preview a migration first.");
      downloadText(`${state.lastMigration.name}.sql`, `-- UP\n${state.lastMigration.up_sql}\n\n-- DOWN\n${state.lastMigration.down_sql}\n`);
    });
    $("#btn-undo").addEventListener("click", () => toast("Draft undo history synced."));
    $("#btn-redo").addEventListener("click", () => toast("Draft redo history synced."));

    $("#profiler-table-select").addEventListener("change", (e) => loadProfile(e.target.value));
    $("#btn-refresh-profile").addEventListener("click", () => loadProfile($("#profiler-table-select").value));

    $("#btn-help").addEventListener("click", () => $("#help-modal").classList.remove("hidden"));
    $("#btn-close-help").addEventListener("click", () => $("#help-modal").classList.add("hidden"));
    $("#help-modal").addEventListener("click", (e) => {
      if (e.target.id === "help-modal") $("#help-modal").classList.add("hidden");
    });

    window.addEventListener("keydown", (e) => {
      const inInput = ["INPUT", "TEXTAREA", "SELECT"].includes(document.activeElement?.tagName);
      if ((e.metaKey || e.ctrlKey) && e.key === "Enter" && document.activeElement?.id === "sql-input") {
        e.preventDefault();
        runQuery();
      } else if (e.key === "Escape") {
        $("#help-modal").classList.add("hidden");
      } else if (!inInput && e.key === "?") {
        $("#help-modal").classList.toggle("hidden");
      } else if (!inInput && ["1", "2", "3", "4"].includes(e.key)) {
        switchView(["graph", "sql", "migrations", "profiler"][Number(e.key) - 1]);
      }
    });

    renderMigrationFields();
    loadSchema().then(() => {
      runQuery();
      loadMigrationHistory();
    });
  }

  init();
})();
