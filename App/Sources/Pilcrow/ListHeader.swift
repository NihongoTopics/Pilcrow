import AnkiCore
import SwiftUI

/// The list's name and under it what the page lists (SidebarItem.unit), or a document's title and under
/// it its subject and classification, with the Study button under them, over the largest image
/// (DocumentImage) of the document the right pane shows (on a document's page,
/// the document's), as Music sets an artist's name over their picture. Clicking
/// a document's title deselects its paragraph cards. The header is the same height with an image or without, so it
/// doesn't change size as its image changes with the document on the right; a
/// name of more than two lines ends in an ellipsis (the standard truncation,
/// Text fields and truncationMode(_:)). No Progress, Comprehension or Health is
/// under a name: they are in the columns of the documents' rows, and in Show
/// Statistics.
/// Over a picture the text is dark or light, whichever reads on the picture's
/// color (HeaderPicture), as Music's pages turn light or dark with their
/// artwork's color whatever the Mac's appearance; with none, the title stands
/// on the column's own background.
struct ListHeader: View {
    /// How far the title and the button are set in from the column's edges: as
    /// far as a row of an inset list is (measured on macOS 27). The picture isn't.
    static let insets = EdgeInsets(top: 14, leading: 16, bottom: 4, trailing: 16)
    /// A list's header's height: two thirds of a document's page's, so the lists get the room.
    static let height: CGFloat = 161
    /// A document's page's header's height, with room for two lines of title
    /// and the classification and subject. A column too narrow for those in a
    /// line makes it taller.
    static let documentHeight: CGFloat = 250

    var height: CGFloat = Self.height
    let title: String
    /// A dossier's name in a field, in place of its title, while it is typed (DossierNaming).
    var nameField: DossierNameField? = nil
    /// What the page lists, or a document's classification and subject.
    var subtitle: [String] = []
    /// A document's leeches, for the mark before its title (LeechMark).
    var leeches = 0
    /// Whether the document's cards are still being read: the Study button is dimmed then.
    var loading = false
    /// The document to take the image from.
    let imageDocument: IRDocument?
    /// Clicking the title.
    var action: (() -> Void)? = nil
    /// None in Tiers.
    let study: StudyButton?

    @Environment(\.colorScheme) private var colorScheme
    /// The picture, and the document it is for, so another document's isn't
    /// shown while this one's is read.
    @State private var loaded: (id: String?, picture: DocumentImage.Picture?)?
    private var picture: DocumentImage.Picture? { loaded?.id == imageDocument?.id ? loaded?.picture : nil }
    /// The height of the title, the line under it and the button, which stand on the picture's color.
    @State private var textHeight: CGFloat = 0

    var body: some View {
        // The document's book face (bookCSS), at the Large Title size;
        // Japanese falls back to Hiragino Mincho, as on the page.
        let font = Font.custom("IowanOldStyle-Bold", size: 26, relativeTo: .largeTitle)
        let name = Text(title)
            .font(font)
            .lineLimit(2)
            .truncationMode(.tail)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                // Only the name shows the document, not the row or the button under it.
                if let nameField {
                    // The title as it is, but for the field's caret and selection, as Reminders' list title.
                    nameField
                        .font(font)
                        .textFieldStyle(.plain)
                } else if let action {
                    // A document's title, after the leeches' mark, on the title's first line.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        LeechMark(leeches: leeches)
                            .font(.title2)
                        name
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .onTapGesture(perform: action)
                            // The whole title, which two lines may cut short (an expansion tooltip: Entering data).
                            .help(title)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Deselects the paragraph cards")
                            .accessibilityAction(.default, action)
                    }
                } else {
                    name
                }
                // On one line if it fits, with Music's divider between them, as its album header has
                // "R&B/Soul · 2024 · Lossless"; else one under another, so no name breaks in two.
                if !subtitle.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Text(subtitle.joined(separator: " · "))
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(subtitle.indices, id: \.self) { Text(subtitle[$0]) }
                        }
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(subtitle.joined(separator: ", "))
                }
            }
            if let study { study.disabled(loading) }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .padding(Self.insets)
        .environment(\.colorScheme, picture.map { $0.isDark ? .dark : .light } ?? colorScheme)
        .background {
            if let picture {
                HeaderPicture(picture: picture, textHeight: textHeight + 20 + Self.insets.bottom)
            }
        }
        .task(id: imageDocument?.id) {
            var picture: DocumentImage.Picture?
            if let imageDocument { picture = await DocumentImage.picture(for: imageDocument) }
            loaded = (imageDocument?.id, picture)
        }
    }
}

