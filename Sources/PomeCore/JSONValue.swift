import Foundation
import CoreFoundation
import CryptoKit

public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var object: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        object?[key]
    }
}

public func jsonValue(parsing data: Data) -> JSONValue? {
    guard let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
    return jsonValue(from: any)
}

public func jsonValue(from any: Any) -> JSONValue? {
    if any is NSNull { return .null }
    if let number = any as? NSNumber {
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
        let encoding = String(cString: number.objCType)
        if encoding == "d" || encoding == "f" {
            let double = number.doubleValue
            guard double.isFinite else { return nil }
            return .double(double)
        }
        if encoding == "Q" || encoding == "L" {
            let unsigned = number.uint64Value
            guard unsigned <= UInt64(Int64.max) else { return nil }
            return .int(Int64(unsigned))
        }
        var int: Int64 = 0
        guard CFNumberGetValue(number, .sInt64Type, &int) else { return nil }
        return .int(int)
    }
    if let string = any as? String { return .string(string) }
    if let array = any as? [Any] {
        var values: [JSONValue] = []
        for item in array {
            guard let value = jsonValue(from: item) else { return nil }
            values.append(value)
        }
        return .array(values)
    }
    if let object = any as? [String: Any] {
        var values: [String: JSONValue] = [:]
        for (key, item) in object {
            guard let value = jsonValue(from: item) else { return nil }
            values[key] = value
        }
        return .object(values)
    }
    return nil
}

public func canonicalJSON(_ value: JSONValue) -> String {
    var output = ""
    writeCanonical(value, into: &output)
    return output
}

public func jsonText(_ value: JSONValue) -> String { canonicalJSON(value) }

func fingerprint(name: String, arguments: [String: JSONValue]) -> String {
    let encoded = Data(canonicalJSON(.array([.string(name), .object(arguments)])).utf8)
    return SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
}

private func writeCanonical(_ value: JSONValue, into output: inout String) {
    switch value {
    case .null: output += "null"
    case .bool(let bool): output += bool ? "true" : "false"
    case .int(let int): output += String(int)
    case .double(let double):
        if double.rounded() == double, abs(double) < 1e15 {
            output += String(format: "%.1f", double)
        } else {
            output += String(double)
        }
    case .string(let string): output += quoted(string)
    case .array(let array):
        output += "["
        for (index, item) in array.enumerated() {
            if index > 0 { output += "," }
            writeCanonical(item, into: &output)
        }
        output += "]"
    case .object(let object):
        output += "{"
        for (index, key) in object.keys.sorted().enumerated() {
            if index > 0 { output += "," }
            output += quoted(key)
            output += ":"
            writeCanonical(object[key]!, into: &output)
        }
        output += "}"
    }
}

private func quoted(_ string: String) -> String {
    var result = "\""
    for scalar in string.unicodeScalars {
        switch scalar.value {
        case 0x22: result += "\\\""
        case 0x5C: result += "\\\\"
        case 0x08: result += "\\b"
        case 0x0C: result += "\\f"
        case 0x0A: result += "\\n"
        case 0x0D: result += "\\r"
        case 0x09: result += "\\t"
        case 0x00..<0x20: result += String(format: "\\u%04x", scalar.value)
        default: result.unicodeScalars.append(scalar)
        }
    }
    result += "\""
    return result
}
