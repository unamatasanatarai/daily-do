import Foundation

/// All DayDo data, in one SQLite file shared by the app, the `daydo` CLI and the MCP server.
final class Store {
    let db: SQLiteDatabase
    /// Who changes made through this store are recorded as: `me` in the app, `ai` over MCP, `cli` in a shell.
    var author = "me"

    static let schemaVersion: Int64 = 4

    init(path: String) throws {
        db = try SQLiteDatabase(path: path)
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;")
        try migrate()
    }

    /// `$DAYDO_DB` when set, else `~/Library/Application Support/DayDo/daydo.sqlite`.
    static func defaultPath(environment: [String: String] = ProcessInfo.processInfo.environment,
                            home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        if let custom = nonEmpty(environment["DAYDO_DB"]) {
            return custom
        }
        return home.appendingPathComponent("Library/Application Support/DayDo/daydo.sqlite").path
    }

    static func open(path: String = defaultPath()) throws -> Store {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try Store(path: path)
    }

    private func migrate() throws {
        let version = try db.query("PRAGMA user_version").first?.int("user_version") ?? 0
        guard version < Self.schemaVersion else { return }
        let steps: [() throws -> Void] = [{ try self.db.execute(Self.schemaV1) }, { try self.db.execute(Self.schemaV2) },
                                          { try self.db.execute(Self.schemaV3) }, migrateBuiltIns]
        try db.transaction {
            for (index, step) in steps.enumerated() where index >= version {
                try step()
            }
            try db.execute("PRAGMA user_version = \(Self.schemaVersion)")
        }
    }

    /// Schema v4: Priority and Estimate stop being built in and become custom fields like Status, so a project
    /// that does not need them can leave them out. "Priority" is a select field (Urgent, High, Medium, Low, in
    /// the colours they had); "Estimate" a number field shown with "h", and the workload's hours field. Every
    /// task keeps its values; the old columns go. A field already using either name keeps it, and the new one
    /// gets " (built-in)" added.
    private func migrateBuiltIns() throws {
        let priority = try addField(Self.freeName("Priority", try fieldNames()), type: "select", options: Self.priorityOptions)
        try db.run("""
            INSERT INTO field_values (task_id, field_id, value)
            SELECT id, ?, CASE priority WHEN 4 THEN 'Urgent' WHEN 3 THEN 'High' WHEN 2 THEN 'Medium' ELSE 'Low' END
            FROM tasks WHERE priority > 0
            """, [priority])
        let estimate = try addField(Self.freeName("Estimate", try fieldNames()), type: "number", suffix: "h")
        try db.run("""
            INSERT INTO field_values (task_id, field_id, value)
            SELECT id, ?, CASE WHEN estimate_hours = CAST(estimate_hours AS INTEGER)
                THEN CAST(CAST(estimate_hours AS INTEGER) AS TEXT) ELSE CAST(estimate_hours AS TEXT) END
            FROM tasks WHERE estimate_hours IS NOT NULL
            """, [estimate])
        try db.run("INSERT OR REPLACE INTO settings (key, value) VALUES ('hours_field', ?)", [String(estimate)])
        try db.execute("ALTER TABLE tasks DROP COLUMN priority; ALTER TABLE tasks DROP COLUMN estimate_hours;")
    }

    static let priorityOptions = #"[{"name":"Urgent","color":5},{"name":"High","color":2},{"name":"Medium","color":4},{"name":"Low","color":3}]"#

    private func fieldNames() throws -> [String] {
        try db.query("SELECT name FROM fields").map { $0.string("name") }
    }

    /// The name, or the name with " (built-in)" when a field already has it.
    static func freeName(_ name: String, _ taken: [String]) -> String {
        taken.contains { $0.caseInsensitiveCompare(name) == .orderedSame } ? name + " (built-in)" : name
    }

    /// A field added by a migration, last in order; its id.
    private func addField(_ name: String, type: String, options: String = "[]", suffix: String = "") throws -> Int64 {
        try db.run("""
            INSERT INTO fields (name, type, options, position, suffix)
            VALUES (?, ?, ?, (SELECT COALESCE(MAX(position), -1) + 1 FROM fields), ?)
            """, [name, type, options, suffix])
        return db.lastInsertID
    }

    /// Number fields' prefix and suffix, and the projects a field is used in (a JSON list of project ids; NULL
    /// means every project).
    private static let schemaV3 = """
    ALTER TABLE fields ADD COLUMN prefix TEXT NOT NULL DEFAULT '';
    ALTER TABLE fields ADD COLUMN suffix TEXT NOT NULL DEFAULT '';
    ALTER TABLE fields ADD COLUMN project_ids TEXT;
    """

