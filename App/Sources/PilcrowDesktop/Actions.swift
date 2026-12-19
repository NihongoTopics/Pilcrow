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

/// The app's actions, which the menu bar, the toolbars' buttons and the shortcuts share, each with when
/// it applies and, for a toggle, whether it is on: the Mac app's menu commands (PilcrowApp's
/// MenuCommands). Each platform shows them with its own menus (PlatformActions).
@MainActor
final class Actions {
    static let shared = Actions()

    struct Item {
        let enabled: @MainActor () -> Bool
        /// A toggle's state: a check mark in the menu.
        let state: (@MainActor () -> Bool)?
        /// For an action with a parameter, the parameter that has the radio mark.
        let selected: (@MainActor () -> String)?
        let takesParameter: Bool
        let run: @MainActor (String?) -> Void
    }

    private(set) var items: [String: Item] = [:]
    /// Shortcuts in GTK's notation ("<Control>n", "<Shift><Control>p", "F1"), by target: an action's
    /// name, or "name::parameter" for one choice of an action with a parameter.
    private(set) var accels: [String: [String]] = [:]

    /// An action that takes no parameter; `state` makes it a toggle.
    func add(_ name: String, _ accels: [String] = [], state: (@MainActor () -> Bool)? = nil,
             enabled: @escaping @MainActor () -> Bool = { true }, run: @escaping @MainActor () -> Void) {
        items[name] = Item(enabled: enabled, state: state, selected: nil, takesParameter: false) { _ in run() }
        if !accels.isEmpty { self.accels[name] = accels }
    }

    /// An action with a string parameter, for items that pick one of several (View ▸ as Documents,
    /// Change Tier ▸ Tier 2): `selected` names the one that has the radio mark.
    func add(_ name: String, selected: (@MainActor () -> String)? = nil, enabled: @escaping @MainActor () -> Bool = { true },
             run: @escaping @MainActor (String) -> Void) {
        items[name] = Item(enabled: enabled, state: nil, selected: selected, takesParameter: true) { parameter in
            if let parameter { run(parameter) }
        }
    }

    /// Shortcuts for one choice of an action with a parameter (View ▸ as Documents's Ctrl+1).
    func setAccels(_ target: String, _ accels: [String]) {
        self.accels[target] = accels
    }

    /// Runs the action if it applies.
    func activate(_ name: String, _ parameter: String? = nil) {
        guard let item = items[name], item.enabled() else { return }
        item.run(parameter)
    }

    /// Runs the action a menu item or shortcut names: "name", or "name::parameter".
    func activate(target: String) {
        let (name, parameter) = Self.split(target)
        activate(name, parameter)
    }

    func isEnabled(_ name: String) -> Bool { items[name].map { $0.enabled() } ?? false }

    /// Whether a menu item for the target has a mark: a toggle that is on, or the parameter chosen.
    func isChecked(target: String) -> Bool {
        let (name, parameter) = Self.split(target)
        guard let item = items[name] else { return false }
        if let state = item.state { return state() }
        if let selected = item.selected, let parameter { return selected() == parameter }
        return false
    }

    /// Starts showing the actions with the platform's menus and shortcuts, and keeps their enabled
    /// states and marks up to date.
    func startUpdating() { PlatformActions.start(self) }

    static func split(_ target: String) -> (name: String, parameter: String?) {
        guard let range = target.range(of: "::") else { return (target, nil) }
        return (String(target[..<range.lowerBound]), String(target[range.upperBound...]))
    }
}

/// A menu as data: sections of items and submenus, which each platform draws with its own menus.
struct MenuModel: Equatable {
    indirect enum Entry: Equatable {
        /// An item for an action ("tier::2" with a parameter); `accel` is a shortcut shown, not bound.
        case item(label: String, target: String, accel: String?)
        case submenu(label: String, MenuModel)
    }

    /// The menu's sections, with separators between them; none is empty.
    var sections: [[Entry]] = []
}

/// Builds a MenuModel: items go in the current section, and `divider()` starts a new one.
@MainActor
final class Menu {
    private(set) var model = MenuModel()
    private var current: [MenuModel.Entry] = []

    func item(_ label: String, _ target: String, accel: String? = nil) {
        current.append(.item(label: label, target: target, accel: accel))
    }

    func submenu(_ label: String, _ build: (Menu) -> Void) {
        current.append(.submenu(label: label, Menu.build(build)))
    }

    func divider() {
        if !current.isEmpty { model.sections.append(current) }
        current = []
    }

    /// Another menu's sections after this one's.
    func append(_ other: MenuModel) {
        divider()
        model.sections += other.sections
    }

    static func build(_ content: (Menu) -> Void) -> MenuModel {
        let menu = Menu()
        content(menu)
        menu.divider()
        return menu.model
    }
}
