import AnkiCore
import CGtk
import Foundation

/// File ▸ Show Statistics, and Show Statistics in a list's context menu (the Mac app's StatisticsView):
/// a document's statistics, or a dossier's, an author's and the like, or Collection's, in a window of
/// its own; choosing the command again for the same subject brings that window to the front. The Mac
/// app draws them with Swift Charts; here a web page draws the same three sections as SVG: Progress,
/// Comprehension and Health as gauges, Card Counts as two bars with the table under them, and Reviews
/// as a bar for each day (or week, or month) over a range chosen over the chart.
@MainActor
enum StatisticsWindow {
    private static var windows: [IRStatisticsSubject: StatisticsWindowView] = [:]

    static func show(_ subject: IRStatisticsSubject, title: String) {
        if let shown = windows[subject] {
            gtk_window_present(pl_window(shown.window))
            shown.read()
            return
        }
        let view = StatisticsWindowView(subject, title: title) { windows[subject] = nil }
        windows[subject] = view
        gtk_window_present(pl_window(view.window))
    }
}

@MainActor
final class StatisticsWindowView {
    let window: UnsafeMutablePointer<GtkWidget>
    private let subject: IRStatisticsSubject
    private let web = WebView()
    private var model: CollectionModel { App.shared.collection }

    init(_ subject: IRStatisticsSubject, title: String, closed: @escaping () -> Void) {
        self.subject = subject
        window = gtk_application_window_new(App.shared.application)
        gtk_window_set_default_size(pl_window(window), 640, 780)
        gtk_application_window_set_show_menubar(pl_appwindow(window), 1)
        let header = gtk_header_bar_new()!
        gtk_window_set_titlebar(pl_window(window), header)
        setTitle(subject == .collection ? "Collection Statistics" : "\(title) Statistics")
        web.decideNavigation = { url, _ in url.scheme == "about" }
        web.load(html: Self.page, baseURL: nil)
        gtk_window_set_child(pl_window(window), web.widget)
        onSignal(window, "notify::is-active") { [weak self] _ in
            guard let self, gtk_window_is_active(pl_window(self.window)) != 0 else { return }
            Focus.shared.window = .other
            self.read()
        }
        onSignalBool(window, "close-request") { () -> Bool in
            closed()
            return false
        }
        // Read again as each day begins, as the Mac window is.
        task(id: { App.shared.collection.day }) { [weak self] in self?.read() }
    }

    private func setTitle(_ title: String) {
        gtk_window_set_title(pl_window(window), title)
    }

    /// Reads the statistics and sends them to the page; nothing while the collection is closed.
    func read() {
        guard model.deck != nil else { return }
        let subject = subject
        Task {
            try? await web.waitForLoad()
            let state: [String: Any]
            do {
                // A Smart Dossier's are of the documents its search finds now (BrowserModel.statistics(of:)).
                if let statistics = try await model.browser.statistics(of: subject) {
                    if subject != .collection, let name = statistics.name { setTitle("\(name) Statistics") }
                    state = Self.json(statistics)
                } else {
                    state = ["gone": Self.gone(subject)]
                }
            } catch {
                state = ["failed": error.localizedDescription]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: state),
                let json = String(data: data, encoding: .utf8)
            else { return }
            web.run("show(\(json))")
        }
    }

    private static func gone(_ subject: IRStatisticsSubject) -> [String: String] {
        switch subject {
        case .dossier: ["title": "No Dossier", "text": "The dossier has been deleted."]
        case .info(_, let name): ["title": "No Documents", "text": "No document has “\(name)” in its info any more."]
        default: ["title": "No Document", "text": "The document is no longer in your collection."]
        }
    }

    private static func json(_ statistics: IRStatistics) -> [String: Any] {
        func group(_ group: IRCardGroup) -> String { group == .paragraph ? "paragraph" : "quiz" }
        let states: [IRCardState] = IRCardState.allCases
        let cards: [String: [Int]] = Dictionary(uniqueKeysWithValues: IRCardGroup.allCases.map { g in
            (group(g), states.map { statistics.cards[g]?[$0] ?? 0 })
        })
        let reviews: [[String: Any]] = statistics.reviews.map {
            ["day": Int(($0.date.timeIntervalSince(statistics.today) / 86_400).rounded()), "group": group($0.group),
             "count": $0.count, "ms": $0.milliseconds]
        }
        return [
            "progress": [statistics.progress.progress, statistics.progress.comprehension, statistics.progress.health],
            "originalCards": statistics.originalCards,
            "cards": cards,
            "reviews": reviews,
            "today": statistics.today.timeIntervalSince1970 * 1000,
        ]
    }