    /// Colours for projects, edited comments, task history and workload settings.
    /// Select options gain colours inside their JSON, which still reads the plain v1 list.
    private static let schemaV2 = """
    ALTER TABLE projects ADD COLUMN color INTEGER NOT NULL DEFAULT 0;
    UPDATE projects SET color = (id - 1) % 7;
    ALTER TABLE comments ADD COLUMN edited_at TEXT;
    CREATE TABLE activity (
        id INTEGER PRIMARY KEY,
        task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        author TEXT NOT NULL,
        summary TEXT NOT NULL,
        created_at TEXT NOT NULL
    );
    CREATE INDEX activity_task ON activity(task_id);
    CREATE TABLE settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );
    """

    static let schemaV1 = """
    CREATE TABLE projects (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL UNIQUE COLLATE NOCASE
    );
    CREATE TABLE tasks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        completed INTEGER NOT NULL DEFAULT 0,
        priority INTEGER NOT NULL DEFAULT 0,
        project_id INTEGER REFERENCES projects(id) ON DELETE SET NULL,
        start_date TEXT,
        due_date TEXT,
        estimate_hours REAL,
        position REAL NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        completed_at TEXT
    );
    CREATE TABLE fields (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL UNIQUE COLLATE NOCASE,
        type TEXT NOT NULL,
        options TEXT NOT NULL DEFAULT '[]',
        default_value TEXT,
        position INTEGER NOT NULL
    );
    CREATE TABLE field_values (
        task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        field_id INTEGER NOT NULL REFERENCES fields(id) ON DELETE CASCADE,
        value TEXT NOT NULL,
        PRIMARY KEY (task_id, field_id)
    );
    CREATE TABLE relations (
        blocker_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        blocked_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        PRIMARY KEY (blocker_id, blocked_id),
        CHECK (blocker_id <> blocked_id)
    );
    CREATE TABLE comments (
        id INTEGER PRIMARY KEY,
        task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        author TEXT NOT NULL,
        body TEXT NOT NULL,
        created_at TEXT NOT NULL
    );
    CREATE INDEX comments_task ON comments(task_id);
    CREATE INDEX relations_blocked ON relations(blocked_id);
    INSERT INTO fields (name, type, options, default_value, position)
        VALUES ('Status', 'select', '["To do","In progress","Waiting","Done"]', 'To do', 0);
    """

    // MARK: - Tasks

    func createTask(title: String, _ changes: TaskChanges = TaskChanges()) throws -> TaskItem {
        try db.transaction {
            let now = Day.timestamp()
            let position = try db.query("SELECT COALESCE(MAX(position), 0) + 1 AS next FROM tasks").first?.double("next") ?? 1
            try db.run("INSERT INTO tasks (title, position, created_at, updated_at) VALUES (?, ?, ?, ?)",
                       [title, position, now, now])
            let id = db.lastInsertID
            var all = changes
            all.title = changes.title ?? title
            try record(id, "created this task")
            _ = try apply(all, to: id)
            try applyFieldDefaults(to: id, except: Set(changes.fields.keys))
            return try requireTask(id)
        }
    }

    /// Changes the task and records each change in its activity.
    func updateTask(_ id: Int64, _ changes: TaskChanges) throws -> TaskItem {
        try db.transaction {
            let before = try requireTask(id)
            let after = try apply(changes, to: id)
            for summary in Self.changeSummaries(from: before, to: after) {
                try record(id, summary)
            }
            return after
        }
    }

    private func apply(_ changes: TaskChanges, to id: Int64) throws -> TaskItem {
        try db.transaction {
            var task = try requireTask(id)
            try Self.applyText(changes, to: &task)
            Self.applyState(changes, to: &task)
            Self.applySchedule(changes, to: &task)
            if let project = changes.project {
                task.project = nonEmpty(project)
            }
            try Self.validateSchedule(task)
            try save(task)
            try setFieldValues(id, changes.fields)
            return try requireTask(id)
        }
    }

    func deleteTask(_ id: Int64) throws {
        guard try db.run("DELETE FROM tasks WHERE id = ?", [id]) > 0 else {
            throw Self.missingTask(id)
        }
    }

    func task(_ id: Int64) throws -> TaskItem? {
        try loadTasks(where: "WHERE t.id = ?", [id]).first
    }

    func requireTask(_ id: Int64) throws -> TaskItem {
        guard let task = try task(id) else { throw Self.missingTask(id) }
        return task
    }

