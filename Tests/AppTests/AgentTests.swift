import Foundation

enum AgentTests {
    static func run(testRunner: TestRunner) {
        runArgs(testRunner)
        runJSON(testRunner)
        runTools(testRunner)
        runMCP(testRunner)
        runCLI(testRunner)
    }

    static func call(_ store: Store, _ name: String, _ arguments: [String: Any] = [:]) throws -> [String: Any] {
        try Tools.call(name, arguments, store: store, author: "ai") as? [String: Any] ?? [:]
    }

    // MARK: - Arguments

    static func runArgs(_ test: TestRunner) {
        test("Tool arguments read text, numbers, flags and IDs leniently") {
            let args = ToolArgs(values: [
                "s": "text", "n": NSNumber(value: 3.5), "flag": true, "yes": "YES", "no": "0", "id": "dd-4", "num": NSNumber(value: 9),
                "null": NSNull(), "list": ["a", "b"], "csv": "a, b", "obj": ["Status": "Done", "Gone": NSNull()]
            ])
            try expectEqual(try args.string("s"), "text")
            try expectEqual(try args.string("n"), "3.5")
            try expect(try args.string("null") == nil && args.has("null"))
            try expectEqual(try args.bool("flag"), true)
            try expectEqual(try args.bool("yes"), true)
            try expectEqual(try args.bool("no"), false)
            try expect(try args.bool("missing") == nil)
            try expectEqual(try args.double("n"), 3.5)
            try expectEqual(try args.int("n"), 3)
            try expectEqual(try args.taskID("id"), 4)
            try expectEqual(try args.taskID("num"), 9)
            try expectEqual(try args.strings("list"), ["a", "b"])
            try expectEqual(try args.strings("csv"), ["a", "b"])
            try expect(try args.strings("missing") == nil)
            try expectEqual(try args.fieldValues("obj"), ["Status": "Done", "Gone": nil])
            try expectEqual(try args.fieldValues("missing"), [:])
        }

        test("Tool arguments reject values of the wrong kind") {
            let args = ToolArgs(values: ["list": ["a"], "s": "text", "id": "XX-1", "obj": "x", "bad": [["x"]]])
            try expectError("'list' must be text") { _ = try args.string("list") }
            try expectError("must be true or false") { _ = try args.bool("s") }
            try expectError("must be a number") { _ = try args.double("s") }
            try expectError("must be a task ID") { _ = try args.taskID("id") }
            try expectError("'missing' is required") { _ = try args.requiredTaskID("missing") }
            try expectError("'missing' is required") { _ = try args.requiredString("missing") }
            try expectError("must be an object") { _ = try args.object("obj") }
            try expectError("must be text") { _ = try args.strings("bad") }
            try expectError("must be one of position") { _ = try args.sort("s") }
        }

        test("Nullable arguments tell absent, null and set apart") {
            let args = ToolArgs(values: ["cleared": NSNull(), "set": "2027-01-01"])
            let absent: String?? = try args.nullable("missing", args.string)
            let cleared: String?? = try args.nullable("cleared", args.string)
            let set: String?? = try args.nullable("set", args.string)
            try expect(absent == nil)
            try expect(cleared == .some(nil))
            try expect(set == .some("2027-01-01"))
        }

        test("Tool arguments build task changes and filters") {
            let changes = try ToolArgs(values: ["title": "T", "due_date": NSNull(), "fields": ["Status": "Done"],
                                                "completed": false]).taskChanges()
            try expectEqual(changes.title, "T")
            try expect(changes.dueDate == .some(nil) && changes.startDate == nil)
            try expectEqual(changes.completed, false)
            try expectError(#"'priority' is no longer an argument: Priority is a custom field, set it with fields={"Priority": …}"#) {
                _ = try ToolArgs(values: ["priority": "low"]).taskChanges()
            }
            try expectError("'estimate_hours' is no longer an argument") { _ = try ToolArgs(values: ["estimate_hours": 2]).taskChanges() }
            try expectError("'priority' is no longer") { _ = try ToolArgs(values: ["priority": "low"]).taskFilter() }
            let filter = try ToolArgs(values: ["sort": "DUE", "fields": ["Status": "Done", "X": NSNull()]]).taskFilter()
            try expectEqual(filter.sort, .due)
            try expectEqual(filter.limit, 50)
            try expectEqual(filter.fields, ["Status": "Done"])
        }
    }

