import Foundation
import RefillCore
import Testing
@testable import RefillPanel

@Suite struct TextsTests {
    @Test("Every text is there in both languages, and nothing is left over", arguments: Language.allCases)
    func complete(language: Language) throws {
        let strings = try language.strings()
        #expect(Set(strings.keys) == Set(Texts.Key.allCases.map(\.rawValue)))
        #expect(strings.allSatisfy { !$0.value.isEmpty })
    }

    @Test("Both languages have the same placeholders")
    func placeholders() throws {
        let (english, chinese) = (try Language.english.strings(), try Language.chinese.strings())
        func names(_ text: String?) -> Set<String> {
            Set((text ?? "").split(separator: "{", omittingEmptySubsequences: false).dropFirst().map { String($0.prefix { $0 != "}" }) })
        }
        for key in Texts.Key.allCases {
            #expect(names(english[key.rawValue]) == names(chinese[key.rawValue]), "\(key.rawValue)")
        }
    }

    @Test("A time says as much as is needed", arguments: [
        (0, "4:40 PM", "16:40"), (1, "Thu 4:40 PM", "周四 16:40"), (-2, "Mon 4:40 PM", "周一 16:40"), (9, "Jan 22 at 4:40 PM", "1月22日 16:40"),
    ])
    func times(days: Double, english: String, chinese: String) throws {
        let date = noon + days * 86400 + 4 * 3600 + 40 * 60
        func plain(_ text: String) -> String { text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " at", with: "") }
        #expect(plain(Language.english.texts.time(date, now: noon)) == plain(english))
        #expect(Language.chinese.texts.time(date, now: noon) == chinese)
    }

    @Test("What is left is rounded up", arguments: [
        (-5, "1 min"), (1, "1 min"), (61, "2 min"), (3540, "59 min"), (3541, "1 h"), (3601, "1 h 1 min"), (86400, "1 d 0 h"), (200_000, "2 d 7 h"),
    ])
    func durations(seconds: Double, expected: String) throws {
        #expect(Language.english.texts.duration(seconds) == expected)
    }
}
