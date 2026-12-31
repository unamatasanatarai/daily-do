import Foundation

/// The arguments of one tool call, from MCP JSON or from `key=value` words on the command line.
/// Readers are lenient about types (CLI values arrive as text) and strict about meaning.
struct ToolArgs {
    let values: [String: Any]
    /// Who a new comment is from when the call does not say: `ai` for MCP, `cli` for the command line.
    var author = "ai"

    func has(_ key: String) -> Bool {
        values[key] != nil
    }

    /// The value, with JSON null read as no value.
    func value(_ key: String) -> Any? {
        values[key].flatMap(Self.unlessNull)
    }

    static func unlessNull(_ raw: Any) -> Any? {
        raw is NSNull ? nil : raw
    }

    static func text(_ raw: Any, _ key: String) throws -> String {
        if let text = raw as? String {
            return text
        }
        if let number = raw as? NSNumber {
            return number.stringValue
        }
        throw AppError("'\(key)' must be text")
    }

    static func optionalText(_ raw: Any, _ key: String) throws -> String? {
        try unlessNull(raw).map { try text($0, key) }
    }

    func string(_ key: String) throws -> String? {
        try value(key).map { try Self.text($0, key) }
    }

    func requiredString(_ key: String) throws -> String {
        guard let text = nonEmpty(try string(key)) else { throw AppError("'\(key)' is required") }
        return text
    }

    func bool(_ key: String) throws -> Bool? {
        guard let raw = value(key) else { return nil }
        if let flag = raw as? Bool {
            return flag
        }
        return try Self.parseBool(try Self.text(raw, key), key)
    }

    static func parseBool(_ text: String, _ key: String) throws -> Bool {
        switch text.lowercased() {
        case "true", "yes", "1": return true
        case "false", "no", "0": return false
        default: throw AppError("'\(key)' must be true or false")
        }
    }

    func double(_ key: String) throws -> Double? {
        guard let raw = value(key) else { return nil }
        guard let number = Double(try Self.text(raw, key).trimmingCharacters(in: .whitespaces)) else {
            throw AppError("'\(key)' must be a number")
        }
        return number
    }

    func int(_ key: String) throws -> Int? {
        try double(key).map { Int($0) }
    }

    func taskID(_ key: String) throws -> Int64? {
        guard let raw = value(key) else { return nil }
        guard let id = TaskID.parse(try Self.text(raw, key)) else {
            throw AppError("'\(key)' must be a task ID like \(TaskID.format(12))")
        }
        return id
    }

    func requiredTaskID(_ key: String) throws -> Int64 {
        guard let id = try taskID(key) else { throw AppError("'\(key)' is required") }
        return id
    }

    /// A JSON array, or comma-separated text from the command line.
    func strings(_ key: String) throws -> [String]? {
        guard let raw = value(key) else { return nil }
        if let list = raw as? [Any] {
            return try list.map { try Self.text($0, key) }
        }
        return try Self.text(raw, key).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Select options as names, or as `{"name": …, "color": 0-6}` objects; colours are nil unless every option has one.
    func options(_ key: String) throws -> (names: [String], colors: [Int]?)? {
        guard let raw = value(key) else { return nil }
        guard let list = raw as? [Any], list.contains(where: { $0 is [String: Any] }) else {
            return (try strings(key) ?? [], nil)
        }
        let pairs = try list.map { try Self.option($0, key) }
        let colors = pairs.compactMap(\.color)
        return (pairs.map(\.name), colors.count == pairs.count ? colors : nil)
    }

    static func option(_ raw: Any, _ key: String) throws -> (name: String, color: Int?) {
        guard let object = raw as? [String: Any] else { return (try text(raw, key), nil) }
        return (try text(object["name"] ?? "", key), (object["color"] as? NSNumber)?.intValue)
    }

    func object(_ key: String) throws -> [String: Any]? {
        guard let raw = value(key) else { return nil }
        guard let object = raw as? [String: Any] else {
            throw AppError("'\(key)' must be an object like {\"Status\": \"Done\"}")
        }
        return object
    }

    /// nil when the key is absent; `.some(nil)` when it is null (clear it); else the value.
    func nullable<T>(_ key: String, _ read: (String) throws -> T?) throws -> T?? {
        guard has(key) else { return nil }
        return .some(try read(key))
    }

    func priority(_ key: String) throws -> Priority? {
        guard let text = try string(key) else { return nil }
        guard let priority = Priority.parse(text) else {
            throw AppError("'\(key)' must be one of \(Priority.allCases.map(\.name).joined(separator: ", "))")
        }
        return priority
    }

    func sort(_ key: String) throws -> TaskSort {
        guard let text = try string(key) else { return .position }
        guard let sort = TaskSort(rawValue: text.lowercased()) else {
            throw AppError("'\(key)' must be one of \(TaskSort.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        return sort
    }

    /// Field name to value; null clears a field.
    func fieldValues(_ key: String) throws -> [String: String?] {
        try (object(key) ?? [:]).mapValues { try Self.optionalText($0, key) }
    }

    func taskChanges() throws -> TaskChanges {
        var changes = TaskChanges()
        changes.title = try string("title")
        changes.description = try string("description")
        changes.completed = try bool("completed")
        changes.priority = try priority("priority")
        changes.project = try nullable("project", string)
        changes.startDate = try nullable("start_date", string)
        changes.dueDate = try nullable("due_date", string)
        changes.estimateHours = try nullable("estimate_hours", double)
        changes.fields = try fieldValues("fields")
        return changes
    }

    func taskFilter() throws -> TaskFilter {
        var filter = TaskFilter()
        filter.query = try string("query")
        filter.project = try string("project")
        filter.completed = try bool("completed")
        filter.priority = try priority("priority")
        filter.blocked = try bool("blocked")
        filter.fields = try fieldValues("fields").compactMapValues { $0 }
        filter.dueAfter = try string("due_after")
        filter.dueBefore = try string("due_before")
        filter.sort = try sort("sort")
        filter.limit = try int("limit") ?? 50
        return filter
    }
}
