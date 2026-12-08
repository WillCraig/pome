import Foundation
import Darwin
import AppleBridge
import NotesBridge
import PomeCore

@main
struct PomeMain {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--self-test") || arguments.first == "__eventkit" {
            exit(await runEventKitBridge())
        }
        let code = await Task.detached(priority: .userInitiated) {
            PomeCLI().run()
        }.value
        exit(code)
    }
}

struct PomeCLI {
    func run() -> Int32 {
        var arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--version"] {
            FileHandle.standardOutput.write(Data("pm \(pomeVersion)\n".utf8))
            return 0
        }
        var mode: String?
        if arguments.first == "--mode" {
            guard arguments.count >= 2 else { return usage() }
            mode = arguments[1]
            arguments.removeFirst(2)
        }
        guard let command = arguments.first else { return usage() }
        arguments.removeFirst()
        do {
            switch command {
            case "serve":
                guard arguments.isEmpty else { return usage() }
                let runtime = try Runtime(mode: mode, stateDirectory: nil, backend: ProductionBackend())
                return serve(MCPServer(runtime: runtime))
            case "doctor":
                guard arguments.isEmpty else { return usage() }
                return emit(try runtime(mode).call(name: "pome_health", arguments: [:]))
            case "tools":
                guard arguments.isEmpty else { return usage() }
                return emit(.object(["ok": .bool(true), "tools": .array(publicTools())]))
            case "generate-docs":
                guard arguments.isEmpty else { return usage() }
                try generateDocs()
                return 0
            case "request-access":
                let domain = try accessDomain(arguments)
                return emit(try runtime(mode).call(name: "pome_request_access", arguments: ["domain": .string(domain)]))
            case "setup":
                if arguments == ["notes-shortcut"] {
                    return emit(setupShortcut(
                        name: NotesShortcutStatus.name,
                        presence: { NotesShortcutStatus.currentPresence() },
                        prepare: NotesShortcutSetup.prepareImport,
                        opening: "Shortcuts.app is opening so you can add Pome Notes Checklists. Shortcuts.app opens only for this import. Click Add Shortcut. If macOS warns that the shortcut is unsigned, confirm the add. Do not run it from the app. Then run pm doctor, which checks the name with shortcuts list. The first later conversion may ask Shortcuts for permission to control Notes. Default Notes use, without this command, stays the one Automation prompt."
                    ))
                }
                if arguments == ["notes-tables-shortcut"] {
                    return emit(setupShortcut(
                        name: NotesShortcutStatus.tableName,
                        presence: { NotesShortcutStatus.currentTablePresence() },
                        prepare: NotesShortcutSetup.prepareTableImport,
                        opening: "Shortcuts.app is opening so you can add Pome Notes Tables. Click Add Shortcut. If macOS warns that the shortcut is unsigned, confirm the add. Do not run it from the app. Then run pm doctor, which checks the name with shortcuts list. The first later conversion may ask Shortcuts for permission to control Notes. This does not import Pome Notes Checklists."
                    ))
                }
                return usage()
            case "call":
                guard let tool = arguments.first else { return usage() }
                let payload = try callPayload(Array(arguments.dropFirst()))
                return emit(try runtime(mode).call(name: tool, arguments: payload))
            default:
                return usage()
            }
        } catch let error as ToolError {
            return emit(error.result())
        } catch {
            return emit(ToolError(code: "invalid_input", message: "Cannot read a valid UTF-8 JSON argument object.").result())
        }
    }

    private func setupShortcut(
        name: String,
        presence: () -> NotesShortcutPresence,
        prepare: (URL, (URL) throws -> Void) throws -> URL,
        opening: String
    ) -> JSONValue {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/pome", isDirectory: true)
        switch presence() {
        case .installed:
            return .object([
                "ok": .bool(true),
                "shortcut_name": .string(name),
                "status": .string(NotesShortcutPresence.installed.rawValue),
                "opened_shortcuts": .bool(false),
                "message": .string("\(name) is already installed. Shortcuts.app was not opened.")
            ])
        case .unknown:
            return ToolError(
                code: "shortcut_status_unknown",
                message: "shortcuts list did not finish, so setup did not open Shortcuts.app. Run pm doctor again when shortcuts list works."
            ).result()
        case .notInstalled:
            do {
                let file = try prepare(directory) { url in
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    process.arguments = [url.path]
                    try process.run()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        throw ShortcutOpenFailure()
                    }
                }
                return .object([
                    "ok": .bool(true),
                    "shortcut_name": .string(name),
                    "status": .string(NotesShortcutPresence.notInstalled.rawValue),
                    "opened_shortcuts": .bool(true),
                    "shortcut_path": .string(file.path),
                    "message": .string(opening)
                ])
            } catch {
                return ToolError(code: "shortcut_import_failed", message: "Could not open the bundled shortcut in Shortcuts.app. No note was changed.").result()
            }
        }
    }

    private func runtime(_ mode: String?) throws -> Runtime {
        try Runtime(mode: mode, stateDirectory: nil, backend: ProductionBackend())
    }

    private func accessDomain(_ arguments: [String]) throws -> String {
        if arguments.isEmpty { return "all" }
        guard arguments.count == 2, arguments[0] == "--domain", ["calendar", "reminders", "contacts", "all"].contains(arguments[1]) else {
            throw ToolError(code: "invalid_input", message: "--domain must be calendar, reminders, contacts, or all.")
        }
        return arguments[1]
    }

    private func callPayload(_ arguments: [String]) throws -> [String: JSONValue] {
        if arguments.isEmpty { return [:] }
        guard arguments.count == 2, arguments[0] == "--json" || arguments[0] == "--file" else {
            throw ToolError(code: "invalid_input", message: "Pass arguments with --json or --file.")
        }
        let data: Data
        if arguments[0] == "--json" {
            guard let encoded = arguments[1].data(using: .utf8) else {
                throw ToolError(code: "invalid_input", message: "Cannot read a valid UTF-8 JSON argument object.")
            }
            data = encoded
        } else if arguments[1] == "-" {
            data = FileHandle.standardInput.readDataToEndOfFile()
        } else {
            data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        }
        guard let value = JSONCodec.parse(data) else {
            throw ToolError(code: "invalid_input", message: "Cannot read a valid UTF-8 JSON argument object.")
        }
        guard case .object(let object) = value else {
            throw ToolError(code: "invalid_input", message: "Cannot read a valid UTF-8 JSON argument object.")
        }
        return object
    }

    private func emit(_ value: JSONValue) -> Int32 {
        FileHandle.standardOutput.write(Data((JSONCodec.text(value, pretty: true) + "\n").utf8))
        let ok: Bool
        if case .object(let object) = value, case .bool(let flag) = object["ok"] { ok = flag } else { ok = false }
        return ok ? 0 : 1
    }

    private func usage() -> Int32 {
        let message = """
        usage: pm [--mode read-only|read-write|full] <command>
        usage: pm --version

          doctor
          tools
          call <tool> [--json '{...}' | --file <path> | --file -]
          request-access [--domain calendar|reminders|contacts|all]
          setup notes-shortcut
          setup notes-tables-shortcut
          serve
        """
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 2
    }

    private func serve(_ server: MCPServer) -> Int32 {
        let limit = 4 * 1024 * 1024
        while let line = readLine(limit: limit) {
            let response: JSONValue?
            switch mcpLineDisposition(line, limit: limit) {
            case .reject(let drainRemainder):
                response = rpcError(nil, code: -32600, message: "Request exceeds 4 MiB.")
                if drainRemainder { drainRestOfLine() }
            case .accept:
                if let request = JSONCodec.parse(line) {
                    response = server.handle(request)
                } else {
                    response = rpcError(nil, code: -32700, message: "Invalid JSON.")
                }
            }
            if let response {
                FileHandle.standardOutput.write(Data((JSONCodec.text(response, pretty: false) + "\n").utf8))
                fflush(stdout)
            }
        }
        return 0
    }

    private func readLine(limit: Int) -> Data? {
        var data = Data()
        while data.count <= limit {
            let byte = FileHandle.standardInput.readData(ofLength: 1)
            if byte.isEmpty { return data.isEmpty ? nil : data }
            data.append(byte)
            if byte[0] == 10 { return data }
        }
        return data
    }

    private func drainRestOfLine() {
        while true {
            let byte = FileHandle.standardInput.readData(ofLength: 1)
            if byte.isEmpty || byte[0] == 10 { return }
        }
    }

    private struct ShortcutOpenFailure: Error {}

    private func rpcError(_ id: JSONValue?, code: Int, message: String) -> JSONValue {
        .object([
            "jsonrpc": .string("2.0"),
            "id": id ?? .null,
            "error": .object(["code": .int(Int64(code)), "message": .string(message)])
        ])
    }

    private func generateDocs() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let tools = publicTools()
        let catalog = JSONCodec.text(.object(["tools": .array(tools)]), pretty: true) + "\n"
        try catalog.write(to: root.appendingPathComponent("examples/tools.json"), atomically: true, encoding: .utf8)
        var lines = [
            "# Tool reference",
            "",
            "Generated by `pm generate-docs` from the directory that contains docs/ and examples/. The live catalog is also available through `tools/list` or `\"$HOME/.local/bin/pm\" tools`.",
            "",
            "Mutation fields: `dry_run` checks schema and mode without app access; `request_id` saves successful results for identical retries. Known preflight failures may retry identically after their cause is fixed. Deletes and sending mail require full mode. An unknown outcome retains a pending reservation and must be reconciled by reading the target app.",
            "",
            "Native results are `{ok:true,...}`; Notes and Mail results use `{ok:true,data:...}`. Errors use `{ok:false,error:{code,message}}`. MCP wraps the same envelope in text and, for 2025-06-18 or later handshakes, structuredContent.",
            ""
        ]
        for tool in tools {
            guard case .object(let object) = tool, case .string(let name) = object["name"], case .string(let description) = object["description"], let schema = object["inputSchema"] else { continue }
            lines.append("## \(name)")
            lines.append("")
            lines.append(description)
            lines.append("")
            lines.append("```json")
            lines.append(JSONCodec.text(schema, pretty: true))
            lines.append("```")
            lines.append("")
        }
        try lines.joined(separator: "\n").write(to: root.appendingPathComponent("docs/TOOLS.md"), atomically: true, encoding: .utf8)
        try stampSocialPreview(toolCount: tools.count, root: root)
        FileHandle.standardOutput.write(Data("Generated \(tools.count) tool schemas.\n".utf8))
    }

    private func stampSocialPreview(toolCount: Int, root: URL) throws {
        let url = root.appendingPathComponent("site/brand/og.html")
        var html = try String(contentsOf: url, encoding: .utf8)
        let needle = "id=\"catalog-count\">"
        guard let start = html.range(of: needle),
              let end = html.range(of: "</p>", range: start.upperBound..<html.endIndex) else {
            throw ToolError(
                code: "invalid_input",
                message: "site/brand/og.html is missing the catalog-count line, so the social preview count was not written."
            )
        }
        let text = "\(toolCount) tools · version \(pomeVersion)"
        html.replaceSubrange(start.upperBound..<end.lowerBound, with: text)
        try html.write(to: url, atomically: true, encoding: .utf8)
    }
}