/// A header's picture, drawn as Music draws an artist's at the top of their
/// page: whole and sharp at the top, across the column and up under the
/// toolbar, whose own bar, as SwiftUI draws it, is over it on every page
/// (Junichi's choice), within the header and nowhere else (not under the
/// sidebar: the Human Interface Guidelines ask that only of a full-screen
/// background, Layout); then blurring more and more toward the title, and
/// turning into the picture's own color behind the title and the button, so
/// that they read on it whatever the picture shows. Music's color fills its
/// whole page; here it turns into the column's own background at the foot of
/// the header, so that the list under it looks the same whichever document is
/// chosen.
private struct HeaderPicture: View {
    let picture: DocumentImage.Picture
    /// The height, from the bottom, that stands on the color alone: the title
    /// and what is under it.
    let textHeight: CGFloat

    /// How far above the title the picture starts to blur.
    private static let blurRise: CGFloat = 36
    /// How far above the title the color starts to show.
    private static let colorRise: CGFloat = 24
    /// The foot of the header, under the Study button, where the color turns
    /// into the column's background.
    private static let foot: CGFloat = 24

    var body: some View {
        GeometryReader { header in
            // In a scroll view, though it never scrolls, as the toolbar's background is a scroll view's
            // edge effect: so the picture has it whatever is beside it. Without, the toolbar loses its
            // background once the preview shows another web page (macOS 27, a bare split view too).
            ScrollView { layers(in: header.size) }
                .scrollDisabled(true)
                .scrollEdgeEffectStyle(.hard, for: .top)
        }
        .ignoresSafeArea(edges: .top)
        .accessibilityHidden(true)
    }

    private func layers(in size: CGSize) -> some View {
        let image = Image(decorative: picture.image, scale: 1)
        let (red, green, blue) = picture.color
        // Heights from the top, and the gradients' stops as fractions of the whole.
        let title = max(0, size.height - textHeight)
        let solid = size.height - Self.foot
        let colorStart = max(0, title - Self.colorRise)
        let blurStart = max(0, title - Self.blurRise)
        func at(_ y: CGFloat) -> CGFloat { size.height > 0 ? min(1, max(0, y / size.height)) : 0 }
        func ramp(from top: CGFloat, to bottom: CGFloat, _ from: Color = .clear, _ to: Color = .black) -> LinearGradient {
            LinearGradient(
                stops: [.init(color: from, location: at(top)), .init(color: to, location: at(bottom))],
                startPoint: .top, endPoint: .bottom)
        }
        return ZStack {
            image.resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
            image.resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .blur(radius: 24, opaque: true)
                .mask(ramp(from: blurStart, to: solid))
            Color(.sRGB, red: red, green: green, blue: blue)
                .mask(ramp(from: colorStart, to: solid))
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .mask(ramp(from: size.height - Self.foot, to: size.height, .black, .clear))
    }
}

/// The Study button under a list's or a document's title, for the choices it
/// has (BrowserModel.studyChoices), as the Play button was in Keynote's
/// toolbar: a click studies the cards of the choice it shows; its menu has the
/// choices (All, New and Review on the Today page, New and Review on a
/// document's page), and choosing one studies those cards at once and makes it
/// the button's choice (Pull-down buttons). Pull-down buttons asks for three
/// items or more because people have to open the menu before they can do
/// anything; this button does its choice with a click, so two are enough. With
/// one choice, Review, it is a plain button. A choice with nothing to study is
/// dimmed. SwiftUI's Menu with a primary action: the click is the primary
/// action, the menu is on the indicator.
struct StudyButton: View {
    @Bindable var browser: BrowserModel
    let page: BrowserModel.SidebarItem
    let study: (StudySource) -> Void

    var body: some View {
        let choices = BrowserModel.studyChoices(for: page)
        let choice = browser.studyChoice(for: page)
        Group {
            if choices.count > 1 {
                Menu {
                    ForEach(choices, id: \.self) { option in
                        Button(option.title) { start(option) }
                            .disabled(!browser.canStudy(option))
                    }
                } label: {
                    label(choice)
                } primaryAction: {
                    start(choice)
                }
                .menuStyle(.button)
            } else {
                Button { start(choice) } label: { label(choice) }
                    .disabled(!browser.canStudy(choice))
            }
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .help("Study \(choice.title)")
        .accessibilityLabel("Study \(choice.title)")
    }

    /// Its choice, after the play symbol.
    private func label(_ choice: BrowserModel.StudyChoice) -> some View {
        Label(choice.title, systemImage: "play.fill")
            .labelStyle(.titleAndIcon)
    }

    private func start(_ choice: BrowserModel.StudyChoice) {
        if let source = browser.choose(choice) { study(source) }
    }
}
