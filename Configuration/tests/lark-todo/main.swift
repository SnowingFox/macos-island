// Tests for boringNotch/island/todo/IslandTodoModel.swift against fixtures
// captured from real lark-cli 1.0.97 output (titles, ids and people
// scrubbed). Run: Configuration/tests/lark-todo/run.sh

import Foundation

var failures = 0
func check(_ condition: Bool, _ label: String, line: Int = #line) {
    if condition { print("ok    \(label)") } else { failures += 1; print("FAIL  \(label) (line \(line))") }
}

let fixtures = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func fixture(_ name: String) -> Data { try! Data(contentsOf: fixtures.appendingPathComponent(name)) }

// +get-my-tasks
let list = try IslandLarkParse.taskList(fixture("get-my-tasks.json"))
check(list.count == 2, "get-my-tasks: two tasks")
check(list.allSatisfy { !$0.completed }, "get-my-tasks: incomplete")
check(list[0].summary == "Sample task 1", "get-my-tasks: summary")
check(list[0].url?.absoluteString.hasPrefix("https://applink.larkoffice.com/client/todo/detail?guid=") == true, "get-my-tasks: applink url")
let firstDue = ISO8601DateFormatter().date(from: "2026-11-30T00:00:00Z")
check(list[0].dueAt == firstDue, "get-my-tasks: due_at with +08:00 offset")
check(list[0].createdAt != nil, "get-my-tasks: created_at")

// +create (due as a millisecond timestamp, status instead of completed)
let created = try IslandLarkParse.singleTask(fixture("create.json"))
check(created?.summary == "Sample task 3", "create: summary")
check(created?.completed == false, "create: status todo is not completed")
check(created?.dueAt == Date(timeIntervalSince1970: 1_798_675_200), "create: due.timestamp in ms")

// Error envelope
do {
    _ = try IslandLarkParse.taskList(fixture("error-not-found.json"))
    check(false, "error: throws")
} catch let failure as IslandLarkFailure {
    if case .failed(let message) = failure {
        check(message.contains("cannot be found"), "error: message from error.message")
    } else {
        check(false, "error: .failed, got \(failure)")
    }
}
check(IslandLarkParse.failure(fromStderr: fixture("error-not-found.json")) != nil, "error: parsed from stderr")
check(IslandLarkParse.failure(from: ["ok": false, "error": ["type": "auth", "message": "x"]]) == .notSignedIn,
      "error: auth type means not signed in")
do {
    _ = try IslandLarkParse.taskList(Data("not json".utf8))
    check(false, "garbage: throws")
} catch { check(true, "garbage: throws") }

// auth status
check(IslandLarkParse.signedInOpenId(fixture("auth-status.json")) == "ou_sample", "auth: needs_refresh still signed in")
let signedOut = #"{"identities":{"user":{"available":false,"status":"missing"}}}"#
check(IslandLarkParse.signedInOpenId(Data(signedOut.utf8)) == nil, "auth: unavailable user")

// Merge into sections
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
let now = ISO8601DateFormatter().date(from: "2026-12-01T04:00:00Z")! // 12:00 in Shanghai
func row(_ id: String, _ source: IslandTodoSource, done: Bool = false, dayOffset: Int?) -> IslandTodoRowModel {
    let due = dayOffset.map { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now))! }
    return IslandTodoRowModel(id: id, source: source, title: id, done: done, due: due, url: nil)
}
let sections = IslandTodoMerge.sections([
    row("local-today", .local, dayOffset: 0),
    row("lark-overdue", .lark, dayOffset: -2),
    row("lark-done-past", .lark, done: true, dayOffset: -1),
    row("lark-tomorrow", .lark, dayOffset: 1),
    row("lark-undated", .lark, dayOffset: nil),
    row("local-done-today", .local, done: true, dayOffset: 0),
], now: now, calendar: calendar)
let titles = sections.map(\.title)
check(titles.count == 5 && titles[0] == "Overdue" && titles[2] == "Today" && titles[3] == "Tomorrow" && titles[4] == "No date",
      "merge: section order \(titles)")
check(sections[0].isOverdue && sections[0].rows.map(\.id) == ["lark-overdue"], "merge: overdue holds open past rows")
check(sections[1].rows.map(\.id) == ["lark-done-past"], "merge: done past row stays on its own day")
check(sections[2].rows.map(\.id) == ["local-today", "local-done-today"], "merge: open before done")
check(sections[3].rows.map(\.id) == ["lark-tomorrow"] && sections[4].rows.map(\.id) == ["lark-undated"],
      "merge: later and undated")
let mixed = IslandTodoMerge.sections([row("a", .local, dayOffset: 0), row("b", .lark, dayOffset: 0)], now: now, calendar: calendar)
check(mixed.count == 1 && Set(mixed[0].rows.map(\.source)) == [.local, .lark], "merge: sources mixed in one section")

print(failures == 0 ? "\nall passed" : "\n\(failures) failed")
exit(failures == 0 ? 0 : 1)
