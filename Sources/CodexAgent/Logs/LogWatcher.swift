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
    private var isCaughtUp = false
    #if os(macOS)
    private var watch: FolderWatch?
    #endif

    init(home: CodexHome, interval: Duration = .seconds(30), now: @escaping @Sendable () -> Date = { Date() }) {
        self.home = home
        self.interval = interval
        self.now = now
        reader = LogReader(home: home)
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
            while !Task.isCancelled {
                await self?.scan()
                try? await Task.sleep(for: interval)
            }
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

    private func scan() {
        reader.scan(now: now()).forEach { report.yield($0) }
        if !isCaughtUp {
            isCaughtUp = true
            report.yield(.caughtUp)
        }
    }

    private func check(_ paths: [String]) {
        reader.check(paths).forEach { report.yield($0) }
    }
}
