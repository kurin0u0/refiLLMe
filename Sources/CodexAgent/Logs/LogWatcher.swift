import Foundation
import RefillCore

/// Follows the logs: right after a change where the system reports it, and at regular intervals in any case.
actor LogWatcher {
    nonisolated let events: AsyncStream<LogEvent>
    private let report: AsyncStream<LogEvent>.Continuation
    private let home: CodexHome
    private let interval: Duration
    private let now: @Sendable () -> Date
    private var reader: LogReader
    private var loop: Task<Void, Never>?
    #if os(macOS)
    private var watch: FolderWatch?
    #endif

    init(
        home: CodexHome, interval: Duration = .seconds(30), now: @escaping @Sendable () -> Date = { Date() },
        open: @escaping @Sendable (String) throws -> ConversationLog = { try ConversationLog(path: $0) }
    ) {
        self.home = home
        self.interval = interval
        self.now = now
        reader = LogReader(home: home, open: open)
        (events, report) = AsyncStream.makeStream(of: LogEvent.self)
    }

    func start() {
        guard loop == nil else { return }
        #if os(macOS)
        watch = FolderWatch(folder: home.sessions) { [weak self] paths in
            Task { await self?.check(paths) }
        }
        #endif
        loop = Task { [weak self, interval] in
            await self?.catchUp()
            while (try? await Task.sleep(for: interval)) != nil { await self?.scan() }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        #if os(macOS)
        watch?.stop()
        watch = nil
        #endif
    }

    func idleConversations() -> [Conversation] { reader.idle }

    /// Nothing is sent before everything has been read, so a log that cannot be read right now gets two more chances.
    /// One that stays that way must not hold up all the others.
    private func catchUp() async {
        for _ in 1...3 {
            scan()
            if reader.hasReadEverything { break }
            try? await Task.sleep(for: min(interval, .seconds(1)))
        }
        report.yield(.caughtUp)
    }

    private func scan() { reader.scan(now: now()).forEach { report.yield($0) } }

    private func check(_ paths: [String]) {
        reader.check(paths).forEach { report.yield($0) }
    }
}
