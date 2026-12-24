import AppKit
import CodexAgent
import Observation
import RefillCore
import RefillPanel
import RefillRuntime

/// Holds the parts together: the list, Codex, the Mac, and what is on screen. Decides nothing.
@MainActor
@Observable
final class AppModel {
    private(set) var snapshot: Runner.Snapshot
    /// What the user has chosen. Only the interface changes it, so this is always the newest there is.
    private(set) var settings: RefillCore.Settings
    private(set) var health: [Agent: AgentHealth]
    private(set) var isLookingAround = false
    private(set) var notifications = Notifier.Permission.notAsked
    private(set) var loginItem = LoginItem.Status.off
    /// The last use of the test button.
    private(set) var test: TestRun?
    let texts: Texts
    /// Opens the setup or the settings, whichever comes next.
    @ObservationIgnored var showSettings: () -> Void = {}

    @ObservationIgnored private var runner: Runner?
    @ObservationIgnored private var codex: CodexConnector?
    @ObservationIgnored private var finder: CodexFinder?
    @ObservationIgnored private var log: EventLog?
    @ObservationIgnored private var lock: StoreLock?
    @ObservationIgnored private var saved: (store: Store, contents: Store.Contents)?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var blocks: [Agent: Block] = [:]
    @ObservationIgnored private var keepAwake: KeepAwake?
    /// In the order in which they were pressed.
    @ObservationIgnored private let wishes = AsyncStream.makeStream(of: Event.self)
    @ObservationIgnored private lazy var notifier = Notifier(texts: texts) { [weak self] press in
        switch press {
        case .button(let button, let id, let conversation): self?.press(button, id, conversation)
        case .settings: self?.showSettings()
        }
    }

    /// Shows a list without doing anything. `load` and `start` bring it to life.
    init(texts: Texts, snapshot: Runner.Snapshot = Runner.Snapshot(), health: [Agent: AgentHealth] = [:]) {
        self.texts = texts
        self.snapshot = snapshot
        self.health = health
        settings = snapshot.settings
    }

    /// Reads the list and the settings, and listens to clicks on notifications. To be done before the app has finished
    /// launching: macOS drops the click that has opened the app when nobody is there to take it.
    func load(from folder: URL) throws {
        let store = try Store(folder: folder)
        lock = try store.lock()
        let contents = try store.load(now: Date())
        saved = (store, contents)
        settings = contents.settings
        snapshot = Runner.Snapshot(state: contents.state, settings: contents.settings)
        _ = notifier
    }

