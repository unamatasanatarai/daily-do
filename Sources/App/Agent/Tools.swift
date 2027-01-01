import Foundation

/// One operation an AI (over MCP) or a shell user (through `daydo <tool>`) can run against the store.
struct Tool {
    let name: String
    let description: String
    let properties: [String: Any]
    let required: [String]
    /// The argument a bare word on the command line fills, as in `daydo show DD-4`.
    let primary: String?
    let run: (Store, ToolArgs) throws -> Any

    var schema: [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required] as [String: Any]
        ]
    }
}

enum Tools {
    static func named(_ name: String) -> Tool? {
        all.first { $0.name == name }
    }

    static func call(_ name: String, _ arguments: [String: Any], store: Store, author: String) throws -> Any {
        guard let tool = named(name) else {
            throw AppError("Unknown tool '\(name)'. Run `daydo tools` to list them.")
        }
        return try tool.run(store, ToolArgs(values: arguments, author: author))
    }

    /// Shown to the AI when it connects, so it knows the model before calling anything.
    static func instructions(today: String = Day.today()) -> String {
        """
        Daily Do! (DayDo) is the user's offline task list (single user). Today is \(today).
        Task IDs look like \(TaskID.format(12)). Dates are YYYY-MM-DD.
        A task has a title, description, project, due date (one due_date, or a range from start_date to due_date), \
        comments and custom fields.
        Status, Priority and Estimate are custom fields, not built-ins: set them with \
        update_task fields={"Status": "In progress", "Priority": "High", "Estimate": "3"}. \
        Call list_fields to see every field, its options and the projects that use it (a field limited to some \
        projects cannot be set on tasks elsewhere). Completed (true/false) is separate from Status.
        "A blocks B" is link_tasks blocker=A blocked=B; a task is_blocked while any blocker is still open.
        workload spreads each task's hours (the number field named by get_settings hours_field, usually Estimate) \
        evenly over the working days of its date range and compares each day's total with the daily capacity \
        (get_settings / set_settings).
        Select options have a colour from 0 to 6; projects from 0 to 14.
        Everything the app can do, these tools can do too.
        """
    }

    // MARK: - Schema helpers

    static func prop(_ type: Any, _ description: String) -> [String: Any] {
        ["type": type, "description": description]
    }

    static let idProp = prop("string", "Task ID, like \(TaskID.format(12)) or 12")

    static let taskProps: [String: Any] = [
        "title": prop("string", "Short title"),
        "description": prop("string", "Longer text, Markdown: one paragraph per line; - lists, 1. numbered, - [ ] / - [x] checkboxes, # headings, > quotes, **bold**, *italic*, ~~strike~~, `code`, [links](url)"),
        "completed": prop("boolean", "Whether the task is done; independent of the Status field"),
        "project": prop(["string", "null"], "Project name; created when new. null removes the project"),
        "start_date": prop(["string", "null"], "First day of a due date range (YYYY-MM-DD); needs due_date. null clears"),
        "due_date": prop(["string", "null"], "Due date, or the last day of a range (YYYY-MM-DD). null clears"),
        "fields": prop("object", "Custom field values by field name, e.g. {\"Status\": \"In progress\"}; null clears one"),
        "after": prop(["string", "null"], "Place the task right after this task in the manual order; null puts it first")
    ]

    static func merged(_ base: [String: Any], _ extra: [String: Any]) -> [String: Any] {
        base.merging(extra) { _, new in new }
    }

    static let all: [Tool] = taskTools + organizingTools + projectTools + fieldTools

    // MARK: - Tasks

