/// A Codex version such as `0.180.0-alpha.5`. The part after the dash is ignored when comparing.
public struct CodexVersion: Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let description: String

    /// The first release with `codex queue`.
    public static let oldestSupported = CodexVersion(major: 0, minor: 149, patch: 0)

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
        description = "\(major).\(minor).\(patch)"
    }

    /// Finds the version in the output of `codex --version`.
    public init?(output: String) {
        for word in output.split(whereSeparator: \.isWhitespace) {
            let numbers = word.prefix { $0 != "-" && $0 != "+" }.split(separator: ".", omittingEmptySubsequences: false)
            guard numbers.count == 3,
                  let major = Int(numbers[0]), let minor = Int(numbers[1]), let patch = Int(numbers[2])
            else { continue }
            self.major = major
            self.minor = minor
            self.patch = patch
            description = String(word)
            return
        }
        return nil
    }

    public static func < (left: Self, right: Self) -> Bool {
        (left.major, left.minor, left.patch) < (right.major, right.minor, right.patch)
    }

    public static func == (left: Self, right: Self) -> Bool {
        (left.major, left.minor, left.patch) == (right.major, right.minor, right.patch)
    }
}