    private static let page = #"""
<!DOCTYPE html>
<html><head><meta charset="utf-8">
<style>
:root { color-scheme: light dark; /* libadwaita's window, card and accent colors (light, then dark) */
  --fg: rgba(0,0,0,.8); --dim: rgba(0,0,0,.55); --bg: #fafafa; --card: #ffffff; --line: rgba(0,0,0,.15);
  --accent: var(--pl-accent, #3584e4); --track: rgba(0,0,0,.12);
  --card-shadow: 0 0 0 1px rgba(0,0,0,.03), 0 1px 3px 1px rgba(0,0,0,.07), 0 2px 6px 2px rgba(0,0,0,.03); }
@media (prefers-color-scheme: dark) { :root { --fg: #ffffff; --dim: rgba(255,255,255,.55); --bg: #242424;
  --card: rgba(255,255,255,.08); --line: rgba(255,255,255,.15); --track: rgba(255,255,255,.15);
  --card-shadow: 0 0 0 1px rgba(0,0,6,.36), 0 1px 3px 1px rgba(0,0,6,.36), 0 2px 6px 2px rgba(0,0,6,.18); } }
html, body { margin: 0; background: var(--bg); color: var(--fg); font: 11pt system-ui, "Cantarell", "Noto Sans", sans-serif;
  -webkit-user-select: none; cursor: default; }
main { max-width: 640px; margin: 0 auto; padding: 18px 20px 30px; }
/* As libadwaita's preferences groups: a heading over a card. */
h2 { font-size: 11pt; font-weight: 700; margin: 24px 2px 12px; }
.card { background: var(--card); border-radius: 12px; box-shadow: var(--card-shadow); padding: 14px 16px; }
.gauge { display: grid; grid-template-columns: max-content 1fr 3.5em; gap: 12px; align-items: center; padding: 5px 0; font-variant-numeric: tabular-nums; }
/* As a GtkLevelBar. */
.bar { height: 8px; border-radius: 99px; background: var(--track); overflow: hidden; }
.bar div { height: 100%; background: var(--accent); border-radius: 99px; }
.num { text-align: right; }
table { border-collapse: collapse; width: 100%; font-variant-numeric: tabular-nums; margin-top: 12px; }
td, th { text-align: right; padding: 3px 0 3px 12px; font-weight: normal; white-space: nowrap; }
td:first-child, th:first-child { text-align: left; padding-left: 0; }
th, .dim { color: var(--dim); }
tr.total td { font-weight: 700; }
tr.rule td { border-top: 1px solid var(--line); }
.dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 4px; }
svg text { fill: var(--dim); font-size: 8.5pt; }
.ranges { display: flex; justify-content: center; margin-bottom: 10px; }
/* Linked toggle buttons, as Adwaita draws them: the one chosen is the darker. */
.ranges { gap: 1px; }
.ranges button { font: inherit; font-weight: 700; border: 0; padding: 5px 10px; min-height: 34px; color: var(--fg);
  background: color-mix(in srgb, currentColor 10%, transparent); }
.ranges button:hover { background: color-mix(in srgb, currentColor 15%, transparent); }
.ranges button:first-child { border-radius: 6px 0 0 6px; } .ranges button:last-child { border-radius: 0 6px 6px 0; }
.ranges button.on { background: color-mix(in srgb, currentColor 30%, transparent); }
#line { color: var(--dim); margin-bottom: 8px; font-variant-numeric: tabular-nums; min-height: 1.3em; }
.empty { text-align: center; padding: 120px 20px; }
.empty b { display: block; font-size: 16pt; margin-bottom: 8px; }
</style></head>
<body><main id="main"></main>
<script>
const states = ["New", "Learning", "Relearning", "Young", "Mature"];
const stateColors = ["#7c6cf0", "#ff7800", "#e01b24", "#2190a4", "#2ec27e"];
const groups = [["paragraph", "Paragraph cards"], ["quiz", "Quiz cards"]];
const ranges = [["1 Month", 30], ["3 Months", 91], ["1 Year", 365], ["All", null]];
let data = null, range = 30;
const esc = s => String(s).replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"})[c]);
const fmt = n => n.toLocaleString();
const plural = (n, w) => `${fmt(n)} ${w}${n === 1 ? "" : "s"}`;

function show(state) {
  data = state;
  const main = document.getElementById("main");
  if (state.gone || state.failed) {
    const g = state.gone || {title: "Couldn’t Read the Statistics", text: state.failed};
    main.innerHTML = `<div class="empty"><b>${esc(g.title)}</b><span class="dim">${esc(g.text)}</span></div>`;
    return;
  }
  const names = ["Progress", "Comprehension", "Health"];
  let html = `<h2>Progress, Comprehension and Health</h2><div class="card">` + names.map((n, i) =>
    `<div class="gauge"><span>${n}</span><div class="bar"><div style="width:${Math.min(state.progress[i], 100)}%"></div></div>` +
    `<span class="num">${state.progress[i]}%</span></div>`).join("") + `</div>`;
  html += `<h2>Card Counts</h2><div class="card">${counts(state)}</div>`;
  html += `<h2>Reviews</h2><div class="card"><div class="ranges">` + ranges.map(([t, d]) =>
    `<button data-days="${d}" class="${d === range ? "on" : ""}">${t}</button>`).join("") +
    `</div><div id="line"></div><div id="chart"></div></div>`;
  main.innerHTML = html;
  for (const b of main.querySelectorAll(".ranges button")) b.onclick = () => {
    range = b.dataset.days === "null" ? null : Number(b.dataset.days);
    show(data);
  };
  reviews();
}

function counts(state) {
  const count = (g, s) => state.cards[g][s];
  const groupTotal = g => state.cards[g].reduce((a, b) => a + b, 0);
  const total = groupTotal("paragraph") + groupTotal("quiz");
  const width = 580, scale = Math.max(1, state.originalCards, total), x = n => n / scale * width;
  const gap = scale * 0.004, groupGap = scale * 0.012;
  let svg = `<text x="0" y="11">At Import ${fmt(state.originalCards)}</text>` +
    `<rect x="0" y="16" height="16" rx="2" width="${x(state.originalCards)}" fill="gray" fill-opacity=".45"/>`;
  let start = 0;
  for (const [g, title] of groups) {
    const parts = states.map((_, s) => s).filter(s => count(g, s) > 0);
    parts.forEach((s, index) => {
      const first = index === 0, last = index === parts.length - 1;
      const a = start + (first && start > 0 ? groupGap / 2 : gap / 2), b = start + count(g, s) - (last ? groupGap / 2 : gap / 2);
      if (first) svg += `<text x="${x(a)}" y="57">${title} ${fmt(groupTotal(g))}</text>`;
      svg += `<rect x="${x(a)}" y="62" height="16" rx="2" width="${Math.max(0, x(b) - x(a))}" fill="${stateColors[s]}"><title>${title}, ${states[s]}: ${plural(count(g, s), "card")}</title></rect>`;
      start += count(g, s);
    });
  }
  let table = `<table><tr><th></th>` + states.map((s, i) => `<th><span class="dot" style="background:${stateColors[i]}"></span>${s}</th>`).join("") +
    `<th>Total</th></tr><tr class="dim"><td>At Import</td>${states.map(() => "<td></td>").join("")}<td>${fmt(state.originalCards)}</td></tr>`;
  groups.forEach(([g, title], i) => {
    table += `<tr${i === 0 ? ' class="rule"' : ""}><td>${title}</td>` + states.map((_, s) => `<td>${fmt(count(g, s))}</td>`).join("") + `<td>${fmt(groupTotal(g))}</td></tr>`;
  });
  table += `<tr class="total rule"><td>Total</td>` + states.map((_, s) => `<td>${fmt(count("paragraph", s) + count("quiz", s))}</td>`).join("") + `<td>${fmt(total)}</td></tr></table>`;
  return `<svg width="100%" viewBox="0 0 ${width} 84" preserveAspectRatio="none" style="overflow:visible">${svg}</svg>` + table;
}

function duration(ms) {
  const s = Math.round(ms / 1000), h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), sec = s % 60;
  const parts = [];
  if (h) parts.push(`${h} hr`);
  if (m) parts.push(`${m} min`);
  if (sec && parts.length < 2) parts.push(`${sec} sec`);
  return parts.slice(0, 2).join(", ") || "0 sec";
}

