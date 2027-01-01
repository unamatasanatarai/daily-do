import Foundation

/// Schema v2: colours, activity, edited comments, workload settings, working-day spreading and the tools for them.
enum DataV2Tests {
    static func run(testRunner: TestRunner) {
        runMigration(testRunner)
        runActivity(testRunner)
        runColors(testRunner)
        runWorkload(testRunner)
        runTools(testRunner)
    }

    static func call(_ store: Store, _ name: String, _ arguments: [String: Any] = [:]) throws -> [String: Any] {
        try Tools.call(name, arguments, store: store, author: "ai") as? [String: Any] ?? [:]
    }

    // MARK: - Migration

    static func runMigration(_ test: TestRunner) {
        test("A v1 database upgrades to the current schema and keeps its options, projects and comments") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-migrate-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appendingPathComponent("old.sqlite").path
            do {
                let old = try SQLiteDatabase(path: path)
                try old.execute(Store.schemaV1 + """
                    PRAGMA user_version = 1;
                    INSERT INTO projects (name) VALUES ('Home'), ('Work');
                    INSERT INTO tasks (title, position, created_at, updated_at, project_id) VALUES ('Old', 1, 'x', 'x', 2);
                    INSERT INTO comments (task_id, author, body, created_at) VALUES (1, 'me', 'Hi', 'x');
                    """)
            }
            let store = try Store.open(path: path)
            try expectEqual(try store.db.query("PRAGMA user_version").first?.int("user_version"), Store.schemaVersion)
            let status = try store.requireField("Status")
            try expect(status.prefix.isEmpty && status.suffix.isEmpty && status.projects == nil, "v3: no affixes, every project")
            try expectEqual(status.options, ["To do", "In progress", "Waiting", "Done"])
            try expectEqual(status.colors, [0, 1, 2, 3])
            try expectEqual(try store.projects().map(\.color), [0, 1])
            try expect(try store.requireTask(1).comments.first?.editedAt == nil)
            try expect(try store.activity(for: 1).isEmpty)
        }

