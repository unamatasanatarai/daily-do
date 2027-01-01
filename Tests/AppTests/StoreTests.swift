import Foundation

enum StoreTests {
    static func run(testRunner: TestRunner) {
        runDatabase(testRunner)
        runModels(testRunner)
        runTasks(testRunner)
        runOrder(testRunner)
        runFields(testRunner)
        runProjectsRelationsComments(testRunner)
        runQueries(testRunner)
        runWorkload(testRunner)
    }

    // MARK: - SQLite

    static func runDatabase(_ test: TestRunner) {
        test("SQLite reports a database it cannot open") {
            try expectError("Cannot open database") { _ = try SQLiteDatabase(path: "/nonexistent-\(UUID().uuidString)/x/db.sqlite") }
        }

        test("SQLite binds and reads every value type") {
            let db = try SQLiteDatabase(path: ":memory:")
            try db.execute("CREATE TABLE t (a INTEGER, b INTEGER, c REAL, d TEXT, e INTEGER, f TEXT)")
            let changed = try db.run("INSERT INTO t VALUES (?, ?, ?, ?, ?, ?)", [Int(7), Int64(8), 1.5, "żółw", true, nil])
            try expectEqual(changed, 1)
            try expectEqual(db.lastInsertID, 1)
            let row = try db.query("SELECT * FROM t").first ?? [:]
            try expectEqual(row.int("a"), 7)
            try expectEqual(row.int("b"), 8)
            try expectEqual(row.double("c"), 1.5)
            try expectEqual(row.text("d"), "żółw")
            try expectEqual(row.int("e"), 1)
            try expect(row["f"] == nil, "NULL columns are absent")
            try expectEqual(row.string("missing"), "")
            try expectEqual(row.number("missing"), 0)
            try expect(try db.dataVersion() >= 0)
        }

        test("The app sees what another process (MCP, CLI) commits, and reloads") {
            let path = NSTemporaryDirectory() + "daydo-watch-\(UUID().uuidString).sqlite"
            defer { ["", "-wal", "-shm"].forEach { try? FileManager.default.removeItem(atPath: path + $0) } }
            let model = AppModel(store: try Store.open(path: path))
            let other = try Store.open(path: path)
            model.startWatching(every: 60)
            try expect(model.isWatching)
            _ = try other.createTask(title: "From MCP")
            try expect(!model.tasks.contains { $0.title == "From MCP" })
            model.checkForChanges()
            try expect(model.tasks.contains { $0.title == "From MCP" })
            model.checkForChanges()
            try expectEqual(model.tasks.filter { $0.title == "From MCP" }.count, 1)
            model.stopWatching()
            try expect(!model.isWatching)
        }

        test("SQLite reports SQL errors and rolls back failed transactions") {
            let db = try SQLiteDatabase(path: ":memory:")
            try expectError("syntax error") { try db.execute("NOT SQL") }
            try expectError("no such table") { _ = try db.query("SELECT * FROM missing_table") }
            try db.execute("CREATE TABLE t (a INTEGER)")
            try expectError("boom") {
                try db.transaction {
                    try db.run("INSERT INTO t VALUES (1)")
                    throw AppError("boom")
                }
            }
            try expectEqual(try db.query("SELECT * FROM t").count, 0)
            let inner = try db.transaction { try db.transaction { try db.run("INSERT INTO t VALUES (2)") } }
            try expectEqual(inner, 1)
            try expectEqual(try db.query("SELECT * FROM t").count, 1)
        }
    }

    // MARK: - Models

