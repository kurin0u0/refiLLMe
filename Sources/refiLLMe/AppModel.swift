import AppKit
import CodexAgent
import Observation
import RefillCore
import RefillPanel
import RefillRuntime

/// Holds the parts together: the list, Codex, and what is on screen. Decides nothing.
@MainActor
@Observable
final class AppModel {
    private(set) var snapshot: Runner.Snapshot
    let texts: Texts

    @ObservationIgnored private var runner: Runner?
    @ObservationIgnored private var lock: StoreLock?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private lazy var notifier = Notifier(texts: texts) { [weak self] button, id, conversation in
        self?.press(button, id, conversation)
    }

    /// Shows a list without doing anything. `start` brings it to life.
    init(texts: Texts, snapshot: Runner.Snapshot = Runner.Snapshot()) {
        self.texts = texts
        self.snapshot = snapshot
    }

    func start(folder: URL) async throws {
        let store = try Store(folder: folder)
        lock = try store.lock()
        let contents = try store.load(now: Date())

        let finder = CodexFinder(clientVersion: AppInfo.version) { await CodexApp.paths() }
        let codex = CodexConnector(
            home: CodexHome(), codex: { await finder.command() },
            open: { url, isInBackground in await CodexApp.open(url, isInBackground: isInBackground) }
        )
        let message = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? ContinueMessage.chinese : ContinueMessage.english
        // Streams, so that what comes first is also shown first.
        let (snapshots, changed) = AsyncStream.makeStream(of: Runner.Snapshot.self)
        let (notices, noticed) = AsyncStream.makeStream(of: Notice.self)
        let runner = Runner(
            contents: contents, store: store, connectors: [codex],
            hooks: .init(message: { _ in message }, notify: { noticed.yield($0) }, changed: { changed.yield($0) })
        )
        self.runner = runner
        snapshot = await runner.snapshot

        tasks = [
            // The first time, this waits until the user has answered.
            Task { [notifier] in await notifier.start() },
            Task { [weak self] in for await snapshot in snapshots { self?.snapshot = snapshot } },
            Task { [weak self] in for await notice in notices { self?.show(notice) } },
            Task { await codex.follow() },
        ]
        await runner.start()
    }

    // MARK: - From the interface

    func send(_ event: Event) {
        guard let runner else { return }
        Task { await runner.handle(event) }
    }

    func press(_ button: RowButton, _ id: StopID, _ conversation: String) {
        if let event = button.event(for: id) {
            send(event)
        } else {
            open(conversation)
        }
    }

    func open(_ conversation: String) {
        guard let url = CodexConnector.link(to: conversation, quietly: false) else { return }
        CodexApp.open(url, isInBackground: false)
    }

    private func show(_ notice: Notice) {
        guard let text = NoticeText(notice, settings: snapshot.settings, now: Date(), texts: texts) else { return }
        notifier.show(text, about: notice.stop)
    }
}

extension AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
}

extension Texts {
    /// In the language macOS has picked for this app.
    static var current: Texts { Texts(language: Bundle.main.preferredLocalizations.first ?? "en") }

    init(language: String) {
        // Weekdays in the language of the app, 12 or 24 hours as the user has chosen.
        var components = Locale.Components(locale: .autoupdatingCurrent)
        components.languageComponents = Locale.Language.Components(identifier: language)
        self.init(
            file: Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language),
            locale: Locale(components: components)
        )
    }
}