    /// Every task, in board order, with fields, relations and comments.
    func allTasks() throws -> [TaskItem] {
        try loadTasks(where: "", [])
    }

    /// Puts the task right after `anchor` in the shared manual order (board columns and the list); nil puts it first.
    /// Several tasks with the same properties, in the given order. `after`: nil leaves them at the end,
    /// .some(nil) puts them first, .some(id) right after that task. Blank titles are skipped.
    func createTasks(titles: [String], _ changes: TaskChanges = TaskChanges(), after anchor: Int64?? = nil) throws -> [TaskItem] {
        try db.transaction {
            var previous = anchor
            var made: [TaskItem] = []
            for title in titles.compactMap({ nonEmpty(Self.oneLine($0)) }) {
                let task = try createTask(title: title, changes)
                try previous.map { try moveTask(task.id, after: $0) }
                previous = .some(task.id)
                made.append(task)
            }
            return try made.map { try requireTask($0.id) }
        }
    }

    /// "Copy of …": everything the original has (description, project, dates, fields),
    /// right after it. Comments, relations and completion stay with the original.
    func duplicateTask(_ id: Int64) throws -> TaskItem {
        try copyTask(id, titlePrefix: "Copy of ")
    }

    /// "Followup on: …": the same copy, blocked by the original.
    func followUpTask(_ id: Int64) throws -> TaskItem {
        try db.transaction {
            let copy = try copyTask(id, titlePrefix: "Followup on: ")
            try link(blocker: id, blocks: copy.id)
            return try requireTask(copy.id)
        }
    }

    private func copyTask(_ id: Int64, titlePrefix prefix: String) throws -> TaskItem {
        try db.transaction {
            let original = try requireTask(id)
            let copy = try createTask(title: prefix + original.title, Self.copied(original))
            try moveTask(copy.id, after: id)
            return try requireTask(copy.id)
        }
    }

    static func copied(_ original: TaskItem) -> TaskChanges {
        var changes = TaskChanges()
        changes.description = original.description
        changes.project = .some(original.project)
        changes.startDate = .some(original.startDate)
        changes.dueDate = .some(original.dueDate)
        changes.fields = original.fields.mapValues { Optional($0) }
        return changes
    }

    func moveTask(_ id: Int64, after anchor: Int64?) throws {
        try db.transaction {
            _ = try requireTask(id)
            var order = try otherPositions(excluding: id)
            if Self.needsRenumbering(order) {
                try renumberPositions()
                order = try otherPositions(excluding: id)
            }
            let position = Self.position(after: anchor, in: order)
            try db.run("UPDATE tasks SET position = ?, updated_at = ? WHERE id = ?", [position, Day.timestamp(), id])
        }
    }

    static func missingTask(_ id: Int64) -> AppError {
        AppError("Task \(TaskID.format(id)) not found")
    }

    /// Titles are one line: line breaks (typed, pasted or sent by an agent) become single spaces.
    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func applyText(_ changes: TaskChanges, to task: inout TaskItem) throws {
        if let title = changes.title {
            guard let trimmed = nonEmpty(title) else { throw AppError("Title cannot be empty") }
            task.title = oneLine(trimmed)
        }
        if let description = changes.description {
            task.description = description
        }
    }

    static func applyState(_ changes: TaskChanges, to task: inout TaskItem) {
        if let completed = changes.completed, completed != task.completed {
            task.completed = completed
            task.completedAt = completed ? Day.timestamp() : nil
        }
    }

    static func applySchedule(_ changes: TaskChanges, to task: inout TaskItem) {
        if let start = changes.startDate {
            task.startDate = nonEmpty(start)
        }
        if let due = changes.dueDate {
            task.dueDate = nonEmpty(due)
        }
    }

    static func validateSchedule(_ task: TaskItem) throws {
        for (name, value) in [("start_date", task.startDate), ("due_date", task.dueDate)] {
            if let value = value, !Day.isValid(value) {
                throw AppError("\(name) must be a date like 2027-01-31, got '\(value)'")
            }
        }
        try validateRange(task)
    }

    private static func validateRange(_ task: TaskItem) throws {
        if let start = task.startDate {
            guard let due = task.dueDate else { throw AppError("A start_date needs a due_date (the end of the range)") }
            guard start <= due else { throw AppError("start_date \(start) is after due_date \(due)") }
        }
    }

    private func save(_ task: TaskItem) throws {
        let projectID = try task.project.map(projectID(forName:))
        try db.run("""
            UPDATE tasks SET title = ?, description = ?, completed = ?, project_id = ?,
                start_date = ?, due_date = ?, completed_at = ?, updated_at = ?
            WHERE id = ?
            """, [task.title, task.description, task.completed, projectID,
                  task.startDate, task.dueDate, task.completedAt, Day.timestamp(), task.id])
    }

