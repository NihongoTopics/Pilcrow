import AnkiCore
import Foundation

/// The browser's sidebar (the Mac app's Sidebar): the rows at the top, then the Favorites and Dossiers
/// sections, in a web page. A section's heading collapses it; Dossiers' has the + that makes a dossier,
/// and a dossier just made or being renamed has its name in a field in its row.
@MainActor
final class Sidebar {
    let web = WebView()
    var widget: Widget { web.widget }
    private let browser: BrowserModel
    private let page: BrowserPage
    private var rows: [BrowserModel.SidebarRow?] = []
    private var shownStructure = ""
    private var shownSelection = -2
    private var loaded = false
    private var model: CollectionModel { App.shared.collection }

    private enum Entry {
        case row(BrowserModel.SidebarRow, String, String, smart: Bool)
        case header(BrowserModel.SidebarOption, String)
        case importing
    }

    init(_ browser: BrowserModel, page: BrowserPage) {
        self.browser = browser
        self.page = page
        web.addMessageHandler("sidebar") { [weak self] in self?.handle($0) }
        web.decideNavigation = { [weak self] url, _ in url.scheme == "about" && self?.web.loaded == false }
        web.load(html: Self.html, baseURL: nil)
        // Observed only once the page can take rows: an update before then reads no model state, so it
        // would track nothing and never run again.
        Task { [weak self] in
            try? await self?.web.waitForLoad()
            guard let self else { return }
            loaded = true
            shownStructure = ""
            observe { [weak self] in self?.update() }
        }
    }

    func focus() { web.focus() }

    private func entries() -> [Entry] {
        var entries: [Entry] = []
        let hidden = browser.hiddenSidebarItems
        for option in BrowserModel.SidebarOption.rows where !hidden.contains(option) {
            guard let item = option.item else { continue }
            entries.append(.row(.init(item: item), browser.name(of: item), Self.icon(item), smart: false))
        }
        if model.importing > 0 { entries.append(.importing) }
        let collapsed = model.collapsedSidebarSections
        if browser.showsFavorites, !browser.favoriteItems.isEmpty {
            entries.append(.header(.favorites, "Favorites"))
            if !collapsed.contains(.favorites) {
                for item in browser.favoriteItems {
                    entries.append(.row(.init(item: item, inFavorites: true), browser.name(of: item), Self.icon(item),
                                        smart: browser.search(of: item) != nil))
                }
            }
        }
        if browser.showsDossiers {
            entries.append(.header(.dossiers, "Dossiers"))
            if !collapsed.contains(.dossiers) {
                for dossier in browser.dossiers {
                    let item = BrowserModel.SidebarItem.dossier(dossier.id)
                    entries.append(.row(.init(item: item), browser.name(of: dossier), Self.icon(item), smart: browser.search(of: item) != nil))
                }
            }
        }
        return entries
    }

    /// A row's icon, a Segoe Fluent Icons glyph. A Smart Dossier's is the folder, drawn with a gear by the page.
    static func icon(_ item: BrowserModel.SidebarItem) -> String {
        switch item {
        case .today: "\u{E787}"
        case .recentlyStudied: "\u{E81C}"
        case .bookmarks: "\u{E8A4}"
        case .reminders: "\u{E121}"
        case .collection: "\u{E8A9}"
        case .tiers: "\u{EA37}"
        case .dossier: "\u{E8B7}"
        case .document: "\u{E8A5}"
        case .search: "\u{E721}"
        case .info(let field, _):
            switch field {
            case .author: "\u{E77B}"
            case .subject: "\u{E82D}"
            case .classification: "\u{E8EC}"
            case .website: "\u{E774}"
            case .type: "\u{E713}"
            }
        }
    }

