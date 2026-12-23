import Foundation
import RefillCore

/// The two files in Application Support: what is waiting, and what the user chose.
public struct Store: Sendable {
    public enum Trouble: Error, Equatable, Sendable {
        /// Written by a newer version. Left alone, or it would lose what it does not know.
        case tooNew(file: String)
        /// Another copy of the app is running.
        case inUse
        case cannotWrite(String)
    }

    public struct Contents: Sendable {
        public var state: State
        public var settings: Settings
        /// The old state could not be read and was put aside.
        public var stateWasBroken: Bool
    }

    public let folder: URL
    private var stateFile: URL { folder.appendingPathComponent("state.json") }
    private var settingsFile: URL { folder.appendingPathComponent("settings.json") }

    public init(folder: URL) throws {
        self.folder = folder
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw Trouble.cannotWrite(String(describing: error))
        }
    }

    public func load(now: Date) throws -> Contents {
        var settings = Settings()
        var stateWasBroken = false
        if let read: Settings = try read(settingsFile, newest: settings.version) { settings = read }

        var state = State()
        if FileManager.default.fileExists(atPath: stateFile.path) {
            if let read: State = try read(stateFile, newest: state.version) {
                state = read
            } else {
                // What was sent before is forgotten, so nothing that stopped before now may be continued unasked.
                // This has to be on disk before the broken file goes, or the next launch would know of neither.
                stateWasBroken = true
                if settings.firstLaunch != nil {
                    settings.firstLaunch = now
                    try save(settings)
                }
                let aside = folder.appendingPathComponent("state.broken-\(Int(now.timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: stateFile, to: aside)
            }
        }
        return Contents(state: state, settings: settings, stateWasBroken: stateWasBroken)
    }

    public func save(_ state: State) throws { try write(state, to: stateFile) }
    public func save(_ settings: Settings) throws { try write(settings, to: settingsFile) }

    /// Held for as long as the returned value lives.
    public func lock() throws -> StoreLock {
        try StoreLock(file: folder.appendingPathComponent("lock"))
    }

    private struct Versioned: Decodable { var version: Int }

    /// Nil when the file is missing or cannot be understood.
    private func read<T: Decodable>(_ file: URL, newest: Int) throws -> T? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let found = try? JSONDecoder().decode(Versioned.self, from: data), found.version > newest {
            throw Trouble.tooNew(file: file.lastPathComponent)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private func write(_ value: some Encodable, to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try DurableFile.write(encoder.encode(value), to: file)
        } catch {
            throw Trouble.cannotWrite(String(describing: error))
        }
    }
}

/// Keeps a second copy of the app from working on the same list.
public final class StoreLock: Sendable {
    private let file: Int32

    fileprivate init(file url: URL) throws {
        file = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Store.Trouble.cannotWrite("lock") }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            throw Store.Trouble.inUse
        }
    }

    deinit { close(file) }
}
