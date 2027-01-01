import Foundation

/// Task IDs are stored as integers and shown as `DD-<number>`.
enum TaskID {
    static let prefix = "DD"

    static func format(_ number: Int64) -> String {
        "\(prefix)-\(number)"
    }

    /// Accepts `DD-12`, `dd-12`, `DD-012`, `#12` or `12`.
    static func parse(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let upper = (trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed).uppercased()
        let marker = prefix + "-"
        let digits = upper.hasPrefix(marker) ? String(upper.dropFirst(marker.count)) : upper
        return Int64(digits)
    }
}

enum Priority: Int, CaseIterable {
    case none, low, medium, high, urgent

    var name: String {
        String(describing: self)
    }

    /// Accepts a name (`high`) or a number (`3`).
    static func parse(_ text: String) -> Priority? {
        let lower = text.trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.first { $0.name == lower || String($0.rawValue) == lower }
    }
}

enum FieldType: String, CaseIterable {
    case text, number, select, date
}

/// A user-defined property of every task. `Status` is one of these, seeded as a select field.
struct CustomField: Equatable {
    let id: Int64
    var name: String
    var type: FieldType
    var options: [String]
    var defaultValue: String?
    /// Palette slot of each option, parallel to `options`.
    var colors: [Int] = []
    /// Shown before and after a number field's value, such as "£" or "zł"; stored values stay plain numbers.
    var prefix = ""
    var suffix = ""
    /// The projects that use the field; nil means every project. Elsewhere it is hidden and cannot be set.
    var projects: [String]?

    /// The option's palette slot; options without one use their position.
    func color(of option: String) -> Int {
        guard let index = options.firstIndex(of: option) else { return 0 }
        return index < colors.count ? colors[index] : index
    }

    /// True when a task in `project` (nil: no project) has this field.
    func applies(to project: String?) -> Bool {
        guard let projects = projects else { return true }
        return project.map { name in projects.contains { $0.caseInsensitiveCompare(name) == .orderedSame } } ?? false
    }

    /// A value as shown: a number with its prefix and suffix ("£12", "12 zł"); any other value as stored.
    func shown(_ value: String) -> String {
        type == .number ? prefix + value + suffix : value
    }
}

struct TaskComment: Equatable {
    let id: Int64
    let author: String
    let body: String
    let createdAt: String
    var editedAt: String?
}

/// One line of a task's history, such as "changed Status to Done".
struct ActivityEntry: Equatable {
    let id: Int64
    let taskID: Int64
    let author: String
    let summary: String
    let createdAt: String
}

/// How much work fits in a day, for the workload.
struct WorkSettings: Equatable {
    var capacityHours = 8.0
    /// Weekday numbers that are working days: 1 is Sunday, 7 is Saturday.
    var workingDays: Set<Int> = [2, 3, 4, 5, 6]
    /// Days with no capacity, such as holidays.
    var daysOff: Set<String> = []

    func isWorking(_ day: String) -> Bool {
        workingDays.contains(Day.weekday(day) ?? 0) && !daysOff.contains(day)
    }

    func capacity(on day: String) -> Double {
        isWorking(day) ? capacityHours : 0
    }

    /// A copy with the capacity typed by the user; text that is not a number keeps the old one.
    func with(capacity text: String) -> WorkSettings {
        var copy = self
        copy.capacityHours = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? capacityHours
        return copy
    }

    func toggling(_ weekday: Int) -> WorkSettings {
        var copy = self
        copy.workingDays.formSymmetricDifference([weekday])
        return copy
    }

    func adding(dayOff day: String) -> WorkSettings {
        var copy = self
        copy.daysOff.insert(day.trimmingCharacters(in: .whitespaces))
        return copy
    }

    func removing(dayOff day: String) -> WorkSettings {
        var copy = self
        copy.daysOff.remove(day)
        return copy
    }

    static let weekdayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// "mon" or "Monday" → 2.
    static func weekdayNumber(_ name: String) -> Int? {
        let prefix = name.trimmingCharacters(in: .whitespaces).lowercased().prefix(3)
        return weekdayNames.firstIndex(of: String(prefix)).map { $0 + 1 }
    }
}

struct TaskItem: Equatable, Identifiable {
    var id: Int64
    var title: String
    var description = ""
    var completed = false
    var priority = Priority.none
    var project: String?
    /// Set only for a date range; a single due date has no start date.
    var startDate: String?
    var dueDate: String?
    var estimateHours: Double?
    var position = 0.0
    var createdAt = ""
    var updatedAt = ""
    var completedAt: String?
    var fields: [String: String] = [:]
    var blocks: [Int64] = []
    var blockedBy: [Int64] = []
    /// True while any task blocking this one is still open.
    var isBlocked = false
    var comments: [TaskComment] = []
}

/// A partial update. `nil` leaves a property alone; `.some(nil)` clears a clearable one.
struct TaskChanges {
    var title: String?
    var description: String?
    var completed: Bool?
    var priority: Priority?
    var project: String??
    var startDate: String??
    var dueDate: String??
    var estimateHours: Double??
    /// Field name to new value; a nil value clears the field.
    var fields: [String: String?] = [:]
}

/// Calendar days as `yyyy-MM-dd` strings, and timestamps.
enum Day {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let stamp = ISO8601DateFormatter()

    /// Parsed days are remembered: the workload asks about the same few hundred days many times per frame, and
    /// a DateFormatter round trip is slow. Absent dates are remembered too (as nil).
    private static var parsed: [String: Date?] = [:]
    private static let lock = NSLock()

    static func date(_ text: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if let known = parsed[text] {
            return known
        }
        let date = formatter.date(from: text).flatMap { formatter.string(from: $0) == text ? $0 : nil }
        if parsed.count > 20_000 {
            parsed.removeAll()
        }
        parsed[text] = date
        return date
    }

    static func isValid(_ text: String) -> Bool {
        date(text) != nil
    }

    /// The calendar day of a date as `yyyy-MM-dd` (dates from `date(_:)` are UTC midnights).
    static func string(_ date: Date) -> String {
        formatter.string(from: date)
    }

    /// 1 is Sunday, 7 is Saturday.
    static func weekday(_ text: String) -> Int? {
        date(text).map { utcCalendar.component(.weekday, from: $0) }
    }

    static func isWeekend(_ text: String) -> Bool {
        [1, 7].contains(weekday(text) ?? 0)
    }

    /// Days from `start` to `end`; negative when `end` is earlier.
    static func offset(from start: String, to end: String) -> Int? {
        guard let first = date(start), let last = date(end) else { return nil }
        return Int((last.timeIntervalSince(first) / 86_400).rounded())
    }

    static func mondayOfWeek(_ text: String) -> String? {
        weekday(text).flatMap { adding(-((($0 + 5) % 7)), to: text) }
    }

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    static func adding(_ days: Int, to text: String) -> String? {
        date(text).map { formatter.string(from: $0.addingTimeInterval(Double(days) * 86_400)) }
    }

    /// Every day from `start` to `end`, both included; empty when the range is invalid.
    static func range(_ start: String, _ end: String) -> [String] {
        guard let first = date(start), let last = date(end), first <= last else { return [] }
        let count = Int((last.timeIntervalSince(first) / 86_400).rounded())
        return (0...count).map { formatter.string(from: first.addingTimeInterval(Double($0) * 86_400)) }
    }

    static func today(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func timestamp(_ now: Date = Date()) -> String {
        stamp.string(from: now)
    }
}

/// Empty or blank text counts as no value.
func nonEmpty(_ text: String?) -> String? {
    guard let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return text
}
