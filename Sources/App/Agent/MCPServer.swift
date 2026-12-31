import Foundation

/// A Model Context Protocol server over stdio: one JSON-RPC message per line in, one per line out.
/// Claude Code, Claude Desktop, Codex and Antigravity start it as `DayDo mcp`.
final class MCPServer {
    static let supportedVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    struct RPCError: Error {
        let code: Int
        let message: String
    }

    private let store: Store

    init(store: Store) {
        self.store = store
    }

    /// Serves until the input ends (the client closed the pipe).
    func run(readLine: () -> String?, write: (String) -> Void) {
        while let line = readLine() {
            if let reply = handle(line: line) {
                write(reply)
            }
        }
    }

    func handle(line: String) -> String? {
        guard nonEmpty(line) != nil else { return nil }
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
            return ToolJSON.encode(Self.failure(id: NSNull(), code: -32700, message: "Parse error"))
        }
        return handle(message: message).map { ToolJSON.encode($0) }
    }

    /// The reply to a request, or nil for a notification (a message without an id).
    func handle(message: [String: Any]) -> [String: Any]? {
        guard let id = message["id"] else { return nil }
        do {
            let result = try respond(to: Self.method(of: message), params: Self.params(of: message))
            return ["jsonrpc": "2.0", "id": id, "result": result]
        } catch let error as RPCError {
            return Self.failure(id: id, code: error.code, message: error.message)
        } catch {
            return Self.failure(id: id, code: -32603, message: "\(error)")
        }
    }

    static func method(of message: [String: Any]) -> String {
        message["method"] as? String ?? ""
    }

    static func params(of message: [String: Any]) -> [String: Any] {
        message["params"] as? [String: Any] ?? [:]
    }

    func respond(to method: String, params: [String: Any]) throws -> [String: Any] {
        switch method {
        case "initialize": return Self.initializeResult(params)
        case "ping": return [:]
        case "tools/list": return ["tools": Tools.all.map(\.schema)]
        case "tools/call": return try callTool(params)
        default: throw RPCError(code: -32601, message: "Method not found: \(method)")
        }
    }

    static func initializeResult(_ params: [String: Any]) -> [String: Any] {
        let requested = params["protocolVersion"] as? String ?? ""
        return [
            "protocolVersion": supportedVersions.contains(requested) ? requested : supportedVersions[0],
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "daydo", "version": AppConfig.version],
            "instructions": Tools.instructions()
        ]
    }

    /// Tool failures are results with isError, so the AI sees the message and can correct its call.
    func callTool(_ params: [String: Any]) throws -> [String: Any] {
        guard let name = params["name"] as? String else {
            throw RPCError(code: -32602, message: "tools/call needs a tool name")
        }
        do {
            let result = try Tools.call(name, params["arguments"] as? [String: Any] ?? [:], store: store, author: "ai")
            return Self.content(ToolJSON.encode(result), isError: false)
        } catch {
            return Self.content("\(error)", isError: true)
        }
    }

    static func content(_ text: String, isError: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }

    static func failure(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]
    }
}