        test("Upgrading turns built-in priorities and estimates into the Priority and Estimate fields") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-migrate-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appendingPathComponent("old.sqlite").path
            do {
                let old = try SQLiteDatabase(path: path)
                try old.execute(Store.schemaV1 + """
                    PRAGMA user_version = 1;
                    INSERT INTO fields (name, type, options, position) VALUES ('priority', 'text', '[]', 1);
                    INSERT INTO tasks (title, position, created_at, updated_at, priority, estimate_hours) VALUES
                        ('Urgent', 1, 'x', 'x', 4, 6), ('High', 2, 'x', 'x', 3, 2.5), ('Medium', 3, 'x', 'x', 2, NULL),
                        ('Low', 4, 'x', 'x', 1, 0), ('None', 5, 'x', 'x', 0, NULL);
                    """)
            }
            let store = try Store.open(path: path)
            try expectEqual(try store.fields().map(\.name), ["Status", "priority", "Priority (built-in)", "Estimate"])
            let tasks = try store.allTasks()
            try expectEqual(tasks.map { $0.fields["Priority (built-in)"] }, ["Urgent", "High", "Medium", "Low", nil])
            try expectEqual(tasks.map { $0.fields["Estimate"] }, ["6", "2.5", nil, "0", nil])
            try expectEqual(tasks.map(\.estimateHours), [6, 2.5, nil, 0, nil])
            try expectEqual(try store.settings().hoursField, "Estimate")
            let columns = try store.db.query("PRAGMA table_info(tasks)").map { $0.string("name") }
            try expect(!columns.contains("priority") && !columns.contains("estimate_hours"), "the old columns are gone")
        }
    }

    // MARK: - Activity and comments

    static func runActivity(_ test: TestRunner) {
        test("Creating and changing a task records readable history, credited to the store's author") {
            try withStore { store in
                let task = try store.createTask(title: "Paint")
                var changes = TaskChanges()
                changes.title = "Paint walls"
                changes.description = "Two coats"
                changes.completed = true
                changes.project = "Home"
                changes.startDate = "2027-01-01"
                changes.dueDate = "2027-01-05"
                changes.fields = ["Status": "Done", "Priority": "high", "Estimate": "2,5h"]
                store.author = "ai"
                _ = try store.updateTask(task.id, changes)
                let summaries = try store.activity(for: task.id).map(\.summary)
                try expectEqual(summaries, [
                    "created this task", "completed this task", "changed the name to “Paint walls”", "changed the description",
                    "changed the due date to 2027-01-01 – 2027-01-05", "moved this task to Home", "changed Estimate to 2.5",
                    "changed Priority to High", "changed Status to Done"
                ])
                try expectEqual(try store.activity(for: task.id).map(\.author), ["me"] + Array(repeating: "ai", count: 8))
                try expectEqual(try store.activity(for: task.id, limit: 2).map(\.summary), ["changed Priority to High", "changed Status to Done"])
            }
        }

        test("Undoing changes records the opposite lines, and nothing when nothing changed") {
            var old = TaskItem(id: 1, title: "T")
            old.completed = true
            old.project = "Home"
            old.dueDate = "2027-01-05"
            old.fields = ["Status": "Done"]
            let new = TaskItem(id: 1, title: "T")
            try expectEqual(Store.changeSummaries(from: old, to: new), [
                "marked this task incomplete", "removed the due date", "removed this task from Home", "cleared Status"
            ])
            try expect(Store.changeSummaries(from: new, to: new).isEmpty)
        }

        test("Dependencies are recorded on both tasks; comments can be edited") {
            try withStore { store in
                let a = try store.createTask(title: "A").id
                let b = try store.createTask(title: "B").id
                try store.link(blocker: a, blocks: b)
                try store.link(blocker: a, blocks: b)
                try store.unlink(blocker: a, blocks: b)
                try expectEqual(try store.activity(for: b).map(\.summary).dropFirst(),
                                ["added dependency: blocked by DD-1", "removed dependency: blocked by DD-1"])
                try expectEqual(try store.activity(for: a).last?.summary, "removed dependency: blocking DD-2")
                let comment = try store.addComment(to: a, body: "Draft", author: "me")
                let edited = try store.editComment(comment.id, body: "Final")
                try expectEqual(edited.body, "Final")
                try expect(edited.editedAt != nil)
                try expectEqual(try store.requireTask(a).comments.first?.body, "Final")
                try expectError("cannot be empty") { _ = try store.editComment(comment.id, body: " ") }
                try expectError("not found") { _ = try store.editComment(999, body: "x") }
            }
        }
    }

    // MARK: - Colours

    static func runColors(_ test: TestRunner) {
        test("Select options keep colours through creating, reordering, adding and renaming") {
            try withStore { store in
                let field = try store.createField(name: "Room", type: .select, options: ["Kitchen", "Bath"], colors: [5, 2])
                try expectEqual(field.colors, [5, 2])
                let reordered = try store.updateField("Room", options: ["Bath", "Kitchen", "Garden"])
                try expectEqual(reordered.colors, [2, 5, 6])
                let renamed = try store.renameOption(field: "Room", from: "Bath", to: "Bathroom")
                try expectEqual(renamed.color(of: "Bathroom"), 2)
                try expectEqual(renamed.color(of: "Nowhere"), 0)
                let recoloured = try store.updateField("Room", colors: [1, 1, 1])
                try expectEqual(recoloured.colors, [1, 1, 1])
                let plain = try store.createField(name: "Size", type: .select, options: ["S", "M"])
                try expectEqual(plain.colors, [0, 1])
                try expectEqual(CustomField(id: 1, name: "X", type: .select, options: ["a", "b"], defaultValue: nil, colors: [4]).color(of: "b"), 1)
                try expectEqual(Store.freshColor(after: [6]), 0)
                try expect(Store.decodeOption(3, 0) == nil)
                try expectEqual(Store.decodeOption(["name": "N"], 4)?.color, 4)
            }
        }

        test("Projects get a palette colour, can be created and recoloured") {
            try withStore { store in
                _ = try store.createTask(title: "T", { var c = TaskChanges(); c.project = "Home"; return c }())
                let work = try store.createProject("Work")
                try expectEqual(work.color, 1)
                try expectEqual(try store.createProject("Work", color: 9).color, 9)
                try expectEqual(try store.createProject("Work", color: 17).color, 2)
                try store.setProjectColor("Home", -1)
                try expectEqual(try store.requireProject("home").color, 14)
                try expectError("No project named") { try store.setProjectColor("Nope", 1) }
                try expectError("No project named") { _ = try store.requireProject("Nope") }
                try expectError("needs a name") { try store.createProject(" ") }
            }
        }
    }

    // MARK: - Workload

    static func runWorkload(_ test: TestRunner) {
        test("Estimates spread over working days only; weekend-only ranges use their weekend") {
            var task = TaskItem(id: 1, title: "Faucet")
            task.startDate = "2027-01-01"  // Friday
            task.dueDate = "2027-01-05"    // Tuesday
            task.estimateHours = 3
            try expectEqual(Store.dailyHours(task).map(\.0), ["2027-01-01", "2027-01-04", "2027-01-05"])
            try expectEqual(Store.dailyHours(task).map(\.1), [1, 1, 1])
            task.startDate = "2027-01-02"
            task.dueDate = "2027-01-03"
            try expectEqual(Store.dailyHours(task).map(\.1), [1.5, 1.5])
            var settings = WorkSettings()
            settings.daysOff = ["2027-01-04"]
            try expectEqual(settings.capacity(on: "2027-01-04"), 0)
            try expectEqual(settings.capacity(on: "2027-01-05"), 8)
            try expectEqual(settings.capacity(on: "2027-01-02"), 0)
        }

        test("Workload days carry capacity, what is left and a per-project breakdown") {
            var home = TaskItem(id: 1, title: "A")
            home.project = "Home"
            home.dueDate = "2027-01-04"
            home.estimateHours = 6
            var work = home
            work.id = 2
            work.project = nil
            work.estimateHours = 4
            let day = Store.workload(days: ["2027-01-04"], tasks: [home, work])[0]
            try expectEqual(day.capacity, 8)
            try expectEqual(day.available, -2)
            try expectEqual(day.byProject.map(\.project), ["Home", ""])
        }

        test("Settings are saved, read back and checked") {
            try withStore { store in
                try expectEqual(try store.settings(), WorkSettings().with(hoursField: "Estimate"))
                var settings = WorkSettings()
                settings.capacityHours = 6.5
                settings.workingDays = [2, 3, 4, 5]
                settings.daysOff = ["2027-01-04"]
                try store.saveSettings(settings)
                try expectEqual(try store.settings(), settings)
                settings.capacityHours = 30
                try expectError("between 0 and 24") { try store.saveSettings(settings) }
                settings.capacityHours = 1
                settings.daysOff = ["soon"]
                try expectError("days_off must be dates") { try store.saveSettings(settings) }
                try expectEqual(WorkSettings.weekdayNumber("Monday"), 2)
                try expect(WorkSettings.weekdayNumber("funday") == nil)
            }
        }

        test("New sorts order by start, completion, name, estimate and project, empty values last") {
            var a = TaskItem(id: 1, title: "beta")
            a.dueDate = "2027-01-09"
            a.estimateHours = 10
            a.project = "Zoo"
            a.completedAt = "2027-01-02T00:00:00Z"
            var b = TaskItem(id: 2, title: "Alpha")
            b.startDate = "2027-01-01"
            b.dueDate = "2027-01-03"
            b.estimateHours = 2
            let c = TaskItem(id: 3, title: "gamma")
            func order(_ sort: TaskSort) -> [Int64] { Store.sorted([a, b, c], by: sort).map(\.id) }
            try expectEqual(order(.start), [2, 1, 3])
            try expectEqual(order(.completed), [1, 2, 3])
            try expectEqual(order(.name), [2, 1, 3])
            try expectEqual(order(.project), [1, 2, 3])
        }
    }

    // MARK: - Tools

    static func runTools(_ test: TestRunner) {
        test("Tools manage projects, activity, comments and settings") {
            try withStore { store in
                let created = try call(store, "create_project", ["name": "Home", "color": 3])
                try expectEqual(created["color"] as? Int, 3)
                let updated = try call(store, "update_project", ["name": "Home", "new_name": "House", "color": 4])
                try expectEqual(updated["name"] as? String, "House")
                try expectEqual(updated["color"] as? Int, 4)
                _ = try call(store, "create_task", ["title": "T", "project": "House"])
                let comment = try call(store, "add_comment", ["id": "DD-1", "body": "One"])
                let edited = try call(store, "edit_comment", ["comment_id": comment["id"] ?? 0, "body": "Two"])
                try expectEqual(edited["body"] as? String, "Two")
                try expect(edited["edited_at"] != nil)
                let history = try call(store, "get_activity", ["id": "DD-1", "limit": 1])
                try expectEqual((history["activity"] as? [[String: Any]])?.first?["summary"] as? String, "created this task")
                try expectError("not found") { _ = try call(store, "get_activity", ["id": "DD-9"]) }
                try expectEqual((try call(store, "get_task", ["id": "DD-1"])["activity"] as? [Any])?.count, 1)
                let settings = try call(store, "set_settings", ["capacity_hours": 6, "working_days": "mon,tue", "days_off": ["2027-01-04"]])
                try expectEqual(settings["working_days"] as? [String], ["mon", "tue"])
                try expectEqual(try call(store, "get_settings")["capacity_hours"] as? Double, 6)
                try expectError("not a weekday") { _ = try call(store, "set_settings", ["working_days": "someday"]) }
                let day = (try call(store, "workload", ["from": "2027-01-05", "to": "2027-01-05"])["days"] as? [[String: Any]])?.first
                try expectEqual(day?["capacity"] as? Double, 6)
            }
        }

        test("Field tools take options with colours; the CLI credits its changes to cli") {
            try withStore { store in
                let field = try call(store, "create_field", ["name": "Room", "type": "select",
                                                             "options": [["name": "Kitchen", "color": 5], ["name": "Bath", "color": 2]]])
                try expectEqual((field["options"] as? [[String: Any]])?.map { $0["color"] as? Int }, [5, 2])
                let mixed = try call(store, "update_field", ["name": "Room", "options": [["name": "Bath"], "Kitchen", "Hall"]])
                try expectEqual((mixed["options"] as? [[String: Any]])?.map { $0["color"] as? Int }, [2, 5, 6])
                let capture = Capture()
                _ = CLI.run(["DayDo", "add", "From shell"], io: capture.io) { store }
                try expectEqual(try store.activity(for: 1).first?.author, "cli")
                try expectEqual(store.author, "cli")
            }
        }
    }
}
