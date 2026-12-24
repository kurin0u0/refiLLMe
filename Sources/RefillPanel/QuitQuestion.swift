import RefillCore
import RefillRuntime

/// What to ask before quitting.
public struct QuitQuestion: Equatable, Sendable {
    public var title: String
    public var text: String
    public var quit: String
    public var stay: String

    /// Nil when quitting changes nothing, because no conversation waits.
    public init?(_ snapshot: Runner.Snapshot, texts: Texts) {
        guard snapshot.state.records.contains(where: \.isUnderWay) else { return nil }
        self.init(title: texts(.quitTitle), text: texts(.quitText), quit: texts(.quit), stay: texts(.cancel))
    }

    /// Everything has been tried, and this is still left.
    public init(_ leftover: Runner.Leftover, texts: Texts) {
        let (title, text): (Texts.Key, Texts.Key) = switch leftover {
        case .message: (.quitMessageTitle, .quitMessageText)
        case .unsavedList: (.quitUnsavedTitle, .quitUnsavedText)
        }
        self.init(title: texts(title), text: texts(text), quit: texts(.quitAnyway), stay: texts(.cancel))
    }

    private init(title: String, text: String, quit: String, stay: String) {
        self.title = title
        self.text = text
        self.quit = quit
        self.stay = stay
    }
}