    private func update() {
        guard loaded else { return }
        let entries = entries()
        let naming = browser.namingDossier.flatMap { $0.inSidebar ? $0.id : nil }
        var renaming = -1
        var json: [[String: Any]] = []
        rows = []
        for (index, entry) in entries.enumerated() {
            switch entry {
            case .row(let row, let name, let icon, let smart):
                json.append(["t": "row", "n": name, "i": icon, "smart": smart])
                rows.append(row)
                if naming != nil, !row.inFavorites, row.item == .dossier(naming!) { renaming = index }
            case .header(let option, let title):
                json.append(["t": "header", "o": option.rawValue, "n": title,
                             "collapsed": model.collapsedSidebarSections.contains(option), "add": option == .dossiers])
                rows.append(nil)
            case .importing:
                json.append(["t": "busy", "n": "Importing…"])
                rows.append(nil)
            }
        }
        let selected = rows.firstIndex { $0 != nil && $0 == browser.selectedRow } ?? -1
        let structure = String(decoding: (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
            + "|\(renaming)"
        if structure != shownStructure {
            shownStructure = structure
            shownSelection = selected
            let list = String(decoding: (try? JSONSerialization.data(withJSONObject: json)) ?? Data(), as: UTF8.self)
            web.run("setSidebar(\(list), \(renaming), \(selected));")
        } else if selected != shownSelection {
            shownSelection = selected
            web.run("choose(\(selected));")
        }
    }

    private func handle(_ body: String) {
        guard let data = body.data(using: .utf8), let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let action = message["a"] as? String
        else { return }
        let index = (message["i"] as? Int) ?? -1
        let x = (message["x"] as? Double) ?? 0, y = (message["y"] as? Double) ?? 0
        switch action {
        case "select":
            guard rows.indices.contains(index), let row = rows[index] else {
                // The sidebar always has a row chosen: it can't be left without one.
                shownSelection = -2
                update()
                return
            }
            if browser.selectedRow != row { browser.selectedRow = row }
            page.focus()
        case "toggle":
            guard rows.indices.contains(index), shownStructure.isEmpty == false,
                let option = (message["o"] as? String).flatMap(BrowserModel.SidebarOption.init(rawValue:))
            else { return }
            if model.collapsedSidebarSections.contains(option) {
                model.collapsedSidebarSections.remove(option)
            } else {
                model.collapsedSidebarSections.insert(option)
            }
        case "add":
            browser.newDossier(inSidebar: true)
        case "menu":
            showMenu(index, x, y)
        case "rename":
            guard let naming = browser.namingDossier, naming.inSidebar else { return }
            browser.rename(naming.id, to: (message["name"] as? String) ?? "")
            browser.namingDossier = nil
            if (message["leave"] as? Bool) == true { page.focus() }
        case "cancel":
            browser.namingDossier = nil
            page.focus()
        default:
            break
        }
    }

    private func showMenu(_ index: Int, _ x: Double, _ y: Double) {
        guard rows.indices.contains(index), let row = rows[index] else {
            if browser.showsDossiers {
                ContextMenu.show(Menu.build { $0.item("New Dossier", "ctx-new-dossier-sidebar") }, at: widget, x, y)
            }
            return
        }
        let item = row.item
        let menu = item.document.map { ContextMenu.forDocuments([$0]) } ?? ContextMenu.forList(item, inSidebar: true)
        if let menu { ContextMenu.show(menu, at: widget, x, y) }
    }

    private static let html = """
        <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <style>
        :root { color-scheme: light dark; --accent: var(--pl-accent, #0078d4); --accent-fg: var(--pl-accent-fg, #fff);
          --bg: color-mix(in srgb, CanvasText 4%, Canvas); --dim: color-mix(in srgb, CanvasText 60%, transparent); }
        html, body { margin: 0; height: 100%; background: var(--bg); color: CanvasText; overflow: hidden;
          font: 14px "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif; user-select: none; cursor: default; }
        #list { box-sizing: border-box; height: 100%; overflow-y: auto; padding: 6px; outline: none; }
        .row, .head, .busy { display: flex; align-items: center; gap: 8px; height: 32px; padding: 0 10px; border-radius: 6px; box-sizing: border-box; }
        .row:hover { background: color-mix(in srgb, CanvasText 8%, transparent); }
        .row.selected { background: var(--accent); color: var(--accent-fg); }
        .icon { font-family: "Segoe Fluent Icons", "Segoe MDL2 Assets"; font-size: 16px; width: 18px; text-align: center; flex: none; position: relative; }
        .icon.smart::after { content: "\\E713"; position: absolute; right: -4px; bottom: -3px; font-size: 9px;
          background: var(--bg); color: CanvasText; border-radius: 50%; }
        .row.selected .icon.smart::after { background: var(--accent); color: var(--accent-fg); }
        .name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .head { margin-top: 12px; font-weight: 600; font-size: 12px; color: var(--dim); }
        .head .name { flex: 1; }
        .head .chev { font-family: "Segoe Fluent Icons", "Segoe MDL2 Assets"; font-size: 10px; }
        .head button { all: unset; font-family: "Segoe Fluent Icons", "Segoe MDL2 Assets"; font-size: 12px; width: 22px; height: 22px;
          text-align: center; line-height: 22px; border-radius: 50%; }
        .head button:hover { background: color-mix(in srgb, CanvasText 12%, transparent); }
        .busy { color: var(--dim); }
        .spinner { width: 14px; height: 14px; border: 2px solid var(--dim); border-top-color: transparent; border-radius: 50%; animation: spin 1s linear infinite; }
        @keyframes spin { to { transform: rotate(360deg); } }
        input { flex: 1; min-width: 0; font: inherit; color: CanvasText; background: Canvas; border: 1px solid var(--accent);
          border-radius: 4px; padding: 2px 4px; outline: none; user-select: text; }
        </style>
        <div id="list" tabindex="0"></div>
        <script>
        const post = (m) => window.webkit.messageHandlers.sidebar.postMessage(JSON.stringify(m));
        const list = document.getElementById("list");
        let entries = [], selected = -1, editing = false;
        function choose(index) {
          selected = index;
          list.querySelectorAll(".row").forEach((r) => r.classList.toggle("selected", Number(r.dataset.i) === index));
        }
        function finish(input, leave, keep) {
          if (!editing) return;
          editing = false;
          if (keep) post({ a: "rename", name: input.value, leave }); else post({ a: "cancel" });
        }
        function setSidebar(items, renaming, index) {
          entries = items; selected = index; editing = false;
          list.textContent = "";
          items.forEach((e, i) => {
            const div = document.createElement("div");
            div.dataset.i = i;
            if (e.t === "row") {
              div.className = "row" + (i === index ? " selected" : "");
              const icon = document.createElement("span");
              icon.className = "icon" + (e.smart ? " smart" : ""); icon.textContent = e.i;
              icon.setAttribute("aria-hidden", "true");
              div.append(icon);
              if (i === renaming) {
                const input = document.createElement("input");
                input.value = e.n; editing = true;
                input.addEventListener("keydown", (k) => {
                  k.stopPropagation();
                  if (k.key === "Enter") { k.preventDefault(); finish(input, true, true); }
                  if (k.key === "Escape") { k.preventDefault(); finish(input, true, false); }
                });
                input.addEventListener("blur", () => finish(input, false, true));
                input.addEventListener("mousedown", (k) => k.stopPropagation());
                div.append(input);
                setTimeout(() => { input.focus(); input.select(); }, 0);
              } else {
                const name = document.createElement("span");
                name.className = "name"; name.textContent = e.n; name.title = e.n;
                div.append(name);
              }
              div.addEventListener("mousedown", (k) => { if (k.button === 0 && i !== renaming) post({ a: "select", i }); });
            } else if (e.t === "header") {
              div.className = "head";
              // A heading collapses its section, so a screen reader hears a button that says whether it is open.
              const toggle = document.createElement("span");
              toggle.className = "name"; toggle.textContent = e.n;
              toggle.setAttribute("role", "button"); toggle.setAttribute("aria-expanded", String(!e.collapsed));
              div.append(toggle);
              if (e.add) {
                const add = document.createElement("button");
                add.textContent = "\\uE710"; add.title = "New Dossier"; add.setAttribute("aria-label", "New Dossier");
                add.addEventListener("mousedown", (k) => k.stopPropagation());
                add.addEventListener("click", (k) => { k.stopPropagation(); post({ a: "add" }); });
                div.append(add);
              }
              const chev = document.createElement("span");
              chev.className = "chev"; chev.textContent = e.collapsed ? "\\uE76C" : "\\uE70D";
              chev.setAttribute("aria-hidden", "true");
              div.append(chev);
              div.addEventListener("mousedown", (k) => { if (k.button === 0) post({ a: "toggle", i, o: e.o }); });
            } else {
              div.className = "busy";
              div.innerHTML = '<span class="spinner"></span>';
              const name = document.createElement("span");
              name.textContent = e.n; div.append(name);
            }
            list.append(div);
          });
        }
        list.addEventListener("contextmenu", (k) => {
          k.preventDefault();
          const row = k.target.closest("[data-i]");
          post({ a: "menu", i: row ? Number(row.dataset.i) : -1, x: k.clientX, y: k.clientY });
        });
        list.addEventListener("keydown", (k) => {
          if (editing || (k.key !== "ArrowDown" && k.key !== "ArrowUp")) return;
          k.preventDefault();
          const step = k.key === "ArrowDown" ? 1 : -1;
          for (let i = selected + step; i >= 0 && i < entries.length; i += step) {
            if (entries[i].t === "row") { post({ a: "select", i }); break; }
          }
        });
        </script>
        """
}
