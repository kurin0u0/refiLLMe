import Foundation

/// Finds lines in a log without reading more than it has to. Codex writes one JSON object per line,
/// and single lines can be many megabytes long, so callers look at the start of a line first.
struct LineScanner {
    struct Line {
        let offset: UInt64
        let length: Int
    }

    enum Failure: Error { case cannotOpen, cannotRead }

    /// Enough to see what kind of line it is.
    static let headLength = 512
    private static let chunk = 1 << 18

    private let file: Int32
    let size: UInt64

    init(path: String) throws {
        file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { throw Failure.cannotOpen }
        var status = stat()
        guard fstat(file, &status) == 0 else {
            Foundation.close(file)
            throw Failure.cannotOpen
        }
        size = UInt64(status.st_size)
    }

    func close() { Foundation.close(file) }

    func read(at offset: UInt64, count: Int) throws -> [UInt8] {
        let wanted = Int(min(UInt64(count), size > offset ? size - offset : 0))
        guard wanted > 0 else { return [] }
        var failed = false
        let bytes = [UInt8](unsafeUninitializedCapacity: wanted) { buffer, filled in
            while filled < wanted {
                let got = pread(file, buffer.baseAddress! + filled, wanted - filled, off_t(offset) + off_t(filled))
                if got < 0, errno == EINTR { continue }
                if got <= 0 { failed = got < 0; break }
                filled += got
            }
        }
        if failed { throw Failure.cannotRead }
        return bytes
    }

    func head(of line: Line) throws -> [UInt8] {
        try read(at: line.offset, count: min(line.length, Self.headLength))
    }

    func whole(_ line: Line) throws -> Data {
        Data(try read(at: line.offset, count: line.length))
    }

    /// Complete lines between two offsets, last one first, until `body` returns false.
    /// A last line without its newline is still being written and is left out.
    func backward(from start: UInt64 = 0, to end: UInt64, _ body: (Line) throws -> Bool) throws {
        // `lineEnd` is where the line in progress ends, its newline not included.
        var lineEnd: UInt64?
        var position = end
        while position > start {
            let from = position - min(UInt64(Self.chunk), position - start)
            let bytes = try read(at: from, count: Int(position - from))
            guard bytes.count == Int(position - from) else { return }
            var index = bytes.count
            while index > 0 {
                index -= 1
                guard bytes[index] == UInt8(ascii: "\n") else { continue }
                let newline = from + UInt64(index)
                if let end = lineEnd, end > newline + 1 {
                    guard try body(Line(offset: newline + 1, length: Int(end - newline - 1))) else { return }
                }
                lineEnd = newline
            }
            position = from
        }
        if let end = lineEnd, end > start { _ = try body(Line(offset: start, length: Int(end - start))) }
    }

    /// Complete lines from an offset on, first one first. Returns where the next line will start.
    func forward(from start: UInt64, _ body: (Line) throws -> Void) throws -> UInt64 {
        var lineStart = start
        var position = start
        while position < size {
            let bytes = try read(at: position, count: Self.chunk)
            guard !bytes.isEmpty else { break }
            for (index, byte) in bytes.enumerated() where byte == UInt8(ascii: "\n") {
                let newline = position + UInt64(index)
                if newline > lineStart { try body(Line(offset: lineStart, length: Int(newline - lineStart))) }
                lineStart = newline + 1
            }
            position += UInt64(bytes.count)
        }
        return lineStart
    }
}
