import AnkiCore
import SwiftUI

struct ReviewView: View {
    let review: ReviewModel

    /// The window's undo list, where WebKit puts typing in the paragraph and the fields.
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            switch review.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .question, .answer:
                // One case for both sides, so the web view (and the card's
                // state in it) stays alive from question to answer.
                CardWebView(page: review.page, display: review.display, takesFocus: true)
                // The controls float over the document in the Liquid Glass
                // layer (Human Interface Guidelines, Materials), so the text
                // keeps the whole window; the page's end scrolls clear of them
                // (IRPage.css, the body's bottom margin).
                .overlay(alignment: .bottom) {
                    AnswerControls(review: review)
                        .padding(.bottom, 16)
                }
            case .finished:
                if let title = review.source.title {
                    ContentUnavailableView(
                        "All Done", systemImage: "checkmark.circle", description: Text("You’ve gone through \(title)."))
                } else {
                    ContentUnavailableView(
                        "All Done for Today", systemImage: "checkmark.circle", description: Text("This deck has no more cards due today."))
                }
            case .failed(let message):
                ContentUnavailableView(
                    "Couldn’t Show Card", systemImage: "exclamationmark.triangle", description: Text(message))
            }
        }
        // A card or side drawn anew replaces the page's text, so typing on the one
        // before can't be undone any more (Edit ▸ Undo would change text no longer shown).
        .onChange(of: review.display?.id) { undoManager?.removeAllActions() }
        // For the Study menu, whose commands for the card apply only in this window.
        .focusedSceneValue(review)
        // Go ▸ Back and Forward, after a link within the card's document was followed.
        .focusedSceneValue(\.places, Places(back: review.canGo.back, forward: review.canGo.forward) { review.go(back: $0) })
        // File ▸ Get Info, for the card's document.
        .sheet(item: Binding { review.infoDraft } set: { review.infoDraft = $0 }) { draft in
            DocumentInfoSheet(
                draft: draft, suggestions: review.infoSuggestions, cancel: { review.infoDraft = nil },
                save: { draft in Task { await review.saveInfo(draft) } })
        }
    }
}

/// One small button first, then the four ratings once it is clicked. The
/// ratings look alike: none is the expected choice. Discard comes after them,
/// looking like them, as a fifth answer.
///
/// The buttons use the glass button style (Adopting Liquid Glass, "Leverage
/// new button styles"), and only the ones on show exist: Liquid Glass isn't
/// layered (Human Interface Guidelines, Materials), and answers kept under
/// Flip showed around it when it was pressed. The sides change in
/// withAnimation, in a glass effect container, and every shape materializes:
/// matched geometry grows out of Flip only the answers within the container's
/// spacing of it, and the others appear where they are, lopsidedly
/// (GlassEffectTransition).
private struct AnswerControls: View {
    let review: ReviewModel

    /// Follows review.phase, changed in withAnimation.
    @State private var showsRatings = false
    @Namespace private var glass

    /// The answers' keys, while nothing editable has the caret
    /// and Get Info, where keys type into its fields, isn't up.
    /// They are the buttons' own, so SwiftUI finds them in the window, before
    /// the menus (keyboardShortcut(_:modifiers:)): the Study menu's items take
    /// up a change only when AppKit updates the menu, which it doesn't do
    /// for every key.
    private func key(_ answer: Answer) -> KeyboardShortcut? {
        review.phase == .answer && !review.editing && review.infoDraft == nil ? KeyboardShortcut(answer.key, modifiers: []) : nil
    }

    var body: some View {
        GlassEffectContainer {
            if showsRatings {
                EqualWidthHStack(spacing: 8) {
                    ForEach(Answer.allCases) { answer in
                        Button {
                            Task { await review.give(answer) }
                        } label: {
                            // The button is as wide as EqualWidthHStack gives it.
                            Text(answer.title).frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut(key(answer))
                        .help("Key \(answer.rawValue)")
                        .glassEffectID(answer.id, in: glass)
                        .glassEffectTransition(.materialize)
                    }
                }
            } else {
                Button("Flip") { Task { await review.showAnswer() } }
                    .help("Space")
                    .glassEffectID("Flip", in: glass)
                    .glassEffectTransition(.materialize)
            }
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .onChange(of: review.phase, initial: true) { _, phase in
            let answer = phase == .answer
            guard answer != showsRatings else { return }
            withAnimation { showsRatings = answer }
        }
    }
}

/// A row of views that are all as wide as the widest one's ideal width, so
/// the five answers look alike: Apple's MyEqualWidthHStack (SwiftUI,
/// Composing custom layouts with SwiftUI), with a given spacing.
private struct EqualWidthHStack: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let size = maxSize(subviews)
        return CGSize(width: size.width * CGFloat(subviews.count) + spacing * CGFloat(subviews.count - 1), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard !subviews.isEmpty else { return }
        let size = maxSize(subviews)
        var x = bounds.minX + size.width / 2
        for subview in subviews {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }

    private func maxSize(_ subviews: Subviews) -> CGSize {
        subviews.map { $0.sizeThatFits(.unspecified) }.reduce(.zero) {
            CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height))
        }
    }
}

/// The study window's answers, in their order: the four ratings, then
/// Discard, as a fifth. Each is keyed by its number, in the window and in the
/// Study menu alike.
enum Answer: Int, CaseIterable, Identifiable {
    case notYet = 1, hard, good, easy, discard

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .notYet: "Not Yet"
        case .hard: "Hard"
        case .good: "Good"
        case .easy: "Easy"
        case .discard: "Discard"
        }
    }

    var key: KeyEquivalent { KeyEquivalent(Character(String(rawValue))) }

    /// Anki's rating; none for Discard.
    var rating: Rating? { Rating(rawValue: rawValue) }
}

extension ReviewModel {
    func give(_ answer: Answer) async {
        if let rating = answer.rating { await self.answer(rating) } else { await discard() }
    }
}
