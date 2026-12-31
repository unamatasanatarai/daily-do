import Foundation

enum TaskSort: String, CaseIterable {
    case position, due, priority, updated, created, start, completed, name, estimate, project
}

/// What `listTasks` returns. Every set property must match; `query` matches words anywhere in the task.
struct TaskFilter {
    var query: String?
    var project: String?
    var completed: Bool?
    var priority: Priority?
    var blocked: Bool?
    /// Field name to wanted value, both compared ignoring case.
    var fields: [String: String] = [:]
    /// Inclusive bounds on the due date; a task without one never matches a bound.
    var dueAfter: String?
    var dueBefore: String?
    var sort = TaskSort.position
    var limit: Int?
}

struct WorkloadEntry: Equatable {
    let task: TaskItem
    let hours: Double
}

struct WorkloadDay: Equatable {
    let date: String
    var hours: Double
    var entries: [WorkloadEntry]
    var capacity = 0.0

    var available: Double {
        capacity - hours
    }

    /// Hours per project name ("" for tasks without one), largest first.
    var byProject: [(project: String, hours: Double)] {
        var totals: [String: Double] = [:]
        for entry in entries {
            totals[entry.task.project ?? "", default: 0] += entry.hours
        }
        return totals.map { (project: $0.key, hours: $0.value) }.sorted { ($1.hours, $0.project) < ($0.hours, $1.project) }
    }
}

extension Store {
    func listTasks(_ filter: TaskFilter = TaskFilter()) throws -> [TaskItem] {
        let matching = try allTasks().filter { Self.matches($0, filter) }
        let ordered = Self.sorted(matching, by: filter.sort)
        return Array(ordered.prefix(max(filter.limit ?? ordered.count, 0)))
    }

    static func matches(_ task: TaskItem, _ filter: TaskFilter) -> Bool {
        matchesState(task, filter) && matchesDue(task, filter) && matchesFields(task, filter.fields) && matchesText(task, filter.query)
    }

    /// True when nothing is wanted, else what `test` says about the wanted value.
    static func wanted<T>(_ value: T?, _ test: (T) -> Bool) -> Bool {
        value.map(test) ?? true
    }

    static func matchesState(_ task: TaskItem, _ filter: TaskFilter) -> Bool {
        wanted(filter.completed) { $0 == task.completed }
            && wanted(filter.priority) { $0 == task.priority }
            && wanted(filter.blocked) { $0 == task.isBlocked }
            && wanted(filter.project) { task.project?.caseInsensitiveCompare($0) == .orderedSame }
    }

    static func matchesDue(_ task: TaskItem, _ filter: TaskFilter) -> Bool {
        guard filter.dueAfter != nil || filter.dueBefore != nil else { return true }
        guard let due = task.dueDate else { return false }
        return wanted(filter.dueAfter) { due >= $0 } && wanted(filter.dueBefore) { due <= $0 }
    }

    static func matchesFields(_ task: TaskItem, _ wantedFields: [String: String]) -> Bool {
        wantedFields.allSatisfy { name, value in
            task.fields.contains { $0.key.lowercased() == name.lowercased() && $0.value.lowercased() == value.lowercased() }
        }
    }

    /// Every word of the query must appear in the ID, title, description, project, a field value or a comment.
    /// Case and accents are ignored, so "zolw" finds "Żółw". A word written as a task ID ("DD-5", "dd-05", "#5")
    /// also matches that task exactly.
    static func matchesText(_ task: TaskItem, _ query: String?) -> Bool {
        guard let query = nonEmpty(query) else { return true }
        let haystack = ([TaskID.format(task.id), task.title, task.description, task.project ?? ""]
            + Array(task.fields.values) + task.comments.map(\.body)).map(fold)
        return fold(query).split(separator: " ").allSatisfy { word in
            TaskID.parse(String(word)) == task.id || haystack.contains { $0.contains(word) }
        }
    }

    /// Lowercase without accents. Letters macOS does not decompose (ł, ø, đ) are mapped by hand.
    static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return String(folded.map { foldedLetters[$0] ?? $0 })
    }

    private static let foldedLetters: [Character: Character] = ["ł": "l", "ø": "o", "đ": "d"]

    static func sorted(_ tasks: [TaskItem], by sort: TaskSort) -> [TaskItem] {
        switch sort {
        case .position: return tasks
        case .due: return tasks.sorted { ($0.dueDate ?? "~", $0.position) < ($1.dueDate ?? "~", $1.position) }
        case .priority: return tasks.sorted { ($1.priority.rawValue, $0.position) < ($0.priority.rawValue, $1.position) }
        case .updated: return tasks.sorted { $0.updatedAt > $1.updatedAt }
        case .created: return tasks.sorted { $0.id < $1.id }
        default: return sortedByValue(tasks, sort)
        }
    }

    /// Sorts that compare one text value, empty values last.
    static func sortedByValue(_ tasks: [TaskItem], _ sort: TaskSort) -> [TaskItem] {
        tasks.sorted { (sortValue($0, sort) ?? "\u{10FFFF}", $0.position) < (sortValue($1, sort) ?? "\u{10FFFF}", $1.position) }
    }

    static func sortValue(_ task: TaskItem, _ sort: TaskSort) -> String? {
        switch sort {
        case .start: return task.startDate ?? task.dueDate
        case .completed: return task.completedAt
        case .name: return task.title.lowercased()
        case .estimate: return task.estimateHours.map { String(format: "%012.3f", $0) }
        default: return task.project?.lowercased()
        }
    }

    // MARK: - Workload

    /// Hours planned for each day from `start` to `end`, against that day's capacity. A task's estimate is spread
    /// evenly over the working days of its date range (or put on its single due date). Completed tasks are left out
    /// unless asked for.
    func workload(from start: String, to end: String, includeCompleted: Bool = false) throws -> [WorkloadDay] {
        let days = Day.range(start, end)
        guard !days.isEmpty, days.count <= 366 else {
            throw AppError("Workload needs a range of 1 to 366 days, like from 2027-01-01 to 2027-01-31")
        }
        let tasks = try allTasks().filter { includeCompleted || !$0.completed }
        return Self.workload(days: days, tasks: tasks, settings: try settings())
    }

    static func workload(days: [String], tasks: [TaskItem], settings: WorkSettings = WorkSettings()) -> [WorkloadDay] {
        var byDay = Dictionary(uniqueKeysWithValues: days.map {
            ($0, WorkloadDay(date: $0, hours: 0, entries: [], capacity: settings.capacity(on: $0)))
        })
        for task in tasks {
            for (day, hours) in dailyHours(task, settings) where byDay[day] != nil {
                byDay[day]?.hours += hours
                byDay[day]?.entries.append(WorkloadEntry(task: task, hours: hours))
            }
        }
        return days.compactMap { byDay[$0] }
    }

    /// The working days of the task's range share its estimate. A range with no working day at all
    /// (a weekend job) spreads over every day it has.
    static func dailyHours(_ task: TaskItem, _ settings: WorkSettings = WorkSettings()) -> [(String, Double)] {
        guard let due = task.dueDate else { return [] }
        let span = Day.range(task.startDate ?? due, due)
        let working = span.filter(settings.isWorking)
        let days = working.isEmpty ? span : working
        let perDay = (task.estimateHours ?? 0) / Double(max(days.count, 1))
        return days.map { ($0, perDay) }
    }
}