    static let taskTools: [Tool] = [
        Tool(name: "list_tasks",
             description: "List or search tasks. Every given filter must match. Returns tasks without comments (see comment_count).",
             properties: [
                "query": prop("string", "Words to find in ID, title, description, project, field values and comments; case and accents ignored"),
                "project": prop("string", "Only this project"),
                "completed": prop("boolean", "Only completed (true) or open (false) tasks"),
                "blocked": prop("boolean", "Only tasks that are (true) or are not (false) blocked by an open task"),
                "fields": prop("object", "Field values to match, e.g. {\"Status\": \"Waiting\"}"),
                "due_after": prop("string", "Due on or after this date"),
                "due_before": prop("string", "Due on or before this date"),
                "sort": ["type": "string", "enum": TaskSort.allCases.map(\.rawValue), "description": "Order; default position (the manual board order)"] as [String: Any],
                "limit": prop("integer", "Most tasks to return; default 50")
             ],
             required: [], primary: "query", run: listTasks),
        Tool(name: "get_task", description: "One task with its comments, relations and latest 20 activity entries.",
             properties: ["id": idProp], required: ["id"], primary: "id") { store, args in
            let task = try store.requireTask(try args.requiredTaskID("id"))
            return ToolJSON.task(task, full: true).merging(["activity": try store.activity(for: task.id, limit: 20).map(ToolJSON.activity)]) { $1 }
        },
        Tool(name: "create_task", description: "Create a task. Custom fields with a default (like Status) get it unless given.",
             properties: taskProps, required: ["title"], primary: "title", run: createTask),
        Tool(name: "update_task", description: "Change a task. Only the given properties change.",
             properties: merged(taskProps, ["id": idProp]), required: ["id"], primary: "id", run: updateTask),
        Tool(name: "create_tasks", description: "Create several tasks at once, in order, all with the same other properties (like pasting lines into the app).",
             properties: merged(taskProps, ["titles": prop(["array", "string"], "The titles, one task each (or one text, a title per line); blank ones are skipped"),
                                            "after": prop(["string", "null"], "Place the first right after this task, the rest after it; null puts them first")])
                .filter { $0.key != "title" },
             required: ["titles"], primary: nil, run: createTasks),
        Tool(name: "duplicate_task", description: "Copy a task (title \"Copy of …\", same description, project, dates and fields) right after it.",
             properties: ["id": idProp], required: ["id"], primary: "id") { store, args in
            ToolJSON.task(try store.duplicateTask(try args.requiredTaskID("id")), full: true)
        },
        Tool(name: "follow_up_task", description: "Create a follow-up: a copy titled \"Followup on: …\" that is blocked by the original.",
             properties: ["id": idProp], required: ["id"], primary: "id") { store, args in
            ToolJSON.task(try store.followUpTask(try args.requiredTaskID("id")), full: true)
        },
        Tool(name: "delete_task", description: "Delete a task with its comments and relations. Prefer completed=true for done work.",
             properties: ["id": idProp], required: ["id"], primary: "id") { store, args in
            let id = try args.requiredTaskID("id")
            try store.deleteTask(id)
            return ["deleted": TaskID.format(id)]
        }
    ]

    static func listTasks(_ store: Store, _ args: ToolArgs) throws -> Any {
        let tasks = try store.listTasks(try args.taskFilter())
        return ["count": tasks.count, "tasks": tasks.map { ToolJSON.task($0, full: false) }]
    }

    static func createTask(_ store: Store, _ args: ToolArgs) throws -> Any {
        let task = try store.createTask(title: try args.requiredString("title"), try args.taskChanges())
        return try placed(task.id, store, args)
    }

    static func createTasks(_ store: Store, _ args: ToolArgs) throws -> Any {
        // A list, or one text with a title per line (as pasted, and handy from the CLI).
        let lines = (args.value("titles") as? String)?.components(separatedBy: .newlines)
        let titles = try lines ?? args.strings("titles") ?? []
        let tasks = try store.createTasks(titles: titles, try args.taskChanges(), after: try args.nullable("after", args.taskID))
        return ["count": tasks.count, "tasks": tasks.map { ToolJSON.task($0, full: false) }]
    }

