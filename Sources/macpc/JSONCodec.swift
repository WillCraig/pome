import Foundation
import CoreFoundation
import MacpcCore
import NotesBridge

enum JSONCodec {
    enum Failure: Error { case invalid }

    static func value(from any: Any) -> JSONValue? {
        if any is NSNull { return .null }
        if let number = any as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            // FIXME [P1]: JSON doubles commonly use .float64Type, which this test
            // misses: 1.5 becomes 1. Unchecked int64Value also wraps UInt64.max to -1.
            // Preserve numeric types and reject overflow before validating tool arguments or RPC IDs.
            let type = CFNumberGetType(number)
            if type == .floatType || type == .doubleType || type == .cgFloatType {
                let double = number.doubleValue
                guard double.isFinite else { return nil }
                return .double(double)
            }
            return .int(number.int64Value)
        }
        if let string = any as? String { return .string(string) }
        if let array = any as? [Any] {
            var values: [JSONValue] = []
            for item in array {
                guard let value = value(from: item) else { return nil }
                values.append(value)
            }
            return .array(values)
        }
        if let object = any as? [String: Any] {
            var values: [String: JSONValue] = [:]
            for (key, item) in object {
                guard let value = value(from: item) else { return nil }
                values[key] = value
            }
            return .object(values)
        }
        return nil
    }

    static func object(_ dictionary: [String: Any]) -> JSONValue? {
        guard let value = value(from: dictionary), case .object = value else { return nil }
        return value
    }

    static func foundation(_ value: JSONValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let bool): return bool ? kCFBooleanTrue! : kCFBooleanFalse!
        case .int(let int): return NSNumber(value: int)
        case .double(let double): return NSNumber(value: double)
        case .string(let string): return string
        case .array(let array): return array.map(foundation)
        case .object(let object):
            var result: [String: Any] = [:]
            for (key, item) in object { result[key] = foundation(item) }
            return result
        }
    }

    static func notes(_ value: JSONValue) -> NotesValue {
        switch value {
        case .null: return .null
        case .bool(let bool): return .bool(bool)
        case .int(let int): return .int(int)
        case .double(let double): return .double(double)
        case .string(let string): return .string(string)
        case .array(let array): return .array(array.map(notes))
        case .object(let object):
            var result: [String: NotesValue] = [:]
            for (key, item) in object { result[key] = notes(item) }
            return .object(result)
        }
    }

    static func fromNotes(_ value: NotesValue) -> JSONValue {
        switch value {
        case .null: return .null
        case .bool(let bool): return .bool(bool)
        case .int(let int): return .int(int)
        case .double(let double): return .double(double)
        case .string(let string): return .string(string)
        case .array(let array): return .array(array.map(fromNotes))
        case .object(let object):
            var result: [String: JSONValue] = [:]
            for (key, item) in object { result[key] = fromNotes(item) }
            return .object(result)
        }
    }

    static func parse(_ data: Data) -> JSONValue? {
        guard let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return value(from: any)
    }

    static func text(_ value: JSONValue, pretty: Bool) -> String {
        var output = ""
        write(value, into: &output, pretty: pretty, indent: 0)
        return output
    }

    private static func write(_ value: JSONValue, into output: inout String, pretty: Bool, indent: Int) {
        switch value {
        case .null: output += "null"
        case .bool(let bool): output += bool ? "true" : "false"
        case .int(let int): output += String(int)
        case .double(let double):
            if double.rounded() == double, double >= Double(Int64.min), double <= Double(Int64.max) {
                output += String(format: "%.1f", double)
            } else {
                output += String(double)
            }
        case .string(let string): output += quoted(string)
        case .array(let array):
            output += "["
            if pretty, !array.isEmpty { output += "\n" }
            for (index, item) in array.enumerated() {
                if pretty { output += String(repeating: "  ", count: indent + 1) }
                write(item, into: &output, pretty: pretty, indent: indent + 1)
                if index + 1 < array.count { output += pretty ? ",\n" : "," }
                else if pretty { output += "\n" }
            }
            if pretty, !array.isEmpty { output += String(repeating: "  ", count: indent) }
            output += "]"
        case .object(let object):
            output += "{"
            let keys = object.keys.sorted()
            if pretty, !keys.isEmpty { output += "\n" }
            for (index, key) in keys.enumerated() {
                if pretty { output += String(repeating: "  ", count: indent + 1) }
                output += quoted(key)
                output += pretty ? ": " : ":"
                write(object[key]!, into: &output, pretty: pretty, indent: indent + 1)
                if index + 1 < keys.count { output += pretty ? ",\n" : "," }
                else if pretty { output += "\n" }
            }
            if pretty, !keys.isEmpty { output += String(repeating: "  ", count: indent) }
            output += "}"
        }
    }

    private static func quoted(_ string: String) -> String {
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
}
