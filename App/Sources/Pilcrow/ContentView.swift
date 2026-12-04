import AnkiCore
import SwiftUI

/// The study window: the studied deck's next card. Studying starts when it
/// opens and ends when it closes.
struct ContentView: View {
    let model: CollectionModel

    static let windowID = "study"
    static let toolbarID = "study"

    /// The window is as wide as the page's body at its widest with a margin
    /// on either side, each as wide as the wider of Infinite Review and the
    /// answer timer: Infinite Review sits in the left margin, the timer in the
    /// right, both beside the text, never over it. The window's width is fixed
    /// (the scene's content-size resizability); its height isn't.
    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            margin(.leading) {
                if showsControls { InfiniteReviewToggle(model: model) }
            }
            Color.clear
                .frame(width: IRPage.bodyWidth)
                .allowsHitTesting(false)
            margin(.trailing) {
                if showsControls, let review = model.review { AnswerTimerView(review: review) }
            }
        }
        .frame(minHeight: 400, maxHeight: .infinity, alignment: .bottom)
        .background { content }
    }

    private var showsControls: Bool {
        if let phase = model.review?.phase { phase != .loading && !phase.failed } else { false }
    }

    /// A margin's control in its bottom corner, 16 points in, on the line of the
    /// Flip and answer buttons; the margin takes the width of both controls,
    /// hidden, so the two margins are as wide. It is fixed at that size (its
    /// ideal size): a text can be narrower than its ideal, cut short, and the
    /// window would take that narrower width.
    private func margin(_ edge: HorizontalEdge, @ViewBuilder control: () -> some View) -> some View {
        ZStack(alignment: edge == .leading ? .bottomLeading : .bottomTrailing) {
            ZStack {
                InfiniteReviewToggle(model: model)
                AnswerTimerView.widest
            }
            .hidden()
            .accessibilityHidden(true)
            control()
        }
        .fixedSize()
        .padding(edge == .leading ? .leading : .trailing, 16)
        .padding(.bottom, 16)
    }

    @ViewBuilder private var content: some View {
        if let error = model.error {
            ContentUnavailableView(
                "Couldn’t Open the Collection", systemImage: "exclamationmark.triangle", description: Text(error))
        } else {
            // Nothing until the collection is open.
            // A new session's card gets a page of its own.
            Group { if let review = model.review { ReviewView(review: review).id(ObjectIdentifier(review)) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // No text in the title bar (without this it shows the window's name).
                .toolbar(removing: .title)
                .toolbar(id: Self.toolbarID) { StudyToolbar(review: model.review) }
                // A save of the card that failed, one alert after another, as the browser tells of a failed import.
                .alerts(Binding { model.studyAlerts } set: { model.studyAlerts = $0 })
                .onAppear { model.studying = true }
                .onDisappear {
                    // Closing the window finishes studying; the paragraph and fields written on the card are saved
                    // first, by the card's model, which holds its page until then.
                    if let review = model.review { Task { await review.finish() } }
                    model.studying = false
                }
        }
    }
}

/// The study window's toolbar, which can be customized as the browser's can
/// (Toolbars: editing actions people choose by their work style):
/// Control-click it, or View ▸ Customize Toolbar… Every item is in the menu
/// bar too, and is dimmed when its menu item is (Toolbars, macOS): View ▸
/// Source Text, Edit ▸ Merge Previous, Merge Next and Extract, Format's items,
/// and Study ▸ Create and Bookmark Card; Create is
/// a pull-down button with Create's items, as an Add button "could present a
/// menu that lets people specify the item they want to add" (Pull-down
/// buttons), and Bookmark Card shows a filled bookmark while the card has one,
/// as Books' bookmark button does. The Format items are buttons that add or remove their style, as
/// the Subscript and Superscript toolbar items of Pages, Keynote and Numbers
/// do, which don't show whether the selection has it; the menu bar's
/// checkmarks show that. The items are in four groups, a menu's each: Source
/// Text, then the paragraph's items, the merges before Extract, then Format's
/// and Study's (the user's choice of place and order), parted by flexible spaces, which "push items apart" (ToolbarSpacer), so the
/// groups spread across the toolbar (the user's choice).
private struct StudyToolbar: CustomizableToolbarContent {
    let review: ReviewModel?

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "sourceText") {
            sourceTextToggle(review, symbol: true)
                .help("Source Text")
        }
        ToolbarSpacer(.flexible)
        paragraph(.mergePrevious)
        paragraph(.mergeNext)
        paragraph(.extract)
        ToolbarSpacer(.flexible)
        format(.bold)
        format(.italic)
        format(.underline)
        format(.highlight)
        format(.superscript)
        format(.subscript)
        ToolbarSpacer(.flexible)
        ToolbarItem(id: "create") {
            Menu {
                createItems(review)
            } label: {
                Label("Create", systemImage: "plus")
            }
            .help("Create")
        }
        // Study ▸ Bookmark Card, at the trailing edge, as Books has its bookmark button.
        ToolbarItem(id: "bookmark") {
            let bookmark = BookmarkCommand(review: review, browser: nil)
            Button(bookmark.title, systemImage: bookmark.symbol) { bookmark.toggle() }
                .disabled(!bookmark.applies)
                .help(bookmark.title)
        }
    }

    private func paragraph(_ item: ParagraphItem) -> some CustomizableToolbarContent {
        ToolbarItem(id: item.rawValue) {
            Button(item.title, systemImage: item.symbol) { item.run(review) }
                .disabled(!item.applies(review))
                .help(item.title)
        }
    }

    private func format(_ item: FormatItem) -> some CustomizableToolbarContent {
        ToolbarItem(id: item.rawValue) {
            Button(item.title, systemImage: item.symbol) { review?.command(item.rawValue) }
                .disabled(review?.onFront != true)
                .help(item.title)
        }
    }
}

