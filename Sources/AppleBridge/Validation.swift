import Foundation
import AppKit
import CoreFoundation

public struct BridgeError: Error {
    public let code: String
    public let message: String
    public init(_ code: String, _ message: String) { self.code = code; self.message = message }
}

public struct Request {
    public let data: [String: Any]
    public init(data: [String: Any]) { self.data = data }

    func has(_ key: String) -> Bool { data[key] != nil }
    func isNull(_ key: String) -> Bool { data[key] is NSNull }
    func checkKeys(_ allowed: Set<String>) throws {
        let unknown = Set(data.keys).subtracting(allowed)
        guard unknown.isEmpty else {
            throw BridgeError("invalid_argument", "Unsupported fields: \(unknown.sorted().joined(separator: ", ")).")
        }
    }
    func string(_ key: String, required: Bool = false, nonempty: Bool = false) throws -> String? {
        guard let value = data[key] else {
            if required { throw BridgeError("invalid_argument", "\(key) is required.") }
            return nil
        }
        guard let result = value as? String else { throw BridgeError("invalid_argument", "\(key) must be a string.") }
        if nonempty && result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw BridgeError("invalid_argument", "\(key) must not be empty.")
        }
        return result
    }
    func nullableString(_ key: String) throws -> String? { isNull(key) ? nil : try string(key) }
    func bool(_ key: String, default fallback: Bool) throws -> Bool {
        guard let value = data[key] else { return fallback }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw BridgeError("invalid_argument", "\(key) must be a boolean.")
        }
        return number.boolValue
    }
    func number(_ key: String, default fallback: Double? = nil) throws -> Double? {
        guard let value = data[key] else { return fallback }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else {
            throw BridgeError("invalid_argument", "\(key) must be a finite number.")
        }
        return number.doubleValue
    }
    func integer(_ key: String, default fallback: Int, range: ClosedRange<Int>) throws -> Int {
        let value = try number(key, default: Double(fallback))!
        guard let integer = Int(exactly: value), range.contains(integer) else {
            throw BridgeError("invalid_argument", "\(key) must be an integer in \(range.lowerBound)...\(range.upperBound).")
        }
        return integer
    }
    func object(_ key: String) throws -> Request? {
        guard let value = data[key] else { return nil }
        guard let dictionary = value as? [String: Any] else { throw BridgeError("invalid_argument", "\(key) must be an object.") }
        return Request(data: dictionary)
    }
    func array(_ key: String) throws -> [Any]? {
        guard let value = data[key] else { return nil }
        guard let array = value as? [Any] else { throw BridgeError("invalid_argument", "\(key) must be an array.") }
        return array
    }
    func strings(_ key: String) throws -> [String]? {
        guard let array = try array(key) else { return nil }
        guard !array.isEmpty, array.allSatisfy({ ($0 as? String)?.isEmpty == false }) else {
            throw BridgeError("invalid_argument", "\(key) must be a nonempty array of nonempty strings.")
        }
        return array as? [String]
    }
    func timeZone(default fallback: TimeZone = .current) throws -> TimeZone {
        guard let name = try string("time_zone") else { return fallback }
        guard let zone = TimeZone(identifier: name), TimeZone.knownTimeZoneIdentifiers.contains(name) || ["UTC", "GMT"].contains(name) else {
            throw BridgeError("invalid_argument", "time_zone must be a valid IANA time zone, for example America/New_York.")
        }
        return zone
    }
    func url(_ key: String) throws -> URL? {
        guard let raw = try nullableString(key) else { return nil }
        guard !raw.isEmpty, let url = URL(string: raw), let scheme = url.scheme, !scheme.isEmpty else {
            throw BridgeError("invalid_argument", "\(key) must be an absolute URL with a scheme.")
        }
        return url
    }
    func color(_ key: String = "color_hex") throws -> NSColor? {
        guard let text = try string(key) else { return nil }
        guard text.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil,
              let value = UInt32(text.dropFirst(), radix: 16) else {
            throw BridgeError("invalid_argument", "\(key) must be #RRGGBB.")
        }
        return NSColor(srgbRed: Double((value >> 16) & 255) / 255,
                       green: Double((value >> 8) & 255) / 255,
                       blue: Double(value & 255) / 255, alpha: 1)
    }
}

