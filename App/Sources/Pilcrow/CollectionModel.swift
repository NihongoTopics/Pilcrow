import AnkiCore
import Foundation
import Observation

/// What the study window studies.
enum StudySource: Equatable {
    /// Anki's queue for IR2: Today's All, and what the study window studies when Pilcrow opens it at launch.
    case queue
    /// The cards a list in the browser gives its Study button, studied as
    /// Anki's Custom Study studies cards: in a filtered deck, the Custom Study Session.
    case cards(StudyList)
    /// Collection's Review, studied as a list's cards are, read as the session
    /// starts (IRStore.collectionReviewCardIDs): Collection's Study button, and
    /// where Infinite Review goes on to when the cards run out.
    case collectionReview

    /// What the cards are, for the study window to say when it is done; nil for Anki's queue.
    var title: String? {
        switch self {
        case .queue: nil
        case .cards(let list): list.title
        case .collectionReview: "the review cards of Collection"
        }
    }
}

struct StudyList: Equatable {
    let cardIDs: [Int64]
    /// What the cards are, for the study window to say when it is done: "the new cards of “Title”".
    let title: String
}

/// Pilcrow's collection and the deck being studied.
@MainActor
@Observable
final class CollectionModel {
    /// Pilcrow's collection folder, as an Anki profile folder: the collection,
    /// created empty if it isn't there, and its media folder beside it.
    static let folder = URL.applicationSupportDirectory.appending(path: "Pilcrow")
    static let collectionURL = folder.appending(path: "collection.anki2")
    static let media = IRMediaFolder(folder.appending(path: "collection.media"))
    /// Where Copy PBIR Decks backs the collection up first.
    static let backups = folder.appending(path: "Backups")

    /// The deck Pilcrow studies: IR2, which holds the Tiers, studied as if it
    /// were selected in Anki, so cards come from every Tier (IRDecks).
    private(set) var deck: Anki_Decks_DeckNameId?
    /// Pilcrow's decks by name: IR2 and its Tiers.
    private(set) var deckIDs: [String: Int64] = [:]
    /// Why the collection couldn't be opened, until it can be.
    private(set) var error: String?
    /// Whether the study window is open. Studying starts when it opens and
    /// ends when it closes, so the Study menu applies only while it is open.
    var studying = false {
        didSet {
            guard studying != oldValue else { return }
            if studying {
                startReview()
            } else {
                // Closing the study window ends studying, and the next session is Anki's queue unless chosen otherwise.
                let (left, wasCustom) = (review, source != .queue)
                review = nil
                // Alerts the study window didn't show go to the browser's.
                alerts += studyAlerts
                studyAlerts = []
                source = .queue
                emptying = wasCustom
                Task {
                    // The paragraph and fields written on the card are saved first, by the card's model,
                    // which holds its page until then.
                    await left?.finish()
                    // A list chosen meanwhile empties the session itself, as it is built.
                    if wasCustom, source == .queue { await emptyCustomStudy() } else { emptying = false }
                }
            }
        }
    }
    /// The study window's card; nil while it is closed.
    private(set) var review: ReviewModel? {
        willSet { if let review { sourceText = review.sourceText } }
    }
    /// View ▸ Source Text as the last session left it: it stays on from one
    /// session to the next until Pilcrow quits, as in the add-on until Anki closes.
    @ObservationIgnored private var sourceText = false
    /// What the study window studies, or will when it opens.
    private(set) var source = StudySource.queue
    /// IR2's documents and notes, for the browser; nil until the collection is open.
    private(set) var store: IRStore?
    /// What the browser window shows, for as long as Pilcrow runs, whether or not the window is open.
    @ObservationIgnored private(set) lazy var browser = BrowserModel(collection: self)
    /// How many imports are under way.
    private(set) var importing = 0
    /// The File menu's dialogs, shown over the browser (FileDialogs): Import
    /// Document…'s panel, Import from URL…'s alert, Copy PBIR Decks' question,
    /// and the alerts that tell of a failed import or a copy, one after another.
    var choosingDocuments = false
    var askingForAddress = false
    var copyToConfirm: CopyDirection?
    /// Anki's profiles, when Copy PBIR Decks asks, and the one to copy from or to.
    var copyProfiles: [String] = []
    var copyProfile = ""
    var alerts: [AlertText] = []
    /// The study window's alerts, one after another: a save of the card shown that failed
    /// (the fields written with Create, Get Info).
    var studyAlerts: [AlertText] = []

