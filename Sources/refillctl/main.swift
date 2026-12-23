import CodexAgent
import Foundation
import RefillCore

// For development. Prints ids and times only, never names or anything from a conversation.

let usage = """
\(AppInfo.name) development tool

  refillctl scan              conversations that stand still because of the quota
  refillctl scan --all <days> every quota stop in the logs of the last days
  refillctl quota             what Codex says about the quota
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
