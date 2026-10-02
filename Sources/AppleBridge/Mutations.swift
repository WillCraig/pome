import Foundation
import EventKit

func parseAvailability(_ request: Request) throws -> EKEventAvailability? {
    guard let value = try request.string("availability") else { return nil }
    switch value {
    case "busy": return .busy
    case "free": return .free
    case "tentative": return .tentative
    case "unavailable": return .unavailable
    default: throw BridgeError("invalid_argument", "availability must be busy, free, tentative, or unavailable.")
    }
}

func recurrenceNumbers(_ request: Request, key: String, bound: Int, signed: Bool = true) throws -> [NSNumber]? {
    guard let values = try request.array(key) else { return nil }
    guard !values.isEmpty, values.count <= (signed ? bound * 2 : bound) else {
        throw BridgeError("invalid_argument", "recurrence.\(key) must be a nonempty array of distinct selector integers.")
    }
    var seen = Set<Int>()
    return try values.map { value in
        let integer = try Request(data: [key: value]).integer(key, default: 0, range: (signed ? -bound : 1)...bound)
        guard integer != 0, seen.insert(integer).inserted else {
            throw BridgeError("invalid_argument", "recurrence.\(key) must contain distinct nonzero integers within \(signed ? "-\(bound)...-1 or " : "")1...\(bound).")
        }
        return NSNumber(value: integer)
    }
}

func parseAlarms(_ request: Request) throws -> [EKAlarm]? {
    if request.isNull("alarms") { return nil }
    guard let values = try request.array("alarms") else { return nil }
    guard values.count <= 10 else { throw BridgeError("invalid_argument", "At most 10 alarms may be set.") }
    return try values.map { value in
        guard let dictionary = value as? [String: Any] else { throw BridgeError("invalid_argument", "Each alarm must be an object.") }
        let alarm = Request(data: dictionary)
        try alarm.checkKeys(["minutes_before"])
        guard let minutes = try alarm.number("minutes_before"), abs(minutes) <= 525600 else {
            throw BridgeError("invalid_argument", "minutes_before must be a finite number within one year; negative values mean after.")
        }
        return EKAlarm(relativeOffset: -60 * minutes)
    }
}