    static func runModels(_ test: TestRunner) {
        test("Task IDs format and parse") {
            try expectEqual(TaskID.format(12), "DD-12")
            try expectEqual(TaskID.parse("DD-12"), 12)
            try expectEqual(TaskID.parse(" dd-7 "), 7)
            try expectEqual(TaskID.parse("42"), 42)
            try expectEqual(TaskID.parse("dd-05"), 5)
            try expectEqual(TaskID.parse("#5"), 5)
            var five = TaskItem(id: 5, title: "Five")
            five.project = "Work"
            try expect(Store.matchesText(five, "dd-05") && Store.matchesText(five, "#5") && Store.matchesText(five, "DD-5 work"))
            try expect(!Store.matchesText(five, "dd-06"))
            let others = [TaskItem(id: 50, title: "Fifty"), five, TaskItem(id: 15, title: "Fifteen")]
            try expectEqual(AppModel.exactFirst(others, query: "dd-5").map(\.id), [5, 50, 15])
            try expectEqual(AppModel.exactFirst(others, query: "fif").map(\.id), [50, 5, 15])
            try expectEqual(AppModel.exactFirst(others, query: "dd-9").map(\.id), [50, 5, 15])
            try expect(TaskID.parse("XX-1") == nil)
        }

        test("Days are strict yyyy-MM-dd and ranges include both ends") {
            try expect(Day.isValid("2027-02-28"))
            try expect(!Day.isValid("2027-02-30"))
            try expect(!Day.isValid("2027-1-5"))
            try expectEqual(Day.adding(3, to: "2027-02-27"), "2027-03-02")
            try expect(Day.adding(1, to: "bad") == nil)
            try expectEqual(Day.range("2027-01-30", "2027-02-01"), ["2027-01-30", "2027-01-31", "2027-02-01"])
            try expectEqual(Day.range("2027-02-01", "2027-01-30"), [])
            try expectEqual(Day.range("bad", "2027-01-30"), [])
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
            try expectEqual(Day.today(Date(timeIntervalSince1970: 86_400 * 365), calendar: calendar), "1971-01-01")
            try expect(Day.timestamp().hasSuffix("Z"))
        }

        test("nonEmpty treats blank text as missing") {
            try expect(nonEmpty(nil) == nil)
            try expect(nonEmpty("  \n") == nil)
            try expectEqual(nonEmpty(" a "), " a ")
        }
    }

    // MARK: - Tasks

    static func runTasks(_ test: TestRunner) {
        test("Default database path honours DAYDO_DB") {
            try expectEqual(Store.defaultPath(environment: ["DAYDO_DB": "/x/y.sqlite"]), "/x/y.sqlite")
            let path = Store.defaultPath(environment: [:], home: URL(fileURLWithPath: "/Users/me"))
            try expectEqual(path, "/Users/me/Library/Application Support/DayDo/daydo.sqlite")
        }

        test("Priority and Estimate are fields; a task's hours are the hours field's value") {
            try withStore { store in
                let priority = try store.requireField("Priority")
                try expectEqual(priority.options, ["Urgent", "High", "Medium", "Low"])
                try expectEqual(priority.colors, [5, 2, 4, 3])
                let estimate = try store.requireField("Estimate")
                try expectEqual(estimate.type, .number)
                try expectEqual(estimate.shown("6"), "6h")
                try expectEqual(try store.settings().hoursField, "Estimate")
                var changes = TaskChanges()
                changes.fields = ["Estimate": "6h", "Priority": "urgent"]
                let task = try store.createTask(title: "Sized", changes)
                try expectEqual(task.fields, ["Status": "To do", "Priority": "Urgent", "Estimate": "6"])
                try expectEqual(task.estimateHours, 6)
                _ = try store.updateField("Estimate", newName: "Effort")
                try expectEqual(try store.settings().hoursField, "Effort") // a renamed field stays the hours field
                try expectEqual(try store.requireTask(task.id).estimateHours, 6)
                var settings = try store.settings()
                settings.hoursField = nil
                try store.saveSettings(settings)
                try expect(try store.settings().hoursField == nil && store.requireTask(task.id).estimateHours == nil)
                settings.hoursField = "Status"
                try expectError("hours_field must be a number field; 'Status' is select") { try store.saveSettings(settings) }
                settings.hoursField = "Nope"
                try expectError("No custom field named 'Nope'") { try store.saveSettings(settings) }
                settings.hoursField = "Effort"
                try store.saveSettings(settings)
                try store.deleteField("Effort")
                try expect(try store.settings().hoursField == nil, "a deleted hours field plans no hours")
                try expectEqual(Store.freeName("Priority", ["priority"]), "Priority (built-in)")
                try expectEqual(Store.freeName("Estimate", ["Status"]), "Estimate")
            }
        }

        test("Opening a store twice keeps its data and seeds the fields once") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-tests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let path = folder.appendingPathComponent("db.sqlite").path
            _ = try Store.open(path: path).createTask(title: "Keep me")
            let reopened = try Store.open(path: path)
            try expectEqual(try reopened.allTasks().map(\.title), ["Keep me"])
            try expectEqual(try reopened.fields().map(\.name), ["Status", "Priority", "Estimate"])
        }