    // MARK: - JSON

    static func runJSON(_ test: TestRunner) {
        test("Task JSON leaves out empty values and adds comments when full") {
            var task = TaskItem(id: 3, title: "T")
            task.comments = [TaskComment(id: 1, author: "me", body: "Hi", createdAt: "now")]
            let summary = ToolJSON.task(task, full: false)
            try expectEqual(summary["id"] as? String, "DD-3")
            try expect(summary["due_date"] == nil && summary["comments"] == nil)
            try expectEqual(summary["comment_count"] as? Int, 1)
            let full = ToolJSON.task(task, full: true)
            try expectEqual((full["comments"] as? [[String: Any]])?.first?["body"] as? String, "Hi")
        }

        test("Field, project and workload JSON") {
            let select = ToolJSON.field(CustomField(id: 1, name: "S", type: .select, options: ["a"], defaultValue: "a"))
            try expectEqual(optionNames(select), ["a"])
            try expect(ToolJSON.field(CustomField(id: 2, name: "T", type: .text, options: [], defaultValue: nil))["options"] == nil)
            try expectEqual(ToolJSON.project(ProjectSummary(name: "P", openTasks: 1, totalTasks: 2))["open_tasks"] as? Int, 1)
            let day = WorkloadDay(date: "2027-01-01", hours: 1 / 3, entries: [WorkloadEntry(task: TaskItem(id: 1, title: "T"), hours: 1 / 3)])
            let json = ToolJSON.workload([day, WorkloadDay(date: "2027-01-02", hours: 1, entries: [])])
            try expectEqual(json["total_hours"] as? Double, 1.33)
            try expectEqual(json["to"] as? String, "2027-01-02")
            try expectEqual(ToolJSON.workload([])["from"] as? String, "")
        }

        test("JSON encoding is sorted and refuses invalid numbers") {
            try expectEqual(ToolJSON.encode(["b": 1, "a": "x/y"]), "{\"a\":\"x/y\",\"b\":1}")
            try expect(ToolJSON.encode(["a": 1], pretty: true).contains("\n"))
            try expectEqual(ToolJSON.encode(["a": Double.nan]), "null")
        }
    }

    // MARK: - Tools

    /// Every Store method, and the MCP tools that reach it. The app may only change data through Store, so a
    /// Store method without a tool is something the app can do and an agent cannot. A new Store method fails
    /// this test until it is listed: with its tools, or under "" when it only reads or helps other methods.
    static let parity: [String: [String]] = [
        "createTask": ["create_task"], "createTasks": ["create_tasks"], "updateTask": ["update_task"],
        "moveTask": ["update_task"], "deleteTask": ["delete_task"], "duplicateTask": ["duplicate_task"],
        "followUpTask": ["follow_up_task"], "setFieldValues": ["update_task"],
        "link": ["link_tasks"], "unlink": ["unlink_tasks"], "replaceLink": ["unlink_tasks", "link_tasks"],
        "addComment": ["add_comment"], "editComment": ["edit_comment"], "deleteComment": ["delete_comment"],
        "createProject": ["create_project"], "renameProject": ["rename_project", "update_project"],
        "setProjectColor": ["update_project"], "deleteProject": ["delete_project"],
        "createField": ["create_field"], "updateField": ["update_field"], "renameOption": ["update_field"],
        "deleteOption": ["delete_option"], "deleteField": ["delete_field"], "saveSettings": ["set_settings"],
        "listTasks": ["list_tasks"], "allTasks": ["list_tasks"], "task": ["get_task"], "activity": ["get_activity"],
        "workload": ["workload"], "projects": ["list_projects"], "fields": ["list_fields"], "settings": ["get_settings"],
        // Helpers and the app's own view state (column widths, sorting): nothing an agent needs.
        "record": [""], "requireTask": [""], "requireField": [""], "requireProject": [""], "field": [""],
        "projectID": [""], "applyFieldDefaults": [""], "setting": [""], "setSetting": [""], "deleteSettings": [""]
    ]