func parseRecurrence(_ request: Request, zone: TimeZone, anchor: Date?) throws -> [EKRecurrenceRule]? {
    if request.isNull("recurrence") { return nil }
    guard let value = try request.object("recurrence") else { return nil }
    try value.checkKeys(["frequency", "interval", "count", "until", "weekdays", "weekday_ordinals", "days_of_month", "months_of_year", "weeks_of_year", "days_of_year", "set_positions"])
    let frequency: EKRecurrenceFrequency
    switch try value.string("frequency", required: true) {
    case "daily": frequency = .daily
    case "weekly": frequency = .weekly
    case "monthly": frequency = .monthly
    case "yearly": frequency = .yearly
    default: throw BridgeError("invalid_argument", "recurrence.frequency must be daily, weekly, monthly, or yearly.")
    }
    let interval = try value.integer("interval", default: 1, range: 1...10000)
    guard !(value.has("count") && value.has("until")) else {
        throw BridgeError("invalid_argument", "recurrence.count and recurrence.until are mutually exclusive.")
    }
    var end: EKRecurrenceEnd?
    if value.has("count") {
        end = EKRecurrenceEnd(occurrenceCount: try value.integer("count", default: 1, range: 1...1000000))
    } else if let until = try value.string("until") {
        let date = try Dates.timed(until, field: "recurrence.until")
        if let anchor, date < anchor { throw BridgeError("invalid_argument", "recurrence.until must not precede the first occurrence.") }
        end = EKRecurrenceEnd(end: date)
    }
    guard !(value.has("weekdays") && value.has("weekday_ordinals")) else {
        throw BridgeError("invalid_argument", "recurrence.weekdays and recurrence.weekday_ordinals are mutually exclusive.")
    }
    var weekdays: [EKRecurrenceDayOfWeek]?
    if let values = try value.array("weekdays") {
        guard frequency != .daily, !values.isEmpty, values.count <= 7 else {
            throw BridgeError("invalid_argument", "recurrence.weekdays requires weekly, monthly, or yearly frequency and 1 to 7 days.")
        }
        var seen = Set<Int>()
        weekdays = try values.map { value in
            let wrapper = Request(data: ["day": value])
            let number = try wrapper.integer("day", default: 0, range: 1...7)
            guard seen.insert(number).inserted, let weekday = EKWeekday(rawValue: number) else {
                throw BridgeError("invalid_argument", "recurrence.weekdays must contain distinct values 1=Sunday through 7=Saturday.")
            }
            return EKRecurrenceDayOfWeek(weekday)
        }
    }
    if let values = try value.array("weekday_ordinals") {
        guard frequency == .monthly || frequency == .yearly, !values.isEmpty, values.count <= 742 else {
            throw BridgeError("invalid_argument", "recurrence.weekday_ordinals requires monthly or yearly frequency and a nonempty array.")
        }
        var seen = Set<String>()
        weekdays = try values.map { raw in
            guard let dictionary = raw as? [String: Any] else {
                throw BridgeError("invalid_argument", "Each weekday_ordinals entry must be an object with day and week_number.")
            }
            let entry = Request(data: dictionary)
            try entry.checkKeys(["day", "week_number"])
            let day = try entry.integer("day", default: 0, range: 1...7)
            let bound = frequency == .monthly ? 5 : 53
            let ordinal = try entry.integer("week_number", default: 0, range: -bound...bound)
            guard ordinal != 0 else { throw BridgeError("invalid_argument", "week_number must be nonzero; use weekdays for unnumbered weekdays.") }
            guard seen.insert("\(day):\(ordinal)").inserted else { throw BridgeError("invalid_argument", "weekday_ordinals must contain distinct day/week_number pairs.") }
            return EKRecurrenceDayOfWeek(EKWeekday(rawValue: day)!, weekNumber: ordinal)
        }
    }
    let monthDays = try recurrenceNumbers(value, key: "days_of_month", bound: 31)
    let months = try recurrenceNumbers(value, key: "months_of_year", bound: 12, signed: false)
    let weeks = try recurrenceNumbers(value, key: "weeks_of_year", bound: 53)
    let yearDays = try recurrenceNumbers(value, key: "days_of_year", bound: 366)
    let positions = try recurrenceNumbers(value, key: "set_positions", bound: 366)
    if monthDays != nil && frequency != .monthly {
        throw BridgeError("invalid_argument", "recurrence.days_of_month is supported only for monthly frequency by EventKit.")
    }
    if (months != nil || weeks != nil || yearDays != nil) && frequency != .yearly {
        throw BridgeError("invalid_argument", "recurrence.months_of_year, weeks_of_year, and days_of_year require yearly frequency.")
    }
    if positions != nil && weekdays == nil && monthDays == nil && months == nil && weeks == nil && yearDays == nil {
        throw BridgeError("invalid_argument", "recurrence.set_positions requires another weekday, month, day, or week selector.")
    }
    let rule = EKRecurrenceRule(recurrenceWith: frequency, interval: interval,
                                daysOfTheWeek: weekdays, daysOfTheMonth: monthDays,
                                monthsOfTheYear: months, weeksOfTheYear: weeks, daysOfTheYear: yearDays,
                                setPositions: positions, end: end)
    // EventKit documents that it can ignore selectors in unsupported combinations.
    // Reject such normalization before saving a different pattern than was requested.
    let selectors: [(String, [NSNumber]?, [NSNumber]?)] = [
        ("days_of_month", monthDays, rule.daysOfTheMonth), ("months_of_year", months, rule.monthsOfTheYear),
        ("weeks_of_year", weeks, rule.weeksOfTheYear), ("days_of_year", yearDays, rule.daysOfTheYear),
        ("set_positions", positions, rule.setPositions)
    ]
    for (key, expected, actual) in selectors {
        if let expected, Set(expected.map(\.intValue)) != Set((actual ?? []).map(\.intValue)) {
            throw BridgeError("unsupported", "EventKit did not retain recurrence.\(key) in this selector combination. Use a simpler recurrence rule.")
        }
    }
    if let weekdays {
        let expected = Set(weekdays.map { "\($0.dayOfTheWeek.rawValue):\($0.weekNumber)" })
        let actual = Set((rule.daysOfTheWeek ?? []).map { "\($0.dayOfTheWeek.rawValue):\($0.weekNumber)" })
        if expected != actual { throw BridgeError("unsupported", "EventKit did not retain the requested weekday selector combination.") }
    }
    return [rule]
}

func applyCommon(_ request: Request, to item: EKCalendarItem, zone: TimeZone, anchor: Date?) throws {
    if request.has("title") { item.title = try request.string("title", required: true, nonempty: true) }
    if request.has("notes") { item.notes = try request.nullableString("notes") }
    if request.has("url") { item.url = try request.url("url") }
    if request.has("alarms") { item.alarms = try parseAlarms(request) }
    if request.has("recurrence") { item.recurrenceRules = try parseRecurrence(request, zone: zone, anchor: anchor) }
}

