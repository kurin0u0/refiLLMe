import Foundation

/// Every text people read, looked up in `Resources/<language>.lproj/Localizable.strings`.
/// Placeholders are written as `{name}`, so a translator can put them in any order.
public struct Texts: Sendable {
    public enum Key: String, CaseIterable, Sendable {
        // Sections of the panel
        case sectionAttention = "section.attention"
        case sectionWaiting = "section.waiting"
        case sectionReminders = "section.reminders"
        case sectionRecent = "section.recent"
        case emptyText = "empty.text"

        // The sign over the list
        case headlineNotSetUp = "headline.notSetUp"
        case headlineBlocked = "headline.blocked"
        case headlineAttention = "headline.attention"
        case headlinePaused = "headline.paused"
        case headlineWaiting = "headline.waiting"
        case headlineIdle = "headline.idle"

        // What the hostess of the tea house says to that
        case lineNotSetUp = "line.notSetUp"
        case lineBlocked = "line.blocked"
        case lineAttention = "line.attention"
        case linePaused = "line.paused"
        case lineHeld = "line.held"
        case lineWaiting = "line.waiting"
        case lineReminders = "line.reminders"
        case lineIdle = "line.idle"
        case lineNobody = "line.nobody"

        // Buttons
        case pauseAll = "button.pauseAll"
        case resume = "button.resume"
        case skip = "button.skip"
        case continueNow = "button.continueNow"
        case continueAfterReset = "button.continueAfterReset"
        case dismiss = "button.dismiss"
        case openConversation = "button.open"
        case quit = "button.quit"
        case openHint = "hint.open"
        case continueNowHint = "hint.continueNow"
        case skipHint = "hint.skip"

        // About a conversation
        case agentAndLimit = "row.agentAndLimit"
        case fiveHour = "limit.fiveHour"
        case weekly = "limit.weekly"
        case fullAccessTag = "tag.fullAccess"
        case continues = "status.continues"
        case continuesAbout = "status.continuesAbout"
        case resets = "status.resets"
        case resetsAbout = "status.resetsAbout"
        case hasReset = "status.hasReset"
        case nextInLine = "status.nextInLine"
        case asking = "status.asking"
        case sending = "status.sending"
        case queued = "status.queued"
        case withdrawing = "status.withdrawing"
        case heldPaused = "status.paused"
        case heldOffline = "status.offline"
        case heldLid = "status.lid"
        case heldBlocked = "status.blocked"
        case left = "note.left"
        case estimate = "note.estimate"
        case retryAsking = "note.retryAsking"
        case retrySending = "note.retrySending"

        // How long
        case daysHours = "time.daysHours"
        case hoursMinutes = "time.hoursMinutes"
        case hours = "time.hours"
        case minutes = "time.minutes"

        // Why
        case stoppedBeforeSetup = "reason.stoppedBeforeSetup"
        case unknownOrigin = "reason.unknownOrigin"
        case weeklyReason = "reason.weekly"
        case accessUnreadable = "reason.accessUnreadable"
        case fullAccess = "reason.fullAccess"
        case tooManyInARow = "reason.tooManyInARow"
        case turnedAway = "reason.turnedAway"
        case quotaUnreadable = "reason.quotaUnreadable"
        case conversationUnreadable = "reason.conversationUnreadable"
        case sendFailed = "reason.sendFailed"
        case unclear = "reason.unclear"
        case queuedNotStarted = "reason.queuedNotStarted"
        case mayStillRun = "reason.mayStillRun"

        // What became of it
        case continued = "outcome.continued"
        case continuedTooLate = "outcome.continuedTooLate"
        case continuedByUser = "outcome.continuedByUser"
        case skipped = "outcome.skipped"
        case tooLate = "outcome.tooLate"
        case reminded = "outcome.reminded"

