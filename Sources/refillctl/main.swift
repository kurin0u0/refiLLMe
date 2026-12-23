import CodexAgent
import Foundation
import RefillCore
import RefillRuntime

// For development. Prints ids and times only, never names or anything from a conversation.

let usage = """
\(AppInfo.name) development tool

  refillctl scan              conversations that stand still because of the quota
  refillctl scan --all <days> every quota stop in the logs of the last days
  refillctl quota             what Codex says about the quota
  refillctl check [<app>]     whether the Codex in the desktop app works the way we know
  refillctl test --codex <path> --conversation <id> [--open <command>] [--limit <seconds>]
                              one harmless message, as the test button sends it
  refillctl run --state <folder> --codex <path> [--open <command>] [--speed <factor>] [--interval <seconds>]
                              the whole chain without an interface, for tests

quota uses the command named in REFILLME_CODEX, or the one in the desktop app.
"""

func print(_ stop: LoggedStop) {
    let limit = stop.limit.map { "\($0.window.rawValue) until \($0.resetsAt.ISO8601Format())" } ?? "no figures"
    let origin = stop.originIsKnown ? "" : "  unknown origin"
    print("\(stop.stoppedAt.ISO8601Format())  \(stop.conversation)  turn \(stop.turn)  \(limit)  access \(stop.access.rawValue)\(origin)")
}

let arguments = Array(CommandLine.arguments.dropFirst())
let home = CodexHome()
switch arguments.first {
case "scan" where arguments.count == 1:
    let stops = LogHistory.waiting(in: home, now: Date())
    stops.forEach { print($0) }
    print("\(stops.count) waiting")
case "scan" where arguments.count == 3 && arguments[1] == "--all":
    guard let days = Double(arguments[2]) else { fallthrough }
    let stops = LogHistory.stops(in: home, since: Date() - days * 86400)
    for stop in stops {
        print("\(stop.stoppedAt.ISO8601Format())  \(stop.conversation)  turn \(stop.turn)\(stop.isSubtask ? "  subtask only" : "")")
    }
    print("\(stops.count) stops")
case "quota" where arguments.count == 1:
    let given = ProcessInfo.processInfo.environment["REFILLME_CODEX"]
    guard let path = given ?? CodexCommand.candidates(in: CodexCommand.usualApps).first else {
        print("Codex was not found")
        exit(1)
    }
    let connector = CodexConnector(home: home, codex: { CodexCommand(path: path) }, open: { _, _ in })
    switch await connector.quota() {
    case .available: print("available")
    case .exhausted(let window, let resetsAt): print("\(window.rawValue) used up until \(resetsAt.ISO8601Format())")
    case .unreadable(let reason): print("unreadable: \(reason)"); exit(1)
    }
case "check" where arguments.count <= 2:
    let apps = arguments.count == 2 ? [arguments[1]] : CodexCommand.usualApps
    let finder = CodexFinder(clientVersion: "0", home: home, apps: { apps }, report: { print($0) })
    let status = await finder.health().status
    print("\(status)")
    if case .ready = status {} else { exit(1) }
case "test":
    let options = Options(arguments.dropFirst())
    guard let codex = options?["codex"], let conversation = options?["conversation"] else {
        print(usage)
        exit(2)
    }
    let connector = CodexConnector(home: home, codex: { CodexCommand(path: codex) }, open: { url, isInBackground in
        print("opened \(url.absoluteString)")
        Opener(command: options?["open"])?.open(url, isInBackground: isInBackground)
    })
    var test = ConnectionTest()
    if let limit = options?["limit"].flatMap(Double.init) { test.limit = limit }
    await test.run(ContinueMessage.englishTest, in: conversation, through: connector) { print("\($0)") }
case "run":
    guard let command = RunCommand(Array(arguments.dropFirst())) else {
        print(usage)
        exit(2)
    }
    try await command.run()
default:
    print(usage)
    exit(arguments.isEmpty ? 0 : 2)
}