        test("New tasks get defaults, trimmed titles and growing positions") {
            try withStore { store in
                let first = try store.createTask(title: "  First  ")
                let second = try store.createTask(title: "Second")
                try expectEqual(first.title, "First")
                try expectEqual(first.fields, ["Status": "To do"])
                try expect(second.position > first.position)
                try expect(!first.createdAt.isEmpty)
                try expectError("Title cannot be empty") { _ = try store.createTask(title: " ") }
            }
        }

        test("Updating a task changes only what is given and can clear values") {
            try withStore { store in
                var changes = TaskChanges()
                changes.description = "Notes"
                changes.project = "Work"
                changes.startDate = "2027-01-10"
                changes.dueDate = "2027-01-12"
                changes.fields = ["status": "In progress", "Priority": "High", "Estimate": "4"]
                let task = try store.createTask(title: "Plan", changes)
                try expectEqual(task.project, "Work")
                try expectEqual(task.fields["Status"], "In progress")
                var clear = TaskChanges()
                clear.startDate = .some(nil)
                clear.project = .some("")
                clear.fields = ["Status": nil, "Priority": nil, "Estimate": nil]
                let cleared = try store.updateTask(task.id, clear)
                try expect(cleared.startDate == nil && cleared.project == nil && cleared.estimateHours == nil)
                try expectEqual(cleared.dueDate, "2027-01-12")
                try expectEqual(cleared.description, "Notes")
                try expectEqual(cleared.fields, [:])
            }
        }

        test("Completing and reopening a task sets and clears completed_at") {
            try withStore { store in
                let task = try store.createTask(title: "Ship")
                var done = TaskChanges()
                done.completed = true
                let completed = try store.updateTask(task.id, done)
                try expect(completed.completed && completed.completedAt != nil)
                try expectEqual(completed.fields["Status"], "To do")
                done.completed = false
                let reopened = try store.updateTask(task.id, done)
                try expect(!reopened.completed && reopened.completedAt == nil)
            }
        }

        test("Task dates and numbers are validated") {
            try withStore { store in
                let id = try store.createTask(title: "Dates").id
                var changes = TaskChanges()
                changes.dueDate = "2027-13-01"
                try expectError("due_date must be a date") { _ = try store.updateTask(id, changes) }
                changes = TaskChanges()
                changes.startDate = "2027-01-01"
                try expectError("needs a due_date") { _ = try store.updateTask(id, changes) }
                changes.dueDate = "2026-12-01"
                try expectError("is after due_date") { _ = try store.updateTask(id, changes) }
                changes = TaskChanges()
                changes.fields = ["Estimate": "lots"]
                try expectError("'Estimate' needs a number, got 'lots'") { _ = try store.updateTask(id, changes) }
                try expectError("not found") { _ = try store.updateTask(999, TaskChanges()) }
            }
        }

