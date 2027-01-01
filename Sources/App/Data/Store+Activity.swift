import Foundation

// MARK: - Activity

extension Store {
    /// Adds a line to the task's history, credited to this store's author.
    func record(_ taskID: Int64, _ summary: String) throws {
        try db.run("INSERT INTO activity (task_id, author, summary, created_at) VALUES (?, ?, ?, ?)",
                   [taskID, author, summary, Day.timestamp()])
    }

    /// The task's history, oldest first; `limit` keeps only the newest entries.
    func activity(for taskID: Int64, limit: Int? = nil) throws -> [ActivityEntry] {
        let rows = try db.query("SELECT * FROM activity WHERE task_id = ? ORDER BY id DESC LIMIT ?", [taskID, limit ?? -1])
        return rows.reversed().map(Self.activity(from:))
    }

    static func activity(from row: Row) -> ActivityEntry {
        ActivityEntry(id: row.int("id"), taskID: row.int("task_id"), author: row.string("author"),
                      summary: row.string("summary"), createdAt: row.string("created_at"))
    }

    /// One readable line per property that differs between the two versions of a task.
    static func changeSummaries(from old: TaskItem, to new: TaskItem) -> [String] {
        [completionSummary(old, new), titleSummary(old, new), descriptionSummary(old, new), dateSummary(old, new),
         projectSummary(old, new)].compactMap { $0 }
            + fieldSummaries(old.fields, new.fields)
    }

    static func completionSummary(_ old: TaskItem, _ new: TaskItem) -> String? {
        guard old.completed != new.completed else { return nil }
        return new.completed ? "completed this task" : "marked this task incomplete"
    }

    static func titleSummary(_ old: TaskItem, _ new: TaskItem) -> String? {
        old.title == new.title ? nil : "changed the name to “\(new.title)”"
    }

    static func descriptionSummary(_ old: TaskItem, _ new: TaskItem) -> String? {
        old.description == new.description ? nil : "changed the description"
    }

    static func dateSummary(_ old: TaskItem, _ new: TaskItem) -> String? {
        guard old.startDate != new.startDate || old.dueDate != new.dueDate else { return nil }
        return dateRange(new).map { "changed the due date to \($0)" } ?? "removed the due date"
    }

    /// "2027-01-05", or "2027-01-03 – 2027-01-05" for a range.
    static func dateRange(_ task: TaskItem) -> String? {
        task.dueDate.map { due in task.startDate.map { "\($0) – \(due)" } ?? due }
    }

    static func projectSummary(_ old: TaskItem, _ new: TaskItem) -> String? {
        guard old.project != new.project else { return nil }
        return new.project.map { "moved this task to \($0)" } ?? "removed this task from \(old.project ?? "")"
    }

    static func fieldSummaries(_ old: [String: String], _ new: [String: String]) -> [String] {
        Set(old.keys).union(new.keys).sorted().compactMap { name in
            guard old[name] != new[name] else { return nil }
            return new[name].map { "changed \(name) to \($0)" } ?? "cleared \(name)"
        }
    }
}

// MARK: - Comments

extension Store {
    func editComment(_ id: Int64, body: String) throws -> TaskComment {
        guard let text = nonEmpty(body) else { throw AppError("A comment cannot be empty") }
        guard try db.run("UPDATE comments SET body = ?, edited_at = ? WHERE id = ?", [text, Day.timestamp(), id]) > 0 else {
            throw AppError("Comment \(id) not found")
        }
        return try db.query("SELECT * FROM comments WHERE id = ?", [id]).map(Self.comment(from:))[0]
    }

    static func comment(from row: Row) -> TaskComment {
        TaskComment(id: row.int("id"), author: row.string("author"), body: row.string("body"),
                    createdAt: row.string("created_at"), editedAt: row.text("edited_at"))
    }
}

// MARK: - Workload settings

extension Store {
    func settings() throws -> WorkSettings {
        let rows = try db.query("SELECT key, value FROM settings")
        let values = Dictionary(uniqueKeysWithValues: rows.map { ($0.string("key"), $0.string("value")) })
        var settings = Self.settings(from: values)
        settings.hoursField = try values["hours_field"].flatMap { Int64($0) }.flatMap { id in
            try db.query("SELECT name FROM fields WHERE id = ? AND type = 'number'", [id]).first?.string("name")
        }
        return settings
    }

    static func settings(from values: [String: String]) -> WorkSettings {
        var settings = WorkSettings()
        settings.capacityHours = values["capacity_hours"].flatMap(Double.init) ?? settings.capacityHours
        settings.workingDays = values["working_days"].map(numbers) ?? settings.workingDays
        settings.daysOff = values["days_off"].map(words) ?? settings.daysOff
        return settings
    }

    static func numbers(_ text: String) -> Set<Int> {
        Set(text.split(separator: ",").compactMap { Int($0) })
    }

    static func words(_ text: String) -> Set<String> {
        Set(text.split(separator: ",").map(String.init))
    }

    /// A free-form saved value, such as a view's layout.
    func setting(_ key: String) throws -> String? {
        try db.query("SELECT value FROM settings WHERE key = ?", [key]).first?.text("value")
    }

    func setSetting(_ key: String, _ value: String) throws {
        try db.run("INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", [key, value])
    }

    /// Removes every setting whose key starts with `prefix` and ends with `suffix`, matched exactly (no wildcards),
    /// such as all the layouts of one view.
    func deleteSettings(endingWith suffix: String, prefix: String) throws {
        try db.run("DELETE FROM settings WHERE substr(key, 1, length(?1)) = ?1 AND substr(key, -length(?2)) = ?2",
                   [prefix, suffix])
    }

    /// The hours field as stored: its id, so a renamed field stays chosen; "" for none. Only a number field will do.
    private func hoursFieldID(_ name: String?) throws -> String {
        guard let name = name else { return "" }
        let field = try requireField(name)
        guard field.type == .number else { throw AppError("hours_field must be a number field; '\(field.name)' is \(field.type.rawValue)") }
        return String(field.id)
    }

    func saveSettings(_ settings: WorkSettings) throws {
        guard settings.capacityHours.isFinite, (0...24).contains(settings.capacityHours) else {
            throw AppError("capacity_hours must be between 0 and 24")
        }
        if let bad = settings.daysOff.first(where: { !Day.isValid($0) }) {
            throw AppError("days_off must be dates like 2027-01-31, got '\(bad)'")
        }
        let values = ["capacity_hours": String(settings.capacityHours),
                      "working_days": settings.workingDays.sorted().map(String.init).joined(separator: ","),
                      "days_off": settings.daysOff.sorted().joined(separator: ","),
                      "hours_field": try hoursFieldID(settings.hoursField)]
        try db.transaction {
            for (key, value) in values {
                try db.run("INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", [key, value])
            }
        }
    }
}