/// Study ▸ Infinite Review as a button in the lower-left corner of the study
/// window, on the line of the Flip and answer buttons, as tall as they are.
/// The place follows MiniPlayer's row of controls in Music (Use Music
/// MiniPlayer on Mac), which ends with Repeat, the toggle for what happens
/// after the last song; Pilcrow puts it in the lower-left corner. As
/// MiniPlayer's toggles over the album art, it shows its state by showing or
/// hiding its background shape (Human Interface Guidelines, Toggles: the
/// difference must be obvious, not only a color): off, a bare ∞; on, the ∞ on
/// Liquid Glass in the accent color. VoiceOver reads its title, Infinite Review. The symbol is set
/// in a line of text (Text's init with an Image), where SF Symbols align with
/// the system font (Human Interface Guidelines, SF Symbols), so the button is
/// as tall as Flip's line of text; an image on its own is only as tall as the
/// flat ∞ glyph, 22 points against 28.
private struct InfiniteReviewToggle: View {
    @Bindable var model: CollectionModel

    var body: some View {
        Toggle(isOn: $model.infiniteReview) {
            Label { Text("Infinite Review") } icon: { Text(Image(systemName: "infinity")) }
        }
        .toggleStyle(ShapeToggleStyle())
        .labelStyle(.iconOnly)
        .controlSize(.large)
        .help("Infinite Review")
    }
}

/// The answer timer of the card on screen, as Anki's reviewer shows it when the
/// card's preset has Show Answer Timer on (qt/aqt/data/web/js/reviewer-bottom.ts):
/// minutes and seconds counted from when the card is shown, stopping at the
/// preset's Maximum Answer Seconds. In the lower-right corner, opposite
/// Infinite Review, it looks as that button does while it is off, a bare label
/// the size of a glass button with it, in the color of ordinary text (the
/// user's choice; Anki turns it red once it stops). The label is in the
/// system font, as a large control's is (NSFont.systemFontSize(for: .large) is
/// the system font size), with digits of one width, so it doesn't shift as
/// it counts, and it takes the size of its widest time, so it stays in place.
private struct AnswerTimerView: View {
    let review: ReviewModel

    var body: some View {
        if let timer = review.answerTimer {
            TimelineView(.periodic(from: timer.start, by: 1)) { context in
                let text = ReviewModel.AnswerTimer.text(timer.seconds(at: context.date))
                Self.sized(ReviewModel.AnswerTimer.text(timer.options.maxSecs)) {
                    Text(text)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Answer Timer")
                .accessibilityValue(text)
            }
        }
    }

    /// The timer at the most the preset counts, for the margins' width.
    static var widest: some View {
        sized(ReviewModel.AnswerTimer.text(IRDecks.maxAnswerSeconds)) { EmptyView() }
    }

    /// A label in the size of a hidden glass button with the widest time, as
    /// ShapeToggleStyle sizes Infinite Review.
    private static func sized(_ widest: String, @ViewBuilder label: () -> some View) -> some View {
        Button {} label: { Text(widest) }
            .buttonStyle(.glass)
            .controlSize(.large)
            .hidden()
            .overlay { label() }
            .monospacedDigit()
            .foregroundStyle(.primary)
    }
}

/// A toggle that is a button with its label: on Liquid Glass in the accent
/// color while it is on (the prominent glass button style, as the user chose;
/// the Human Interface Guidelines allow color on Liquid Glass for status
/// indicators, Color: Liquid Glass color), with no shape while it is off (the borderless
/// style; the glass style draws its shape even with Glass.identity). The two
/// styles differ in size, so the button takes the size of a hidden glass
/// button with the same label, and the label stays in place: the size follows
/// the system's glass button, with no numbers of Pilcrow's own. The whole of
/// that size takes clicks in both states. A custom style, as SwiftUI's
/// ToggleStyle describes them.
private struct ShapeToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {} label: { configuration.label }
            .buttonStyle(.glass)
            .hidden()
            .accessibilityHidden(true)
            .overlay { toggle(configuration) }
    }

    @ViewBuilder private func toggle(_ configuration: Configuration) -> some View {
        let button = Button { configuration.isOn.toggle() } label: {
            configuration.label
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        if configuration.isOn {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderless)
        }
    }
}
