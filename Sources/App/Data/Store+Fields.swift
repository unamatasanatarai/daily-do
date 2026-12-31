import Foundation

// MARK: - Custom fields

extension Store {
    func fields() throws -> [CustomField] {
        try db.query("SELECT * FROM fields ORDER BY position, id").map(Self.field(from:))
    }

    func field(named name: String) throws -> CustomField? {
        try db.query("SELECT * FROM fields WHERE name = ?", [name.trimmingCharacters(in: .whitespaces)])
            .first.map(Self.field(from:))
    }

    func requireField(_ name: String) throws -> CustomField {
        guard let field = try field(named: name) else { throw AppError("No custom field named '\(name)'") }
        return field
    }

    /// `colors` are palette slots for the options; missing ones are picked so neighbours differ.
    func createField(name: String, type: FieldType, options: [String] = [], defaultValue: String? = nil,
                     colors: [Int]? = nil) throws -> CustomField {
        try db.transaction {
            let cleaned = Self.cleanOptions(options, for: type)
            let draft = CustomField(id: 0, name: name.trimmingCharacters(in: .whitespaces), type: type, options: cleaned,
                                    defaultValue: nonEmpty(defaultValue),
                                    colors: Self.optionColors(cleaned, given: colors, previous: nil))
            let field = try validated(draft)
            let position = try db.query("SELECT COALESCE(MAX(position), -1) + 1 AS next FROM fields").first?.int("next") ?? 0
            try db.run("INSERT INTO fields (name, type, options, default_value, position) VALUES (?, ?, ?, ?, ?)",
                       [field.name, type.rawValue, Self.encodeOptions(field), field.defaultValue, position])
            return try requireField(field.name)
        }
    }

    /// Renames the field, replaces its options (their order is the board's column order), their colours or its default.
    /// Options that stay keep their colour unless new colours are given.
    func updateField(_ name: String, newName: String? = nil, options: [String]? = nil,
                     defaultValue: String?? = nil, colors: [Int]? = nil) throws -> CustomField {
        try db.transaction {
            let old = try requireField(name)
            var field = old
            field.name = newName?.trimmingCharacters(in: .whitespaces) ?? field.name
            field.options = Self.cleanOptions(options ?? field.options, for: field.type)
            field.colors = Self.optionColors(field.options, given: colors, previous: old)
            if let value = defaultValue {
                field.defaultValue = nonEmpty(value)
            }
            field = try validated(field)
            try ensureOptionsCoverValues(field)
            try db.run("UPDATE fields SET name = ?, options = ?, default_value = ? WHERE id = ?",
                       [field.name, Self.encodeOptions(field), field.defaultValue, field.id])
            return try requireField(field.name)
        }
    }

    /// Given colours win; then an option's previous colour; then the first palette slot its neighbours don't use.
    static func optionColors(_ options: [String], given: [Int]?, previous: CustomField?) -> [Int] {
        var colors: [Int] = []
        for (index, option) in options.enumerated() {
            let kept = previous.flatMap { $0.options.contains(option) ? $0.color(of: option) : nil }
            colors.append(given.flatMap { index < $0.count ? $0[index] : nil } ?? kept ?? freshColor(after: colors))
        }
        return colors
    }

    /// The palette slot after the last one used, so new options get a different colour from the one before.
    static func freshColor(after colors: [Int]) -> Int {
        colors.last.map { ($0 + 1) % 7 } ?? 0
    }

    /// Renames one option of a select field and moves every task that had it.
    func renameOption(field name: String, from old: String, to new: String) throws -> CustomField {
        try db.transaction {
            let field = try requireField(name)
            guard let index = field.options.firstIndex(of: old) else {
                throw AppError("'\(field.name)' has no option '\(old)'")
            }
            var options = field.options
            options[index] = new.trimmingCharacters(in: .whitespaces)
            try db.run("UPDATE field_values SET value = ? WHERE field_id = ? AND value = ?", [options[index], field.id, old])
            let newDefault: String?? = field.defaultValue == old ? .some(options[index]) : nil
            return try updateField(field.name, options: options, defaultValue: newDefault, colors: field.options.map(field.color))
        }
    }

