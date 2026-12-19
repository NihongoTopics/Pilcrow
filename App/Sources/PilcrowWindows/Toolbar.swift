import Foundation
import Observation

@MainActor
final class ToolbarPane: Pane {
    enum Kind { case button, toggle, menuButton(MenuModel), label, search, spacer, timer }
    struct Item {
        var kind: Kind
        var id: String
        var title = ""
        var icon: String? = nil
        var tooltip = ""
        var enabled = true
        var on = false
        var action: String? = nil
        /// What a screen reader says when the title is a symbol (∞, x²); otherwise the title, or the tooltip
        /// of a button with only an icon. The tooltip is its accessible description.
        var name: String? = nil
    }

    private let web = WebView()
    private var ready = false
    private var revision = 0
    private var anchors: [String: (x: Double, y: Double)] = [:]
    var items: [Item] = [] {
        didSet {
            revision += 1
            track(revision)
            if items.contains(where: { if case .search = $0.kind { return true }; return false }) { window?.registerSearch(self) }
            window?.refreshTypeToSearch()
        }
    }
    var onClick: ((String) -> Void)?
    var onSearch: ((String) -> Void)?
    var searchText = "" {
        didSet {
            if oldValue != searchText, ready { web.run("toolbar.search(\(Self.json(searchText)))") }
        }
    }

    init(height: Int = 46) {
        super.init()
        minimumSize = (0, height)
        web.widget.attach(to: self)
        web.addMessageHandler("toolbar") { [weak self] in self?.receive($0) }
        web.decideNavigation = { _, _ in false }
        web.load(html: Self.html, baseURL: nil)
    }

    override func layout() {
        if items.contains(where: { if case .search = $0.kind { return true }; return false }) { window?.registerSearch(self) }
        let size = clientSize
        place(web.widget, width: size.width, height: size.height)
        super.layout()
    }

    override func focus() { web.focus() }

    func focusSearch() {
        guard items.contains(where: { if case .search = $0.kind { return $0.enabled }; return false }) else { return }
        web.focus()
        web.run("toolbar.focusSearch()")
    }

    func anchor(of id: String) -> (x: Double, y: Double)? { anchors[id] }

    var isSearchEnabled: Bool {
        items.contains { if case .search = $0.kind { return $0.enabled }; return false }
    }

    func appendSearch(_ text: String) {
        guard isSearchEnabled else { return }
        searchText += text
        onSearch?(searchText)
        web.focus()
        web.run("toolbar.appendSearch(\(Self.json(searchText)))")
    }

