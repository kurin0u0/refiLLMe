import CodexAgent
import Foundation
import RefillCore

// For development. Prints ids and times only, never names or anything from a conversation.

let usage = """
\(AppInfo.name) development tool

  refillctl scan              conversations that stand still because of the quota
  refillctl scan --all <days> every quota stop in the logs of the last days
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
default:
    print(usage)
    exit(arguments.isEmpty ? 0 : 2)
}
