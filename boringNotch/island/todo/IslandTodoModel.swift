//
//  IslandTodoModel.swift
//  Island
//
//  Todo rows from both sources (local TodoListManager items and Lark tasks
//  read through lark-cli), the lark-cli JSON parsing, and the merge into
//  date sections. Foundation only, so Configuration/tests can compile it on
//  its own.
//

import Foundation

enum IslandTodoSource: String, Codable, Equatable {
    case local
    case lark
}

/// Which todos the tab lists (Settings → Todo).
enum IslandTodoSourceSetting: String, CaseIterable, Identifiable {
    /// Lark when lark-cli is installed and signed in, merged with local todos.
    case auto
    /// Lark tasks only.
    case lark
    /// Local todos only; lark-cli is never run.
    case local

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Auto (Lark when connected, plus local)"
        case .lark: return "Lark only"
        case .local: return "Local only"
        }
    }
}

/// A Lark task as `lark-cli task +get-my-tasks` / `+create` return it.
struct IslandLarkTask: Codable, Equatable, Identifiable {
    let guid: String
    var summary: String
    var completed: Bool
    var dueAt: Date?
    var createdAt: Date?
    var url: URL?

    var id: String { guid }
}

/// One row in the todo tab, whatever its source.
struct IslandTodoRowModel: Equatable, Identifiable {
    let id: String
    let source: IslandTodoSource
    var title: String
    var done: Bool
    var due: Date?
    var url: URL?
}

struct IslandTodoRowSection: Equatable, Identifiable {
    let id: String
    let title: String
    let isOverdue: Bool
    var rows: [IslandTodoRowModel]
}

/// What a failed lark-cli call means for the tab.
enum IslandLarkFailure: Error, Equatable {
    /// No lark-cli binary found.
    case notInstalled
    /// lark-cli runs but has no usable user identity.
    case notSignedIn
    /// The call took longer than the timeout and was stopped.
    case timedOut
    /// lark-cli reported an error (its `error.message`), or printed something
    /// that isn't its JSON.
    case failed(String)

    var message: String {
        switch self {
        case .notInstalled: return "lark-cli is not installed."
        case .notSignedIn: return "Lark not connected: run `lark-cli auth login`."
        case .timedOut: return "lark-cli did not answer in time."
        case .failed(let message): return message
        }
    }
}

enum IslandLarkParse {
    /// lark-cli prints ISO 8601 with an offset ("2026-11-30T08:00:00+08:00");
    /// `+create`/`+complete` give `due.timestamp` in milliseconds instead.
    static func date(_ value: Any?) -> Date? {
        if let s = value as? String, !s.isEmpty {
            if let d = iso.date(from: s) { return d }
            if let d = isoFractional.date(from: s) { return d }
            if let ms = Double(s) { return Date(timeIntervalSince1970: ms / 1000) }
            return nil
        }
        if let n = value as? NSNumber { return Date(timeIntervalSince1970: n.doubleValue / 1000) }
        return nil
    }

    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// One task object, from a list (`due_at`, `created_at` strings) or from
    /// `+create` / `+complete` (`due.timestamp`, `status`).
    static func task(_ object: [String: Any]) -> IslandLarkTask? {
        guard let guid = object["guid"] as? String, !guid.isEmpty else { return nil }
        let summary = (object["summary"] as? String) ?? ""
        let completed: Bool
        if let flag = object["completed"] as? Bool {
            completed = flag
        } else if let status = object["status"] as? String {
            completed = status == "done"
        } else {
            completed = false
        }
        var due = date(object["due_at"])
        if due == nil, let dueObject = object["due"] as? [String: Any] {
            due = date(dueObject["timestamp"])
        }
        let url = (object["url"] as? String).flatMap(URL.init(string:))
        return IslandLarkTask(
            guid: guid,
            summary: summary,
            completed: completed,
            dueAt: due,
            createdAt: date(object["created_at"]),
            url: url
        )
    }

    /// `lark-cli task +get-my-tasks` stdout: `{"ok":true,"data":{"items":[…]}}`.
    static func taskList(_ data: Data) throws -> [IslandLarkTask] {
        let object = try envelope(data)
        guard let body = object["data"] as? [String: Any] else { return [] }
        let items = (body["items"] as? [[String: Any]]) ?? []
        return items.compactMap(task)
    }