    /// The names of Store's non-private instance methods, read from its source files.
    static func storeMethods() throws -> Set<String> {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/App/Data")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("Store") }
        let lines = try files.flatMap { try String(contentsOf: folder.appendingPathComponent($0)).components(separatedBy: "\n") }
        return Set(lines.filter { $0.hasPrefix("    func ") }.compactMap { $0.dropFirst(9).split(separator: "(").first.map(String.init) })
    }

    static func runTools(_ test: TestRunner) {
        test("MCP can do everything the app can: every Store method has a tool") {
            let methods = try storeMethods()
            try expect(methods.contains("duplicateTask") && methods.count > 30, "Store's source was read")
            try expectEqual(methods.subtracting(parity.keys).sorted(), [])
            let tools = Set(Tools.all.map(\.name))
            try expectEqual(Set(parity.values.joined()).subtracting(tools + [""]).sorted(), [])
            let ui = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/App/UI")
            for file in try FileManager.default.contentsOfDirectory(atPath: ui.path) {
                let text = try String(contentsOf: ui.appendingPathComponent(file))
                try expect(!text.contains("store.db.transaction"), "\(file) builds a change of its own; it belongs in Store")
            }
        }

        test("Duplicate, follow-up, many tasks and option removal work over MCP") {
            try withStore { store in
                let original = try store.createTask(title: "Write", { var c = TaskChanges(); c.fields = ["Estimate": "3"]; c.project = .some("Home"); return c }())
                let other = try store.createTask(title: "Other")
                let copy = try call(store, "duplicate_task", ["id": TaskID.format(original.id)])
                try expectEqual(copy["title"] as? String, "Copy of Write")
                try expectEqual((copy["fields"] as? [String: String])?["Estimate"], "3")
                try expectEqual(copy["project"] as? String, "Home")
                let follow = try call(store, "follow_up_task", ["id": original.id])
                try expectEqual(follow["title"] as? String, "Followup on: Write")
                try expectEqual(follow["blocked_by"] as? [String], [TaskID.format(original.id)])
                try expectEqual(try store.allTasks().map(\.title), ["Write", "Followup on: Write", "Copy of Write", "Other"])
                let many = try call(store, "create_tasks", ["titles": [" A ", "", "B"], "fields": ["Priority": "high"], "after": TaskID.format(other.id)])
                try expectEqual(many["count"] as? Int, 2)
                try expectEqual(try store.allTasks().suffix(3).map(\.title), ["Other", "A", "B"])
                try expect(try store.allTasks().suffix(2).allSatisfy { $0.fields["Priority"] == "High" })
                _ = try call(store, "create_tasks", ["titles": "Top\n\n", "after": NSNull()])
                try expectEqual(try store.allTasks().first?.title, "Top")
                _ = try store.createField(name: "Size", type: .select, options: ["S", "L"])
                _ = try store.updateTask(other.id, { var c = TaskChanges(); c.fields = ["Size": "L"]; return c }())
                let field = try call(store, "delete_option", ["name": "Size", "option": "L"])
                try expectEqual((field["options"] as? [[String: Any]])?.compactMap { $0["name"] as? String }, ["S"])
                try expectEqual(try store.requireTask(other.id).fields["Size"], nil)
                try expectError("'X' is not an option of Size") { _ = try call(store, "delete_option", ["name": "Size", "option": "X"]) }
                try store.link(blocker: original.id, blocks: other.id)
                try store.replaceLink((original.id, other.id), with: (other.id, original.id))
                try expectEqual(try store.requireTask(original.id).blockedBy, [other.id])
            }
        }

        test("Every tool has a unique name and an object schema") {
            try expectEqual(Set(Tools.all.map(\.name)).count, Tools.all.count)
            let schema = Tools.all[0].schema
            try expectEqual((schema["inputSchema"] as? [String: Any])?["type"] as? String, "object")
            try expect(Tools.instructions(today: "2027-01-01").contains("Today is 2027-01-01"))
            try expectError("Unknown tool 'nope'") { _ = try Tools.call("nope", [:], store: try Store(path: ":memory:"), author: "ai") }
        }

        test("Task tools create, place, update, show, list and delete") {
            try withStore { store in
                let first = try call(store, "create_task", ["title": "First", "fields": ["Priority": "high"]])
                let second = try call(store, "create_task", ["title": "Second", "after": NSNull(), "fields": ["Status": "Done"]])
                try expectEqual(second["fields"] as? [String: String], ["Status": "Done"])
                let listed = try call(store, "list_tasks", ["sort": "position"])
                try expectEqual((listed["tasks"] as? [[String: Any]])?.compactMap { $0["title"] as? String }, ["Second", "First"])
                let updated = try call(store, "update_task", ["id": first["id"] ?? "", "due_date": "2027-03-01", "after": second["id"] ?? ""])
                try expectEqual(updated["due_date"] as? String, "2027-03-01")
                let shown = try call(store, "get_task", ["id": "DD-1"])
                try expect(shown["comments"] != nil)
                try expectEqual(try call(store, "delete_task", ["id": 1])["deleted"] as? String, "DD-1")
                try expectError("'title' is required") { _ = try call(store, "create_task") }
            }
        }

        test("Comment, relation and project tools") {
            try withStore { store in
                _ = try call(store, "create_task", ["title": "A", "project": "Work"])
                _ = try call(store, "create_task", ["title": "B"])
                let comment = try call(store, "add_comment", ["id": "DD-1", "body": "Hello"])
                try expectEqual(comment["author"] as? String, "ai")
                let mine = try call(store, "add_comment", ["id": "DD-1", "body": "Mine", "author": "me"])
                try expectEqual(mine["author"] as? String, "me")
                try expectEqual(try call(store, "delete_comment", ["comment_id": mine["id"] ?? 0])["deleted_comment"] as? Int64, mine["id"] as? Int64)
                let linked = try call(store, "link_tasks", ["blocker": "DD-1", "blocked": "DD-2"])
                try expectEqual((linked["blocked"] as? [String: Any])?["is_blocked"] as? Bool, true)
                let unlinked = try call(store, "unlink_tasks", ["blocker": "DD-1", "blocked": "DD-2"])
                try expectEqual((unlinked["blocked"] as? [String: Any])?["is_blocked"] as? Bool, false)
                let project = try call(store, "rename_project", ["name": "Work", "new_name": "Job"])
                try expectEqual(project["name"] as? String, "Job")
                try expectEqual((try call(store, "list_projects")["projects"] as? [Any])?.count, 1)
                try expectEqual(try call(store, "delete_project", ["name": "Job"])["deleted_project"] as? String, "Job")
            }
        }

        test("Workload tool defaults to two weeks from today") {
            try withStore { store in
                _ = try call(store, "create_task", ["title": "Now", "due_date": Day.today(), "fields": ["Estimate": "2"]])
                let json = try call(store, "workload")
                try expectEqual((json["days"] as? [Any])?.count, 14)
                try expectEqual(json["total_hours"] as? Double, 2)
                let one = try call(store, "workload", ["from": "2027-01-01", "to": "2027-01-01", "include_completed": true])
                try expectEqual((one["days"] as? [Any])?.count, 1)
            }
        }

        test("Field tools create, list, update, rename options and delete") {
            try withStore { store in
                let created = try call(store, "create_field", ["name": "Energy", "type": "Select", "options": "Low,High", "default": "Low"])
                try expectEqual(optionNames(created), ["Low", "High"])
                try expectError("'type' must be one of") { _ = try call(store, "create_field", ["name": "X", "type": "color"]) }
                try expectEqual((try call(store, "list_fields")["fields"] as? [Any])?.count, 4) // Status, Priority, Estimate, Energy
                let renamed = try call(store, "update_field", ["name": "Energy", "rename_option_from": "Low", "rename_option_to": "Calm",
                                                               "new_name": "Mood", "default": NSNull()])
                try expectEqual(renamed["name"] as? String, "Mood")
                try expectEqual(optionNames(renamed), ["Calm", "High"])
                try expect(renamed["default"] == nil)
                try expectEqual(try call(store, "delete_field", ["name": "Mood"])["deleted_field"] as? String, "Mood")
                _ = try call(store, "create_project", ["name": "Shop"])
                let price = try call(store, "create_field", ["name": "Price", "type": "number", "prefix": "$", "projects": ["Shop"]])
                try expectEqual(price["prefix"] as? String, "$")
                try expect(price["suffix"] == nil, "empty ones are left out")
                try expectEqual(price["projects"] as? [String], ["Shop"])
                let changed = try call(store, "update_field", ["name": "Price", "prefix": "", "suffix": " zł", "projects": NSNull()])
                try expect(changed["prefix"] == nil && changed["projects"] == nil)
                try expectEqual(changed["suffix"] as? String, " zł")
            }
        }
    }

