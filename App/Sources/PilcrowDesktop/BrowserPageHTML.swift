/// The page that draws the browser's middle column (BrowserPage): its header, the table, and Tiers' chart.
enum BrowserPageHTML {
    static let page = #"""
<!DOCTYPE html>
<html><head><meta charset="utf-8">
<style>
:root {
  /* libadwaita's colors for a view, its rows and its popovers (light, then dark); the accent comes
     from the desktop through Theme.swift's --pl-accent. */
  --fg: rgba(0,0,0,.8); --dim: rgba(0,0,0,.55); --bg: #ffffff; --line: rgba(0,0,0,.15);
  --accent: var(--pl-accent, #3584e4); --menu: #ffffff;
  --shadow: 0 1px 5px 1px rgba(0,0,0,.09), 0 2px 14px 3px rgba(0,0,0,.05), 0 0 0 1px rgba(0,0,0,.05);
}
@media (prefers-color-scheme: dark) {
  :root { --fg: #ffffff; --dim: rgba(255,255,255,.55); --bg: #1e1e1e; --line: rgba(255,255,255,.15); --menu: #383838;
    --shadow: 0 1px 5px 1px rgba(0,0,0,.25), 0 2px 14px 3px rgba(0,0,0,.15), 0 0 0 1px rgba(0,0,0,.5); }
}
* { box-sizing: border-box; }
html, body { margin: 0; height: 100%; background: var(--bg); color: var(--fg);
  font: 10pt system-ui, "Cantarell", "Noto Sans", sans-serif; -webkit-user-select: none; cursor: default; overflow: hidden; }
#app { display: flex; flex-direction: column; height: 100%; }
header { display: flex; align-items: flex-end; gap: 12px; padding: 14px 16px 8px; min-height: 64px; flex: none; }
header.hidden { display: none; }
#back { font-size: 18px; width: 30px; height: 30px; }
.titles { flex: 1; min-width: 0; }
h1 { margin: 0; font-size: 20pt; font-weight: 700; line-height: 1.15; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
h1.clickable:hover { opacity: .8; }
#subtitle { color: var(--dim); margin-top: 3px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
/* Adwaita's buttons; Study and its menu are a split button. */
button { font: inherit; font-weight: 700; color: var(--fg); border: none; border-radius: 6px; padding: 5px 10px; min-height: 34px;
  background: color-mix(in srgb, currentColor 10%, transparent); }
button:hover:not(:disabled) { background: color-mix(in srgb, currentColor 15%, transparent); }
button:active:not(:disabled) { background: color-mix(in srgb, currentColor 30%, transparent); }
button:disabled { opacity: .5; }
button:focus-visible { outline: 2px solid color-mix(in srgb, var(--accent) 50%, transparent); outline-offset: -2px; }
.split { display: flex; gap: 1px; flex: none; }
.split button:first-child:not(:last-child) { border-radius: 6px 0 0 6px; }
.split button.more { border-radius: 0 6px 6px 0; padding: 5px 8px; }
.leech { color: var(--dim); font-size: .8em; vertical-align: .1em; margin-right: 4px; }
#chartbox { flex: none; padding: 0 16px 6px; max-height: 45%; overflow: auto; }
#chartline { color: var(--dim); margin: 0 0 8px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
#chartbox svg text { fill: var(--dim); font-size: 9pt; }
#chartbox svg .tiername { fill: var(--fg); font-weight: 600; font-size: 10pt; }
#wrap { flex: 1; overflow: auto; position: relative; outline: none; border-top: 1px solid var(--line); }
.grid { display: grid; grid-template-columns: var(--cols); min-width: min-content; }
.row { display: contents; }
.cell { padding: 3px 6px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; height: 24px; line-height: 18px; }
.cell.num { text-align: right; font-variant-numeric: tabular-nums; }
/* As a GtkColumnView's header: small bold labels, faint until hovered. */
.hcell { position: sticky; top: 0; background: var(--bg); border-bottom: 1px solid var(--line); z-index: 1;
  padding: 3px 6px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-weight: 700; font-size: 9pt;
  color: color-mix(in srgb, var(--fg) 50%, transparent); }
.hcell.sortable:hover { color: color-mix(in srgb, var(--fg) 85%, transparent); }
.hcell.sorted { color: var(--fg); }
.hcell.num { text-align: right; }
.hcell .resize { position: absolute; right: 0; top: 0; bottom: 0; width: 6px; cursor: col-resize; }
/* Selected rows as libadwaita selects a list's rows: a tint of the accent, the text unchanged. */
.row.selected > .cell { background: color-mix(in srgb, var(--accent) 25%, transparent); }
.row.dim > .cell { color: var(--dim); }
.cell.dimcell { color: var(--dim); }
.section { grid-column: 1 / -1; display: flex; justify-content: space-between; padding: 10px 6px 4px; font-weight: 700;
  border-bottom: 1px solid var(--line); }
.section span { font-weight: normal; color: var(--dim); }
.mark { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 6px; vertical-align: .05em; }
.bm { display: inline-block; width: 9px; height: 12px; }
#status { position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; flex-direction: column;
  color: var(--dim); pointer-events: none; text-align: center; padding: 20px; }
#status h2 { color: var(--fg); margin: 6px 0; font-size: 14pt; }
#status .statusicon { opacity: .5; margin-bottom: 18px; }
.spinner { width: 24px; height: 24px; border: 3px solid var(--line); border-top-color: var(--dim); border-radius: 50%;
  animation: spin .8s linear infinite; }
@keyframes spin { to { transform: rotate(360deg); } }
/* As a GTK popover menu. */
.menu { position: fixed; background: var(--menu); box-shadow: var(--shadow); border-radius: 12px; padding: 6px; z-index: 10; min-width: 160px; }
.menu div { padding: 0 12px; min-height: 32px; line-height: 32px; border-radius: 6px; white-space: nowrap; }
.menu div:hover:not(.off) { background: color-mix(in srgb, currentColor 10%, transparent); }
.menu div.off { opacity: .5; }
.menu label { display: flex; gap: 8px; align-items: center; padding: 0 12px; min-height: 32px; border-radius: 6px; }
.menu label:hover { background: color-mix(in srgb, currentColor 10%, transparent); }
.menu input[type=checkbox] { accent-color: var(--accent); }
</style></head>
<body class="focused">
<div id="app">
  <header id="header" class="hidden">
    <button id="back" title="Back" aria-label="Back" hidden>‹</button>
    <div class="titles"><h1 id="title"></h1><div id="subtitle"></div></div>
    <div id="study" class="split"></div>
  </header>
  <div id="chartbox" hidden><div id="chartline"></div><div id="chart"></div></div>
  <div id="wrap" tabindex="0"><div id="grid" class="grid"></div><div id="status"></div></div>
</div>
<script>
"use strict";
const post = m => window.webkit.messageHandlers.browser.postMessage(JSON.stringify(m));
const $ = id => document.getElementById(id);
const esc = s => String(s).replace(/[&<>"]/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"})[c]);
const colors = ["#3584e4", "#ff7800", "#2ec27e"], gray = "#9a9996";
// A magnifying glass, large and faint, as a status page's icon.
const searchIcon = `<svg class="statusicon" viewBox="0 0 16 16" width="96" height="96"><path fill="currentColor" d="M6.5 1a5.5 5.5 0 0 1 4.383 8.823l3.896 3.9a.75.75 0 0 1-1.061 1.06l-3.895-3.9A5.5 5.5 0 1 1 6.5 1m0 1.5a4 4 0 1 0 0 8 4 4 0 0 0 0-8"/></svg>`;
const plural = (n, w, ws) => n.toLocaleString() + " " + (n === 1 ? w : (ws || w + "s"));

// A column starts at least as wide as its heading (with room for the sort mark), as the Mac
// table's columns start, since Linux's interface font is larger than the Mac's.
const headingCanvas = document.createElement("canvas").getContext("2d");
function headingWidth(title) {
  if (!title) return 0;
  const head = getComputedStyle(document.body);
  headingCanvas.font = `600 ${head.fontSize} ${head.fontFamily}`;
  return Math.ceil(headingCanvas.measureText(title + " ▴").width) + 14;
}

const app = {
  state: null, table: null, order: [], selection: new Set(), anchor: null, cursor: null, key: null, widths: {},
  // Where each table was scrolled when another took its place, by its key: a page gone back to is
  // where it was left (each page's list is its own, BrowserList); a new table starts at its top.
  scrolls: {},

  update(state) {
    this.state = state;
    const t = state.table;
    if (!t || t.key !== this.key) { this.anchor = null; this.cursor = null; }
    const newTable = t && t.key !== this.key;
    if (this.key && (!t || t.key !== this.key)) this.scrolls[this.key] = $("wrap").scrollTop;
    this.key = t ? t.key : null;
    this.table = t;
    this.header(state.header, state.back);
    this.chart(state.chart);
    this.grid();
    if (newTable) $("wrap").scrollTop = this.scrolls[t.key] || 0;
    const status = $("status");
    if (state.error) status.innerHTML = `<h2>${esc(state.error.title)}</h2><div>${esc(state.error.text)}</div>`;
    else if (state.loading) status.innerHTML = `<div class="spinner"></div>`;
    else if (state.noResults) status.innerHTML = `${searchIcon}<h2>No Results Found</h2><div>Try a different search.</div>`;
    else status.innerHTML = "";
  },

  header(h, back) {
    const header = $("header");
    header.classList.toggle("hidden", !h);
    $("back").hidden = !back;
    if (!h) return;
    const title = $("title");
    title.innerHTML = (h.leeches > 0 ? `<span class="leech" title="${esc(plural(h.leeches, "leech", "leeches"))}">⚠</span>` : "") + esc(h.title);
    title.title = h.title;
    title.classList.toggle("clickable", !!h.clickable);
    $("subtitle").textContent = h.subtitle.join(" · ");
    const study = $("study");
    study.innerHTML = "";
    if (h.study) {
      const s = h.study;
      const main = document.createElement("button");
      main.textContent = s.title;
      main.title = "Study " + s.title;
      main.disabled = !s.enabled;
      main.onclick = () => post({type: "study", choice: s.choice});
      study.appendChild(main);
      if (s.choices.length > 1) {
        const more = document.createElement("button");
        more.className = "more"; more.textContent = "▾"; more.title = "Study"; more.setAttribute("aria-label", "Study");
        more.onclick = e => {
          const r = more.getBoundingClientRect();
          this.menu(r.left, r.bottom + 4, s.choices.map(c => ({title: c.title, enabled: c.enabled,
            run: () => post({type: "study", choice: c.id})})));
          e.stopPropagation();
        };
        study.appendChild(more);
      }
    }
  },

  shownColumns() {
    const t = this.table;
    return t.columns.filter(c => c.always || t.shown.includes(c.id));
  },

  grid() {
    const grid = $("grid"), t = this.table;
    if (!t) { grid.innerHTML = ""; this.order = []; return; }
    const columns = this.shownColumns(), indices = columns.map(c => t.columns.indexOf(c));
    grid.style.setProperty("--cols", columns.map(c => {
      const w = this.widths[t.kind + c.id];
      return w ? w + "px" : c.flexible ? `minmax(160px, 1fr)` : Math.max(c.width, headingWidth(c.title)) + "px";
    }).join(" "));
    const sort = t.sort;
    let html = `<div class="row head">` + columns.map(c => {
      const sorted = sort && sort.column === c.id;
      return `<div class="hcell${c.sortable && sort !== null || (c.sortable && t.kind !== "tiers") ? " sortable" : ""}${sorted ? " sorted" : ""}${c.numeric ? " num" : ""}" data-col="${c.id}" title="${esc(c.title)}">${
        c.id === "bookmark" ? bookmarkIcon("itself", true) : esc(c.title)}${sorted ? (sort.ascending ? " ▴" : " ▾") : ""}<span class="resize"></span></div>`;
    }).join("") + `</div>`;
    this.order = [];
    const row = r => {
      this.order.push(r.id);
      const dims = new Set(r.dimCells || []);
      return `<div class="row${r.dim ? " dim" : ""}" data-id="${esc(r.id)}">` + indices.map((i, n) => {
        const c = t.columns[i], v = r.c[i] ?? "";
        let content;
        if (c.id === "bookmark") content = v ? bookmarkIcon(v) : "";
        else if (c.id === "text" || c.id === "name") {
          content = (r.mark !== undefined ? `<span class="mark" style="background:${colors[r.mark]}"></span>` :
                     t.kind === "tiers" ? `<span class="mark"></span>` : "") +
            (r.l > 0 ? `<span class="leech" title="${esc(r.lt || plural(r.l, "leech", "leeches"))}">⚠</span>` : "") + esc(v);
        } else content = esc(v);
        const title = c.id === "text" || c.id === "name" || c.whole ? ` title="${esc(v)}"` : "";
        return `<div class="cell${c.numeric ? " num" : ""}${dims.has(i) ? " dimcell" : ""}"${title}>${content}</div>`;
      }).join("") + `</div>`;
    };
    if (t.sections) {
      for (const s of t.sections) {
        html += `<div class="section">${esc(s.title)}<span>${esc(s.detail)}</span></div>`;
        html += s.rows.map(row).join("");
      }
    } else html += t.rows.map(row).join("");
    grid.innerHTML = html;
    this.paint();
  },

  select(ids) {
    this.selection = new Set(ids);
    if (ids.length === 1) { this.cursor = ids[0]; if (!this.anchor || !this.selection.has(this.anchor)) this.anchor = ids[0]; }
    this.paint();
    this.fadeChart();
  },

  paint() {
    for (const el of $("grid").querySelectorAll(".row[data-id]")) el.classList.toggle("selected", this.selection.has(el.dataset.id));
  },

  reveal(id) {
    const el = $("grid").querySelector(`.row[data-id="${CSS.escape(id)}"]`);
    if (el && el.firstElementChild) el.firstElementChild.scrollIntoView({block: "nearest"});
  },

  choose(ids) {
    this.selection = new Set(ids);
    this.paint();
    post({type: "select", ids: this.order.filter(id => this.selection.has(id))});
  },

  click(id, e) {
    const t = this.table;
    if (t.multiple && (e.ctrlKey || e.metaKey)) {
      const next = new Set(this.selection);
      next.has(id) ? next.delete(id) : next.add(id);
      if (next.size === 0) return;
      this.anchor = id; this.cursor = id;
      this.choose([...next]);
    } else if (t.multiple && e.shiftKey && this.anchor) {
      this.cursor = id;
      this.choose(this.range(this.anchor, id));
    } else {
      this.anchor = id; this.cursor = id;
      this.choose([id]);
    }
  },

  range(a, b) {
    let i = this.order.indexOf(a), j = this.order.indexOf(b);
    if (i < 0) i = j;
    return this.order.slice(Math.min(i, j), Math.max(i, j) + 1);
  },

  move(delta, extend) {
    if (!this.order.length) return;
    let i = this.order.indexOf(this.cursor);
    i = i < 0 ? (delta > 0 ? 0 : this.order.length - 1) : Math.max(0, Math.min(this.order.length - 1, i + delta));
    const id = this.order[i];
    this.cursor = id;
    if (extend && this.table.multiple && this.anchor) this.choose(this.range(this.anchor, id));
    else { this.anchor = id; this.choose([id]); }
    this.reveal(id);
  },

  selected() { return this.order.filter(id => this.selection.has(id)); },

  menu(x, y, items) {
    closeMenus();
    const m = document.createElement("div");
    m.className = "menu";
    for (const item of items) {
      const d = document.createElement("div");
      if (item.node) { m.appendChild(item.node); continue; }
      d.textContent = item.title;
      if (!item.enabled) d.className = "off";
      else d.onclick = () => { closeMenus(); item.run(); };
      m.appendChild(d);
    }
    document.body.appendChild(m);
    m.style.left = Math.min(x, innerWidth - m.offsetWidth - 4) + "px";
    m.style.top = Math.min(y, innerHeight - m.offsetHeight - 4) + "px";
  },

  columnsMenu(x, y) {
    const t = this.table;
    const items = t.columns.filter(c => !c.always).map(c => {
      const label = document.createElement("label");
      const box = document.createElement("input");
      box.type = "checkbox"; box.checked = t.shown.includes(c.id);
      box.onchange = () => {
        const shown = t.columns.filter(k => k.always || (k === c ? box.checked : t.shown.includes(k.id))).map(k => k.id);
        post({type: "columns", table: t.kind, shown});
      };
      label.appendChild(box);
      label.appendChild(document.createTextNode(c.id === "bookmark" ? "Bookmark" : c.id === "paragraphNumber" ? "Paragraph Number" : c.title));
      return {node: label};
    });
    if (items.length) this.menu(x, y, items);
  },

  chart(data) {
    const box = $("chartbox");
    this.chartData = data;
    box.hidden = !data;
    if (!data) return;
    const dayWidth = 16, across = 3, pitch = 4, labelWidth = 72, legend = 20, gap = 12, axis = 24;
    const plotWidth = dayWidth * data.dates.length;
    let y = 0, svg = "";
    const rows = data.rows.map(r => {
      const most = Math.max(0, ...r.days.map(d => d.length));
      const height = Math.max(Math.ceil(most / across) * pitch + 2, 30);
      const row = {r, top: y, height};
      y += height + legend + gap;
      return row;
    });
    const total = data.rows.reduce((n, r) => n + r.rate, 0);
    this.chartRows = rows;
    this.chartTotal = total;
    for (const {r, top, height} of rows) {
      svg += `<text class="tiername" x="0" y="${top + height - 16}">${esc(r.name)}</text>`;
      svg += `<text x="0" y="${top + height - 2}">${esc(r.rate.toLocaleString())} a day</text>`;
      svg += `<g transform="translate(${labelWidth},${top})">`;
      for (let d = 0; d <= data.dates.length; d++) {
        svg += `<line x1="${d * dayWidth}" x2="${d * dayWidth}" y1="0" y2="${height}" stroke="currentColor" stroke-opacity="${d % 7 ? .07 : .2}" stroke-width="${d % 7 ? .5 : 1}"/>`;
      }
      svg += `<rect class="hl" data-tier="${r.tier}" x="0" y="0" width="${dayWidth}" height="${height}" fill="currentColor" fill-opacity="0" />`;
      const side = (dayWidth - across * pitch) / 2;
      r.days.forEach((places, day) => places.forEach((place, i) => {
        const cx = day * dayWidth + side + (i % across + .5) * pitch, cy = height - ((Math.floor(i / across) + .5) * pitch + 1);
        svg += `<circle class="dot" data-place="${place}" data-tier="${r.tier}" cx="${cx}" cy="${cy}" r="1.5" fill="${place < 3 ? colors[place] : gray}"/>`;
      }));
      svg += `<rect class="hit" data-tier="${r.tier}" x="0" y="0" width="${plotWidth}" height="${height}" fill="transparent"/>`;
      let lx = 0;
      const entry = (title, color) => {
        const short = title.length > 28 ? title.slice(0, 27) + "…" : title;
        const s = `<circle cx="${lx + 4}" cy="${height + 11}" r="4" fill="${color}"/><text x="${lx + 12}" y="${height + 15}"><title>${esc(title)}</title>${esc(short)}</text>`;
        lx += 12 + short.length * 6.5 + 14;
        return s;
      };
      r.titles.slice(0, 3).forEach((t, i) => svg += entry(t, colors[i]));
      if (r.titles.length > 3) svg += entry("Others", gray);
      svg += `</g>`;
    }
    data.axis.forEach((label, i) => {
      svg += `<text x="${labelWidth + i * 7 * dayWidth + 2}" y="${y + 12}">${esc(label)}</text>`;
    });
    const width = labelWidth + plotWidth + 8, height = y + axis;
    $("chart").innerHTML = rows.length ? `<svg width="${width}" height="${height}" style="color:var(--fg)">${svg}</svg>` : "";
    this.chartLine(null);
    for (const hit of $("chart").querySelectorAll(".hit")) {
      hit.onmousemove = e => {
        const day = Math.max(0, Math.min(data.dates.length - 1, Math.floor(e.offsetX >= 0 ? (e.clientX - hit.getBoundingClientRect().left) / dayWidth : 0)));
        this.chartLine({tier: +hit.dataset.tier, day});
      };
      hit.onmouseleave = () => this.chartLine(null);
    }
    this.fadeChart();
  },

  chartLine(pointer) {
    const line = $("chartline"), data = this.chartData;
    for (const hl of $("chart").querySelectorAll(".hl")) {
      const on = pointer && +hl.dataset.tier === pointer.tier;
      hl.setAttribute("fill-opacity", on ? .1 : 0);
      if (on) hl.setAttribute("x", pointer.day * 16);
    }
    const row = pointer && data.rows.find(r => r.tier === pointer.tier);
    if (!row) { line.textContent = this.chartTotal === 0 ? "No new cards" : plural(this.chartTotal, "new card") + " a day"; return; }
    const cards = row.days[pointer.day] || [];
    let text = [row.name, data.dates[pointer.day], plural(cards.length, "new card")].join(" · ");
    const places = [...new Set(cards)];
    if (places.length) text += ": " + places.map(p => `${row.titles[p]} ${cards.filter(c => c === p).length.toLocaleString()}`).join(", ");
    line.textContent = text;
  },

  fadeChart() {
    if (!this.chartData) return;
    for (const r of this.chartData.rows) {
      const selected = new Set(r.ids.map((id, i) => this.selection.has(id) ? i : -1).filter(i => i >= 0));
      for (const dot of $("chart").querySelectorAll(`.dot[data-tier="${r.tier}"]`)) {
        dot.setAttribute("opacity", selected.size && !selected.has(+dot.dataset.place) ? .12 : 1);
      }
    }
  },
};

function bookmarkIcon(state, header) {
  const fill = state === "itself" ? "currentColor" : "none";
  const half = state === "madeCard" ? `<clipPath id="h"><rect x="0" y="5.4" width="9" height="7"/></clipPath><path d="M1 1h7v10l-3.5-2.5L1 11z" fill="currentColor" clip-path="url(#h)"/>` : "";
  const title = header ? "Bookmark" : state === "itself" ? "Bookmarked" : "A card made from it is bookmarked";
  return `<svg class="bm" viewBox="0 0 9 12"><title>${title}</title><path d="M1 1h7v10l-3.5-2.5L1 11z" fill="${header ? "none" : fill}" stroke="currentColor" stroke-width="1.1"/>${half}</svg>`;
}

function closeMenus() { for (const m of document.querySelectorAll(".menu")) m.remove(); }

document.addEventListener("mousedown", e => { if (!e.target.closest(".menu")) closeMenus(); });
$("back").onclick = () => post({type: "back"});
$("title").onclick = () => { if (app.state && app.state.header && app.state.header.clickable) post({type: "title"}); };

const grid = $("grid");
grid.addEventListener("mousedown", e => {
  if (e.button !== 0) return;
  const head = e.target.closest(".hcell");
  if (head) {
    if (e.target.classList.contains("resize")) return startResize(e, head);
    return;
  }
  const row = e.target.closest(".row[data-id]");
  if (row) { $("wrap").focus(); app.click(row.dataset.id, e); }
});
grid.addEventListener("click", e => {
  const head = e.target.closest(".hcell");
  if (head && !e.target.classList.contains("resize") && app.table && app.table.kind !== "tiers") post({type: "sort", column: head.dataset.col});
});
grid.addEventListener("dblclick", e => {
  const row = e.target.closest(".row[data-id]");
  if (row) post({type: "primary", ids: [row.dataset.id]});
});
document.addEventListener("contextmenu", e => {
  e.preventDefault();
  if (!app.table) return;
  if (e.target.closest(".hcell")) return app.columnsMenu(e.clientX, e.clientY);
  const row = e.target.closest(".row[data-id]");
  if (!row) return;
  $("wrap").focus();
  const id = row.dataset.id;
  if (!app.selection.has(id)) { app.anchor = id; app.cursor = id; app.choose([id]); }
  post({type: "menu", ids: app.selected(), x: e.clientX, y: e.clientY});
});

function startResize(e, head) {
  const start = e.clientX, width = head.getBoundingClientRect().width, key = app.table.kind + head.dataset.col;
  e.preventDefault();
  const move = m => { app.widths[key] = Math.max(24, width + m.clientX - start); app.grid(); };
  const up = () => { removeEventListener("mousemove", move); removeEventListener("mouseup", up); };
  addEventListener("mousemove", move);
  addEventListener("mouseup", up);
}

$("wrap").addEventListener("keydown", e => {
  if (!app.table) return;
  const mod = e.ctrlKey || e.metaKey;
  switch (e.key) {
    case "ArrowDown": app.move(1, e.shiftKey); break;
    case "ArrowUp": app.move(-1, e.shiftKey); break;
    case "PageDown": app.move(15, e.shiftKey); break;
    case "PageUp": app.move(-15, e.shiftKey); break;
    case "Home": app.move(-1e9, e.shiftKey); break;
    case "End": app.move(1e9, e.shiftKey); break;
    case "Enter": if (!mod) { const s = app.selected(); if (s.length) post({type: "primary", ids: s}); } break;
    case "a": case "A":
      if (mod && !e.shiftKey && app.table.multiple) { app.choose(app.order.slice()); break; }
      return;
    default: return;
  }
  e.preventDefault();
});
addEventListener("focus", () => { document.body.classList.add("focused"); post({type: "focus"}); });
addEventListener("blur", () => document.body.classList.remove("focused"));
window.app = app;
</script>
</body></html>
"""#
}
