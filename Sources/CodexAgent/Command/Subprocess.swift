import Foundation

/// A running command with its input and output, and an end that comes at the latest when the time is up.
///
/// Reading is done by plain blocking threads. `FileHandle.readabilityHandler` now and then misses the end
/// of the output of a quick command on Linux, and then nobody would ever stop waiting.
final class Subprocess: @unchecked Sendable {
    enum End: Equatable, Sendable {
        case exited(Int32)
        /// Stopped by a signal, ours or somebody else's.
        case killed
    }

    /// Output, line by line, until the command closes it or has ended.
    let lines: AsyncStream<Data>
    private let process = Process()
    private let input = Pipe()
    private let complaints = Complaints()
    /// Over when all of them have been read.
    private let complaining: AsyncStream<Void>
    private let end: AsyncStream<End>
    private var watchdog: Task<Void, Never>?

    /// Writing to a command that has already quit must be an error, not the end of this program.
    private static let ignoreBrokenPipes: Void = { signal(SIGPIPE, SIG_IGN) }()

    /// Throws when the command could not be started at all.
    init(_ path: String, _ arguments: [String], environment: [String: String]? = nil, limit: Duration) throws {
        _ = Self.ignoreBrokenPipes
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // On a Mac, setting it to nil starts the command with nothing at all instead of what this program has.
        if let environment { process.environment = environment }
        // The folder this program was started in can be gone or on a slow disk.
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let (lines, line) = AsyncStream.makeStream(of: Data.self)
        let (complaining, silent) = AsyncStream.makeStream(of: Void.self)
        let (end, ended) = AsyncStream.makeStream(of: End.self)
        self.lines = lines
        self.complaining = complaining
        self.end = end
        process.terminationHandler = { process in
            ended.yield(process.terminationReason == .exit ? .exited(process.terminationStatus) : .killed)
            ended.finish()
            // Something the command left behind can hold on to its output. Do not wait for that.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                line.finish()
                silent.finish()
            }
        }
        try Self.withSignals { try process.run() }

        Thread.detachNewThread {
            var rest = Data()
            Self.read(output.fileHandleForReading) { new in
                rest.append(new)
                guard let last = rest.lastIndex(of: UInt8(ascii: "\n")) else { return }
                for found in rest[..<last].split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
                    line.yield(Data(found))
                }
                rest = Data(rest[(last + 1)...])
            }
            if !rest.isEmpty { line.yield(rest) }
            line.finish()
        }
        Thread.detachNewThread { [complaints] in
            Self.read(errors.fileHandleForReading) { complaints.add($0) }
            silent.finish()
        }
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: limit) } catch { return }
            await self?.kill()
        }
    }

    deinit { watchdog?.cancel() }

    func write(_ data: Data) throws { try input.fileHandleForWriting.write(contentsOf: data) }

    func closeInput() { try? input.fileHandleForWriting.close() }

    /// The beginning of what the command wrote to its error output, once it has written everything.
    func complaint() async -> String {
        for await _ in complaining {}
        return complaints.text
    }

    func waitForEnd() async -> End {
        for await end in end {
            watchdog?.cancel()
            return end
        }
        return .killed
    }

    /// Asks it to quit, and insists two seconds later.
    func kill() async {
        guard process.isRunning else { return }
        process.terminate()
        let patience = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < patience {
            try? await Task.sleep(for: .milliseconds(20))
            if !process.isRunning { return }
        }
        #if canImport(Darwin)
        Darwin.kill(process.processIdentifier, SIGKILL)
        #else
        Glibc.kill(process.processIdentifier, SIGKILL)
        #endif
    }

    /// Reads to the end.
    private static func read(_ handle: FileHandle, _ use: (Data) -> Void) {
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            #if canImport(Darwin)
            let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
            #else
            let count = Glibc.read(handle.fileDescriptor, &buffer, buffer.count)
            #endif
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return }
            use(Data(buffer[..<count]))
        }
    }

    /// Background threads block most signals, and a command started from one inherits that:
    /// it would never notice that it is asked to quit.
    private static func withSignals<Result>(_ body: () throws -> Result) rethrows -> Result {
        var none = sigset_t()
        var before = sigset_t()
        sigemptyset(&none)
        pthread_sigmask(SIG_SETMASK, &none, &before)
        defer { pthread_sigmask(SIG_SETMASK, &before, nil) }
        return try body()
    }
}

/// Keeps the first few lines of trouble and drops the rest.
private final class Complaints: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func add(_ new: Data) {
        lock.withLock { if data.count < 4096 { data.append(new.prefix(4096)) } }
    }

    var text: String {
        lock.withLock { String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}

/// Runs a command to its end.
enum Command {
    enum Result: Equatable, Sendable {
        case ended(status: Int32, output: String, complaint: String)
        /// It took too long or was stopped from outside.
        case cutShort
        case notStarted(String)
    }

    /// - Parameter most: About as many bytes of output are kept. The rest is read, and dropped.
    static func run(
        _ path: String, _ arguments: [String], environment: [String: String]? = nil, limit: Duration, most: Int = 1 << 20
    ) async -> Result {
        let command: Subprocess
        do {
            command = try Subprocess(path, arguments, environment: environment, limit: limit)
        } catch {
            return .notStarted((error as NSError).localizedDescription)
        }
        command.closeInput()
        // Read all of it: some commands fail when nobody listens to them.
        var output = Data()
        for await line in command.lines {
            if output.count < most { output.append(line + [UInt8(ascii: "\n")]) }
        }
        switch await command.waitForEnd() {
        case .exited(let status):
            return .ended(status: status, output: String(decoding: output, as: UTF8.self), complaint: await command.complaint())
        case .killed:
            return .cutShort
        }
    }
}