        // Above the list
        case bannerPaused = "banner.paused"
        case bannerNotSaved = "banner.notSaved"
        case bannerOffline = "banner.offline"
        case bannerLid = "banner.lid"
        case bannerNotSetUp = "banner.notSetUp"
        case bannerRival = "banner.rival"
        case bannerMissing = "banner.missing"
        case bannerTooOld = "banner.tooOld"
        case bannerIncompatible = "banner.incompatible"
        case bannerUnchecked = "banner.unchecked"
        case bannerChoose = "button.choose"
        case bannerSetUp = "button.setUp"

        // Before quitting
        case quitTitle = "quit.title"
        case quitText = "quit.text"
        case quitMessageTitle = "quit.messageTitle"
        case quitMessageText = "quit.messageText"
        case quitUnsavedTitle = "quit.unsavedTitle"
        case quitUnsavedText = "quit.unsavedText"
        case quitAnyway = "button.quitAnyway"
        case cancel = "button.cancel"

        // The icon, for VoiceOver
        case iconIdle = "icon.idle"
        case iconWaiting = "icon.waiting"
        case iconAttention = "icon.attention"

        // Notifications
        case noticeWaiting = "notice.waiting"
        case noticeWaitingAbout = "notice.waitingAbout"
        case noticeReminding = "notice.reminding"
        case noticeRemindingReason = "notice.remindingReason"
        case noticeContinued = "notice.continued"
        case noticeAttention = "notice.attention"
        case noticeTooLate = "notice.tooLate"
        case noticeStillExhausted = "notice.stillExhausted"

        // An agent on this Mac
        case agentReady = "agent.ready"
        case agentVersion = "agent.version"
        case agentMissing = "agent.missing"
        case agentMissingDetail = "agent.missingDetail"
        case agentTooOld = "agent.tooOld"
        case agentTooOldDetail = "agent.tooOldDetail"
        case agentIncompatible = "agent.incompatible"
        case agentIncompatibleDetail = "agent.incompatibleDetail"
        case agentUnchecked = "agent.unchecked"
        case agentUncheckedDetail = "agent.uncheckedDetail"
        case agentNotSupportedYet = "agent.notSupportedYet"
        case agentLeftToOther = "agent.leftToOther"
        case agentHasRival = "agent.hasRival"
        case takeOver = "button.takeOver"

        // Another tool that also continues conversations
        case rivalTitle = "rival.title"
        case rivalWhy = "rival.why"
        case rivalByCommand = "rival.byCommand"
        case rivalByMenu = "rival.byMenu"
        case rivalCheckAgain = "button.checkAgain"
        case rivalStillThere = "rival.stillThere"
        case rivalIsOff = "button.isOff"
        case rivalLeave = "button.leave"
        case rivalHarmless = "rival.harmless"
        case undo = "button.undo"
        case copy = "button.copy"

        // The test button
        case testOpen = "button.test"
        case testTitle = "test.title"
        case testText = "test.text"
        case testConversation = "test.conversation"
        case testChoose = "test.choose"
        case testNoConversation = "test.noConversation"
        case testSend = "button.sendTest"
        case testAgain = "button.testAgain"
        case done = "button.done"
        case testStepQuota = "test.stepQuota"
        case testStepSend = "test.stepSend"
        case testStepStart = "test.stepStart"
        case testStepAnswer = "test.stepAnswer"
        case testPassed = "test.passed"
        case testInList = "test.inList"
        case testExhausted = "test.exhausted"
        case testQuotaUnreadable = "test.quotaUnreadable"
        case testConversationUnreadable = "test.conversationUnreadable"
        case testBusy = "test.busy"
        case testInterrupted = "test.interrupted"
        case testUnsettled = "test.unsettled"
        case testNotSent = "test.notSent"
        case testNotStarted = "test.notStarted"
        case testMayStillRun = "test.mayStillRun"
        case testFailed = "test.failed"
        case testStoppedByUser = "test.stoppedByUser"
        case testTooSlowToSend = "test.tooSlowToSend"
        case testTooSlow = "test.tooSlow"
        case testCancelled = "test.cancelled"

