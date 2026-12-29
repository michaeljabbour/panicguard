import AppKit
import TheGuardCore

/// What the Feedback panel remembers and does. The views only draw it.
/// It never sends anything: it opens GitHub's own page, filled in, and later reads what became of it.
@MainActor final class FeedbackDesk: ObservableObject {
    enum Tab: Hashable { case new, yours }
    enum Looking { case idle, asking, unreachable }
    @Published var showing = false
    @Published var atMenu = false
    var presentAtMenu: (() -> Void)?
    var dismissMenu: (() -> Void)?
    func beginAtMenu() {
        guard let presentAtMenu else { begin(); return }
        browserFailed = false; tab = .new; preview = false
        atMenu = true; showing = true; presentAtMenu(); look()
    }
    @Published var tab = Tab.new
    @Published var kind = FeedbackKind.problem
    @Published var text = "" { didSet { if text != oldValue { same = Feedback.alike(text, issues).first } } }
    @Published var system = true
    /// Read once, when it's switched on, so what was shown is still what goes a few minutes later.
    @Published private(set) var weekly: String?
    private var weekTask: Task<Void, Never>?
    @Published var week = false {
        didSet {
            weekTask?.cancel(); weekly = nil
            guard week else { return }
            let recorder = watch?.recorder
            weekTask = Task { [weak self] in
                let summary = await Task.detached(priority: .utility) {
                    Weekly.summary(recorder?.samples(since: Date().addingTimeInterval(-604800)) ?? [])
                }.value
                if !Task.isCancelled { self?.weekly = summary }
            }
        }
    }
    var preparing: Bool { week && weekly == nil }
    @Published var hour = false { didSet { if hour != oldValue { past = hour ? Feedback.hour(watch?.recorder?.samples(since: Date().addingTimeInterval(-3600)) ?? []) : nil } } }
    @Published var preview = false                       // showing word for word what goes
    @Published private(set) var reading: String?         // the code of an agent's report being read
    @Published private(set) var same: GitHubIssue?       // someone may have said this
    @Published private(set) var book = FeedbackBook()
    @Published private(set) var looking = Looking.idle

    @Published var browserFailed = false
    private weak var watch: Watch?
    private let demo: Bool, file: URL?, github: GitHub, launch: (URL) -> Bool
    private let disk = DispatchQueue(label: "theguard.feedback", qos: .utility)
    private var issues: [GitHubIssue] = [], asked = Date.distantPast, code = Feedback.code(), mine: (FeedbackKind, String)?, past: String?

    /// `github` and `open` are replaced in tests, so nothing there can reach GitHub.
    init(_ w: Watch, github: GitHub = GitHub(), open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        watch = w; demo = w.demo; file = w.demo ? nil : w.folder.appendingPathComponent("feedback.json")
        self.github = w.demo ? GitHub { _ in nil } : github; self.launch = w.demo ? { _ in true } : open
        if let file, let d = try? Data(contentsOf: file), let b = try? JSONDecoder().decode(FeedbackBook.self, from: d) { book = b }
    }

    // MARK: writing

    var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var systemLine: String { demo ? "TheGuard 0.5.4, macOS 15.2, 16 GB" : Feedback.system(version: Watch.version) }
    /// Exactly what goes, as it fits. The page is made from this and so is the preview.
    var note: FeedbackNote {
        let details = [system ? systemLine : nil, weekly].compactMap { $0 }.joined(separator: "\n\n")
        return FeedbackNote(kind: kind, text: text, system: details.isEmpty ? nil : details, hour: past, agent: reading.flatMap { book[$0]?.note.agent }, code: reading ?? code).fitted
    }
    func begin(about a: AlertItem? = nil) {
        if let a, empty { text = a.plainly + ": " }
        browserFailed = false; tab = .new; preview = false; appear()
    }
    func showYours() { tab = .yours; appear() }
    private func appear() { watch?.openFeedback(); showing = true; look() }
    func close() {
        let dismiss = atMenu
        week = false; atMenu = false; showing = false; preview = false
        if reading != nil { putBack() }
        if dismiss { dismissMenu?() }
    }

