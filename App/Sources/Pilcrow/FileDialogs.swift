import AnkiCore
import SwiftUI
import UniformTypeIdentifiers

/// The File menu's dialogs and alerts, shown over the browser, which comes to
/// the front for them (and to show a document once it is imported).
struct FileDialogs: ViewModifier {
    @Bindable var model: CollectionModel
    @State private var address = ""

    func body(content: Content) -> some View {
        content
            // File ▸ Import Document…: one file or several, as Music's and Photos'
            // Import panels take several, imported at once, one after another.
            .fileImporter(
                isPresented: $model.choosingDocuments,
                allowedContentTypes: DocumentImport.fileTypes.compactMap { UTType(filenameExtension: $0) },
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result { Task { await model.importDocuments(urls) } }
            }
            .fileDialogMessage("Choose articles to read: HTML, plain text or Markdown")
            // Its button stays Open, as Contacts' File ▸ Import… panel's does: the files become new
            // documents, not part of one shown, as with Add PDF… (Add).
            // File ▸ Import from URL…: a small dialog asks for the address, as Music's
            // Open Stream URL does; the page is imported at once.
            .alert("Import from URL", isPresented: $model.askingForAddress) {
                TextField("https://", text: $address)
                Button("Import") {
                    let text = address.trimmed
                    address = ""
                    guard let url = URL(address: text), DocumentImport.isWebAddress(url) else {
                        model.alerts.append(.init(title: "Couldn’t import “\(text)”", message: "A web address starts with http:// or https://."))
                        return
                    }
                    Task { await model.importDocuments([url]) }
                }
                Button("Cancel", role: .cancel) { address = "" }
            } message: {
                Text("Enter the address of a web page, or of a text or Markdown file.")
            }
            // File ▸ Copy PBIR Decks from Anki… and to Anki…: an alert asks first, as
            // Finder's Empty Trash… does (Alerts: an uncommon action that replaces data and
            // can't be undone; the default button does what was chosen, with Cancel beside it).
            .alert(
                copyTitle,
                isPresented: Binding { model.copyToConfirm != nil && model.copyProfiles.count < 2 } set: {
                    if !$0 { model.copyToConfirm = nil }
                },
                presenting: model.copyToConfirm
            ) { direction in
                Button("Copy") { Task { await copyDecks(direction, profile: model.copyProfile, model) } }
                Button("Cancel", role: .cancel) {}
            } message: { direction in
                Text(Self.copyMessage(direction))
            }
            // With more than one profile in Anki, a sheet asks instead, with a pop-up button to choose
            // the profile: an alert holds only buttons and a text field (Alerts), and a sheet is
            // where people supply what an action needs, as Disk Utility's Erase sheet asks
            // for the format with its question (Sheets, Pop-up buttons).
            .sheet(isPresented: Binding { model.copyToConfirm != nil && model.copyProfiles.count >= 2 } set: {
                if !$0 { model.copyToConfirm = nil }
            }) {
                if let direction = model.copyToConfirm {
                    CopyProfileSheet(direction: direction, model: model)
                }
            }
            // A failed import, or what a copy did, one alert after another.
            .alerts($model.alerts)
    }

    private var copyTitle: String {
        guard let direction = model.copyToConfirm else { return "" }
        return Self.copyTitle(direction)
    }

    static func names(_ direction: CollectionModel.CopyDirection) -> (from: String, to: String) {
        direction == .fromAnki ? ("Anki", "Pilcrow") : ("Pilcrow", "Anki")
    }

    static func copyTitle(_ direction: CollectionModel.CopyDirection) -> String {
        let (from, to) = names(direction)
        return "Copy the PBIR decks from \(from) to \(to)?"
    }

    static func copyMessage(_ direction: CollectionModel.CopyDirection) -> String {
        let (from, to) = names(direction)
        return "\(to)’s Tier decks are replaced with \(from)’s, and \(from)’s document files are copied to \(to). "
            + "Both collections and their media folders are backed up first. "
            + "Quit Anki first: Pilcrow reads and writes Anki’s collection only while Anki is closed."
    }
}

extension View {
    /// Alerts one after another, each with OK: the first until it is answered, then the next.
    func alerts(_ alerts: Binding<[CollectionModel.AlertText]>) -> some View {
        alert(
            alerts.wrappedValue.first?.title ?? "",
            isPresented: Binding { !alerts.wrappedValue.isEmpty } set: {
                if !$0, !alerts.wrappedValue.isEmpty { alerts.wrappedValue.removeFirst() }
            }
        ) {
            Button("OK") {}
        } message: {
            Text(alerts.wrappedValue.first?.message ?? "")
        }
    }
}

/// What an alert or a panel presents while it is there: a value, or a list
/// that isn't empty. Dismissing the alert clears it.
protocol Presentable {
    var isAbsent: Bool { get }
    static var absent: Self { get }
}

extension Optional: Presentable {
    var isAbsent: Bool { self == nil }
    static var absent: Self { nil }
}

extension Array: Presentable {
    var isAbsent: Bool { isEmpty }
    static var absent: Self { [] }
}

extension Binding where Value: Presentable & Sendable {
    /// For an alert's or a panel's isPresented: true while the value is there.
    var isPresented: Binding<Bool> {
        Binding<Bool> { !wrappedValue.isAbsent } set: { if !$0 { wrappedValue = .absent } }
    }
}

/// Copy PBIR Decks' question when Anki has more than one profile: the
/// alert's title and text, the profile to copy from or to, and the alert's
/// buttons, Copy the default (Return) and Cancel (Escape).
private struct CopyProfileSheet: View {
    let direction: CollectionModel.CopyDirection
    @Bindable var model: CollectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(FileDialogs.copyTitle(direction)).font(.headline)
            Text(FileDialogs.copyMessage(direction)).fixedSize(horizontal: false, vertical: true)
            Picker("Anki profile:", selection: $model.copyProfile) {
                ForEach(model.copyProfiles, id: \.self) { Text($0) }
            }
            .fixedSize()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Copy") {
                    let profile = model.copyProfile
                    dismiss()
                    Task { await copyDecks(direction, profile: profile, model) }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// Copies the decks; an alert then says what was copied, or why not.
@MainActor
private func copyDecks(_ direction: CollectionModel.CopyDirection, profile: String, _ model: CollectionModel) async {
    let (from, to) = FileDialogs.names(direction)
    do {
        let summary = try await model.copyDecks(direction, profile: profile)
        var lines = ["\(summary.copied.joined(separator: ", ")): \(plural(summary.cards, "card"))."]
        if !summary.emptied.isEmpty {
            let emptied = summary.emptied.joined(separator: ", ")
            lines.append(summary.emptied.count == 1
                ? "\(emptied) is empty, as \(from)’s PBIR deck has no \(emptied)."
                : "\(emptied) are empty, as \(from)’s PBIR deck doesn’t have them.")
        }
        lines.append(summary.documentFiles == 1 ? "1 document file was copied." : "\(summary.documentFiles.formatted()) document files were copied.")
        lines.append("The backups are in \((summary.backup.path as NSString).abbreviatingWithTildeInPath).")
        model.alerts.append(.init(title: "Copied the PBIR decks from \(from) to \(to)", message: lines.joined(separator: " ")))
    } catch {
        model.alerts.append(.init(title: "Couldn’t copy the PBIR decks from \(from) to \(to)", message: error.localizedDescription))
    }
}
