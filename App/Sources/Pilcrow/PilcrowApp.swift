import AnkiCore
import SwiftUI

@main
struct PilcrowApp: App {
    @State private var model = CollectionModel()

    var body: some Scene {
        // The primary window (Human Interface Guidelines, Windows): it opens at
        // launch. The Window menu lists it, to open it or bring it to the front
        // (The menu bar).
        Window("Browser", id: BrowserView.windowID) {
            BrowserView(model: model)
                // Its least width is its columns' (BrowserView).
                .frame(minHeight: 500)
                .task { await model.openAtLaunch() }
                .modifier(DayWhenActive(model: model))
        }
        .defaultSize(width: 1400, height: 800)
        .defaultLaunchBehavior(.presented)
        .commands {
            MenuCommands(model: model)
            // View ▸ Show/Hide Toolbar and Customize Toolbar… for the browser's toolbar.
            ToolbarCommands()
            // View ▸ Show/Hide Sidebar (⌃⌘S), as Finder's and Music's View menus have it
            // (Human Interface Guidelines, Sidebars: Show Sidebar and Hide Sidebar in the View menu).
            SidebarCommands()
            // Edit ▸ Find, Spelling and Grammar, Substitutions, Transformations and Speech: the system's,
            // as TextEdit and Safari have them, for the paragraph being edited and the text fields.
            TextEditingCommands()
        }
        // An auxiliary window, for the one task of studying: only studying
        // opens it (so it isn't in the Window menu), and closing it ends studying.
        Window("Study", id: ContentView.windowID) {
            ContentView(model: model)
                .modifier(DayWhenActive(model: model))
        }
        // Its width is its content's (ContentView); its height, at least 400 points, is the user's.
        .windowResizability(.contentSize)
        .defaultSize(width: 1000, height: 700)
        .defaultLaunchBehavior(.suppressed)
        // A window people work in on its own, not one that goes with the browser, which a second
        // Window scene is taken for (windowManagerRole: the scene's type and place decide). As the
        // browser's associate, Stage Manager brought the browser in front of it whenever another
        // Pilcrow window closed.
        .windowManagerRole(.principal)
        .commandsRemoved()
        // One window for each document, Collection and dossier, as Finder's Get Info opens one for each
        // item; Show Statistics opens it. The group keeps its commands, which are the system's for its
        // windows (WindowGroup: "commands for standard window management"): the Window menu lists each
        // open window and has the tab commands, as Preview's does. A window opened with nothing to show,
        // by the + in the tab bar, shows the Collection's (WindowGroup: a default value).
        WindowGroup(id: StatisticsView.windowID, for: IRStatisticsSubject.self) { $subject in
            StatisticsView(model: model, subject: subject)
                .frame(minWidth: 520, minHeight: 400)
        } defaultValue: {
            .collection
        }
        // Tall enough for its first three charts.
        .defaultSize(width: 640, height: 820)
        // One window for each copy of each document, as Statistics has one for each document;
        // File ▸ Open Document and Get Info's PDF open it. It keeps its commands, as Statistics does.
        // The tab bar's +, which SwiftUI gives every window group's windows, has no document to open.
        WindowGroup("Document", id: DocumentWindow.windowID, for: DocumentWindow.Content.self) { $content in
            if let content {
                DocumentWindow(content: content)
            } else {
                ContentUnavailableView(
                    "No Document", systemImage: "text.document",
                    description: Text("To open a document, select it in the browser, then choose File ▸ Open Document."))
            }
        }
        // A page of a book: the document's measure (DocumentBook.bookCSS) with its margins, beside the sidebar.
        .defaultSize(width: 980, height: 900)
        Settings {
            SettingsView(model: model)
        }
    }
}

/// The day again as a window of Pilcrow's becomes the key window, which it
/// does as Pilcrow comes back to the front (SwiftUI, appearsActive): the
/// collection waits for each new day (CollectionModel), but a clock or time
/// zone changed meanwhile moves when it begins.
private struct DayWhenActive: ViewModifier {
    let model: CollectionModel
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.onChange(of: appearsActive) {
            if appearsActive { Task { await model.followDay() } }
        }
    }
}
