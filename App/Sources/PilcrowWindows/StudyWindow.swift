import AnkiCore
import Foundation

/// The study window (the Mac app's ContentView and ReviewView): the card's page; under it a bar
/// with Infinite Review at the start, Flip or the five answers in the middle and the answer timer at
/// the end; and in the header Source Text, the paragraph commands, the format commands, Create
/// and Bookmark, as the Mac window's toolbar has them.
@MainActor
final class StudyWindow {
    static let shared = StudyWindow()

    let window: NativeWindow
    private let header = ToolbarPane()
    private let bottom = ToolbarPane()
    private let stack = StackPane()
    private let loading = WebView()
    private let done = StatusPage()
    private let failed = StatusPage()
    private let errorPage = StatusPage()
    private var cardName: String?
    private var cardCount = 0
    private var shownReview: ObjectIdentifier?
    private var interceptedKeys: Set<String>?
    private var opened = false
    private var timerText = ""

    private var model: CollectionModel { App.shared.collection }

    private init() {
        window = NativeWindow(title: "Study", width: 1000, height: 700)

        loading.load(html: """
            <!doctype html><meta charset="utf-8"><style>
            :root { color-scheme: light dark; } html, body { margin: 0; height: 100%; background: Canvas; overflow: hidden; }
            body { display: flex; align-items: center; justify-content: center; }
            div { width: 28px; height: 28px; border: 4px solid color-mix(in srgb, CanvasText 40%, transparent);
              border-top-color: transparent; border-radius: 50%; animation: spin 1s linear infinite; }
            @keyframes spin { to { transform: rotate(360deg); } }
            </style><div></div>
            """, baseURL: nil)
        loading.decideNavigation = { [weak self] url, _ in url.scheme == "about" && self?.loading.loaded == false }
        stack.add(loading.widget, name: "loading")
        stack.add(done.widget, name: "done")
        stack.add(failed.widget, name: "failed")
        stack.add(errorPage.widget, name: "error")
        stack.add(BoxPane(.vertical, []), name: "empty")
        stack.visible = "empty"
        failed.show("Couldn’t Show Card", description: "", icon: "\u{E7BA}")
        errorPage.show("Couldn’t Open the Collection", description: "", icon: "\u{E7BA}")

        bottom.isHidden = true
        window.content = BoxPane(.vertical, [(header, .fixed(46)), (stack, .fill), (bottom, .fixed(52))])

        window.onActiveChanged = { [weak self] active in
            guard let self, active else { return }
            Focus.shared.window = .study
            Task { await self.model.followDay() }
        }
        window.onCloseRequest = { [weak self] in
            // Closing hides the window; it comes back with Window ▸ Study or the next study.
            self?.closed()
            self?.window.hide()
            return false
        }
        observe { [weak self] in self?.update() }
        observe { [weak self] in self?.updateHeader() }
        observe { [weak self] in self?.updateBar() }
        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .milliseconds(500))
                StudyWindow.shared.tick()
            }
        }
    }

    func present() {
        if !opened {
            opened = true
            model.studying = true
        }
        window.present()
        // A window closed while it was the active one can come back still active, with no
        // activation to say so; the study commands are then its own at once.
        if window.isActive { Focus.shared.window = .study }
    }

    private func closed() {
        opened = false
        if let review = model.review { Task { await review.finish() } }
        model.studying = false
        if Focus.shared.window == .study { Focus.shared.window = .other }
    }

    // MARK: Header

    private func updateHeader() {
        let actions = Actions.shared
        func button(_ id: String, _ icon: String, _ tip: String) -> ToolbarPane.Item {
            .init(kind: .button, id: id, icon: icon, tooltip: tip, action: id)
        }
        func toggle(_ id: String, _ title: String?, _ icon: String?, _ tip: String, name: String? = nil) -> ToolbarPane.Item {
            .init(kind: .toggle, id: id, title: title ?? "", icon: icon, tooltip: tip, on: actions.isChecked(target: id), action: id,
                  name: name)
        }
        let bookmarked = model.review?.bookmarked == true
        let create = Menu.build { menu in
            menu.item("Cloze", "create-cloze")
            for kind in Commands.createKinds { menu.item(kind.title, "create::\(kind.rawValue)") }
        }
        header.items = [
            toggle("source-text", nil, "Page", "Source Text"),
            button("merge-previous", "Up", "Merge Previous"),
            button("merge-next", "Down", "Merge Next"),
            button("extract", "Cut", "Extract"),
            .init(kind: .spacer, id: "spacer-1"),
            toggle("bold", nil, "Bold", "Bold"),
            toggle("italic", nil, "Italic", "Italic"),
            toggle("underline", nil, "Underline", "Underline"),
            toggle("highlight", "Highlight", nil, "Highlight"),
            toggle("superscript", "x²", nil, "Superscript", name: "Superscript"),
            toggle("subscript", "x₂", nil, "Subscript", name: "Subscript"),
            .init(kind: .spacer, id: "spacer-2"),
            .init(kind: .menuButton(create), id: "create", icon: "Add", tooltip: "Create"),
            .init(kind: .toggle, id: "bookmark", icon: bookmarked ? "SolidStar" : "Bookmarks",
                  tooltip: bookmarked ? "Remove Bookmark" : "Bookmark Card", on: bookmarked, action: "bookmark"),
        ]
    }

    // MARK: Bottom bar

    private func updateBar() {
        let review = model.review
        let phase = review?.phase
        var items: [ToolbarPane.Item] = [
            .init(kind: .toggle, id: "infinite-review", title: "∞", tooltip: "Infinite Review", on: model.infiniteReview,
                  action: "infinite-review", name: "Infinite Review"),
            .init(kind: .spacer, id: "spacer-1"),
        ]
        if phase == .question {
            items.append(.init(kind: .button, id: "flip", title: "Flip", tooltip: "Space", action: "flip"))
        } else if phase == .answer {
            for answer in Answer.allCases {
                items.append(.init(kind: .button, id: answer.action, title: answer.title, tooltip: "Key \(answer.rawValue)",
                                   action: answer.action))
            }
        }
        items.append(.init(kind: .spacer, id: "spacer-2"))
        if review?.answerTimer != nil, bottomShown { items.append(.init(kind: .timer, id: "timer", title: timerText)) }
        bottom.items = items
    }

    private var bottomShown: Bool { !bottom.isHidden }

    private func tick() {
        guard let timerState = model.review?.answerTimer else { return }
        let text = ReviewModel.AnswerTimer.text(timerState.seconds(at: .now))
        guard text != timerText else { return }
        timerText = text
        updateBar()
    }

    // MARK: Card

    /// Space flips and 1–5 answer while the card isn't being edited, as the Mac window's single-key
    /// shortcuts; taken before the page sees them. With the card being edited, nothing is taken.
    private func updateKeys(_ review: ReviewModel) {
        var keys: Set<String> = []
        if !review.editing, review.infoDraft == nil {
            if review.phase == .question { keys = [" "] }
            if review.phase == .answer { keys = ["1", "2", "3", "4", "5"] }
        }
        guard keys != interceptedKeys else { return }
        interceptedKeys = keys
        review.page.web.interceptKeys(keys) { [weak self] key in
            guard let review = self?.model.review else { return }
            if key == " " {
                if review.phase == .question { Task { await review.showAnswer() } }
            } else if review.phase == .answer, let answer = Int(key).flatMap(Answer.init(rawValue:)) {
                Task { await review.give(answer) }
            }
        }
    }

    private func update() {
        let review = model.review
        if let error = model.error {
            errorPage.show("Couldn’t Open the Collection", description: error, icon: "\u{E7BA}")
            stack.visible = "error"
            setControls(false)
            return
        }
        guard let review else {
            stack.visible = "empty"
            setControls(false)
            return
        }
        if shownReview != ObjectIdentifier(review) {
            shownReview = ObjectIdentifier(review)
            interceptedKeys = nil
            if let cardName { stack.remove(name: cardName) }
            cardCount += 1
            let name = "card-\(cardCount)"
            cardName = name
            stack.add(review.page.widget, name: name)
        }
        updateKeys(review)
        let phase = review.phase
        switch phase {
        case .loading:
            stack.visible = "loading"
        case .question, .answer:
            if let cardName, stack.visible != cardName {
                stack.visible = cardName
                // The card's page takes Space and 1–5 (Linux takes them in the window), so it has the keys
                // again after the loading page stood in for it.
                if window.isActive { review.page.web.focus() }
            }
            review.page.show(review.display)
        case .finished:
            if let title = review.source.title {
                done.show("All Done", description: "You’ve gone through \(title).", icon: "\u{E73E}")
            } else {
                done.show("All Done for Today", description: "This deck has no more cards due today.", icon: "\u{E73E}")
            }
            stack.visible = "done"
        case .failed(let message):
            failed.show("Couldn’t Show Card", description: message, icon: "\u{E7BA}")
            stack.visible = "failed"
        }
        setControls(phase != .loading && !phase.failed)
        if let draft = review.infoDraft, InfoDialog.shownDraft != draft.id {
            InfoDialog.show(draft, suggestions: review.infoSuggestions, over: window,
                            cancel: { review.infoDraft = nil }, save: { draft in Task { await review.saveInfo(draft) } })
        }
        if let alert = model.studyAlerts.first, !AlertQueue.showing {
            AlertQueue.show(alert, over: window) { [weak self] in
                if self?.model.studyAlerts.isEmpty == false { self?.model.studyAlerts.removeFirst() }
            }
        }
    }

    private func setControls(_ shown: Bool) {
        if bottom.isHidden == shown {
            bottom.isHidden = !shown
            updateBar()
        }
    }
}
