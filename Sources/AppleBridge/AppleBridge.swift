import Foundation
import Darwin

/// One EventKit request on stdin, one JSON result on stdout.
/// Permission prompts call this in a child process so a stalled Calendar
/// callback cannot block the Reminders prompt in the parent.
@MainActor
public func runEventKitBridge() async -> Int32 {
    do {
        if CommandLine.arguments.dropFirst().contains("--self-test") {
            try emit(try runSelfTests())
            return 0
        }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard input.count <= 4 * 1024 * 1024 else { throw BridgeError("invalid_argument", "Request exceeds the 4 MiB input limit.") }
        guard !input.isEmpty, let dictionary = try JSONSerialization.jsonObject(with: input) as? [String: Any] else {
            throw BridgeError("invalid_argument", "stdin must contain one JSON object.")
        }
        let payload = try await Backend().execute(Request(data: dictionary))
        try emit(payload)
        return 0
    } catch {
        let bridgeError: BridgeError
        if let known = error as? BridgeError { bridgeError = known }
        else if (error as NSError).domain == NSCocoaErrorDomain && (error as NSError).code == 3840 {
            bridgeError = BridgeError("invalid_argument", "stdin is not valid JSON.")
        } else { bridgeError = BridgeError("eventkit_error", error.localizedDescription) }
        let response: [String: Any] = ["ok": false, "error": ["code": bridgeError.code, "message": bridgeError.message]]
        if let data = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys, .withoutEscapingSlashes]) {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data([10]))
        }
        return 1
    }
}

func emit(_ payload: [String: Any]) throws {
    var result = payload
    result["ok"] = true
    let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([10]))
}
