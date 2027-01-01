import Foundation

/// `DayDo <command>`: the MCP server, or any tool from a shell. Without a command the app starts.
enum CLI {
    struct IO {
        var input: () -> String?
        var output: (String) -> Void
        var errors: (String) -> Void

        static let standard = IO(
            input: { readLine(strippingNewline: true) },
            output: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) },
            errors: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        )
    }

    static let aliases = [
        "list": "list_tasks", "search": "list_tasks", "add": "create_task", "show": "get_task",
        "update": "update_task", "delete": "delete_task", "comment": "add_comment",
        "link": "link_tasks", "unlink": "unlink_tasks", "projects": "list_projects", "fields": "list_fields",
        "history": "get_activity", "settings": "get_settings", "project": "create_project",
        "duplicate": "duplicate_task", "followup": "follow_up_task"
    ]

    /// The exit code, or nil when there is no command and the app should start.
    /// macOS passes `-psn_…` and similar flags to apps it launches; those are not commands.
    static func run(_ arguments: [String], io: IO = .standard, openStore: () throws -> Store = { try Store.open() }) -> Int32? {
        guard let command = command(in: arguments) else { return nil }
        if let text = staticText(command) {
            io.output(text)
            return 0
        }
        do {
            return try execute(command, Array(arguments.dropFirst(2)), store: try openStore(), io: io)
        } catch {
            io.errors("daydo: \(error)")
            return 1
        }
    }

    static func command(in arguments: [String]) -> String? {
        guard let word = arguments.dropFirst().first, !word.hasPrefix("-") || isHelp(word) else { return nil }
        return word
    }

    static func isHelp(_ command: String) -> Bool {
        ["help", "-h", "--help"].contains(command)
    }

    static func staticText(_ command: String) -> String? {
        if isHelp(command) {
            return usage
        }
        return command == "tools" ? toolList() : nil
    }

    static func execute(_ command: String, _ words: [String], store: Store, io: IO) throws -> Int32 {
        if command == "mcp" {
            store.author = "ai"
            MCPServer(store: store).run(readLine: io.input, write: io.output)
            return 0
        }
        store.author = "cli"
        let name = aliases[command] ?? command
        let arguments = try parse(words, primary: Tools.named(name)?.primary)
        io.output(ToolJSON.encode(try Tools.call(name, arguments, store: store, author: "cli"), pretty: true))
        return 0
    }

    /// `key=value` words; one bare word fills the tool's primary argument.
    static func parse(_ words: [String], primary: String?) throws -> [String: Any] {
        var arguments: [String: Any] = [:]
        for word in words {
            let (key, value) = try split(word, primary: primary)
            guard arguments[key] == nil else { throw AppError("'\(key)' is given twice") }
            arguments[key] = value
        }
        return arguments
    }

    static func split(_ word: String, primary: String?) throws -> (String, Any) {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else {
            guard let primary = primary else { throw AppError("Expected key=value, got '\(word)'") }
            return (primary, word)
        }
        return (String(word[..<equals]), value(String(word[word.index(after: equals)...])))
    }

    /// Objects, arrays, quoted strings, true, false and null are read as JSON; anything else is text.
    static func value(_ text: String) -> Any {
        guard let first = text.first, "{[\"".contains(first) || ["true", "false", "null"].contains(text),
              let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) else {
            return text
        }
        return parsed
    }

    static func toolList() -> String {
        Tools.all.map { tool in
            let arguments = tool.properties.keys.sorted().map { tool.required.contains($0) ? "\($0)*" : $0 }
            return "\(tool.name)  \(arguments.joined(separator: " "))\n    \(tool.description)"
        }.joined(separator: "\n")
    }

    static let usage = """
    Daily Do! (DayDo): offline task list.

    Usage:
      DayDo                      start the app
      DayDo mcp                  run the MCP server on stdin/stdout (for Claude Code, Claude Desktop, Codex, Antigravity)
      DayDo tools                list every tool and its arguments (* = required)
      DayDo <tool> [key=value…]  run one tool and print JSON

    Shortcuts: list, search, add, show, update, delete, comment, link, unlink, projects, fields.
    One bare word fills the main argument:
      DayDo add "Write report" due_date=2027-01-15 'fields={"Priority":"High","Estimate":"3"}'
      DayDo update DD-4 'fields={"Status":"In progress"}'
      DayDo search invoice
      DayDo link blocker=DD-2 blocked=DD-4
      DayDo workload from=2027-01-04 to=2027-01-10

    Data: $DAYDO_DB, or ~/Library/Application Support/DayDo/daydo.sqlite
    """
}