func applyEvent(_ request: Request, to event: EKEvent, creating: Bool) throws {
    let zone = try request.timeZone(default: event.timeZone ?? .current)
    let allDay = try request.bool("all_day", default: creating ? false : event.isAllDay)
    if !creating, request.has("all_day"), allDay != event.isAllDay, !(request.has("start") && request.has("end")) {
        throw BridgeError("invalid_argument", "Changing all_day requires both start and end in the new format.")
    }
    let start: Date
    let end: Date
    if let raw = try request.string("start", required: creating) {
        start = try allDay ? Dates.day(raw, zone: zone, field: "start") : Dates.timed(raw, field: "start")
    } else {
        start = event.startDate
    }
    if let raw = try request.string("end", required: creating) {
        end = try allDay ? Dates.day(raw, zone: zone, field: "end") : Dates.timed(raw, field: "end")
    } else {
        end = event.endDate
    }
    try Dates.interval(start, end)
    // Changing the timezone alone on all-day events keeps their calendar dates stable.
    if allDay, request.has("time_zone"), !request.has("start"), !request.has("end"), !creating {
        event.startDate = try Dates.day(Dates.dayString(start, zone: event.timeZone ?? .current), zone: zone, field: "start")
        event.endDate = try Dates.day(Dates.dayString(end, zone: event.timeZone ?? .current), zone: zone, field: "end")
    } else { event.startDate = start; event.endDate = end }
    event.isAllDay = allDay
    if request.has("time_zone") || creating { event.timeZone = zone }
    if let availability = try parseAvailability(request) {
        let mask: EKCalendarEventAvailabilityMask
        switch availability {
        case .busy: mask = .busy
        case .free: mask = .free
        case .tentative: mask = .tentative
        case .unavailable: mask = .unavailable
        default: throw BridgeError("invalid_argument", "Unsupported availability setting.")
        }
        guard event.calendar.supportedEventAvailabilities.contains(mask) else {
            throw BridgeError("unsupported", "This calendar provider does not support the requested availability setting.")
        }
        event.availability = availability
    }
    if request.has("location") { event.location = try request.nullableString("location") }
    try applyCommon(request, to: event, zone: zone, anchor: start)
}

func rezone(_ components: DateComponents?, to zone: TimeZone) -> DateComponents? {
    guard var components else { return nil }
    if components.hour != nil, let date = Dates.date(components) {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        components.calendar = calendar
    }
    components.timeZone = zone
    return components
}

func applyReminder(_ request: Request, to reminder: EKReminder, creating: Bool) throws {
    let zone = try request.timeZone(default: reminder.dueDateComponents?.timeZone ?? reminder.timeZone ?? .current)
    if request.has("time_zone") || creating {
        reminder.timeZone = zone
        reminder.dueDateComponents = rezone(reminder.dueDateComponents, to: zone)
        reminder.startDateComponents = rezone(reminder.startDateComponents, to: zone)
    }
    if request.has("due_date") {
        if request.isNull("due_date") {
            reminder.dueDateComponents = nil
            if try request.has("due_all_day") && request.bool("due_all_day", default: false) {
                throw BridgeError("invalid_argument", "due_all_day=true requires due_date.")
            }
        } else {
            let raw = try request.string("due_date", required: true)!
            let allDay = try request.bool("due_all_day", default: raw.count == 10)
            reminder.dueDateComponents = try Dates.components(raw, field: "due_date", zone: zone, allDay: allDay)
        }
    } else if request.has("due_all_day") {
        guard var components = reminder.dueDateComponents else {
            throw BridgeError("invalid_argument", "due_all_day requires an existing due_date or a new due_date.")
        }
        if try request.bool("due_all_day", default: false) {
            components.hour = nil; components.minute = nil; components.second = nil
        } else if components.hour == nil {
            throw BridgeError("invalid_argument", "Making an all-day reminder timed requires a new due_date with an offset.")
        }
        reminder.dueDateComponents = components
    }
    if request.has("start_date") {
        reminder.startDateComponents = request.isNull("start_date") ? nil : try Dates.components(request.string("start_date", required: true)!, field: "start_date", zone: zone)
    }
    if let start = Dates.date(reminder.startDateComponents), let due = Dates.date(reminder.dueDateComponents), start > due {
        throw BridgeError("invalid_argument", "start_date must not follow due_date.")
    }
    if request.has("priority") || creating { reminder.priority = try request.integer("priority", default: 0, range: 0...9) }
    if request.has("completed") { reminder.isCompleted = try request.bool("completed", default: false) }
    let anchor = Dates.date(reminder.dueDateComponents) ?? Dates.date(reminder.startDateComponents)
    if request.has("recurrence"), !request.isNull("recurrence"), anchor == nil {
        throw BridgeError("invalid_argument", "A recurring reminder requires due_date or start_date.")
    }
    if request.has("alarms"), !request.isNull("alarms"), !(try request.array("alarms") ?? []).isEmpty, anchor == nil {
        throw BridgeError("invalid_argument", "Relative reminder alarms require due_date or start_date.")
    }
    try applyCommon(request, to: reminder, zone: zone, anchor: anchor)
    if reminder.hasRecurrenceRules && anchor == nil {
        throw BridgeError("invalid_argument", "Clearing all dates on a recurring reminder also requires recurrence=null.")
    }
    if (reminder.alarms ?? []).contains(where: { $0.absoluteDate == nil && $0.structuredLocation == nil }) && anchor == nil {
        throw BridgeError("invalid_argument", "Clearing all dates on a reminder with relative alarms also requires alarms=null.")
    }
}
