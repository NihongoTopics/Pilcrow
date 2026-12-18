import Foundation

/// The HTML of a form window (FormDialog, SettingsDialog): groups of rows drawn from data, with the
/// footer's buttons. Swift sends what changes (`form.patch`, `form.group`, `form.enable`); the page
/// posts what the person does to the "form" message handler: change, click, confirm, cancel, ready.
enum FormPage {
    static func html(_ state: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: state, options: [.fragmentsAllowed])) ?? Data("{}".utf8)
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
        return """
            <!DOCTYPE html><html><head><meta charset="utf-8"><style>\(css)</style></head>
            <body><div id="top"></div><div id="tabs"></div><main id="main"></main><footer id="footer"></footer>
            <script>\(script)
            form.init(\(json));</script></body></html>
            """
    }

    private static let css = """
        :root { color-scheme: light dark; --accent: var(--pl-accent, #0067c0); --accent-fg: var(--pl-accent-fg, #ffffff);
          --bg: #f3f3f3; --card: #ffffff; --fg: #1b1b1b; --dim: rgba(0,0,0,.6); --line: rgba(0,0,0,.09);
          --field: rgba(0,0,0,.045); --field-line: rgba(0,0,0,.16); --button: #fbfbfb; --button-hover: #f3f3f3;
          --error: #c42b1c; }
        @media (prefers-color-scheme: dark) { :root { --bg: #202020; --card: #2b2b2b; --fg: #ffffff;
          --dim: rgba(255,255,255,.64); --line: rgba(255,255,255,.08); --field: rgba(255,255,255,.06);
          --field-line: rgba(255,255,255,.2); --button: #323232; --button-hover: #3a3a3a; --error: #ff99a4; } }
        * { box-sizing: border-box; }
        [hidden] { display: none !important; }
        html, body { margin: 0; height: 100%; }
        body { display: flex; flex-direction: column; background: var(--bg); color: var(--fg);
          font: 14px/1.4 "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif; user-select: none; cursor: default; }
        #top { padding: 0 20px; } #top:not(:empty) { padding: 18px 20px 0; }
        #top h1 { margin: 0 0 4px; font-size: 18px; font-weight: 600; }
        #top p { margin: 0; color: var(--dim); }
        #tabs { display: flex; gap: 4px; padding: 14px 20px 0; } #tabs:empty { display: none; }
        .tab { border: 0; background: none; color: var(--dim); font: inherit; padding: 6px 14px; border-radius: 6px; }
        .tab:hover { background: var(--field); }
        .tab.on { background: var(--field); color: var(--fg); font-weight: 600; box-shadow: inset 0 -2px 0 var(--accent); }
        main { flex: 1; overflow-y: auto; padding: 14px 20px 20px; }
        .group { margin-bottom: 18px; }
        .ghead { display: flex; align-items: center; justify-content: space-between; min-height: 30px; }
        .gtitle { font-weight: 600; font-size: 14px; padding: 4px 2px; }
        .gdesc { color: var(--dim); font-size: 13px; padding: 0 2px 8px; }
        .card { background: var(--card); border: 1px solid var(--line); border-radius: 8px; overflow: hidden; }
        .row { display: flex; align-items: center; gap: 12px; min-height: 48px; padding: 8px 14px; }
        .row + .row { border-top: 1px solid var(--line); }
        .row.clickable { cursor: pointer; }
        .titles { flex: 1; min-width: 0; }
        .t { overflow-wrap: anywhere; } .sub { color: var(--dim); font-size: 12px; overflow-wrap: anywhere; }
        .k-text, .k-multiline { flex-direction: column; align-items: stretch; gap: 2px; padding-top: 6px; }
        .k-multiline { padding: 8px 10px; }
        label.field { color: var(--dim); font-size: 12px; }
        input[type=text], input[type=number], input[type=date], textarea, select {
          font: inherit; color: var(--fg); background: var(--field); border: 1px solid transparent;
          border-bottom: 1px solid var(--field-line); border-radius: 4px; padding: 5px 8px; user-select: text; cursor: text; }
        textarea { width: 100%; resize: vertical; min-height: 90px; }
        input:focus, textarea:focus, select:focus { outline: none; border-bottom: 2px solid var(--accent); padding-bottom: 4px; }
        input:disabled { opacity: .5; }
        .k-text input { width: 100%; background: none; padding-left: 0; padding-right: 0; border-radius: 0; }
        .row.error input { border-bottom: 2px solid var(--error); padding-bottom: 4px; color: var(--error); }
        .row.error label.field { color: var(--error); }
        input[type=number] { width: 96px; text-align: right; font-variant-numeric: tabular-nums; }
        input[type=date] { width: 150px; } select { cursor: default; max-width: 60%; }
        .unit { color: var(--dim); }
        input[type=checkbox] { appearance: none; width: 18px; height: 18px; margin: 0; border: 1px solid var(--field-line);
          border-radius: 4px; background: var(--field); flex: none; display: grid; place-content: center; }
        input[type=checkbox]:checked { background: var(--accent); border-color: var(--accent); }
        input[type=checkbox]:checked::after { content: ""; width: 5px; height: 9px; border: solid var(--accent-fg);
          border-width: 0 2px 2px 0; transform: translateY(-1px) rotate(45deg); }
        input[type=checkbox]:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
        input[type=checkbox].switch { width: 40px; height: 20px; border-radius: 10px; display: block; position: relative; }
        input[type=checkbox].switch::after { content: ""; position: absolute; top: 3px; left: 3px; width: 12px; height: 12px;
          border: 0; border-radius: 50%; background: var(--dim); transform: none; }
        input[type=checkbox].switch:checked::after { left: 23px; background: var(--accent-fg); }
        .values { display: flex; gap: 12px; font-variant-numeric: tabular-nums; }
        .values span { text-align: right; min-width: 70px; } .values span:nth-child(2) { min-width: 90px; }
        .values.one span { min-width: 0; } .dim { color: var(--dim); }
        .k-label .text { flex: 1; overflow-wrap: anywhere; user-select: text; }
        .row.property { flex-wrap: wrap; } .property .titles { display: flex; flex-direction: column-reverse; }
        .property .sub { color: var(--fg); font-size: 14px; user-select: text; cursor: text; }
        .property .t { color: var(--dim); font-size: 12px; }
        .actions { display: flex; gap: 6px; flex: none; }
        .btn { font: inherit; color: var(--fg); background: var(--button); border: 1px solid var(--line);
          border-bottom-color: var(--field-line); border-radius: 4px; padding: 5px 16px; min-width: 76px; }
        .btn:hover { background: var(--button-hover); } .btn:disabled { opacity: .45; }
        .btn:focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }
        .btn.flat { background: none; border-color: transparent; min-width: 0; padding: 4px 10px; color: var(--accent); }
        .btn.flat:hover { background: var(--field); }
        .btn.suggested { background: var(--accent); color: var(--accent-fg); border-color: var(--accent); }
        .btn.suggested:hover { filter: brightness(1.08); } .btn.suggested:disabled { opacity: .4; }
        footer { display: flex; gap: 8px; justify-content: flex-end; padding: 12px 20px; background: rgba(128,128,128,.08);
          border-top: 1px solid var(--line); } footer:empty { display: none; }
        """

    private static let script = """
        const form = (() => {
          const post = (m) => window.webkit.messageHandlers.form.postMessage(JSON.stringify(m));
          const h = (tag, cls, text) => {
            const e = document.createElement(tag);
            if (cls) e.className = cls;
            if (text != null) e.textContent = text;
            return e;
          };
          const rows = new Map(), groups = new Map();
          let confirmButton = null;

          const copy = (text) => {
            const t = h('textarea');
            t.value = text; t.style.cssText = 'position:fixed;opacity:0';
            document.body.append(t); t.select(); document.execCommand('copy'); t.remove();
          };
          const button = (a, cls) => {
            const b = h('button', cls || 'btn', a.title);
            b.type = 'button';
            if (a.enabled === false) b.disabled = true;
            b.onclick = () => { if (a.copy != null) copy(a.copy); else post({type: 'click', id: a.id}); };
            return b;
          };
          const titles = (d) => {
            const b = h('div', 'titles');
            if (d.title) b.append(h('div', 't', d.title));
            if (d.subtitle) b.append(h('div', 'sub', d.subtitle));
            return b;
          };
          const checkbox = (on, cls) => {
            const c = h('input', cls);
            c.type = 'checkbox'; c.checked = !!on;
            return c;
          };

          function renderRow(d) {
            const row = h('div', 'row k-' + d.kind);
            row.dataset.id = d.id;
            if (d.error) row.classList.add('error');
            let sync = null;
            switch (d.kind) {
            case 'text': case 'multiline': {
              const input = h(d.kind === 'text' ? 'input' : 'textarea');
              if (d.kind === 'text') input.type = 'text';
              input.id = 'i-' + d.id;
              input.value = d.value ?? '';
              input.spellcheck = false;
              if (d.placeholder) input.placeholder = d.placeholder;
              if (d.autofocus) input.dataset.autofocus = d.select ? 'select' : 'focus';
              // The row's data follows the field, so a later patch (an error mark) doesn't put back the old text.
              input.oninput = () => { d.value = input.value; post({type: 'change', id: d.id, value: input.value}); };
              if (d.title) { const l = h('label', 'field', d.title); l.htmlFor = input.id; row.append(l); }
              row.append(input);
              sync = (d) => {
                if (input.value !== (d.value ?? '')) input.value = d.value ?? '';
                row.classList.toggle('error', !!d.error);
              };
              break;
            }
            case 'date': {
              const input = h('input');
              input.type = 'date'; input.value = d.value; if (d.min) input.min = d.min;
              input.onchange = () => {
                let v = input.value;
                if (!v) { input.value = d.value; return; }
                if (d.min && v < d.min) { v = d.min; input.value = v; }
                d.value = v;
                post({type: 'change', id: d.id, value: v});
              };
              row.append(titles(d), input);
              sync = (d) => { input.value = d.value; if (d.min) input.min = d.min; else input.removeAttribute('min'); };
              break;
            }
            case 'check': {
              const box = checkbox(d.value, d.switch ? 'switch' : '');
              box.onchange = () => { d.value = box.checked; post({type: 'change', id: d.id, value: box.checked}); };
              if (d.switch) row.append(titles(d), box); else row.append(box, titles(d));
              row.classList.add('clickable');
              row.onclick = (e) => { if (e.target !== box) box.click(); };
              sync = (d) => { box.checked = !!d.value; };
              break;
            }
            case 'number': {
              const input = h('input');
              input.type = 'number'; input.min = d.min; input.max = d.max; input.step = d.step;
              const show = (v) => { input.value = Number(v).toFixed(d.digits || 0); };
              show(d.value);
              const commit = (v) => { d.value = v; post({type: 'change', id: d.id, value: v}); };
              input.oninput = () => {
                const v = parseFloat(input.value);
                if (isFinite(v) && v >= d.min && v <= d.max) commit(v);
              };
              input.onblur = () => {
                let v = parseFloat(input.value);
                if (!isFinite(v)) v = d.value;
                v = Math.min(d.max, Math.max(d.min, v));
                show(v);
                if (v !== d.value) commit(v);
              };
              const text = titles(d);
              if (d.toggle != null) {
                const box = checkbox(d.toggle);
                input.disabled = !d.toggle;
                box.onchange = () => { input.disabled = !box.checked; post({type: 'change', id: d.id + '.on', value: box.checked}); };
                text.style.cursor = 'pointer';
                text.onclick = () => box.click();
                row.append(box);
              }
              row.append(text, input);
              if (d.unit) row.append(h('span', 'unit', d.unit));
              sync = (d) => { if (parseFloat(input.value) !== d.value) show(d.value); };
              break;
            }
            case 'choice': {
              const select = h('select');
              d.options.forEach((o, i) => { const opt = h('option', null, o); opt.value = i; select.append(opt); });
              select.value = d.selected;
              select.onchange = () => {
                d.selected = parseInt(select.value, 10);
                post({type: 'change', id: d.id, value: d.selected});
              };
              row.append(titles(d), select);
              sync = (d) => { select.value = d.selected; };
              break;
            }
            case 'button':
              row.append(titles(d), button({id: d.id, title: d.label, enabled: d.enabled}));
              break;
            case 'label': {
              if (d.text != null) {
                if (d.title) row.append(titles(d));
                row.append(h('div', 'text' + (d.dim ? ' dim' : ''), d.text));
              } else {
                row.append(titles(d));
                if (d.values) {
                  const v = h('div', 'values' + (d.values.length === 1 ? ' one' : '') + (d.dim ? ' dim' : ''));
                  d.values.forEach((s) => v.append(h('span', null, s)));
                  row.append(v);
                }
              }
              break;
            }
            case 'file': {
              if (d.property) row.classList.add('property');
              row.append(titles(d));
              const actions = h('div', 'actions');
              for (const a of d.actions || []) actions.append(button(a));
              row.append(actions);
              break;
            }
            }
            return {d, el: row, sync};
          }

          function renderGroup(g) {
            for (const old of groups.get(g.id)?.g.rows || []) rows.delete(old.id);
            const sec = h('section', 'group');
            sec.dataset.id = g.id; sec.hidden = !!g.hidden;
            if (g.title || g.button) {
              const head = h('div', 'ghead');
              head.append(h('div', 'gtitle', g.title || ''));
              if (g.button) head.append(button(g.button, 'btn flat'));
              sec.append(head);
            }
            if (g.description) sec.append(h('div', 'gdesc', g.description));
            if (g.rows.length) {
              const card = h('div', 'card');
              for (const d of g.rows) { const e = renderRow(d); rows.set(d.id, e); card.append(e.el); }
              sec.append(card);
            }
            const old = groups.get(g.id);
            if (old) old.el.replaceWith(sec);
            groups.set(g.id, {g, el: sec});
            return sec;
          }

          const cancel = () => post({type: 'cancel'});
          const confirm = () => {
            if (!confirmButton || confirmButton.disabled) return;
            if (document.activeElement) document.activeElement.blur();
            post({type: 'confirm'});
          };

          return {
            init(s) {
              if (s.heading || s.message) {
                const top = document.getElementById('top');
                if (s.heading) top.append(h('h1', null, s.heading));
                if (s.message) top.append(h('p', null, s.message));
              }
              const main = document.getElementById('main'), tabs = document.getElementById('tabs');
              const pages = s.pages.map((p) => {
                const page = h('div', 'page');
                for (const g of p.groups) page.append(renderGroup(g));
                main.append(page);
                return {id: p.id, el: page};
              });
              const buttons = [];
              const show = (i) => {
                pages.forEach((p, j) => { p.el.hidden = i !== j; buttons[j]?.classList.toggle('on', i === j); });
                main.scrollTop = 0;
              };
              if (s.pages.length > 1) {
                s.pages.forEach((p, i) => {
                  const b = h('button', 'tab', p.title);
                  b.type = 'button'; b.onclick = () => show(i);
                  buttons.push(b); tabs.append(b);
                });
              }
              show(0);
              const footer = document.getElementById('footer');
              if (s.confirm) {
                confirmButton = h('button', 'btn suggested', s.confirm);
                confirmButton.type = 'button'; confirmButton.onclick = confirm;
                footer.append(confirmButton);
              }
              if (s.cancel) {
                const b = h('button', 'btn', s.cancel);
                b.type = 'button'; b.onclick = cancel;
                footer.append(b);
              }
              document.addEventListener('keydown', (e) => {
                if (e.key === 'Escape') { e.preventDefault(); cancel(); return; }
                if (e.key !== 'Enter' || e.isComposing) return;
                const t = e.target;
                if (t.tagName === 'BUTTON') return;
                if (t.tagName === 'TEXTAREA' && !e.ctrlKey) return;
                if (confirmButton) { e.preventDefault(); confirm(); }
              });
              const first = document.querySelector('[data-autofocus]') || document.querySelector('main input[type=text], main textarea');
              if (first) { first.focus(); if (first.dataset.autofocus === 'select') first.select(); }
              post({type: 'ready'});
            },
            patch(id, fields) {
              const e = rows.get(id);
              if (!e) return;
              Object.assign(e.d, fields);
              if (e.sync) { e.sync(e.d); return; }
              const n = renderRow(e.d);
              e.el.replaceWith(n.el);
              rows.set(id, n);
            },
            group(g) { renderGroup(g); },
            enable(on) { if (confirmButton) confirmButton.disabled = !on; },
          };
        })();
        """
}