        test("Deleting a task removes it and reports missing ones") {
            try withStore { store in
                let id = try store.createTask(title: "Gone").id
                try store.deleteTask(id)
                try expect(try store.task(id) == nil)
                try expectError("Task DD-\(id) not found") { try store.deleteTask(id) }
            }
        }
    }

    // MARK: - Manual order

    static func runOrder(_ test: TestRunner) {
        test("Moving a task places it after its anchor, first, or last") {
            try withStore { store in
                let a = try store.createTask(title: "A").id
                let b = try store.createTask(title: "B").id
                let c = try store.createTask(title: "C").id
                try store.moveTask(c, after: a)
                try expectEqual(try store.allTasks().map(\.title), ["A", "C", "B"])
                try store.moveTask(b, after: nil)
                try expectEqual(try store.allTasks().map(\.title), ["B", "A", "C"])
                try store.moveTask(b, after: c)
                try expectEqual(try store.allTasks().map(\.title), ["A", "C", "B"])
                try expectError("not found") { try store.moveTask(99, after: a) }
            }
        }

        test("Positions are renumbered when neighbours get too close") {
            try withStore { store in
                let a = try store.createTask(title: "A").id
                let b = try store.createTask(title: "B").id
                try store.db.run("UPDATE tasks SET position = 1.0000000001 WHERE id = ?", [b])
                let c = try store.createTask(title: "C").id
                try store.moveTask(c, after: a)
                try expectEqual(try store.allTasks().map(\.title), ["A", "C", "B"])
                try expectEqual(try store.allTasks().map(\.position), [1, 1.5, 2])
            }
        }

        test("Order helpers pick midpoints and detect crowding") {
            try expectEqual(Store.between(1, 2), 1.5)
            try expectEqual(Store.between(3, nil), 4)
            try expectEqual(Store.between(nil, 3), 2)
            try expectEqual(Store.between(nil, nil), 1)
            let order: [(id: Int64, position: Double)] = [(1, 1), (2, 2)]
            try expectEqual(Store.position(after: 1, in: order), 1.5)
            try expectEqual(Store.position(after: 2, in: order), 3)
            try expectEqual(Store.position(after: 77, in: order), 0)
            try expect(!Store.needsRenumbering(order))
            try expect(Store.needsRenumbering([(1, 1), (2, 1)]))
        }
    }

    // MARK: - Custom fields

    static func runFields(_ test: TestRunner) {
        test("Custom fields of every type validate their values") {
            try withStore { store in
                _ = try store.createField(name: "Effort", type: .number)
                _ = try store.createField(name: "Review on", type: .date)
                _ = try store.createField(name: "Notes", type: .text, options: ["ignored"])
                let energy = try store.createField(name: " Energy ", type: .select, options: [" Low", "High "], defaultValue: "low")
                try expectEqual(energy.name, "Energy")
                try expectEqual(energy.options, ["Low", "High"])
                try expectEqual(try store.requireField("notes").options, [])
                let task = try store.createTask(title: "Fields")
                try expectEqual(energy.defaultValue, "Low")
                try expectEqual(task.fields["Energy"], "Low")
                var changes = TaskChanges()
                changes.fields = ["Effort": " 3.5 ", "Review on": "2027-02-01", "Notes": "free text", "energy": "HIGH"]
                let updated = try store.updateTask(task.id, changes)
                try expectEqual(updated.fields["Effort"], "3.5")
                try expectEqual(updated.fields["Energy"], "High")
                for (name, value, message) in [("Effort", "lots", "needs a number"), ("Review on", "soon", "needs a date"),
                                               ("Energy", "Medium", "has no option"), ("Nope", "x", "No custom field")] {
                    changes.fields = [name: value]
                    try expectError(message) { _ = try store.updateTask(task.id, changes) }
                }
            }
        }

        test("Field definitions are validated") {
            try withStore { store in
                try expectError("needs a name") { _ = try store.createField(name: " ", type: .text) }
                try expectError("already exists") { _ = try store.createField(name: "status", type: .text) }
                try expectError("at least one option") { _ = try store.createField(name: "Mood", type: .select) }
                try expectError("at least one option") { _ = try store.createField(name: "Mood", type: .select, options: ["a", " "]) }
                try expectError("must be unique") { _ = try store.createField(name: "Mood", type: .select, options: ["a", "A"]) }
                try expectError("needs a number") { _ = try store.createField(name: "Size", type: .number, defaultValue: "big") }
                try expectEqual(Store.field(from: ["id": Int64(1), "name": "Odd", "type": "weird", "options": "{"]).type, .text)
                try expect(Store.decodeOptions("not json").isEmpty)
            }
        }

        test("Updating a field renames it, reorders options and keeps used options") {
            try withStore { store in
                let task = try store.createTask(title: "Board")
                let renamed = try store.updateField("Status", newName: "Stage", options: ["Waiting", "To do", "In progress", "Done", "Later"],
                                                   defaultValue: .some(nil))
                try expectEqual(renamed.name, "Stage")
                try expectEqual(renamed.options.first, "Waiting")
                try expect(renamed.defaultValue == nil)
                try expectEqual(try store.requireTask(task.id).fields["Stage"], "To do")
                try expectError("Tasks still use To do") { _ = try store.updateField("Stage", options: ["Done"]) }
                try expectError("No custom field") { _ = try store.updateField("Status") }
                let kept = try store.updateField("Stage", defaultValue: "later")
                try expectEqual(kept.defaultValue, "Later")
            }
        }

        test("Renaming an option moves tasks and the default with it") {
            try withStore { store in
                let task = try store.createTask(title: "Rename")
                let field = try store.renameOption(field: "Status", from: "To do", to: " Backlog ")
                try expectEqual(field.options.first, "Backlog")
                try expectEqual(field.defaultValue, "Backlog")
                try expectEqual(try store.requireTask(task.id).fields["Status"], "Backlog")
                let again = try store.renameOption(field: "Status", from: "Done", to: "Shipped")
                try expectEqual(again.defaultValue, "Backlog")
                try expectError("has no option 'Nope'") { _ = try store.renameOption(field: "Status", from: "Nope", to: "X") }
                try expectError("must be unique") { _ = try store.renameOption(field: "Status", from: "Waiting", to: "backlog") }
            }
        }

        test("Number fields keep a prefix and suffix; other types drop them") {
            try withStore { store in
                let price = try store.createField(name: "Price", type: .number, prefix: "£", suffix: "")
                try expectEqual(price.prefix, "£")
                try expectEqual(price.shown("12"), "£12")
                let cost = try store.createField(name: "Cost", type: .number, suffix: " zł")
                try expectEqual(cost.shown("12"), "12 zł") // the space stays
                let note = try store.createField(name: "Note", type: .text, prefix: "x", suffix: "y")
                try expectEqual(note.prefix + note.suffix, "")
                try expectEqual(note.shown("12"), "12")
                let updated = try store.updateField("Cost", prefix: "PLN\n", suffix: "")
                try expectEqual(updated.prefix, "PLN ")
                try expectEqual(updated.suffix, "")
                try expectEqual(try store.updateField("Cost", newName: "Costs").prefix, "PLN ") // nil leaves them
            }
        }

        test("A field can be used in chosen projects only") {
            try withStore { store in
                try store.createProject("Home")
                try store.createProject("Work")
                let hours = try store.createField(name: "Hours", type: .number, defaultValue: "1", projects: ["work"])
                try expectEqual(hours.projects, ["Work"])
                try expect(hours.applies(to: "WORK") && !hours.applies(to: "Home") && !hours.applies(to: nil))
                try expect(try store.requireField("Status").applies(to: nil), "nil projects: every project")
                try expectError("No project named 'Nope'") { _ = try store.createField(name: "X", type: .text, projects: ["Nope"]) }
                var changes = TaskChanges()
                changes.project = "Work"
                let work = try store.createTask(title: "Build", changes)
                try expectEqual(work.fields["Hours"], "1") // the default, for a project that uses it
                changes.project = "Home"
                let home = try store.createTask(title: "Sweep", changes)
                try expect(home.fields["Hours"] == nil, "no default where it is not used")
                var set = TaskChanges()
                set.fields = ["Hours": "3"]
                try expectError("'Hours' is not used in project 'Home'") { _ = try store.updateTask(home.id, set) }
                let loose = try store.createTask(title: "Loose")
                try expectError("tasks without a project") { _ = try store.updateTask(loose.id, set) }
                set.fields = ["Hours": nil]
                _ = try store.updateTask(home.id, set) // clearing is always allowed
                var cleared = TaskChanges()
                cleared.project = "Work"
                cleared.fields = ["Hours": nil]
                try expect(try store.createTask(title: "No hours", cleared).fields["Hours"] == nil, "a value left out on purpose stays out")
                try store.renameProject("Work", to: "Job")
                try expectEqual(try store.requireField("Hours").projects, ["Job"])
                try expectEqual(try store.updateField("Hours", projects: .some(["Home", "Job"])).projects, ["Home", "Job"])
                try store.deleteProject("Home")
                try expectEqual(try store.requireField("Hours").projects, ["Job"])
                try expect(try store.updateField("Hours", projects: .some(nil)).projects == nil)
                try expect(try store.updateField("Hours", newName: "Time").projects == nil, "nil leaves them")
            }
        }

        test("Deleting a field removes its values from tasks") {
            try withStore { store in
                let task = try store.createTask(title: "Gone field")
                try store.deleteField("Status")
                try expectEqual(try store.requireTask(task.id).fields, [:])
                try expectError("No custom field") { try store.deleteField("Status") }
            }
        }
    }

    // MARK: - Projects, relations, comments

    static func runProjectsRelationsComments(_ test: TestRunner) {
        test("Projects are created on use, counted, renamed and deleted") {
            try withStore { store in
                var changes = TaskChanges()
                changes.project = "Home"
                let task = try store.createTask(title: "Garden", changes)
                changes.completed = true
                _ = try store.createTask(title: "Fence", changes)
                changes.project = "home"
                _ = try store.createTask(title: "Shed", changes)
                try expectEqual(try store.projects(), [ProjectSummary(name: "Home", openTasks: 1, totalTasks: 3)])
                try store.renameProject("home", to: " House ")
                try expectEqual(try store.requireTask(task.id).project, "House")
                try expectError("needs a name") { try store.renameProject("House", to: "") }
                try expectError("No project named 'Nope'") { try store.renameProject("Nope", to: "X") }
                try store.deleteProject("House")
                try expect(try store.requireTask(task.id).project == nil)
                try expectError("No project named") { try store.deleteProject("House") }
            }
        }

        test("Blocking relations mark tasks blocked until the blocker is done") {
            try withStore { store in
                let a = try store.createTask(title: "A").id
                let b = try store.createTask(title: "B").id
                let c = try store.createTask(title: "C").id
                try store.link(blocker: a, blocks: b)
                try store.link(blocker: a, blocks: b)
                try store.link(blocker: b, blocks: c)
                let blocked = try store.requireTask(b)
                try expectEqual(blocked.blockedBy, [a])
                try expectEqual(blocked.blocks, [c])
                try expect(blocked.isBlocked)
                try expect(!(try store.requireTask(a).isBlocked))
                var done = TaskChanges()
                done.completed = true
                _ = try store.updateTask(a, done)
                try expect(!(try store.requireTask(b).isBlocked))
                try expectError("cannot block itself") { try store.link(blocker: a, blocks: a) }
                try expectError("already blocks") { try store.link(blocker: c, blocks: a) }
                try expectError("not found") { try store.link(blocker: a, blocks: 99) }
                try store.unlink(blocker: a, blocks: b)
                try expectEqual(try store.requireTask(b).blockedBy, [])
                try expectError("does not block") { try store.unlink(blocker: a, blocks: b) }
            }
        }

        test("Reachability follows blocks links") {
            let edges: [(Int64, Int64)] = [(1, 2), (2, 3), (3, 2)]
            try expect(Store.reaches(from: 1, to: 3, edges: edges))
            try expect(!Store.reaches(from: 3, to: 1, edges: edges))
        }

        test("Comments are added in order, need text and can be deleted") {
            try withStore { store in
                let id = try store.createTask(title: "Talk").id
                let first = try store.addComment(to: id, body: "First", author: "me")
                try store.addComment(to: id, body: "Second", author: "ai")
                try expectEqual(try store.requireTask(id).comments.map(\.body), ["First", "Second"])
                try expectEqual(first.author, "me")
                try expectError("cannot be empty") { try store.addComment(to: id, body: " ", author: "me") }
                try expectError("not found") { try store.addComment(to: 99, body: "x", author: "me") }
                try store.deleteComment(first.id)
                try expectEqual(try store.requireTask(id).comments.count, 1)
                try expectError("Comment \(first.id) not found") { try store.deleteComment(first.id) }
            }
        }
    }

    // MARK: - Queries

    static func sampleTasks(_ store: Store) throws -> [Int64] {
        var changes = TaskChanges()
        changes.fields = ["Priority": "High"]
        changes.project = "Work"
        changes.dueDate = "2027-01-10"
        changes.description = "Quarterly numbers"
        let report = try store.createTask(title: "Napisać raport", changes)
        changes = TaskChanges()
        changes.dueDate = "2027-01-05"
        changes.fields = ["Status": "Waiting"]
        let invoice = try store.createTask(title: "Send invoice", changes)
        changes = TaskChanges()
        changes.completed = true
        let old = try store.createTask(title: "Old thing", changes)
        try store.addComment(to: old.id, body: "Remember the żółw", author: "me")
        try store.link(blocker: report.id, blocks: invoice.id)
        return [report.id, invoice.id, old.id]
    }

    static func titles(_ store: Store, _ configure: (inout TaskFilter) -> Void) throws -> [String] {
        var filter = TaskFilter()
        configure(&filter)
        return try store.listTasks(filter).map(\.title)
    }

    static func runQueries(_ test: TestRunner) {
        test("Task filters each narrow the list") {
            try withStore { store in
                let ids = try sampleTasks(store)
                try expectEqual(try titles(store) { _ in }, ["Napisać raport", "Send invoice", "Old thing"])
                try expectEqual(try titles(store) { $0.completed = false }, ["Napisać raport", "Send invoice"])
                try expectEqual(try titles(store) { $0.fields = ["priority": "high"] }, ["Napisać raport"])
                try expectEqual(try titles(store) { $0.blocked = true }, ["Send invoice"])
                try expectEqual(try titles(store) { $0.project = "work" }, ["Napisać raport"])
                try expectEqual(try titles(store) { $0.fields = ["status": "waiting"] }, ["Send invoice"])
                try expectEqual(try titles(store) { $0.dueAfter = "2027-01-06" }, ["Napisać raport"])
                try expectEqual(try titles(store) { $0.dueBefore = "2027-01-06" }, ["Send invoice"])
                try expectEqual(try titles(store) { $0.limit = 1 }, ["Napisać raport"])
                try expectEqual(try titles(store) { $0.limit = -3 }, [])
                try expectEqual(try titles(store) { $0.query = "DD-\(ids[1])" }, ["Send invoice"])
            }
        }

        test("Search matches every word, ignoring case and accents, in all text") {
            try withStore { store in
                _ = try sampleTasks(store)
                try expectEqual(try titles(store) { $0.query = "napisac RAPORT" }, ["Napisać raport"])
                try expectEqual(try titles(store) { $0.query = "quarterly" }, ["Napisać raport"])
                try expectEqual(try titles(store) { $0.query = "zolw" }, ["Old thing"])
                try expectEqual(try titles(store) { $0.query = "work raport" }, ["Napisać raport"])
                try expectEqual(try titles(store) { $0.query = "waiting" }, ["Send invoice"])
                try expectEqual(try titles(store) { $0.query = "raport invoice" }, [])
                try expectEqual(try titles(store) { $0.query = "  " }.count, 3)
            }
        }

        test("Tasks sort by due date, update and creation") {
            try withStore { store in
                let ids = try sampleTasks(store)
                try expectEqual(try titles(store) { $0.sort = .due }, ["Send invoice", "Napisać raport", "Old thing"])
                try expectEqual(try titles(store) { $0.sort = .created }, ["Napisać raport", "Send invoice", "Old thing"])
                try store.db.run("UPDATE tasks SET updated_at = '2999-01-01' WHERE id = ?", [ids[1]])
                try expectEqual(try titles(store) { $0.sort = .updated }.first, "Send invoice")
            }
        }
    }

    // MARK: - Workload

    static func runWorkload(_ test: TestRunner) {
        test("Workload spreads estimates over date ranges and sums each day") {
            try withStore { store in
                var changes = TaskChanges()
                changes.startDate = "2027-01-04"
                changes.dueDate = "2027-01-07"
                changes.fields = ["Estimate": "8"]
                _ = try store.createTask(title: "Range", changes)
                changes = TaskChanges()
                changes.dueDate = "2027-01-05"
                changes.fields = ["Estimate": "3"]
                _ = try store.createTask(title: "Single", changes)
                changes.fields = [:]
                _ = try store.createTask(title: "No estimate", changes)
                changes.completed = true
                changes.fields = ["Estimate": "5"]
                _ = try store.createTask(title: "Done", changes)
                _ = try store.createTask(title: "Unscheduled")
                let days = try store.workload(from: "2027-01-05", to: "2027-01-06")
                try expectEqual(days.map(\.date), ["2027-01-05", "2027-01-06"])
                try expectEqual(days.map(\.hours), [5, 2])
                try expectEqual(days[0].entries.map(\.task.title), ["Range", "Single", "No estimate"])
                let withDone = try store.workload(from: "2027-01-05", to: "2027-01-05", includeCompleted: true)
                try expectEqual(withDone[0].hours, 10)
            }
        }

        test("Workload rejects empty and overlong ranges") {
            try withStore { store in
                try expectError("1 to 366 days") { _ = try store.workload(from: "2027-02-01", to: "2027-01-01") }
                try expectError("1 to 366 days") { _ = try store.workload(from: "2027-01-01", to: "2028-12-31") }
            }
        }
    }
}