enum Dates {
    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
    static func timed(_ text: String, field: String) throws -> Date {
        // An explicit UTC suffix or numeric offset is mandatory: no implicit local timezone.
        guard text.range(of: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(?:\\.\\d{1,9})?(?:Z|[+-]\\d{2}:\\d{2})$", options: .regularExpression) != nil else {
            throw BridgeError("invalid_argument", "\(field) must be an ISO 8601 timestamp with seconds and an explicit offset or Z.")
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = text.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        guard let date = formatter.date(from: text) else { throw BridgeError("invalid_argument", "\(field) is not a valid timestamp.") }
        // Foundation may normalize invalid calendar dates; round-trip the local date/time components.
        let datePrefix = String(text.prefix(10))
        _ = try day(datePrefix, zone: TimeZone(secondsFromGMT: 0)!, field: field)
        let parts = text.dropFirst(11).prefix(8).split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3, parts[0] <= 23, parts[1] <= 59, parts[2] <= 59 else {
            throw BridgeError("invalid_argument", "\(field) has an invalid clock time.")
        }
        if !text.hasSuffix("Z") {
            let offset = text.suffix(6).dropFirst().split(separator: ":").compactMap { Int($0) }
            guard offset.count == 2, offset[0] <= 23, offset[1] <= 59 else {
                throw BridgeError("invalid_argument", "\(field) has an invalid UTC offset.")
            }
        }
        return date
    }
    static func day(_ text: String, zone: TimeZone, field: String) throws -> Date {
        guard text.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else {
            throw BridgeError("invalid_argument", "\(field) must use YYYY-MM-DD for an all-day date.")
        }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...9999).contains(parts[0]), (1...12).contains(parts[1]), (1...31).contains(parts[2]) else {
            throw BridgeError("invalid_argument", "\(field) is not a valid calendar date.")
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let components = DateComponents(calendar: calendar, timeZone: zone, year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: components), dayString(date, zone: zone) == text else {
            throw BridgeError("invalid_argument", "\(field) is not a valid calendar date in \(zone.identifier).")
        }
        return date
    }
    static func dayString(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone; formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    static func interval(_ start: Date, _ end: Date, bounded: Bool = false) throws {
        guard end > start else { throw BridgeError("invalid_argument", "end must be later than start (all-day end is exclusive).") }
        if bounded && end.timeIntervalSince(start) > 366 * 86400 {
            throw BridgeError("invalid_argument", "The requested date range must not exceed 366 days.")
        }
    }
    static func components(_ text: String, field: String, zone: TimeZone, allDay: Bool? = nil) throws -> DateComponents {
        let dateOnly = text.count == 10
        if let allDay, allDay != dateOnly {
            throw BridgeError("invalid_argument", "\(field) must use \(allDay ? "YYYY-MM-DD" : "an ISO timestamp with offset") when due_all_day is \(allDay).")
        }
        let date = try dateOnly ? day(text, zone: zone, field: field) : timed(text, field: field)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let set: Set<Calendar.Component> = dateOnly ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute, .second]
        var components = calendar.dateComponents(set, from: date)
        components.calendar = calendar; components.timeZone = zone
        return components
    }
    static func date(_ components: DateComponents?) -> Date? {
        guard var components else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = components.timeZone ?? .current
        components.calendar = calendar
        return calendar.date(from: components)
    }
    static func rendered(_ components: DateComponents?) -> Any {
        guard let components, let date = date(components) else { return NSNull() }
        return components.hour == nil ? dayString(date, zone: components.timeZone ?? .current) : iso(date)
    }
}

func page<T>(_ values: [T], request: Request) throws -> ([T], [String: Any]) {
    let limit = try request.integer("limit", default: 100, range: 1...500)
    let offset = try request.integer("offset", default: 0, range: 0...Int.max)
    let start = min(offset, values.count)
    let end = start + min(limit, values.count - start)
    return (Array(values[start..<end]), ["total_count": values.count, "offset": offset, "limit": limit, "has_more": end < values.count])
}
