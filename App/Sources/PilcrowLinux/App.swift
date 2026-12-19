import AnkiCore
import CGtk
import Foundation

/// The application (the Mac app's PilcrowApp): libadwaita's, with the menu bar, its shortcuts and
/// the windows. The browser is the main window, open from launch; the study window opens to study.
@MainActor
final class App {
    static let shared = App()
    /// The release this is a port of (scripts/build-app.sh's release).
    static let version = "0.6"
    let application: UnsafeMutablePointer<GtkApplication>
    let collection = CollectionModel()
    private var started = false

    var activeWindow: UnsafeMutablePointer<GtkWindow>? { gtk_application_get_active_window(application) }
    var hasActiveWindow: Bool { activeWindow != nil }

    /// File ▸ Close Window.
    func closeActiveWindow() {
        if let activeWindow { gtk_window_close(activeWindow) }
    }

    /// The menu bar of every window.
    func setMenuBar(_ model: MenuModel) {
        let bar = PlatformActions.gMenu(model)
        gtk_application_set_menubar(application, pl_menumodel(bar.raw))
        g_object_unref(bar.raw)
    }

    private init() {
        let adw = adw_application_new("io.github.nihongotopics.Pilcrow", G_APPLICATION_DEFAULT_FLAGS)
        application = UnsafeMutablePointer<GtkApplication>(OpaquePointer(adw!))
    }

    func run() {
        onSignal(application, "activate") { [weak self] in self?.activate() }
        onSignal(application, "shutdown") { [weak self] in
            self?.collection.close()
            SavedDefaults.save()
        }
        let status = g_application_run(pl_gapplication(application), 0, nil)
        exit(status)
    }

    private func activate() {
        if started {
            BrowserWindow.shared.present()
            return
        }
        started = true
        Commands.install()
        DialogPresenter.start()
        DocumentWindowController.start()
        BrowserWindow.shared.present()
        let collection = collection
        let files = Self.launchFiles
        Task {
            await collection.openAtLaunch()
            if !files.isEmpty, collection.deck != nil { await collection.importDocuments(files) }
        }
    }

    /// Documents named on the command line (`pilcrow article.html notes.pdf`), imported once the collection is
    /// open, as File ▸ Import Document… would import them. Options (starting with -) are left to GTK.
    private static let launchFiles: [URL] = CommandLine.arguments.dropFirst()
        .filter { !$0.hasPrefix("-") }
        .map { URL(filePath: $0, relativeTo: URL(filePath: FileManager.default.currentDirectoryPath)).absoluteURL }

    /// File ▸ Quit: the collection is closed, so SQLite writes everything back, and every window goes.
    func quit() {
        if collection.studying { collection.studying = false }
        collection.close()
        g_application_quit(pl_gapplication(application))
    }

    /// Help ▸ About Pilcrow.
    func showAbout() {
        let about = adw_about_dialog_new()!
        let dialog = OpaquePointer(about)
        adw_about_dialog_set_application_name(dialog, "Pilcrow")
        adw_about_dialog_set_application_icon(dialog, "io.github.nihongotopics.Pilcrow")
        adw_about_dialog_set_version(dialog, Self.version)
        adw_about_dialog_set_comments(dialog, "A document manager with SRS, on Anki’s core. Linux port.")
        adw_about_dialog_set_website(dialog, "https://github.com/NihongoTopics/Pilcrow")
        adw_about_dialog_set_license_type(dialog, GTK_LICENSE_AGPL_3_0)
        adw_dialog_present(pl_adwdialog(about), activeWindow.map { UnsafeMutablePointer<GtkWidget>(OpaquePointer($0)) })
    }
}