    /// Removes one option of a select field; tasks that had it lose the value.
    func deleteOption(field name: String, _ value: String) throws -> CustomField {
        try db.transaction {
            let field = try requireField(name)
            guard field.options.contains(value) else { throw AppError("'\(value)' is not an option of \(field.name)") }
            for task in try allTasks() where task.fields[field.name] == value {
                var changes = TaskChanges()
                changes.fields = [field.name: nil]
                _ = try updateTask(task.id, changes)
            }
            let remaining = field.options.filter { $0 != value }
            return try updateField(field.name, options: remaining, colors: remaining.map(field.color))
        }
    }

    func deleteField(_ name: String) throws {
        let field = try requireField(name)
        try db.run("DELETE FROM fields WHERE id = ?", [field.id])
    }

    static func field(from row: Row) -> CustomField {
        let options = decodeOptions(row.string("options"))
        return CustomField(id: row.int("id"), name: row.string("name"), type: FieldType(rawValue: row.string("type")) ?? .text,
                           options: options.map(\.name), defaultValue: row.text("default_value"), colors: options.map(\.color))
    }

    /// Options are stored as `[{"name": "To do", "color": 0}, …]`.
    static func encodeOptions(_ field: CustomField) -> String {
        let list = field.options.map { ["name": $0, "color": field.color(of: $0)] as [String: Any] }
        let data = (try? JSONSerialization.data(withJSONObject: list)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads stored options; plain names (schema v1) get their position as colour.
    static func decodeOptions(_ text: String) -> [(name: String, color: Int)] {
        let list = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any] ?? []
        return list.enumerated().compactMap { index, item in decodeOption(item, index) }
    }

    static func decodeOption(_ item: Any, _ index: Int) -> (name: String, color: Int)? {
        if let name = item as? String {
            return (name, index)
        }
        guard let object = item as? [String: Any], let name = object["name"] as? String else { return nil }
        return (name, object["color"] as? Int ?? index)
    }

    /// The field, checked, with its default in stored form.
    private func validated(_ field: CustomField) throws -> CustomField {
        guard !field.name.isEmpty else { throw AppError("A field needs a name") }
        if let other = try self.field(named: field.name), other.id != field.id {
            throw AppError("A field named '\(other.name)' already exists")
        }
        try Self.validateOptions(field)
        var checked = field
        checked.defaultValue = try field.defaultValue.map { try Self.normalize($0, for: field) }
        return checked
    }

    /// Trimmed options for a select field; other types have none.
    static func cleanOptions(_ options: [String], for type: FieldType) -> [String] {
        type == .select ? options.map { $0.trimmingCharacters(in: .whitespaces) } : []
    }

    static func validateOptions(_ field: CustomField) throws {
        let cleaned = field.options
        guard field.type == .select else { return }
        guard !cleaned.isEmpty, !cleaned.contains("") else {
            throw AppError("A select field needs at least one option, and options cannot be empty")
        }
        guard Set(cleaned.map { $0.lowercased() }).count == cleaned.count else {
            throw AppError("Options of '\(field.name)' must be unique")
        }
    }

    private func ensureOptionsCoverValues(_ field: CustomField) throws {
        guard field.type == .select else { return }
        let used = try db.query("SELECT DISTINCT value FROM field_values WHERE field_id = ?", [field.id]).map { $0.string("value") }
        let missing = used.filter { !field.options.contains($0) }
        guard missing.isEmpty else {
            throw AppError("Tasks still use \(missing.sorted().joined(separator: ", ")) in '\(field.name)'; move them or rename the option first")
        }
    }

    /// Checks a value against the field's type; returns it as stored (select options keep their own spelling).
    static func normalize(_ value: String, for field: CustomField) throws -> String {
        switch field.type {
        case .text: return value
        case .number: return try normalizeNumber(value, field.name)
        case .date: return try normalizeDate(value, field.name)
        case .select: return try normalizeOption(value, field)
        }
    }

    private static func normalizeNumber(_ value: String, _ name: String) throws -> String {
        guard Double(value.trimmingCharacters(in: .whitespaces)) != nil else { throw AppError("'\(name)' needs a number, got '\(value)'") }
        return value.trimmingCharacters(in: .whitespaces)
    }

    private static func normalizeDate(_ value: String, _ name: String) throws -> String {
        guard Day.isValid(value) else { throw AppError("'\(name)' needs a date like 2027-01-31, got '\(value)'") }
        return value
    }

    private static func normalizeOption(_ value: String, _ field: CustomField) throws -> String {
        let wanted = value.trimmingCharacters(in: .whitespaces).lowercased()
        guard let option = field.options.first(where: { $0.lowercased() == wanted }) else {
            throw AppError("'\(field.name)' has no option '\(value)'; options: \(field.options.joined(separator: ", "))")
        }
        return option
    }

    func setFieldValues(_ taskID: Int64, _ values: [String: String?]) throws {
        for (name, value) in values.sorted(by: { $0.key < $1.key }) {
            try setFieldValue(taskID, try requireField(name), nonEmpty(value))
        }
    }

    private func setFieldValue(_ taskID: Int64, _ field: CustomField, _ value: String?) throws {
        guard let value = value else {
            try db.run("DELETE FROM field_values WHERE task_id = ? AND field_id = ?", [taskID, field.id])
            return
        }
        try db.run("INSERT OR REPLACE INTO field_values (task_id, field_id, value) VALUES (?, ?, ?)",
                   [taskID, field.id, try Self.normalize(value, for: field)])
    }

    func applyFieldDefaults(to taskID: Int64) throws {
        for field in try fields() {
            if let value = field.defaultValue {
                try setFieldValue(taskID, field, value)
            }
        }
    }
}

// MARK: - Projects

struct ProjectSummary: Equatable {
    let name: String
    let openTasks: Int
    let totalTasks: Int
    var color = 0
}

extension Store {
    func projects() throws -> [ProjectSummary] {
        try db.query("""
            SELECT p.name, p.color, COUNT(t.id) AS total, COALESCE(SUM(t.completed = 0), 0) AS open
            FROM projects p LEFT JOIN tasks t ON t.project_id = p.id GROUP BY p.id ORDER BY p.name COLLATE NOCASE
            """).map { ProjectSummary(name: $0.string("name"), openTasks: Int($0.int("open")), totalTasks: Int($0.int("total")),
                                      color: Int($0.int("color"))) }
    }