    // MARK: - MCP

    static func runMCP(_ test: TestRunner) {
        test("MCP initialize negotiates the protocol version") {
            try withStore { store in
                let server = MCPServer(store: store)
                let reply = decodeJSON(server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}"#) ?? "")
                let result = reply["result"] as? [String: Any]
                try expectEqual(result?["protocolVersion"] as? String, "2024-11-05")
                try expectEqual((result?["serverInfo"] as? [String: Any])?["name"] as? String, "daydo")
                let newer = server.handle(message: ["id": 2, "method": "initialize", "params": ["protocolVersion": "2099-01-01"]])
                try expectEqual((newer?["result"] as? [String: Any])?["protocolVersion"] as? String, MCPServer.supportedVersions[0])
            }
        }

        test("MCP answers ping and tools/list, ignores notifications and blank lines") {
            try withStore { store in
                let server = MCPServer(store: store)
                try expect(server.handle(line: "  ") == nil)
                try expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
                try expectEqual((server.handle(message: ["id": "p", "method": "ping"])?["result"] as? [String: Any])?.count, 0)
                let tools = (server.handle(message: ["id": 3, "method": "tools/list"])?["result"] as? [String: Any])?["tools"] as? [Any]
                try expectEqual(tools?.count, Tools.all.count)
            }
        }

        test("MCP tool calls return results, tool errors and protocol errors") {
            try withStore { store in
                let server = MCPServer(store: store)
                let ok = server.handle(message: ["id": 4, "method": "tools/call", "params": ["name": "create_task", "arguments": ["title": "Via MCP"]]])
                let okResult = ok?["result"] as? [String: Any]
                try expectEqual(okResult?["isError"] as? Bool, false)
                let text = ((okResult?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
                try expectEqual(decodeJSON(text)["title"] as? String, "Via MCP")
                let failed = server.handle(message: ["id": 5, "method": "tools/call", "params": ["name": "get_task", "arguments": ["id": "DD-99"]]])
                try expectEqual((failed?["result"] as? [String: Any])?["isError"] as? Bool, true)
                let noName = server.handle(message: ["id": 6, "method": "tools/call"])
                try expectEqual((noName?["error"] as? [String: Any])?["code"] as? Int, -32602)
                let unknown = server.handle(message: ["id": 7, "method": "resources/list"])
                try expectEqual((unknown?["error"] as? [String: Any])?["code"] as? Int, -32601)
                let parse = decodeJSON(server.handle(line: "{not json") ?? "")
                try expectEqual((parse["error"] as? [String: Any])?["code"] as? Int, -32700)
            }
        }

        test("MCP serves lines until input ends") {
            try withStore { store in
                var lines = [#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#]
                var written: [String] = []
                MCPServer(store: store).run(readLine: { lines.isEmpty ? nil : lines.removeFirst() }, write: { written.append($0) })
                try expectEqual(written, [#"{"id":1,"jsonrpc":"2.0","result":{}}"#])
            }
        }
    }

    // MARK: - CLI

    static func runCLI(_ test: TestRunner) {
        test("The CLI leaves app launches alone") {
            try expect(CLI.command(in: ["DayDo"]) == nil)
            try expect(CLI.command(in: ["DayDo", "-psn_0_12345"]) == nil)
            try expectEqual(CLI.command(in: ["DayDo", "--help"]), "--help")
            try expectEqual(CLI.command(in: ["DayDo", "list"]), "list")
            try expect(CLI.run(["DayDo"], io: Capture().io) == nil)
        }

        test("CLI help and tool list need no database") {
            let capture = Capture()
            try expectEqual(CLI.run(["DayDo", "help"], io: capture.io) { throw AppError("unused") }, 0)
            try expectEqual(CLI.run(["DayDo", "tools"], io: capture.io) { throw AppError("unused") }, 0)
            try expect(capture.output[0].contains("DayDo mcp"))
            try expect(capture.output[1].contains("create_task  "))
            try expect(capture.output[1].contains("title*"))
        }

        test("CLI runs tools with bare words and key=value pairs") {
            try withStore { store in
                let capture = Capture()
                try expectEqual(CLI.run(["DayDo", "add", "Buy milk", #"fields={"Status":"Waiting","Priority":"high"}"#], io: capture.io) { store }, 0)
                try expectEqual((decodeJSON(capture.output[0])["fields"] as? [String: String])?["Priority"], "High")
                try expectEqual(CLI.run(["DayDo", "comment", "DD-1", "body=Got it"], io: capture.io) { store }, 0)
                try expectEqual(decodeJSON(capture.output[1])["author"] as? String, "cli")
                try expectEqual(CLI.run(["DayDo", "search", "milk"], io: capture.io) { store }, 0)
                try expectEqual(decodeJSON(capture.output[2])["count"] as? Int, 1)
                try expectEqual(CLI.run(["DayDo", "show", "DD-9"], io: capture.io) { store }, 1)
                try expect(capture.errors.last?.contains("daydo: Task DD-9 not found") ?? false)
            }
        }

        test("CLI reports bad words and database failures") {
            let capture = Capture()
            try expectEqual(CLI.run(["DayDo", "list"], io: capture.io) { throw AppError("disk gone") }, 1)
            try expectEqual(capture.errors, ["daydo: disk gone"])
            try expectError("Expected key=value") { _ = try CLI.parse(["oops"], primary: nil) }
            try expectError("Expected key=value") { _ = try CLI.parse(["=x"], primary: nil) }
            try expectError("given twice") { _ = try CLI.parse(["a=1", "a=2"], primary: nil) }
        }

        test("CLI values parse JSON only where it is unambiguous") {
            try expectEqual(CLI.value("12") as? String, "12")
            try expectEqual(CLI.value("[urgent] fix") as? String, "[urgent] fix")
            try expectEqual(CLI.value("") as? String, "")
            try expectEqual(CLI.value("true") as? Bool, true)
            try expect(CLI.value("null") is NSNull)
            try expectEqual(CLI.value(#"["a","b"]"#) as? [String], ["a", "b"])
            try expectEqual(CLI.value(#""quoted""#) as? String, "quoted")
        }

        test("CLI mcp serves standard input") {
            try withStore { store in
                let capture = Capture()
                capture.input = [#"{"jsonrpc":"2.0","id":9,"method":"ping"}"#]
                try expectEqual(CLI.run(["DayDo", "mcp"], io: capture.io) { store }, 0)
                try expectEqual(capture.output, [#"{"id":9,"jsonrpc":"2.0","result":{}}"#])
            }
        }
    }
}
