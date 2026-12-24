import AnkiCore
import SwiftUI

/// File ▸ Set Reminder…, for one document: the first and the last day its
/// cards never studied fall due on, From and To, as Calendar's event has its
/// start and end, each in the system's date field with its calendar to choose
/// from (DatePicker; the Human Interface Guidelines' graphical picker for a
/// range is AppKit's alone, NSDatePicker's range mode). Under them, how many
/// cards that is a day on average, before Set Reminder is clicked; and what
/// else it does. From is today at the
/// earliest; To, From at the earliest, and follows it.
struct ReminderSheet: View {
    @State var draft: BrowserModel.ReminderDraft
    let cancel: () -> Void
    let save: (BrowserModel.ReminderDraft) -> Void

    var body: some View {
        Form {
            Section {
                DatePicker("From", selection: $draft.first, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                DatePicker("To", selection: $draft.last, in: draft.first..., displayedComponents: .date)
            } header: {
                Text("Set a reminder for “\(draft.document.title)”")
                    .font(.headline)
                    .lineLimit(2)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(perDay)
                    Text("The \(plural(draft.cards, "card")) you haven’t studied \(draft.cards == 1 ? "becomes" : "become") due on these days, in their order in the document. The cards you have studied keep their schedules.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(width: 420)
        .padding(20)
        .onChange(of: draft.first) { if draft.last < draft.first { draft.last = draft.first } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: cancel)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Set Reminder") { save(draft) }
            }
        }
    }

    /// "About 2.5 cards a day", over the days chosen.
    private var perDay: String {
        let average = Double(draft.cards) / Double(draft.days)
        let number = average.formatted(.number.precision(.fractionLength(0...1)))
        return "About \(number) \(average == 1 ? "card" : "cards") a day, over \(plural(draft.days, "day"))."
    }
}

/// Get Info for several documents, as Music's for several songs: a title
/// with how many ("3 Documents", as Music's "%S Items"), and the fields they
/// can share, each with their value if they all have it, else empty with
/// "Mixed" in it, as in Music. A field changed is saved for them all; one left
/// as it was keeps each document's own.
struct SeveralInfoSheet: View {
    let browser: BrowserModel
    @State var draft: BrowserModel.SeveralInfoDraft
    let save: (BrowserModel.SeveralInfoDraft) -> Void

    /// A field, which suggests the documents' values for it as one document's Get Info does; none for the date.
    private func field(_ title: String, _ field: BrowserModel.SeveralInfoDraft.Field, prompt: String? = nil) -> some View {
        TextField(
            title, text: Binding { draft.values[field, default: ""] } set: { draft.values[field] = $0 },
            prompt: draft.mixed.contains(field) ? Text("Mixed") : prompt.map { Text($0) })
            .suggesting(
                field.gathering.map { browser.infoValues[$0] } ?? [], for: draft.values[field, default: ""],
                severalNames: field == .author)
    }

    var body: some View {
        Form {
            Section {
                field("Authors", .author)
                field("Date Published", .date, prompt: "YYYY-MM-DD or YYYY")
                field("Subject", .subject)
                field("Classification", .classification)
                field("Type", .type)
            } header: {
                Text("\(draft.documentIDs.count) Documents").font(.headline)
            }
        }
        .frame(minWidth: 420)
        .padding(20)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { browser.severalInfoDraft = nil }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(draft) }
                    .disabled(!draft.dateIsValid)
            }
        }
    }
}

/// Get Info for a search: its name, and its query, the search Anki makes of it as Anki's browser shows it, as text
/// that can be selected and copied but not changed, to search for the same paragraph cards in Anki; no
/// query where Anki's search can't name the page's paragraph cards (Today, Recently Studied, Bookmarks). SwiftUI
/// has no text field that can't be edited: one given a constant still takes what is typed (macOS 27).
/// Nothing in the sheet is edited, so it has Done alone. A grouped form, as System Settings shows a
/// value that can't be changed: the search's name heads its group, and Query and its value share
/// the group's row, as About's Serial Number does. A sheet shows no navigation title (macOS 27).
struct SearchInfoSheet: View {
    let info: BrowserModel.SearchInfo
    let done: () -> Void

    var body: some View {
        Form {
            Section(info.name) {
                if let search = info.search {
                    LabeledContent("Query") {
                        Text(search).textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: done)
            }
        }
    }
}