    /// The project's id, creating the project (with the next palette colour) when it is new.
    func projectID(forName name: String) throws -> Int64 {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let row = try db.query("SELECT id FROM projects WHERE name = ?", [trimmed]).first {
            return row.int("id")
        }
        let count = try db.query("SELECT COUNT(*) AS n FROM projects").first?.int("n") ?? 0
        try db.run("INSERT INTO projects (name, color) VALUES (?, ?)", [trimmed, Int(count % 15)])
        return db.lastInsertID
    }

    /// Creates a project, or recolours it when it exists.
    @discardableResult
    func createProject(_ name: String, color: Int? = nil) throws -> ProjectSummary {
        guard let trimmed = nonEmpty(name)?.trimmingCharacters(in: .whitespaces) else { throw AppError("A project needs a name") }
        let id = try projectID(forName: trimmed)
        if let color = color {
            try db.run("UPDATE projects SET color = ? WHERE id = ?", [Self.projectSlot(color), id])
        }
        return try requireProject(trimmed)
    }

    func setProjectColor(_ name: String, _ color: Int) throws {
        guard try db.run("UPDATE projects SET color = ? WHERE name = ?", [Self.projectSlot(color), name]) > 0 else {
            throw AppError("No project named '\(name)'")
        }
    }

    func requireProject(_ name: String) throws -> ProjectSummary {
        guard let project = try projects().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw AppError("No project named '\(name)'")
        }
        return project
    }

    /// One of the project palette's 15 warm pastels.
    static func projectSlot(_ color: Int) -> Int {
        ((color % 15) + 15) % 15
    }


