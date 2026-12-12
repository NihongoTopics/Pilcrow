import AnkiCore
import CGtk
import Foundation
import Observation

/// Which of Pilcrow's windows has the keyboard: the menu bar's commands act on its model, as the Mac
/// app's commands act on the focused scene's BrowserModel or ReviewModel.
@MainActor @Observable
final class Focus {
    static let shared = Focus()
    enum Window { case browser, study, other }
    var window: Window = .browser
}

/// The app's actions (GAction), which the menu bar, the header bars' buttons and the shortcuts
/// share, each with when it applies and, for a toggle, whether it is on: the Mac app's menu
/// commands (PilcrowApp's MenuCommands).
@MainActor
final class Actions {
    static let shared = Actions()

    private struct Item {
        let action: OpaquePointer
        let enabled: @MainActor () -> Bool
        let state: (@MainActor () -> Bool)?
        let selected: (@MainActor () -> String)?
    }
    private var items: [String: Item] = [:]

    private var application: UnsafeMutablePointer<GtkApplication> { App.shared.application }

    /// An action that takes no parameter; `state` makes it a toggle (a check mark in the menu).
    func add(_ name: String, _ accels: [String] = [], state: (@MainActor () -> Bool)? = nil,
             enabled: @escaping @MainActor () -> Bool = { true }, run: @escaping @MainActor () -> Void) {
        let action: OpaquePointer
        if let state {
            action = g_simple_action_new_stateful(name, nil, g_variant_new_boolean(state() ? 1 : 0))
            // A stateful action without a parameter toggles: the state is the model's, so only run.
            onSignal(action, "change-state") { _ in run() }
        } else {
            action = g_simple_action_new(name, nil)
        }
        onActivate(action) { _ in run() }
        register(name, action, accels, Item(action: action, enabled: enabled, state: state, selected: nil))
    }

    /// An action with a string parameter, for items that pick one of several (View ▸ as Documents,
    /// Change Tier ▸ Tier 2): `selected` names the one that has the radio mark.
    func add(_ name: String, selected: (@MainActor () -> String)? = nil, enabled: @escaping @MainActor () -> Bool = { true },
             run: @escaping @MainActor (String) -> Void) {
        let type = g_variant_type_new("s")
        defer { g_variant_type_free(type) }
        let action: OpaquePointer
        if let selected {
            action = g_simple_action_new_stateful(name, type, g_variant_new_string(selected()))
            onSignal(action, "change-state") { value in
                guard let value else { return }
                run(String(cString: g_variant_get_string(OpaquePointer(value), nil)))
            }
        } else {
            action = g_simple_action_new(name, type)
            onActivate(action) { parameter in
                guard let parameter else { return }
                run(String(cString: g_variant_get_string(parameter, nil)))
            }
        }
        register(name, action, [], Item(action: action, enabled: enabled, state: nil, selected: selected))
    }

    private func register(_ name: String, _ action: OpaquePointer, _ accels: [String], _ item: Item) {
        g_action_map_add_action(pl_actionmap(application), pl_action(action.raw))
        items[name] = item
        if !accels.isEmpty {
            pl_set_accels(application, "app.\(name)", accels[0], accels.count > 1 ? accels[1] : nil)
        }
    }

    /// Keeps each action's enabled state and toggle state as the models change.
    func startUpdating() {
        observe { [weak self] in
            guard let self else { return }
            for item in self.items.values {
                let enabled = item.enabled()
                if (g_action_get_enabled(pl_action(item.action.raw)) != 0) != enabled {
                    g_simple_action_set_enabled(item.action, enabled ? 1 : 0)
                }
                if let state = item.state {
                    g_simple_action_set_state(item.action, g_variant_new_boolean(state() ? 1 : 0))
                } else if let selected = item.selected {
                    g_simple_action_set_state(item.action, g_variant_new_string(selected()))
                }
            }
        }
    }

    func activate(_ name: String, _ parameter: String? = nil) {
        g_action_group_activate_action(OpaquePointer(application), name, parameter.map { g_variant_new_string($0) })
    }

    func isEnabled(_ name: String) -> Bool { items[name].map { $0.enabled() } ?? false }
}

/// A GMenu built from Swift.
@MainActor
final class Menu {
    let menu = g_menu_new()!
    private var section: OpaquePointer?

    /// An item for an app action ("tier::2" with a parameter).
    func item(_ label: String, _ action: String, accel: String? = nil) {
        let item = g_menu_item_new(label, "app." + action)!
        if let accel { pl_menu_item_set_string(item, "accel", accel) }
        g_menu_append_item(current, item)
        g_object_unref(item.raw)
    }

    func submenu(_ label: String, _ build: (Menu) -> Void) {
        let sub = Menu()
        build(sub)
        g_menu_append_submenu(current, label, pl_menumodel(sub.menu.raw))
    }

    /// Starts a new section: the menu draws a separator between sections.
    func divider() {
        section = nil
    }

    private var current: OpaquePointer {
        if let section { return section }
        let new = g_menu_new()!
        g_menu_append_section(menu, nil, pl_menumodel(new.raw))
        section = new
        return new
    }

    static func build(_ content: (Menu) -> Void) -> OpaquePointer {
        let menu = Menu()
        content(menu)
        return menu.menu
    }
}