    static func updateTask(_ store: Store, _ args: ToolArgs) throws -> Any {
        let id = try args.requiredTaskID("id")
        _ = try store.updateTask(id, try args.taskChanges())
        return try placed(id, store, args)
    }

    /// Applies `after` when given and returns the task as it now is.
    static func placed(_ id: Int64, _ store: Store, _ args: ToolArgs) throws -> Any {
        if let anchor = try args.nullable("after", args.taskID) {
            try store.moveTask(id, after: anchor)
        }
        return ToolJSON.task(try store.requireTask(id), full: true)
    }

    // MARK: - Comments, relations, projects, workload

    static let organizingTools: [Tool] = [
        Tool(name: "add_comment", description: "Add a comment to a task.",
             properties: ["id": idProp, "body": prop("string", "The comment, Markdown like a description"), "author": prop("string", "Who wrote it; default ai")],
             required: ["id", "body"], primary: "id") { store, args in
            let author = try args.string("author") ?? args.author
            let comment = try store.addComment(to: try args.requiredTaskID("id"), body: try args.requiredString("body"), author: author)
            return ToolJSON.comment(comment)
        },
        Tool(name: "edit_comment", description: "Replace the text of a comment.",
             properties: ["comment_id": prop("integer", "The comment's id from get_task"), "body": prop("string", "The new text")],
             required: ["comment_id", "body"], primary: "comment_id") { store, args in
            ToolJSON.comment(try store.editComment(Int64(try args.int("comment_id") ?? 0), body: try args.requiredString("body")))
        },
        Tool(name: "get_activity", description: "A task's history (created, completed, field and date changes, dependencies), oldest first.",
             properties: ["id": idProp, "limit": prop("integer", "Only the newest entries")], required: ["id"], primary: "id") { store, args in
            let id = try args.requiredTaskID("id")
            _ = try store.requireTask(id)
            return ["activity": try store.activity(for: id, limit: try args.int("limit")).map(ToolJSON.activity)]
        },
        Tool(name: "delete_comment", description: "Delete a comment by its number.",
             properties: ["comment_id": prop("integer", "The comment's id from get_task")],
             required: ["comment_id"], primary: "comment_id") { store, args in
            let id = Int64(try args.int("comment_id") ?? 0)
            try store.deleteComment(id)
            return ["deleted_comment": id]
        },
        Tool(name: "link_tasks", description: "Record that the blocker task blocks the blocked task.",
             properties: ["blocker": prop("string", "The task that must be done first"), "blocked": prop("string", "The task that waits")],
             required: ["blocker", "blocked"], primary: nil) { store, args in
            try relation(store, args, link: true)
        },
        Tool(name: "unlink_tasks", description: "Remove a blocks/blocked-by relation.",
             properties: ["blocker": prop("string", "The blocking task"), "blocked": prop("string", "The blocked task")],
             required: ["blocker", "blocked"], primary: nil) { store, args in
            try relation(store, args, link: false)
        },
        Tool(name: "workload",
             description: "Planned hours per day: each open task's hours (the hours_field setting) spread evenly over its date range. Default: today and the next 13 days.",
             properties: ["from": prop("string", "First day (YYYY-MM-DD)"), "to": prop("string", "Last day (YYYY-MM-DD)"),
                          "include_completed": prop("boolean", "Count completed tasks too")],
             required: [], primary: nil, run: workload),
        Tool(name: "get_settings", description: "Workload settings: hours of capacity per working day, the working weekdays, days off and the number field that holds each task's hours.",
             properties: [:], required: [], primary: nil) { store, _ in
            ToolJSON.settings(try store.settings())
        },
        Tool(name: "set_settings", description: "Change workload settings. Only the given ones change.",
             properties: ["capacity_hours": prop("number", "Hours of work that fit in a working day (0-24)"),
                          "working_days": prop("array", "Working weekdays, like [\"mon\",\"tue\",\"wed\",\"thu\",\"fri\"]"),
                          "days_off": prop("array", "Dates with no capacity (YYYY-MM-DD); replaces the list"),
                          "hours_field": prop(["string", "null"], "The number field that holds each task's hours; null plans no hours")],
             required: [], primary: nil, run: setSettings)
    ]