    struct AlertText: Error {
        let title: String
        var message = ""
    }
    /// What Settings ▸ Sidebar leaves out of the browser's sidebar, kept from one launch to the next.
    var hiddenSidebarItems = BrowserModel.SidebarOption.savedHidden {
        didSet {
            BrowserModel.SidebarOption.saveHidden(hiddenSidebarItems)
            browser.keepSelectionShown()
        }
    }
    /// The sections of the browser's sidebar that are collapsed, kept from one launch to the next, as
    /// Finder keeps its sidebar's; those collapsed rather than those expanded, so a section starts expanded.
    var collapsedSidebarSections = BrowserModel.SidebarOption.saved("collapsedSidebarSections") {
        didSet { BrowserModel.SidebarOption.save(collapsedSidebarSections, "collapsedSidebarSections") }
    }
    /// Settings ▸ General's study settings, the collection's (IRStudySettings):
    /// read as it opens, and written as they change, so a copy takes them to
    /// Anki and another Mac. The study window follows a change in Postpone
    /// Automatically at once, from its next answer, and the decks a change in
    /// the multiplier.
    var studySettings = IRStudySettings() {
        didSet {
            guard studySettings != oldValue else { return }
            if studySettings != Self.media.studySettings {
                try? Self.media.setStudySettings(studySettings)
            }
            review?.autoPostpone = autoPostpone
            // Once the day's limits are written; opening the collection writes them itself.
            if day != nil, studySettings.baseMultiplier != oldValue.baseMultiplier
                || studySettings.healthExponent != oldValue.healthExponent {
                // One write after another, so the last multiplier is the one the decks keep.
                limitsWrite = Task { [previous = limitsWrite] in
                    await previous?.value
                    await applyLimits()
                }
            }
        }
    }
    private var limitsWrite: Task<Void, Never>?
    /// The study limit multiplier's base, α, 0 or more, and Health exponent, β, a whole number from 0 to 99.
    var baseMultiplier: Decimal {
        get { studySettings.baseMultiplier }
        set { studySettings.baseMultiplier = max(newValue, 0) }
    }
    var healthExponent: Int {
        get { studySettings.healthExponent }
        set { studySettings.healthExponent = min(max(newValue, 0), 99) }
    }
    /// The collection's Health as today began, as its statistics show it,
    /// kept with the day so that the day's limits stay as they began; nil
    /// until the collection has opened.
    private(set) var dayHealth: Int?
    /// Today's study limit multiplier, α × H^β (StudyLimits.multiplier),
    /// which scales every Tier's daily limits.
    var multiplier: Decimal {
        StudyLimits.multiplier(base: baseMultiplier, health: dayHealth ?? 100, exponent: healthExponent)
    }
    /// Study ▸ Infinite Review, kept from one launch to the next: when the
    /// study window's cards run out, it goes on to Collection's Review. Turned
    /// on while the window shows All Done, it goes on at once.
    var infiniteReview = UserDefaults.standard.bool(forKey: "infiniteReview") {
        didSet {
            UserDefaults.standard.set(infiniteReview, forKey: "infiniteReview")
            goOn()
        }
    }

