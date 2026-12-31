import Foundation

typealias TestRunner = (String, () throws -> Void) -> Void

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String = "", line: Int = #line) throws {
    guard try condition() else {
        throw TestFailure(description: "line \(line): \(message)")
    }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, line: Int = #line) throws {
    guard actual == expected else {
        throw TestFailure(description: "line \(line): got \(actual), expected \(expected)")
    }
}

/// Passes when `body` throws an error whose text contains `fragment`.
func expectError(_ fragment: String, line: Int = #line, _ body: () throws -> Void) throws {
    do {
        try body()
    } catch {
        guard "\(error)".contains(fragment) else {
            throw TestFailure(description: "line \(line): error '\(error)' does not mention '\(fragment)'")
        }
        return
    }
    throw TestFailure(description: "line \(line): expected an error mentioning '\(fragment)'")
}

/// A fresh store in its own temporary folder, removed afterwards.
func withStore(_ body: (Store) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try Store.open(path: folder.appendingPathComponent("test.sqlite").path)
    try body(store)
}

/// Collects what the CLI and MCP server print.
final class Capture {
    var output: [String] = []
    var errors: [String] = []
    var input: [String] = []

    var io: CLI.IO {
        CLI.IO(
            input: { [unowned self] in self.input.isEmpty ? nil : self.input.removeFirst() },
            output: { [unowned self] in self.output.append($0) },
            errors: { [unowned self] in self.errors.append($0) }
        )
    }
}

func decodeJSON(_ text: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
}

/// The option names of a field's JSON.
func optionNames(_ field: [String: Any]) -> [String]? {
    (field["options"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
}
