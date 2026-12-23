import Foundation

/// Enough to notice that a file has changed.
struct FileStamp: Equatable, Sendable {
    var size: Int64
    var modified: Date

    init?(path: String) {
        var status = stat()
        guard stat(path, &status) == 0, status.st_mode & S_IFMT == S_IFREG else { return nil }
        size = Int64(status.st_size)
        #if canImport(Darwin)
        let time = status.st_mtimespec
        #else
        let time = status.st_mtim
        #endif
        modified = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
    }
}

/// The logs, `sessions/<year>/<month>/<day>/rollout-<time>-<conversation>.jsonl`.
enum SessionFiles {
    static func isLog(_ name: some StringProtocol) -> Bool {
        name.hasPrefix("rollout-") && name.hasSuffix(".jsonl")
    }

    /// All logs written to since a date. A folder's date says when its conversations began,
    /// not when they were last used, so every folder is looked at.
    static func changed(since date: Date, in folder: String) -> [String: FileStamp] {
        var found: [String: FileStamp] = [:]
        func visit(_ folder: String, depth: Int) {
            for name in names(in: folder) {
                let path = folder + "/" + name
                if depth < 3 {
                    visit(path, depth: depth + 1)
                } else if isLog(name), let stamp = FileStamp(path: path), stamp.modified >= date {
                    found[path] = stamp
                }
            }
        }
        visit(folder, depth: 0)
        return found
    }

    private static func names(in folder: String) -> [String] {
        guard let stream = opendir(folder) else { return [] }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            if !name.hasPrefix(".") { names.append(name) }
        }
        return names
    }
}

/// The names the desktop app shows. Not every conversation has one.
struct NameIndex: Sendable {
    private var stamp: FileStamp?
    private var names: [String: String] = [:]

    mutating func refresh(path: String) {
        let new = FileStamp(path: path)
        guard new != stamp else { return }
        stamp = new
        names = [:]
        guard let data = FileManager.default.contents(atPath: path) else { return }
        struct Entry: Decodable {
            var id: String
            var thread_name: String?
        }
        for line in data.split(separator: UInt8(ascii: "\n")) {
            // The last line for a conversation is the current name.
            guard let entry = try? JSONDecoder().decode(Entry.self, from: line) else { continue }
            names[entry.id] = entry.thread_name
        }
    }

    /// The name, or else the folder the conversation works in.
    func title(of conversation: String, folder: String?) -> String {
        if let name = names[conversation]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        if let folder, let last = folder.split(separator: "/").last { return String(last) }
        return "Codex"
    }
}