    /// `+create` / `+complete` / `+reopen` stdout: the task under `data`.
    static func singleTask(_ data: Data) throws -> IslandLarkTask? {
        let object = try envelope(data)
        guard let body = object["data"] as? [String: Any] else { return nil }
        if let nested = body["task"] as? [String: Any] { return task(nested) }
        return task(body)
    }

    /// The `{"ok":…}` envelope; a false `ok` becomes `.failed(error.message)`.
    static func envelope(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IslandLarkFailure.failed("lark-cli printed something that isn't JSON.")
        }
        if let ok = object["ok"] as? Bool, !ok {
            throw failure(from: object)
        }
        return object
    }

    /// An error envelope (lark-cli prints these to stderr and exits 1).
    static func failure(from object: [String: Any]) -> IslandLarkFailure {
        let error = object["error"] as? [String: Any]
        let type = (error?["type"] as? String) ?? ""
        let subtype = (error?["subtype"] as? String) ?? ""
        let message = (error?["message"] as? String) ?? "lark-cli failed."
        if type == "auth" || subtype.contains("token") || subtype.contains("login") || subtype == "unauthorized" {
            return .notSignedIn
        }
        return .failed(message)
    }

    static func failure(fromStderr data: Data) -> IslandLarkFailure? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return failure(from: object)
    }

    /// `lark-cli auth status`: the user identity's open_id when it can be used.
    /// `needs_refresh` still counts: lark-cli refreshes on the next user call.
    static func signedInOpenId(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let identities = object["identities"] as? [String: Any],
              let user = identities["user"] as? [String: Any],
              (user["available"] as? Bool) == true,
              let openId = user["openId"] as? String, !openId.isEmpty
        else { return nil }
        let status = (user["status"] as? String) ?? ""
        if status == "expired" || status == "missing" || status == "unauthenticated" { return nil }
        return openId
    }
}

enum IslandTodoMerge {
    /// Rows by date: open past rows as "Overdue" first, then each day in order
    /// (done past rows under their own day), then undated. Open rows before
    /// done ones within a section, then by due time.
    static func sections(_ rows: [IslandTodoRowModel], now: Date = Date(), calendar: Calendar = .current) -> [IslandTodoRowSection] {
        let startOfToday = calendar.startOfDay(for: now)
        var overdue: [IslandTodoRowModel] = []
        var byDay: [Date: [IslandTodoRowModel]] = [:]
        var undated: [IslandTodoRowModel] = []
        for row in rows {
            guard let due = row.due else { undated.append(row); continue }
            let day = calendar.startOfDay(for: due)
            if day < startOfToday, !row.done {
                overdue.append(row)
            } else {
                byDay[day, default: []].append(row)
            }
        }
        func ordered(_ list: [IslandTodoRowModel]) -> [IslandTodoRowModel] {
            list.sorted { a, b in
                if a.done != b.done { return !a.done }
                switch (a.due, b.due) {
                case let (x?, y?) where x != y: return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.title.localizedStandardCompare(b.title) == .orderedAscending
                }
            }
        }
        var sections: [IslandTodoRowSection] = []
        if !overdue.isEmpty {
            sections.append(.init(id: "overdue", title: "Overdue", isOverdue: true, rows: ordered(overdue)))
        }
        for day in byDay.keys.sorted() {
            sections.append(.init(id: "day-\(Int(day.timeIntervalSince1970))",
                                  title: title(for: day, now: now, calendar: calendar),
                                  isOverdue: false,
                                  rows: ordered(byDay[day] ?? [])))
        }
        if !undated.isEmpty {
            sections.append(.init(id: "undated", title: "No date", isOverdue: false, rows: ordered(undated)))
        }
        return sections
    }

    static func title(for day: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
           calendar.isDate(day, inSameDayAs: tomorrow) { return "Tomorrow" }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEE MMM d")
        return f.string(from: day)
    }

    static func row(_ task: IslandLarkTask) -> IslandTodoRowModel {
        IslandTodoRowModel(id: "lark:\(task.guid)", source: .lark, title: task.summary,
                           done: task.completed, due: task.dueAt, url: task.url)
    }
}
