import Foundation

/// Replaces a file in one step and waits until it is really on the disk.
/// After a power cut there is either the old file or the new one, never half of each.
enum DurableFile {
    struct Failure: Error, CustomStringConvertible {
        let step: String
        let code: Int32
        var description: String { "\(step): \(String(cString: strerror(code)))" }
    }

    static func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(getpid()).tmp")
        unlink(temporary.path)

        let file = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard file >= 0 else { throw Failure(step: "create", code: errno) }
        do {
            try data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let written = systemWrite(file, bytes.baseAddress! + offset, bytes.count - offset)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw Failure(step: "write", code: errno)
                    }
                    offset += written
                }
            }
            try flush(file)
        } catch {
            close(file)
            unlink(temporary.path)
            throw error
        }
        close(file)

        guard rename(temporary.path, url.path) == 0 else {
            let code = errno
            unlink(temporary.path)
            throw Failure(step: "replace", code: code)
        }
        let directory = open(folder.path, O_RDONLY)
        if directory >= 0 {
            try? flush(directory)
            close(directory)
        }
    }

    private static func systemWrite(_ file: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.write(file, bytes, count)
        #else
        Glibc.write(file, bytes, count)
        #endif
    }

    private static func flush(_ file: Int32) throws {
        #if canImport(Darwin)
        // fsync on macOS stops at the drive's cache.
        if fcntl(file, F_FULLFSYNC) == 0 { return }
        #endif
        guard fsync(file) == 0 else { throw Failure(step: "flush", code: errno) }
    }
}
