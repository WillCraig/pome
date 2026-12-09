import Foundation

public let pomeVersion = PomeGeneratedVersion.version

public struct ToolError: Error, Sendable, Equatable {
    public let code: String
    public let message: String
    public let details: [String: JSONValue]

    public init(code: String, message: String, details: [String: JSONValue] = [:]) {
        self.code = code
        self.message = message
        self.details = details
    }

    public func result() -> JSONValue {
        var error: [String: JSONValue] = ["code": .string(code), "message": .string(message)]
        for (key, value) in details { error[key] = value }
        return .object(["ok": .bool(false), "error": .object(error)])
    }
}

public protocol AppleBackend: Sendable {
    func call(backend: String, operation: String, arguments: [String: JSONValue]) throws -> JSONValue
}
