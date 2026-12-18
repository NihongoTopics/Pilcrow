import AnkiCore
import CGtk
import Foundation

/// The shared actions (Actions) as GActions of the application, with their shortcuts, and menus
/// (MenuModel) as GMenus: the menu bar, the header bars' menu buttons and the popover menus.
@MainActor
enum PlatformActions {
    private static var gActions: [String: OpaquePointer] = [:]

    private static var application: UnsafeMutablePointer<GtkApplication> { App.shared.application }

    static func start(_ actions: Actions) {
        for (name, item) in actions.items.sorted(by: { $0.key < $1.key }) where gActions[name] == nil {
            let action = gAction(name, item)
            g_action_map_add_action(pl_actionmap(application), pl_action(action.raw))
            gActions[name] = action
        }
        for (target, accels) in actions.accels where !accels.isEmpty {
            pl_set_accels(application, "app.\(target)", accels[0], accels.count > 1 ? accels[1] : nil)
        }
        observe {
            for (name, item) in actions.items {
                guard let action = gActions[name] else { continue }
                let enabled = item.enabled()
                if (g_action_get_enabled(pl_action(action.raw)) != 0) != enabled {
                    g_simple_action_set_enabled(action, enabled ? 1 : 0)
                }
                if let state = item.state {
                    g_simple_action_set_state(action, g_variant_new_boolean(state() ? 1 : 0))
                } else if let selected = item.selected {
                    g_simple_action_set_state(action, g_variant_new_string(selected()))
                }
            }
        }
    }

    private static func gAction(_ name: String, _ item: Actions.Item) -> OpaquePointer {
        let actions = Actions.shared
        guard item.takesParameter else {
            if let state = item.state {
                let action = g_simple_action_new_stateful(name, nil, g_variant_new_boolean(state() ? 1 : 0))!
                // A stateful action without a parameter toggles: the state is the model's, so only run.
                onSignal(action, "change-state") { _ in actions.activate(name) }
                onActivate(action) { _ in actions.activate(name) }
                return action
            }
            let action = g_simple_action_new(name, nil)!
            onActivate(action) { _ in actions.activate(name) }
            return action
        }
        let type = g_variant_type_new("s")
        defer { g_variant_type_free(type) }
        if let selected = item.selected {
            let action = g_simple_action_new_stateful(name, type, g_variant_new_string(selected()))!
            onSignal(action, "change-state") { value in
                guard let value else { return }
                actions.activate(name, String(cString: g_variant_get_string(OpaquePointer(value), nil)))
            }
            return action
        }
        let action = g_simple_action_new(name, type)!
        onActivate(action) { parameter in
            guard let parameter else { return }
            actions.activate(name, String(cString: g_variant_get_string(parameter, nil)))
        }
        return action
    }

    /// A GMenu of the model; the caller owns it.
    static func gMenu(_ model: MenuModel) -> OpaquePointer {
        let menu = g_menu_new()!
        for entries in model.sections {
            let section = g_menu_new()!
            for entry in entries {
                switch entry {
                case .item(let label, let target, let accel):
                    let item = g_menu_item_new(label, "app." + target)!
                    if let accel { pl_menu_item_set_string(item, "accel", accel) }
                    g_menu_append_item(section, item)
                    g_object_unref(item.raw)
                case .submenu(let label, let sub):
                    let submenu = gMenu(sub)
                    g_menu_append_submenu(section, label, pl_menumodel(submenu.raw))
                    g_object_unref(submenu.raw)
                }
            }
            g_menu_append_section(menu, nil, pl_menumodel(section.raw))
            g_object_unref(section.raw)
        }
        return menu
    }

    /// Shows a menu at a point of a widget, as a popover; it goes when closed.
    static func popup(_ model: MenuModel, at widget: Widget, _ x: Double, _ y: Double) {
        let menu = gMenu(model)
        let popover = gtk_popover_menu_new_from_model(pl_menumodel(menu.raw))!
        g_object_unref(menu.raw)
        gtk_widget_set_parent(popover, widget)
        gtk_popover_set_has_arrow(pl_popover(popover), 0)
        gtk_widget_set_halign(popover, GTK_ALIGN_START)
        var rect = GdkRectangle(x: Int32(x), y: Int32(y), width: 1, height: 1)
        gtk_popover_set_pointing_to(pl_popover(popover), &rect)
        onSignal(popover, "closed") {
            // Unparented after the item's action has run, which the popover activates as it closes.
            DispatchQueue.main.async { gtk_widget_unparent(popover) }
        }
        gtk_popover_popup(pl_popover(popover))
    }
}