function summary(list) {
  const count = list.reduce((a, r) => a + r.count, 0);
  if (!count) return "No reviews";
  const per = groups.map(([g, title]) => `${fmt(list.filter(r => r.group === g).reduce((a, r) => a + r.count, 0))} of ${title.toLowerCase()}`);
  return `${plural(count, "review")} (${per.join(", ")}), ${duration(list.reduce((a, r) => a + r.ms, 0))}`;
}

function reviews() {
  const today = new Date(data.today), dayMs = 86400000;
  const first = range ? -(range - 1) : Math.min(0, ...data.reviews.map(r => r.day));
  const shown = data.reviews.filter(r => r.day >= first && r.day <= 0);
  const days = 1 - first, unit = days > 400 ? "month" : days > 100 ? "week" : "day";
  // A bar's key: the day, or the week (from Sunday) or month it falls in.
  const dateOf = d => new Date(today.getTime() + d * dayMs);
  const key = d => {
    const date = dateOf(d);
    if (unit === "month") return date.getFullYear() * 12 + date.getMonth();
    if (unit === "week") return d - date.getDay();
    return d;
  };
  const bars = new Map();
  for (let d = first; d <= 0; d++) if (!bars.has(key(d))) bars.set(key(d), {start: d, paragraph: 0, quiz: 0, list: []});
  for (const r of shown) { const b = bars.get(key(r.day)); b[r.group] += r.ms / 60000; b.list.push(r); }
  const list = [...bars.values()], width = 580, height = 150, left = 34, plot = width - left;
  const max = Math.max(1, ...list.map(b => b.paragraph + b.quiz));
  const step = niceStep(max), top = Math.ceil(max / step) * step;
  const bw = plot / list.length, y = v => height - v / top * height;
  let svg = "";
  for (let v = 0; v <= top; v += step) svg += `<line x1="${left}" x2="${width}" y1="${y(v)}" y2="${y(v)}" stroke="currentColor" stroke-opacity=".1"/><text x="${left - 6}" y="${y(v) + 4}" text-anchor="end">${v}</text>`;
  list.forEach((b, i) => {
    const x = left + i * bw + Math.min(1, bw * .15), w = Math.max(1, bw - 2 * Math.min(1, bw * .15));
    svg += `<rect class="hit" data-i="${i}" x="${left + i * bw}" y="0" width="${bw}" height="${height}" fill="currentColor" fill-opacity="0"/>`;
    svg += `<rect x="${x}" y="${y(b.paragraph)}" width="${w}" height="${height - y(b.paragraph)}" fill="var(--accent)" pointer-events="none"/>`;
    svg += `<rect x="${x}" y="${y(b.paragraph + b.quiz)}" width="${w}" height="${y(b.paragraph) - y(b.paragraph + b.quiz)}" fill="var(--accent)" fill-opacity=".45" pointer-events="none"/>`;
  });
  const labels = Math.min(6, list.length);
  for (let n = 0; n < labels; n++) {
    const i = Math.round(n * (list.length - 1) / Math.max(1, labels - 1));
    svg += `<text x="${left + i * bw + bw / 2}" y="${height + 16}" text-anchor="middle">${barTitle(list[i], dateOf, unit, true)}</text>`;
  }
  const chart = document.getElementById("chart"), line = document.getElementById("line");
  chart.innerHTML = `<svg width="100%" viewBox="0 0 ${width} ${height + 22}" style="color:var(--fg)"><text x="0" y="-4" transform="rotate(-90) translate(-${height / 2 + 20} 10)">Minutes</text>${svg}</svg>`;
  line.textContent = summary(shown);
  for (const hit of chart.querySelectorAll(".hit")) {
    hit.onmouseenter = () => {
      for (const h of chart.querySelectorAll(".hit")) h.setAttribute("fill-opacity", 0);
      hit.setAttribute("fill-opacity", .08);
      const b = list[Number(hit.dataset.i)];
      line.textContent = `${barTitle(b, dateOf, unit, false)}: ${summary(b.list)}`;
    };
  }
  chart.onmouseleave = () => {
    for (const h of chart.querySelectorAll(".hit")) h.setAttribute("fill-opacity", 0);
    line.textContent = summary(shown);
  };
}

function niceStep(max) {
  const raw = max / 4, power = Math.pow(10, Math.floor(Math.log10(raw)));
  for (const m of [1, 2, 5, 10]) if (raw <= m * power) return m * power;
  return 10 * power;
}

function barTitle(bar, dateOf, unit, short) {
  const date = dateOf(bar.start);
  if (unit === "month") return date.toLocaleDateString(undefined, short ? {month: "short"} : {month: "long", year: "numeric"});
  if (unit === "week") return (short ? "" : "Week of ") + date.toLocaleDateString(undefined, {month: "short", day: "numeric"});
  return date.toLocaleDateString(undefined, short ? {month: "short", day: "numeric"} : {weekday: "short", month: "short", day: "numeric"});
}
</script></body></html>
"""#
}