    /// Infinite Review, once the study window's cards have run out:
    /// Collection's Review, unless that is what ran out, or another session
    /// has been chosen meanwhile.
    private func goOn() {
        guard infiniteReview, let review, review.phase == .finished, review.source == source,
            source != .collectionReview
        else { return }
        study(.collectionReview)
    }
    /// Settings ▸ General's Postpone Automatically: each condition on or off,
    /// and its number, Health from 1% to 100%, leeches from 1 to 999.
    var postponesBelowHealth: Bool {
        get { studySettings.postponesBelowHealth }
        set { studySettings.postponesBelowHealth = newValue }
    }
    var postponeHealth: Int {
        get { studySettings.postponeHealth }
        set { studySettings.postponeHealth = min(max(newValue, 1), 100) }
    }
    var postponesWithLeeches: Bool {
        get { studySettings.postponesWithLeeches }
        set { studySettings.postponesWithLeeches = newValue }
    }
    var postponeLeeches: Int {
        get { studySettings.postponeLeeches }
        set { studySettings.postponeLeeches = min(max(newValue, 1), 999) }
    }
    var autoPostpone: IRAutoPostpone { studySettings.autoPostpone }
    /// The studied deck's subdecks' limits from their deck options.
    private(set) var baseLimits: [Int64: DailyLimits] = [:]
    /// Each deck's cards left to study today (StudyLimits.today), as of the
    /// last time they were read: with the limits, and when Settings ▸ General
    /// shows them.
    private(set) var dayCounts: [Int64: DayCounts] = [:]
    /// Anki's day, which begins at its Next Day Starts At hour (4 a.m.), once the
    /// collection is open and today's limits are written; nil while it is closed.
    /// What is read for today is read again as it changes: the browser's lists
    /// and Statistics, which it keys.
    private(set) var day: UInt32?
    /// Waits for each new day while the collection is open.
    @ObservationIgnored private var days: Task<Void, Never>?

    private var backend: Backend?

    /// Opens the collection when the browser first appears, as Pilcrow opens.
    func openAtLaunch() async {
        guard !launched else { return }
        launched = true
        await open()
    }

    @ObservationIgnored private var launched = false