    static func setSettings(_ store: Store, _ args: ToolArgs) throws -> Any {
        var settings = try store.settings()
        settings.capacityHours = try args.double("capacity_hours") ?? settings.capacityHours
        settings.workingDays = try args.strings("working_days").map(weekdays) ?? settings.workingDays
        settings.daysOff = try args.strings("days_off").map(Set.init) ?? settings.daysOff
        settings.hoursField = try args.nullable("hours_field", args.string) ?? settings.hoursField
        try store.saveSettings(settings)
        return ToolJSON.settings(try store.settings())
    }

    static func weekdays(_ names: [String]) throws -> Set<Int> {
        Set(try names.map { name in
            guard let number = WorkSettings.weekdayNumber(name) else { throw AppError("'\(name)' is not a weekday like mon") }
            return number
        })
    }

    // MARK: - Projects

    static let colorProp = prop("integer", "Palette colour, 0-6")
    static let projectColorProp = prop("integer", "Project colour, 0-14: warm pastels from apricot (0) to seafoam (14)")

    static let projectTools: [Tool] = [
        Tool(name: "list_projects", description: "Every project with its colour and open and total task counts.",
             properties: [:], required: [], primary: nil) { store, _ in
            ["projects": try store.projects().map(ToolJSON.project)]
        },
        Tool(name: "create_project", description: "Create a project (tasks also create one when given a new project name).",
             properties: ["name": prop("string", "Project name"), "color": projectColorProp],
             required: ["name"], primary: "name") { store, args in
            ToolJSON.project(try store.createProject(try args.requiredString("name"), color: try args.int("color")))
        },
        Tool(name: "update_project", description: "Rename or recolour a project.",
             properties: ["name": prop("string", "Current name"), "new_name": prop("string", "New name"), "color": projectColorProp],
             required: ["name"], primary: "name", run: updateProject),
        Tool(name: "rename_project", description: "Rename a project.",
             properties: ["name": prop("string", "Current name"), "new_name": prop("string", "New name")],
             required: ["name", "new_name"], primary: "name", run: updateProject),
        Tool(name: "delete_project", description: "Delete a project. Its tasks stay, without a project.",
             properties: ["name": prop("string", "Project name")], required: ["name"], primary: "name") { store, args in
            let name = try args.requiredString("name")
            try store.deleteProject(name)
            return ["deleted_project": name]
        }
    ]

    static func updateProject(_ store: Store, _ args: ToolArgs) throws -> Any {
        var name = try args.requiredString("name")
        if let color = try args.int("color") {
            try store.setProjectColor(name, color)
        }
        if let newName = try args.string("new_name") {
            try store.renameProject(name, to: newName)
            name = newName
        }
        return ToolJSON.project(try store.requireProject(name))
    }

    static func relation(_ store: Store, _ args: ToolArgs, link: Bool) throws -> Any {
        let blocker = try args.requiredTaskID("blocker")
        let blocked = try args.requiredTaskID("blocked")
        try link ? store.link(blocker: blocker, blocks: blocked) : store.unlink(blocker: blocker, blocks: blocked)
        return ["blocker": ToolJSON.task(try store.requireTask(blocker), full: false),
                "blocked": ToolJSON.task(try store.requireTask(blocked), full: false)]
    }

    static func workload(_ store: Store, _ args: ToolArgs) throws -> Any {
        let from = try args.string("from") ?? Day.today()
        let to = try args.string("to") ?? Day.adding(13, to: from) ?? from
        let days = try store.workload(from: from, to: to, includeCompleted: try args.bool("include_completed") ?? false)
        return ToolJSON.workload(days)
    }