    func start() async {
        guard let (store, contents) = saved else { return }
        let log = EventLog(folder: store.folder)
        log.add(AppInfo.summary)
        self.log = log

        let finder = CodexFinder(
            clientVersion: AppInfo.version, home: CodexHome(), apps: { await CodexApp.paths() }, report: { log.add($0) }
        )
        self.finder = finder
        let codex = CodexConnector(
            home: CodexHome(), codex: { await finder.command() },
            open: { url, isInBackground in await CodexApp.open(url, isInBackground: isInBackground) }
        )
        self.codex = codex
        let message = Texts.isChinese ? ContinueMessage.chinese : ContinueMessage.english
        // Streams, so that what comes first is also shown first.
        let (snapshots, changed) = AsyncStream.makeStream(of: Runner.Snapshot.self)
        let (notices, noticed) = AsyncStream.makeStream(of: Notice.self)
        let sensors = MacSensors { [wishes] in wishes.continuation.yield(.tick) }
        let runner = Runner(
            contents: contents, store: store, connectors: [codex],
            hooks: .init(
                surroundings: { sensors.surroundings }, message: { _ in message }, notify: { noticed.yield($0) }, changed: { changed.yield($0) },
                log: { log.add($0) }
            )
        )
        self.runner = runner
        keepAwake = KeepAwake()
        show(await runner.snapshot)

        tasks = [
            Task { [weak self] in for await snapshot in snapshots { self?.show(snapshot) } },
            Task { [weak self] in for await notice in notices { self?.show(notice) } },
            Task { await codex.follow() },
        ]
        // Not waited for, because the first time the user has to answer.
        if settings.setUpAt != nil { Task { await askForNotifications() } }
        // Another tool may be at work. Nothing is sent before that is known.
        await lookAround()
        await runner.start(with: blocks)
        tasks.append(Task { [wishes] in for await wish in wishes.stream { await runner.handle(wish) } })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5 * 60))
                await self?.lookAround()
            }
        })
    }

    // MARK: - From the interface

    func send(_ event: Event) { wishes.continuation.yield(event) }

    func change(_ edit: (inout RefillCore.Settings) -> Void) {
        edit(&settings)
        send(.changeSettings(settings))
        updateBlocks()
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

    /// The end of the first setup. From now on, conversations that stop are continued.
    func finishSetup(opensAtLogin: Bool) {
        change { $0.setUpAt = $0.setUpAt ?? Date() }
        if opensAtLogin { setLoginItem(true) }
        Task { await askForNotifications() }
    }

    func setLoginItem(_ isOn: Bool) {
        LoginItem.set(isOn)
        loginItem = LoginItem.status
    }

    /// Does nothing when the user has answered before.
    func askForNotifications() async {
        await notifier.ask()
        notifications = await notifier.permission()
    }

    /// Says what would be left behind. Nothing continues any more, unless the user stays after all: `.setQuitting(false)`.
    func prepareToQuit(within limit: Duration) async -> Runner.Leftover? {
        test?.cancel()
        return await runner?.prepareToQuit(within: limit)
    }

    // MARK: - When something seems wrong

    /// Gets the sheet of the test button ready. Nothing is sent before the user has chosen a conversation.
    func prepareTest(of agent: Agent) async {
        guard let codex, let runner, let log, test?.isRunning != true else { return }
        let message = Texts.isChinese ? ContinueMessage.chineseTest : ContinueMessage.englishTest
        let idle = await codex.idleConversations().filter { snapshot.state.isFree($0.id, of: agent) }
        test = TestRun(agent, conversations: Array(idle.prefix(20))) { conversation, isWanted, report in
            await runner.test(message, in: conversation.id, of: agent, isWanted: isWanted) {
                log.add($0, conversation: conversation.id)
                report($0)
            }
        }
    }

    /// Everything somebody else needs to find out what went wrong.
    var logReport: String {
        guard let log else { return "" }
        return log.report(about: AppInfo.summary, health: health, snapshot: snapshot)
    }

    // MARK: - The Mac

    /// Looks again at everything that can change while nobody tells us.
    func lookAround() async {
        guard runner != nil, let finder else { return }
        isLookingAround = true
        health = [.codex: await finder.health(), .antigravity: AgentHealth(.notSupportedYet)]
        isLookingAround = false
        updateBlocks()
        loginItem = LoginItem.status
        notifications = await notifier.permission()
    }

    private func updateBlocks() {
        for (agent, health) in health {
            let block = health.block(agent, settings)
            guard block != blocks[agent] else { continue }
            blocks[agent] = block
            send(.blocked(agent, block))
            if let block, block != .missing, settings.setUpAt != nil, settings.notifiesAttention {
                notifier.show(NoticeText(block, agent, texts: texts), about: nil)
            }
        }
    }

    private func show(_ new: Runner.Snapshot) {
        snapshot = new
        // On battery, sleeping is more important than being on time.
        keepAwake?.isOn = new.needsAwake && new.isOnPower
    }

    private func show(_ notice: Notice) {
        notifier.show(NoticeText(notice, settings: settings, now: Date(), texts: texts), about: notice.stop)
    }
}

extension AppInfo {
    static var version: String { value("CFBundleShortVersionString") }

    /// For the log.
    static var summary: String {
        #if arch(arm64)
        let processor = "Apple silicon"
        #else
        let processor = "Intel"
        #endif
        return "\(name) \(version) (\(value("CFBundleVersion"))), macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(processor)"
    }

    private static func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "0" }
}

extension Texts {
    /// In the language macOS has picked for this app.
    static var current: Texts { Texts(language: Bundle.main.preferredLocalizations.first ?? "en") }
    static var isChinese: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true }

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
