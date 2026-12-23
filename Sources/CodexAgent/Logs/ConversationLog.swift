import Foundation
import RefillCore

/// What a log says about its newest turn. Read once from the end, then kept up to date from what is appended.
struct ConversationLog: Sendable {
    /// Give up looking for the start of a turn after this much, rather than read a huge log to the top.
    static let farthestBack: UInt64 = 256 << 20

    private(set) var last: TurnMark?
    /// The newest quota figures. Codex also writes lines without figures, which say nothing.
    private(set) var windows: [LimitWindow] = []
    /// What the newest turn may do. Never taken from an earlier turn: the user can change it in between.
    private(set) var access: Access = .unreadable
    private var next: UInt64 = 0

    init(path: String) throws {
        let scanner = try LineScanner(path: path)
        defer { scanner.close() }
        try readBackward(scanner)
    }

    /// Reads what was added since. Starts over when the file is shorter than before.
    mutating func update(path: String) throws {
        let scanner = try LineScanner(path: path)
        defer { scanner.close() }
        guard scanner.size >= next else {
            last = nil
            windows = []
            access = .unreadable
            try readBackward(scanner)
            return
        }
        next = try scanner.forward(from: next) { line in
            guard let kind = LineKind(head: try scanner.head(of: line)) else { return }
            let data = try scanner.whole(line)
            switch kind {
            case .turnStarted, .turnCompleted, .turnAborted:
                guard var mark = LogParser.turn(data, kind: kind) else { return }
                if let known = last, known.id == mark.id {
                    mark.takeBeginning(from: known)
                } else {
                    access = .unreadable
                }
                last = mark
            case .tokenCount:
                let found = LogParser.windows(data)
                if !found.isEmpty { windows = found }
            case .turnContext:
                let context = LogParser.context(data)
                if context.turn == nil || context.turn == last?.id { access = context.access }
            }
        }
        // The figures for this stop were written before we started listening.
        if last?.end == .outOfQuota, windows.isEmpty { try readBackward(scanner) }
    }

    private mutating func readBackward(_ scanner: LineScanner) throws {
        var end: UInt64?
        var needsStart = true
        let limit = scanner.size > Self.farthestBack ? scanner.size - Self.farthestBack : 0
        var mark: TurnMark?
        var newestWindows: [LimitWindow] = []
        /// Down to the start of the newest turn, newest first.
        var contexts: [(turn: String?, access: Access)] = []

        try scanner.backward(from: limit, to: scanner.size) { line in
            if end == nil { end = line.offset + UInt64(line.length) + 1 }
            guard let kind = LineKind(head: try scanner.head(of: line)) else { return true }
            switch kind {
            case .turnStarted, .turnCompleted, .turnAborted:
                guard let found = LogParser.turn(try scanner.whole(line), kind: kind) else { return true }
                if let known = mark {
                    if found.id == known.id { mark?.takeBeginning(from: found) }
                    needsStart = false
                } else {
                    mark = found
                    needsStart = found.end != .running
                }
            case .tokenCount where newestWindows.isEmpty:
                newestWindows = LogParser.windows(try scanner.whole(line))
            case .turnContext where mark == nil || needsStart:
                contexts.append(LogParser.context(try scanner.whole(line)))
            case .tokenCount, .turnContext:
                break
            }
            // The quota figures only matter for a stop, and can be from an earlier turn.
            let needsWindows = newestWindows.isEmpty && mark?.end == .outOfQuota
            return mark == nil || needsStart || needsWindows
        }
        last = mark
        windows = newestWindows
        access = contexts.first { $0.turn == nil || $0.turn == mark?.id }?.access ?? .unreadable
        next = end ?? 0
    }

    /// The first line can hold long instructions, so it is read piece by piece.
    static func head(path: String) throws -> SessionHead? {
        let scanner = try LineScanner(path: path)
        defer { scanner.close() }
        var data = Data()
        var offset: UInt64 = 0
        while offset < min(scanner.size, 16 << 20) {
            let bytes = try scanner.read(at: offset, count: 1 << 16)
            guard !bytes.isEmpty else { return nil }
            if let end = bytes.firstIndex(of: UInt8(ascii: "\n")) {
                data.append(contentsOf: bytes[..<end])
                return SessionHead(line: data)
            }
            data.append(contentsOf: bytes)
            offset += UInt64(bytes.count)
        }
        return nil
    }
}