    // MARK: - Custom fields

    static let fieldTools: [Tool] = [
        Tool(name: "list_fields", description: "Every custom field (Status is one) with its type, options and default.",
             properties: [:], required: [], primary: nil) { store, _ in
            ["fields": try store.fields().map(ToolJSON.field)]
        },
        Tool(name: "create_field", description: "Add a custom field to every task.",
             properties: [
                "name": prop("string", "Field name"),
                "type": ["type": "string", "enum": FieldType.allCases.map(\.rawValue), "description": "Value type"] as [String: Any],
                "options": prop("array", "For select fields: the choices, in board column order, as names or {\"name\", \"color\"} objects"),
                "default": prop("string", "Value new tasks get"),
                "prefix": prop("string", "Number fields: shown before the value, such as \"£\" or \"$\""),
                "suffix": prop("string", "Number fields: shown after the value, such as \" zł\" or \"h\""),
                "projects": prop("array", "Only these projects use the field (names); leave out for every project")
             ],
             required: ["name", "type"], primary: "name", run: createField),
        Tool(name: "update_field",
             description: "Rename a field, replace its options (order = board column order), set its default, or rename one option (tasks follow).",
             properties: [
                "name": prop("string", "Current field name"),
                "new_name": prop("string", "New field name"),
                "options": prop("array", "The full new option list (names or {\"name\", \"color\"} objects); options still used by tasks cannot be dropped. Options that stay keep their colour"),
                "default": prop(["string", "null"], "Value new tasks get; null removes it"),
                "rename_option_from": prop("string", "An option to rename…"),
                "rename_option_to": prop("string", "…to this"),
                "prefix": prop("string", "Number fields: shown before the value; \"\" removes it"),
                "suffix": prop("string", "Number fields: shown after the value; \"\" removes it"),
                "projects": prop(["array", "null"], "Only these projects use the field (names); null for every project")
             ],
             required: ["name"], primary: "name", run: updateField),
        Tool(name: "delete_option", description: "Remove one option of a select field; tasks that had it lose the value.",
             properties: ["name": prop("string", "Field name"), "option": prop("string", "The option to remove")],
             required: ["name", "option"], primary: "name") { store, args in
            ToolJSON.field(try store.deleteOption(field: try args.requiredString("name"), try args.requiredString("option")))
        },
        Tool(name: "delete_field", description: "Delete a custom field and its value on every task.",
             properties: ["name": prop("string", "Field name")], required: ["name"], primary: "name") { store, args in
            let name = try args.requiredString("name")
            try store.deleteField(name)
            return ["deleted_field": name]
        }
    ]

    static func createField(_ store: Store, _ args: ToolArgs) throws -> Any {
        let typeName = try args.requiredString("type")
        guard let type = FieldType(rawValue: typeName.lowercased()) else {
            throw AppError("'type' must be one of \(FieldType.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let options = try args.options("options")
        let field = try store.createField(name: try args.requiredString("name"), type: type, options: options?.names ?? [],
                                          defaultValue: try args.string("default"), colors: options?.colors,
                                          prefix: try args.string("prefix") ?? "", suffix: try args.string("suffix") ?? "",
                                          projects: try args.strings("projects"))
        return ToolJSON.field(field)
    }

    static func updateField(_ store: Store, _ args: ToolArgs) throws -> Any {
        var name = try args.requiredString("name")
        if let from = try args.string("rename_option_from") {
            name = try store.renameOption(field: name, from: from, to: try args.requiredString("rename_option_to")).name
        }
        let options = try args.options("options")
        let field = try store.updateField(name, newName: try args.string("new_name"), options: options?.names,
                                          defaultValue: try args.nullable("default", args.string), colors: options?.colors,
                                          prefix: try args.string("prefix"), suffix: try args.string("suffix"),
                                          projects: try args.nullable("projects", args.strings))
        return ToolJSON.field(field)
    }
}
