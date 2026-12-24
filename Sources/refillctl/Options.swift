import Foundation

/// `--name value` pairs.
struct Options {
    private var values: [String: String] = [:]

    init?(_ arguments: ArraySlice<String>) {
        var rest = arguments
        while let name = rest.popFirst() {
            guard name.hasPrefix("--"), let value = rest.popFirst() else { return nil }
            values[String(name.dropFirst(2))] = value
        }
    }

    subscript(name: String) -> String? { values[name] }
}

/// Runs a command with the link and `background` or `front`, in place of opening it.
struct Opener: Sendable {
    var command: String

    init?(command: String?) {
        guard let command else { return nil }
        self.command = command
    }

    func open(_ url: URL, isInBackground: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = [url.absoluteString, isInBackground ? "background" : "front"]
        try? process.run()
    }
}