    private func track(_ generation: Int) {
        withObservationTracking {
            publish()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.revision == generation else { return }
                self.track(generation)
            }
        }
    }

    /// Waits for the page's "ready", which restarts tracking: action states are read only then, never while
    /// a window is still being built (BrowserWindow.shared would re-enter its own initializer).
    private func publish() {
        guard ready else { return }
        let actions = Actions.shared
        let state: [[String: Any]] = items.map { item in
            let kind: String
            switch item.kind {
            case .button: kind = "button"
            case .toggle: kind = "toggle"
            case .menuButton: kind = "menu"
            case .label: kind = "label"
            case .search: kind = "search"
            case .spacer: kind = "spacer"
            case .timer: kind = "timer"
            }
            let enabled = item.enabled && (item.action.map { actions.isEnabled(Actions.split($0).name) } ?? true)
            return ["id": item.id, "kind": kind, "title": item.title, "icon": item.icon.flatMap { Self.icons[$0] } ?? "",
                    "tooltip": item.tooltip, "enabled": enabled, "on": item.on,
                    "name": item.name ?? (item.title.isEmpty ? item.tooltip : item.title)]
        }
        web.run("toolbar.update(\(Self.json(state)), \(Self.json(searchText)))")
    }

    private func receive(_ text: String) {
        guard let data = text.data(using: .utf8),
              let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = message["kind"] as? String else { return }
        switch kind {
        case "ready": ready = true; track(revision)
        case "anchors":
            guard let positions = message["items"] as? [String: [String: Double]] else { return }
            anchors = positions.compactMapValues { value in
                guard let x = value["x"], let y = value["y"] else { return nil }
                return (x, y)
            }
        case "search":
            guard let value = message["value"] as? String else { return }
            searchText = value
            onSearch?(value)
        case "click":
            guard let id = message["id"] as? String, let item = items.first(where: { $0.id == id }), item.enabled else { return }
            if let x = message["x"] as? Double, let y = message["y"] as? Double { anchors[id] = (x, y) }
            if case .menuButton(let model) = item.kind, let point = anchors[id] {
                PlatformActions.popup(model, at: self, point.x, point.y)
            } else if let action = item.action {
                Task { @MainActor [weak self] in
                    Actions.shared.activate(target: action)
                    self?.window?.content?.focus()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.onClick?(id)
                    self?.window?.content?.focus()
                }
            }
        default: break
        }
    }

    private static func json(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]), as: UTF8.self)
    }

    private static let icons = [
        "OpenFile": "\u{E8E5}", "Link": "\u{E71B}", "Back": "\u{E72B}", "Forward": "\u{E72A}",
        "Info": "\u{E946}", "More": "\u{E712}", "OpenPane": "\u{E8A0}", "Page": "\u{E7C3}",
        "Up": "\u{E74A}", "Down": "\u{E74B}", "Cut": "\u{E8C6}", "Bold": "\u{E8DD}",
        "Italic": "\u{E8DB}", "Underline": "\u{E8DC}", "Add": "\u{E710}", "SolidStar": "\u{E735}",
        "Bookmarks": "\u{E8A4}", "Home": "\u{E80F}"
    ]

    private static let html = #"""
    <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
    :root { color-scheme: light dark; --pl-accent: #0078d4; font: 14px "Segoe UI", sans-serif; }
    * { box-sizing: border-box; }
    html, body { height: 100%; margin: 0; overflow: hidden; color: CanvasText; background: Canvas; }
    #bar { display: flex; align-items: center; gap: 4px; height: 100%; padding: 5px 8px; overflow-x: auto; overflow-y: hidden; }
    #bar > * { flex-shrink: 0; }
    button { display: inline-flex; gap: 6px; align-items: center; justify-content: center; min-width: 32px; height: 32px;
      padding: 4px 9px; border: 1px solid transparent; border-radius: 5px; background: transparent; color: inherit; font: inherit; }
    button:hover:enabled { background: color-mix(in srgb, CanvasText 9%, transparent); }
    button:active:enabled { background: color-mix(in srgb, CanvasText 15%, transparent); }
    button[aria-pressed=true] { background: color-mix(in srgb, var(--pl-accent) 20%, Canvas); border-color: color-mix(in srgb, var(--pl-accent) 55%, transparent); }
    button:disabled, input:disabled { opacity: .4; }
    button:focus-visible, input:focus-visible { outline: 2px solid var(--pl-accent); outline-offset: -2px; }
    .icon { font: 16px "Segoe Fluent Icons", "Segoe MDL2 Assets"; }
    .label { font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; flex-shrink: 1 !important; min-width: 25px; }
    .timer { font-variant-numeric: tabular-nums; min-width: 42px; text-align: right; }
    .spacer { flex: 1 1 0 !important; }
    input { width: 220px; min-width: 100px; height: 30px; border: 1px solid color-mix(in srgb, CanvasText 25%, transparent);
      border-bottom: 2px solid color-mix(in srgb, CanvasText 50%, transparent); border-radius: 5px; padding: 4px 9px; color: inherit; background: Field; font: inherit; }
    input:focus { border-bottom-color: var(--pl-accent); }
    @media (forced-colors: active) { button { border-color: ButtonBorder; } button[aria-pressed=true] { border: 2px solid Highlight; } }
    </style></head><body><div id="bar" role="toolbar" aria-label="Window commands"></div><script>
    (() => {
      const bar = document.getElementById('bar'), nodes = new Map();
      const post = message => window.webkit.messageHandlers.toolbar.postMessage(message);
      let reporting = false;
      function anchors() {
        if (reporting) return;
        reporting = true;
        requestAnimationFrame(() => {
          reporting = false;
          const items = {};
          for (const [id, node] of nodes) { const r = node.getBoundingClientRect(); items[id] = {x:r.left, y:r.bottom}; }
          post({kind:'anchors', items});
        });
      }
      function search() { return bar.querySelector('input'); }
      window.toolbar = {
        update(items, value) {
          const keep = new Set();
          for (let index = 0; index < items.length; index++) {
            const item = items[index]; keep.add(item.id);
            let node = nodes.get(item.id);
            if (node && node.dataset.kind !== item.kind) { node.remove(); nodes.delete(item.id); node = null; }
            if (!node) {
              const tag = item.kind === 'search' ? 'input' : ['button','toggle','menu'].includes(item.kind) ? 'button' : 'span';
              node = document.createElement(tag); node.dataset.id = item.id; node.dataset.kind = item.kind;
              if (tag === 'button') {
                node.type = 'button';
                const icon = document.createElement('span'); icon.className = 'icon'; icon.setAttribute('aria-hidden', 'true');
                const title = document.createElement('span'); title.className = 'text'; node.append(icon, title);
                node.addEventListener('click', () => { const r = node.getBoundingClientRect(); post({kind:'click', id:item.id, x:r.left, y:r.bottom}); });
              } else if (tag === 'input') {
                node.type = 'search'; node.autocomplete = 'off'; node.spellcheck = false;
                node.addEventListener('input', () => post({kind:'search', value:node.value}));
                node.addEventListener('keydown', event => { if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); node.value = ''; post({kind:'search', value:''}); } });
              }
              nodes.set(item.id, node);
            }
            // Do not move an unchanged node: moving a focused search input loses its caret in Chromium.
            if (bar.children[index] !== node) bar.insertBefore(node, bar.children[index] || null);
            node.className = item.kind;
            node.title = item.tooltip || item.title;
            if (node.tagName === 'BUTTON') {
              node.disabled = !item.enabled;
              node.querySelector('.icon').textContent = item.icon;
              node.querySelector('.icon').hidden = !item.icon;
              node.querySelector('.text').textContent = item.title;
              node.setAttribute('aria-label', item.name || item.id);
              if (item.tooltip && item.tooltip !== item.name) node.setAttribute('aria-description', item.tooltip); else node.removeAttribute('aria-description');
              if (item.kind === 'toggle') node.setAttribute('aria-pressed', String(item.on)); else node.removeAttribute('aria-pressed');
              if (item.kind === 'menu') { node.setAttribute('aria-haspopup','menu'); } else { node.removeAttribute('aria-haspopup'); }
            } else if (node.tagName === 'INPUT') {
              node.disabled = !item.enabled; node.placeholder = item.title || 'Search'; node.setAttribute('aria-label', item.title || 'Search');
              // While it is typed in, the field is ahead of the value echoed back, which would drop keys.
              if (node.value !== value && document.activeElement !== node) node.value = value;
            } else { node.textContent = item.title; }
          }
          for (const [id, node] of nodes) if (!keep.has(id)) { node.remove(); nodes.delete(id); }
          anchors();
        },
        search(value) { const input = search(); if (input && input.value !== value && document.activeElement !== input) input.value = value; },
        focusSearch() { const input = search(); if (input && !input.disabled) { input.focus(); input.select(); } },
        appendSearch(value) { const input = search(); if (input && !input.disabled) { input.value = value; input.focus(); input.setSelectionRange(value.length, value.length); } }
      };
      new ResizeObserver(anchors).observe(bar);
      bar.addEventListener('scroll', anchors);
      post({kind:'ready'});
    })();
    </script></body></html>
    """#
}