        // First setup
        case setupTitle = "setup.title"
        case setupText = "setup.text"
        case setupStart = "button.start"
        case onThisMac = "setup.onThisMac"

        // Settings
        case settingsTitle = "settings.title"
        case settings = "button.settings"
        case fullAccessQuestion = "settings.fullAccess"
        case fullAccessWhy = "settings.fullAccessWhy"
        case fullAccessContinue = "settings.fullAccessContinue"
        case fullAccessRemind = "settings.fullAccessRemind"
        case fullAccessUndecided = "settings.fullAccessUndecided"
        case whenToContinue = "settings.whenToContinue"
        case weeklyToo = "settings.weekly"
        case weeklyTooDetail = "settings.weeklyDetail"
        case maxInARow = "settings.maxInARow"
        case maxInARowDetail = "settings.maxInARowDetail"
        case timesInARow = "settings.times"
        case maxHoursLate = "settings.maxHoursLate"
        case maxHoursLateDetail = "settings.maxHoursLateDetail"
        case hoursLate = "settings.hours"
        case general = "settings.general"
        case showsCharacters = "settings.showsCharacters"
        case charactersCredit = "settings.charactersCredit"
        case openAtLogin = "settings.openAtLogin"
        case loginNeedsApproval = "settings.loginNeedsApproval"
        case loginImpossible = "settings.loginImpossible"
        case openSystemSettings = "button.openSystemSettings"
        case log = "settings.log"
        case logDetail = "settings.logDetail"
        case exportLog = "button.exportLog"
        case logFile = "settings.logFile"

        // Notifications in the setup and the settings
        case notifications = "settings.notifications"
        case notifyWaiting = "settings.notifyWaiting"
        case notifyContinued = "settings.notifyContinued"
        case notifyAttention = "settings.notifyAttention"
        case notificationsAllow = "button.allowNotifications"
        case notificationsNotAsked = "settings.notificationsNotAsked"
        case notificationsAllowed = "settings.notificationsAllowed"
        case notificationsRefused = "settings.notificationsRefused"
        case notificationsBorrowed = "settings.notificationsBorrowed"
    }

    private let texts: [String: String]
    private let locale: Locale
    private let timeZone: TimeZone

    /// - Parameter file: A `Localizable.strings`. Without one the keys themselves are shown.
    public init(file: URL?, locale: Locale, timeZone: TimeZone = .autoupdatingCurrent) {
        let read = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        texts = read as? [String: String] ?? [:]
        self.locale = locale
        self.timeZone = timeZone
    }

    public func callAsFunction(_ key: Key, _ values: [String: String] = [:]) -> String {
        values.reduce(texts[key.rawValue] ?? key.rawValue) { text, value in
            text.replacingOccurrences(of: "{\(value.key)}", with: value.value)
        }
    }

    // MARK: - Times

    /// Only as much as is needed: the time today, with the weekday this week, with the date after that.
    public func time(_ date: Date, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = timeZone
        // `j` is the user's choice of 12 or 24 hours.
        formatter.setLocalizedDateFormatFromTemplate(days == 0 ? "jmm" : (-6...6).contains(days) ? "EEEjmm" : "MMMdjmm")
        // Some versions put a narrow space before AM and PM, which many fonts do not have.
        return formatter.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// Rounded up, so that it does not say zero while there is still something left.
    public func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        switch minutes {
        case ..<60: return self(.minutes, ["minutes": String(minutes)])
        case ..<(24 * 60):
            let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
            return rest == 0 ? self(.hours, ["hours": String(hours)]) : self(.hoursMinutes, ["hours": String(hours), "minutes": String(rest)])
        default:
            let hours = minutes / 60
            return self(.daysHours, ["days": String(hours / 24), "hours": String(hours % 24)])
        }
    }
}