    func renameProject(_ name: String, to newName: String) throws {
        guard let trimmed = nonEmpty(newName)?.trimmingCharacters(in: .whitespaces) else {
            throw AppError("A project needs a name")
        }
        guard try db.run("UPDATE projects SET name = ? WHERE name = ?", [trimmed, name]) > 0 else {
            throw AppError("No project named '\(name)'")
        }
    }

    /// Deletes the project; its tasks stay, without a project.
    func deleteProject(_ name: String) throws {
        guard try db.run("DELETE FROM projects WHERE name = ?", [name]) > 0 else {
            throw AppError("No project named '\(name)'")
        }
    }
}

// MARK: - Relations and comments

extension Store {
    /// Records that `blocker` blocks `blocked` (so `blocked` is blocked by `blocker`).
    func link(blocker: Int64, blocks blocked: Int64) throws {
        try db.transaction {
            _ = try requireTask(blocker)
            _ = try requireTask(blocked)
            guard blocker != blocked else { throw AppError("A task cannot block itself") }
            guard try !reaches(from: blocked, to: blocker) else {
                throw AppError("\(TaskID.format(blocked)) already blocks \(TaskID.format(blocker)), directly or through other tasks")
            }
            guard try db.run("INSERT OR IGNORE INTO relations (blocker_id, blocked_id) VALUES (?, ?)", [blocker, blocked]) > 0 else { return }
            try recordLink(blocker: blocker, blocked: blocked, verb: "added")
        }
    }

    /// Swaps one dependency for another (or removes it) in one step; a loop is refused and the old one stays.
    func replaceLink(_ old: (blocker: Int64, blocked: Int64), with new: (blocker: Int64, blocked: Int64)?) throws {
        try db.transaction {
            try unlink(blocker: old.blocker, blocks: old.blocked)
            try new.map { try link(blocker: $0.blocker, blocks: $0.blocked) }
        }
    }

    func unlink(blocker: Int64, blocks blocked: Int64) throws {
        guard try db.run("DELETE FROM relations WHERE blocker_id = ? AND blocked_id = ?", [blocker, blocked]) > 0 else {
            throw AppError("\(TaskID.format(blocker)) does not block \(TaskID.format(blocked))")
        }
        try recordLink(blocker: blocker, blocked: blocked, verb: "removed")
    }

    /// Both tasks' histories note the dependency.
    private func recordLink(blocker: Int64, blocked: Int64, verb: String) throws {
        try record(blocked, "\(verb) dependency: blocked by \(TaskID.format(blocker))")
        try record(blocker, "\(verb) dependency: blocking \(TaskID.format(blocked))")
    }

    /// True when following "blocks" links from `start` arrives at `target`.
    private func reaches(from start: Int64, to target: Int64) throws -> Bool {
        let edges = try db.query("SELECT blocker_id, blocked_id FROM relations")
        return Self.reaches(from: start, to: target, edges: edges.map { ($0.int("blocker_id"), $0.int("blocked_id")) })
    }

    static func reaches(from start: Int64, to target: Int64, edges: [(Int64, Int64)]) -> Bool {
        var seen: Set<Int64> = [start]
        var queue = [start]
        while let current = queue.popLast() {
            let next = edges.filter { $0.0 == current && !seen.contains($0.1) }.map { $0.1 }
            seen.formUnion(next)
            queue += next
        }
        return seen.contains(target)
    }

    @discardableResult
    func addComment(to taskID: Int64, body: String, author: String) throws -> TaskComment {
        guard let text = nonEmpty(body) else { throw AppError("A comment cannot be empty") }
        _ = try requireTask(taskID)
        let now = Day.timestamp()
        try db.run("INSERT INTO comments (task_id, author, body, created_at) VALUES (?, ?, ?, ?)", [taskID, author, text, now])
        return TaskComment(id: db.lastInsertID, author: author, body: text, createdAt: now)
    }

    func deleteComment(_ id: Int64) throws {
        guard try db.run("DELETE FROM comments WHERE id = ?", [id]) > 0 else {
            throw AppError("Comment \(id) not found")
        }
    }
}