    func open() async {
        error = nil
        do {
            // Anki's own strings (intervals, "Answer Card") in the app's language.
            let backend = try Backend(preferredLanguages: Bundle.main.preferredLocalizations)
            try FileManager.default.createDirectory(at: Self.media.url, withIntermediateDirectories: true)
            let store = IRStore(backend: backend, media: Self.media)
            let collection = Self.collectionURL
            let today: UInt32
            (deckIDs, today) = try await inBackground {
                try backend.openCollection(at: collection)
                // Cards left in the Custom Study Session (if Pilcrow stopped while studying a list) go home.
                try ReviewSession(backend: backend).emptyCustomStudy()
                try store.setUpNotetypes()
                return (try IRDecks.ensure(backend), try backend.schedTimingToday().daysElapsed)
            }
            self.backend = backend
            self.store = store
            // The collection's own, before today's limits are written with them.
            studySettings = Self.media.studySettings
            deck = deckIDs[IRDecks.root].map { id in .with { $0.id = id; $0.name = IRDecks.root } }
            try await readHealth(of: today, store)
            await applyLimits()
            day = today
            waitForDays(backend)
            // The study window may be restored before the collection is open.
            if studying { startReview() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Each new day, as it begins: Anki's limits for today are the day's
    /// own, so a new day needs them written again, whether or not a window
    /// of Pilcrow's becomes the key window. The wait is on the continuous
    /// clock, which counts while the Mac sleeps, so a day that began
    /// meanwhile is seen as it wakes.
    private func waitForDays(_ backend: Backend) {
        days?.cancel()
        days = Task {
            while let next = try? await inBackground({ try backend.schedTimingToday().nextDayAt }) {
                // Cancelled as the collection closes.
                do { try await Task.sleep(for: .seconds(max(Double(next) - Date.now.timeIntervalSince1970, 1))) } catch { return }
                await followDay()
            }
        }
    }

    /// The day's Health, today's limits, and then the day, if a new one has
    /// begun since they were written. Also run as a window becomes the key
    /// window (DayWhenActive), for a clock or time zone that changed meanwhile.
    func followDay() async {
        guard let backend, let store, let day,
            let today = try? await inBackground({ try backend.schedTimingToday().daysElapsed }),
            today != day
        else { return }
        do {
            try await readHealth(of: today, store)
        } catch {
            alerts.append(AlertText(title: "Couldn’t read the collection’s Health", message: error.localizedDescription))
        }
        await applyLimits()
        self.day = today
    }

    /// The collection's Health as `today` began: as Pilcrow read it earlier
    /// that day, or read now, the first time the collection is open on it.
    private func readHealth(of today: UInt32, _ store: IRStore) async throws {
        let kept = UserDefaults.standard.dictionary(forKey: "dayHealth")
        if kept?["day"] as? Int == Int(today), let health = kept?["health"] as? Int {
            dayHealth = health
            return
        }
        let health = try await inBackground { try store.collectionProgress().health }
        UserDefaults.standard.set(["day": Int(today), "health": health], forKey: "dayHealth")
        dayHealth = health
    }

    /// Today's limits, scaled by the multiplier. Run as the collection opens,
    /// as each day begins and as α or β changes.
    func applyLimits() async {
        guard let backend, let deck else { return }
        let (limits, multiplier) = (StudyLimits(backend: backend, parentID: deck.id), multiplier)
        do {
            (baseLimits, dayCounts) = try await inBackground {
                try limits.apply(multiplier)
                return (try limits.base(), try limits.today())
            }
        } catch {
            alerts.append(AlertText(title: "Couldn’t set today’s study limits", message: error.localizedDescription))
        }
        // Tiers' new cards come at the new limits.
        browser.scheduleTiers()
        // A deck that was done for today may have cards again; a list of cards is done.
        if review?.phase == .finished, source == .queue { startReview() }
    }

    /// Reads each deck's cards left to study today again.
    func readDayCounts() async {
        guard let backend, let deck else { return }
        let limits = StudyLimits(backend: backend, parentID: deck.id)
        if let counts = try? await inBackground({ try limits.today() }) {
            dayCounts = counts
        }
    }

    /// Studies `source` from now on; the caller opens the study window, or
    /// brings it to the front. A window already studying is cleared and
    /// starts on the new cards, even the same ones again: the card on screen
    /// is left (its paragraph and fields saved) for the first of them. Of
    /// several asked for while that card is left, the last one is studied.
    func study(_ source: StudySource) {
        self.source = source
        guard studying, let review else { return }
        studyRequests += 1
        let request = studyRequests
        Task {
            await review.finish()
            guard self.review === review, request == studyRequests else { return }
            // Building the next session empties the deck first; Anki's queue needs it emptied here.
            if source == .queue { await emptyCustomStudy() }
            guard request == studyRequests else { return }
            startReview()
        }
    }

    @ObservationIgnored private var studyRequests = 0

    /// Whether a list's cards are studied, in the Custom Study Session, so
    /// they aren't in IR2's queue (in Anki, a filtered deck's cards are
    /// studied only there) and the browser leaves Today as it was until the
    /// session ends.
    var inCustomStudy: Bool { (studying && source != .queue) || emptying }
    private var emptying = false

    /// Studying a list of cards ends: they go back to their decks (Anki's
    /// Empty), so IR2's queue and Today are as they would be in Anki.
    private func emptyCustomStudy() async {
        guard let backend else { return }
        let session = ReviewSession(backend: backend)
        emptying = true
        defer { emptying = false }
        do {
            try await inBackground { try session.emptyCustomStudy() }
        } catch {
            alerts.append(AlertText(title: "Couldn’t return the cards to their Tiers", message: error.localizedDescription))
        }
    }

    private func startReview() {
        guard let backend, let store, let deck else {
            review = nil
            return
        }
        let review = ReviewModel(
            session: ReviewSession(backend: backend), store: store, deckID: deck.id, source: source,
            autoPostpone: autoPostpone, sourceText: sourceText,
            report: { [weak self] alert in self?.reportStudyFailure(alert) },
            finished: { [weak self] in self?.goOn() })
        self.review = review
        Task { await review.start() }
    }

    /// A save of the study window's card failed: an alert in the study window
    /// while it is open, as TextEdit shows on a document's window that it
    /// couldn't be saved; else over the browser, as a failed import is told
    /// (the study window closed while the card was saved).
    private func reportStudyFailure(_ alert: AlertText) {
        if studying { studyAlerts.append(alert) } else { alerts.append(alert) }
    }

    /// Imports files and web pages one after another, telling the user of each one that couldn't be;
    /// then the browser opens the page of the last one imported.
    func importDocuments(_ urls: [URL]) async {
        var last: String?
        for url in urls {
            switch await importDocument(from: url) {
            case .success(let id): last = id
            case .failure(let alert): alerts.append(alert)
            }
        }
        guard let last else { return }
        await browser.reload()
        browser.open(.document(last))
    }

    /// Imports a file or web page as an IR2 document into Tier 8, one new card
    /// per paragraph in reading order (DocumentImport). Returns its ID, or
    /// why it couldn't be imported, to tell the user.
    private func importDocument(from url: URL) async -> Result<String, AlertText> {
        // A title of a line or two, as Alerts asks: a page by its site, as Safari's "Safari Can't Open
        // the Page" leaves its address to the message.
        let title = url.isFileURL ? "Couldn’t import “\(url.lastPathComponent)”"
            : "Couldn’t import the page from \(url.host() ?? "the web")"
        guard let store, let tier = IRDecks.tiers.last, let deckID = deckIDs[tier] else {
            return .failure(AlertText(title: title, message: "No collection is open."))
        }
        importing += 1
        defer { importing -= 1 }
        do {
            let prepared = try await DocumentImport.prepare(url)
            let docID = try await inBackground {
                let docID = try store.importDocument(
                    html: prepared.html, paragraphs: prepared.paragraphs, images: prepared.images,
                    source: prepared.source, deckID: deckID)
                if let info = prepared.info { try store.setInfo(info, of: docID) }
                return docID
            }
            return .success(docID)
        } catch {
            return .failure(AlertText(title: title, message: error.localizedDescription))
        }
    }

    /// Anki's folder, which holds a folder for each of Anki's profiles.
    static let ankiFolder = URL.applicationSupportDirectory.appending(path: "Anki2")

    struct CopyDecksFailure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    enum CopyDirection {
        case fromAnki, toAnki
    }

    /// File ▸ Copy PBIR Decks from Anki… and to Anki…: asks before copying,
    /// with Anki's profiles to choose from when it has more than one, the
    /// one Anki had open last chosen to start with.
    func askToCopy(_ direction: CopyDirection) {
        let (names, latest) = DeckCopy.profiles(in: Self.ankiFolder)
        copyProfiles = names
        copyProfile = latest ?? ""
        copyToConfirm = direction
    }

    /// File ▸ Copy PBIR Decks from Anki… and to Anki…: the Tier decks of
    /// Anki's PBIR deck replace Pilcrow's, or the other way round, with the
    /// document files, after both collections are backed up (DeckCopy). Anki
    /// must be closed; Pilcrow's collection is closed meanwhile, and opened
    /// again after.
    func copyDecks(_ direction: CopyDirection, profile: String) async throws -> DeckCopy.Summary {
        guard !profile.isEmpty else { throw CopyDecksFailure(message: "Anki has no collection in \(Self.ankiFolder.path).") }
        let anki = DeckCopy.Place(
            name: "Anki", collection: Self.ankiFolder.appending(path: "\(profile)/collection.anki2"), root: "PBIR")
        let ir = DeckCopy.Place(name: "Pilcrow", collection: Self.collectionURL, root: IRDecks.root)
        let (source, target) = direction == .fromAnki ? (anki, ir) : (ir, anki)
        let backups = Self.backups
        // The paragraph and the fields written on the card on screen are saved first, so the copy has them.
        if let review { await review.finish() }
        close()
        // Nothing that needs the collection applies meanwhile.
        deck = nil
        let result = await inBackground { Result { try DeckCopy.run(from: source, to: target, backups: backups) } }
        await open()
        return try result.get()
    }

    /// Closes the collection so SQLite writes everything back to the file.
    func close() {
        // Also when the study window has just closed, before its cards were back.
        if let backend { try? ReviewSession(backend: backend).emptyCustomStudy() }
        review = nil
        store = nil
        days?.cancel()
        day = nil
        try? backend?.closeCollection(Anki_Collection_CloseCollectionRequest())
        backend = nil
    }
}