    private func loadTasks(where clause: String, _ params: [SQLBindable?]) throws -> [TaskItem] {
        let rows = try db.query("""
            SELECT t.*, p.name AS project_name FROM tasks t
            LEFT JOIN projects p ON p.id = t.project_id \(clause)
            ORDER BY t.position, t.id
            """, params)
        var tasks = rows.map(Self.task(from:))
        try attachDetails(to: &tasks)
        return tasks
    }

    static func task(from row: Row) -> TaskItem {
        TaskItem(
            id: row.int("id"),
            title: row.string("title"),
            description: row.string("description"),
            completed: row.int("completed") != 0,
            project: row.text("project_name"),
            startDate: row.text("start_date"),
            dueDate: row.text("due_date"),
            position: row.number("position"),
            createdAt: row.string("created_at"),
            updatedAt: row.string("updated_at"),
            completedAt: row.text("completed_at")
        )
    }

    /// Fills in field values, relations and comments. Single-user data is small, so it reads the side tables whole.
    private func attachDetails(to tasks: inout [TaskItem]) throws {
        let values = try fieldValuesByTask()
        let links = try db.query("""
            SELECT r.blocker_id, r.blocked_id, b.completed AS blocker_done
            FROM relations r JOIN tasks b ON b.id = r.blocker_id ORDER BY r.blocker_id, r.blocked_id
            """)
        let comments = try commentsByTask()
        let hours = try settings().hoursField
        for index in tasks.indices {
            let id = tasks[index].id
            tasks[index].fields = values[id] ?? [:]
            tasks[index].estimateHours = hours.flatMap { tasks[index].fields[$0] }.flatMap(Double.init)
            tasks[index].comments = comments[id] ?? []
            Self.attachLinks(links, to: &tasks[index])
        }
    }

    static func attachLinks(_ links: [Row], to task: inout TaskItem) {
        let blockers = links.filter { $0.int("blocked_id") == task.id }
        task.blockedBy = blockers.map { $0.int("blocker_id") }
        task.isBlocked = blockers.contains { $0.int("blocker_done") == 0 }
        task.blocks = links.filter { $0.int("blocker_id") == task.id }.map { $0.int("blocked_id") }
    }

    private func fieldValuesByTask() throws -> [Int64: [String: String]] {
        let rows = try db.query("SELECT v.task_id, f.name, v.value FROM field_values v JOIN fields f ON f.id = v.field_id")
        var result: [Int64: [String: String]] = [:]
        for row in rows {
            result[row.int("task_id"), default: [:]][row.string("name")] = row.text("value")
        }
        return result
    }

    private func commentsByTask() throws -> [Int64: [TaskComment]] {
        let rows = try db.query("SELECT * FROM comments ORDER BY created_at, id")
        var result: [Int64: [TaskComment]] = [:]
        for row in rows {
            result[row.int("task_id"), default: []].append(Self.comment(from: row))
        }
        return result
    }

    // MARK: - Manual order

    private func otherPositions(excluding id: Int64) throws -> [(id: Int64, position: Double)] {
        try db.query("SELECT id, position FROM tasks WHERE id <> ? ORDER BY position, id", [id])
            .map { (id: $0.int("id"), position: $0.number("position")) }
    }

    /// Midpoints halve the gap each time; renumber once neighbours get too close to tell apart.
    static func needsRenumbering(_ order: [(id: Int64, position: Double)]) -> Bool {
        zip(order, order.dropFirst()).contains { $1.position - $0.position < 1e-6 }
    }

    private func renumberPositions() throws {
        let ids = try db.query("SELECT id FROM tasks ORDER BY position, id").map { $0.int("id") }
        for (index, id) in ids.enumerated() {
            try db.run("UPDATE tasks SET position = ? WHERE id = ?", [Double(index + 1), id])
        }
    }

    static func position(after anchor: Int64?, in order: [(id: Int64, position: Double)]) -> Double {
        let index = anchor.flatMap { id in order.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        let lower = index > 0 ? order[index - 1].position : nil
        let upper = index < order.count ? order[index].position : nil
        return between(lower, upper)
    }

    static func between(_ lower: Double?, _ upper: Double?) -> Double {
        switch (lower, upper) {
        case let (low?, high?): return (low + high) / 2
        case let (low?, nil): return low + 1
        case let (nil, high?): return high - 1
        default: return 1
        }
    }
}