    /// Opens GitHub with everything filled in. The person sends it there.
    @discardableResult private func open(_ url: URL) -> Bool {
        browserFailed = !GitHub.mayOpen(url) || !launch(url)
        return !browserFailed
    }
    func send() {
        guard !empty, !preparing else { return }
        if week && !preview { preview = true; return }
        let n = note
        guard open(n.address) else { return }
        book.add(FeedbackReport(n)); save()
        if reading != nil { putBack() } else { text = ""; kind = .problem; code = Feedback.code() }
        week = false; hour = false; preview = false; tab = .yours; asked = .distantPast        // so coming back asks at once
    }
    func again(_ r: FeedbackReport) { open(r.note.address); asked = .distantPast }
    func see(_ r: FeedbackReport) { if let n = r.number { open(GitHub.page(n)) } }
    func meToo() { guard let i = same else { return }; _ = book.join(i); save(); open(GitHub.page(i.number)) }
    var joined: Bool { same.map { i in book.reports.contains { $0.number == i.number } } ?? false }
    func remove(_ r: FeedbackReport) { book.remove(r.id); save() }

    // MARK: what agents wrote

    func received(_ q: Line.Request, by who: String) -> Reply {
        if q.verb == "feedback_status" { return .feedback(book) }
        guard let k = FeedbackKind(rawValue: q.kind ?? "") else { return Reply(false, "invalid", "The kind is problem, idea or question.") }
        guard let watch, !watch.alerts.contains(where: \.expires) else { return Reply(false, "busy", "The person is already being asked something. Try again shortly.") }
        switch book.ask(k, q.text ?? "", by: who, system: systemLine) {
        case .no(let why): return Reply(false, "refused", why)
        case .new(let r): save(); watch.show(.report(r.id), Words.wantsToReport(r), icon: Watch.bundle(named: who)); return .asked(r)
        }
    }
    /// Puts it where the person can read all of it, change it and send it. Their own unfinished words are kept for afterwards.
    func read(_ code: String) {
        guard let r = book[code] else { return }
        if reading == nil { mine = (kind, text) }
        week = false; reading = code; kind = r.note.kind; text = r.note.text; system = true; hour = false; begin()
    }
    func decline(_ code: String) { book.decline(code); save(); watch?.note("You chose not to send a report"); if reading == code { putBack(); tab = .yours } }
    private func putBack() { reading = nil; (kind, text) = mine ?? (.problem, ""); mine = nil }

    // MARK: what came of it

    /// When Feedback is opened, and once a day while something is open. Never more than once a minute.
    func look() {
        guard looking != .asking, Date().timeIntervalSince(asked) > 60 else { return }
        Task { await ask() }
    }
    func daily() async { if book.following() { await ask() } }
    func ask() async {
        guard looking != .asking else { return }; looking = .asking; asked = Date()
        guard let a = await FeedbackBook.ask(github, about: book) else { looking = demo ? .idle : .unreachable; return }
        issues = a.issues; same = Feedback.alike(text, issues).first
        let news = book.take(a); looking = .idle; save()
        // Whoever is reading them already sees it.
        if !(showing && tab == .yours) { for n in news { watch?.show(.reply(n.code), n.message) } }
    }
    private func save() {
        guard let file, let d = try? JSONEncoder().encode(book) else { return }
        disk.async { try? d.write(to: file, options: .atomic); chmod(file.path, 0o600) }
    }

    /// For pictures and checks.
    func pretend(_ b: FeedbackBook, issues i: [GitHubIssue] = [], reading r: String? = nil) { book = b; issues = i; reading = r; same = Feedback.alike(text, i).first }
    func settled() { disk.sync {} }
}

extension Watch { func reported(_ q: Line.Request, by who: String) -> Reply { feedback.received(q, by: who) } }
