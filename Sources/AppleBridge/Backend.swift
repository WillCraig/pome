import Foundation
import EventKit

let eventFields: Set<String> = ["calendar_id", "title", "start", "end", "all_day", "time_zone", "notes", "location", "url", "alarms", "recurrence", "availability"]
let reminderFields: Set<String> = ["list_id", "title", "notes", "priority", "due_date", "due_all_day", "time_zone", "start_date", "url", "alarms", "recurrence"]
let operationFields: [String: Set<String>] = [
    "bridge_status": [], "bridge_request_access": ["domain"],
    "calendar_sources": ["domain"], "calendar_list_calendars": [],
    "calendar_create_calendar": ["title", "source_id", "color_hex"],
    "calendar_update_calendar": ["calendar_id", "title", "color_hex"],
    "calendar_delete_calendar": ["calendar_id"],
    "calendar_list_events": ["start", "end", "calendar_ids", "query", "limit", "offset"],
    "calendar_get_event": ["event_id", "occurrence_start"],
    "calendar_create_event": eventFields,
    "calendar_update_event": eventFields.union(["event_id", "occurrence_start", "span"]),
    "calendar_delete_event": ["event_id", "occurrence_start", "span"],
    "calendar_availability": ["start", "end", "calendar_ids", "minimum_minutes"],
    "reminders_list_lists": [],
    "reminders_create_list": ["title", "source_id", "color_hex"],
    "reminders_update_list": ["list_id", "title", "color_hex"],
    "reminders_delete_list": ["list_id"],
    "reminders_list_reminders": ["list_id", "include_completed", "query", "due_before", "due_after", "limit", "offset"],
    "reminders_get_reminder": ["reminder_id"],
    "reminders_create_reminder": reminderFields,
    "reminders_update_reminder": reminderFields.union(["reminder_id", "completed"]),
    "reminders_complete_reminder": ["reminder_id", "completed"],
    "reminders_delete_reminder": ["reminder_id"]
]

func permissionJSON(_ entity: EKEntityType) -> [String: Any] {
    let status = EKEventStore.authorizationStatus(for: entity)
    let name: String
    switch status {
    case .notDetermined: name = "not_determined"
    case .restricted: name = "restricted"
    case .denied: name = "denied"
    case .fullAccess: name = "full_access"
    case .writeOnly: name = "write_only"
    @unknown default: name = "unknown"
    }
    return ["status": name, "full_access": status == .fullAccess]
}

func statusJSON() -> [String: Any] {
    [
        "permissions": ["calendar": permissionJSON(.event), "reminders": permissionJSON(.reminder)],
        "time_zone": TimeZone.current.identifier,
        "backend": "EventKit", "protocol_version": 1, "minimum_macos": "14.0",
        "capabilities": [
            "operations": operationFields.keys.sorted(),
            "supported": ["calendar/list CRUD", "event/reminder CRUD", "recurrence with ordinal weekdays and signed month/year selectors", "relative alarms", "search", "completion", "availability reads/writes", "account source discovery"],
            "unsupported": ["reminder tags", "reminder subtasks", "smart lists", "reminder sections", "flagged reminders", "attachments", "location alarm writes", "attendee/invitation writes", "shared calendar/list metadata writes", "iCloud sync status or forcing sync", "delegated calendar administration"],
            "notes": ["Calendar and reminder writes use the Mac's configured accounts and sync through their providers.",
                      "Dates and times are local-store data; this bridge cannot confirm cloud upload or another device's sync.",
                      "Status checks never request permission. Only bridge_request_access presents a system permission prompt.",
                      "Recurring event update/delete requires the occurrence_start returned by a fresh event read.",
                      "Invited events are readable; their mutation is blocked because writes can notify participants."]
        ]
    ]
}

func mergedIntervals(_ values: [(Date, Date)], start: Date, end: Date) -> [(Date, Date)] {
    let sorted = values.map { (max($0.0, start), min($0.1, end)) }.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
    var result: [(Date, Date)] = []
    for interval in sorted {
        if let previous = result.last, interval.0 <= previous.1 {
            result[result.count - 1] = (previous.0, max(previous.1, interval.1))
        } else { result.append(interval) }
    }
    return result
}

func freeIntervals(_ busy: [(Date, Date)], start: Date, end: Date, minimumSeconds: Double) -> [(Date, Date)] {
    var cursor = start; var free: [(Date, Date)] = []
    for interval in busy {
        if interval.0.timeIntervalSince(cursor) >= minimumSeconds { free.append((cursor, interval.0)) }
        cursor = max(cursor, interval.1)
    }
    if end.timeIntervalSince(cursor) >= minimumSeconds { free.append((cursor, end)) }
    return free
}

@MainActor
public final class Backend {
    // Lazy so bridge_status and argument self-tests cannot trigger EventKit initialization.
    private lazy var store = EKEventStore()

    public init() {}

    func requireAccess(_ entity: EKEntityType) throws {
        guard EKEventStore.authorizationStatus(for: entity) == .fullAccess else {
            let domain = entity == .event ? "calendar" : "reminders"
            throw BridgeError("access_required", "Full \(domain) access is required. Run bridge_request_access with domain=\(domain) on this Mac, then approve the macOS prompt. If denied, enable access in System Settings > Privacy & Security.")
        }
    }

    func calendar(_ id: String, entity: EKEntityType, writable: Bool = false, metadata: Bool = false) throws -> EKCalendar {
        guard let calendar = store.calendar(withIdentifier: id) else { throw BridgeError("not_found", "No calendar/list exists with this exact ID.") }
        guard store.calendars(for: entity).contains(where: { $0.calendarIdentifier == id }) else {
            throw BridgeError("invalid_argument", "The supplied ID belongs to the wrong entity type.")
        }
        if writable && !calendar.allowsContentModifications { throw BridgeError("read_only", "This calendar/list is read-only.") }
        if metadata && calendar.isImmutable { throw BridgeError("read_only", "The properties of this calendar/list cannot be edited or deleted.") }
        return calendar
    }

    func selectedCalendars(_ request: Request) throws -> [EKCalendar]? {
        guard let ids = try request.strings("calendar_ids") else { return nil }
        return try Array(Set(ids)).sorted().map { try calendar($0, entity: .event) }
    }

    func range(_ request: Request) throws -> (Date, Date) {
        let start = try Dates.timed(request.string("start", required: true)!, field: "start")
        let end = try Dates.timed(request.string("end", required: true)!, field: "end")
        try Dates.interval(start, end, bounded: true)
        return (start, end)
    }

    func events(_ request: Request) throws -> (Date, Date, [EKEvent]) {
        let (start, end) = try range(request)
        let calendars = try selectedCalendars(request)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        var results = store.events(matching: predicate)
        if let query = try request.string("query"), !query.isEmpty {
            results = results.filter { [ $0.title, $0.notes, $0.location ].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(query) } }
        }
        results.sort {
            if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
            if ($0.title ?? "") != ($1.title ?? "") { return ($0.title ?? "") < ($1.title ?? "") }
            return ($0.eventIdentifier ?? "") < ($1.eventIdentifier ?? "")
        }
        return (start, end, results)
    }

    func event(_ request: Request, mutating: Bool = false) throws -> EKEvent {
        let id = try request.string("event_id", required: true, nonempty: true)!
        guard let seed = store.event(withIdentifier: id) else {
            throw BridgeError("not_found", "No event exists with this exact ID. IDs may change after sync; search again.")
        }
        guard let rawOccurrence = try request.string("occurrence_start") else {
            if mutating && (seed.hasRecurrenceRules || seed.isDetached) {
                throw BridgeError("invalid_argument", "Updating or deleting a recurring event requires occurrence_start from a fresh calendar_list_events result.")
            }
            return seed
        }
        let occurrence = try Dates.timed(rawOccurrence, field: "occurrence_start")
        func matchesOccurrence(_ event: EKEvent) -> Bool {
            abs((event.occurrenceDate ?? event.startDate).timeIntervalSince(occurrence)) < 0.01
        }
        if matchesOccurrence(seed) { return seed }
        // EventKit's event(withIdentifier:) returns the first instance. Fetch the requested
        // occurrence and match its series identity as well as its original occurrence date.
        let predicate = store.predicateForEvents(withStart: occurrence.addingTimeInterval(-86400),
                                                end: occurrence.addingTimeInterval(86400), calendars: [seed.calendar])
        let matches = store.events(matching: predicate).filter {
            ($0.eventIdentifier == id || $0.calendarItemIdentifier == seed.calendarItemIdentifier) && matchesOccurrence($0)
        }
        guard matches.count == 1 else {
            throw BridgeError("not_found", "This exact recurring occurrence could not be resolved. Re-list the event's current date range and use its returned event_id and occurrence_start.")
        }
        return matches[0]
    }

    func writableEvent(_ event: EKEvent) throws {
        _ = try calendar(event.calendar.calendarIdentifier, entity: .event, writable: true)
        guard event.organizer == nil && (event.attendees ?? []).isEmpty else {
            throw BridgeError("unsupported", "Editing or deleting invited events can notify other people. Attendee/invitation writes are outside this bridge's supported actions.")
        }
    }

    func span(_ request: Request) throws -> EKSpan {
        switch try request.string("span") ?? "this" {
        case "this": return .thisEvent
        case "future": return .futureEvents
        default: throw BridgeError("invalid_argument", "span must be this or future.")
        }
    }

    func reminder(_ request: Request, writable: Bool = false) throws -> EKReminder {
        let id = try request.string("reminder_id", required: true, nonempty: true)!
        guard let item = store.calendarItem(withIdentifier: id) else { throw BridgeError("not_found", "No reminder exists with this exact ID. IDs may change after sync; search again.") }
        guard let result = item as? EKReminder else { throw BridgeError("invalid_argument", "The supplied ID belongs to an event rather than a reminder.") }
        _ = try calendar(result.calendar.calendarIdentifier, entity: .reminder, writable: writable)
        return result
    }

    func createCalendar(_ request: Request, entity: EKEntityType) throws -> [String: Any] {
        let title = try request.string("title", required: true, nonempty: true)!
        let color = try request.color()
        let sourceID = try request.string("source_id", required: true, nonempty: true)!
        guard let source = store.source(withIdentifier: sourceID) else { throw BridgeError("not_found", "No account source exists with this exact source_id.") }
        guard ![EKSourceType.birthdays, .subscribed].contains(source.sourceType) else {
            throw BridgeError("read_only", "This source does not accept new calendars/lists.")
        }
        let result = EKCalendar(for: entity, eventStore: store)
        result.title = title; result.source = source
        if let color { result.color = color }
        try store.saveCalendar(result, commit: true)
        return [entity == .event ? "calendar" : "list": calendarJSON(result, entity: entity)]
    }

    func updateCalendar(_ request: Request, entity: EKEntityType) throws -> [String: Any] {
        let key = entity == .event ? "calendar_id" : "list_id"
        let result = try calendar(request.string(key, required: true, nonempty: true)!, entity: entity, writable: true, metadata: true)
        guard request.has("title") || request.has("color_hex") else { throw BridgeError("invalid_argument", "Supply title or color_hex to update.") }
        if let title = try request.string("title", nonempty: true) { result.title = title }
        if let color = try request.color() { result.color = color }
        try store.saveCalendar(result, commit: true)
        return [entity == .event ? "calendar" : "list": calendarJSON(result, entity: entity)]
    }

    func deleteCalendar(_ request: Request, entity: EKEntityType) throws -> [String: Any] {
        let key = entity == .event ? "calendar_id" : "list_id"
        let result = try calendar(request.string(key, required: true, nonempty: true)!, entity: entity, writable: true, metadata: true)
        let identifier = result.calendarIdentifier
        try store.removeCalendar(result, commit: true)
        return ["deleted": true, key: identifier, "includes_all_contents": true]
    }

    func listReminders(_ request: Request) async throws -> [String: Any] {
        let list = try request.string("list_id", nonempty: true).map { try calendar($0, entity: .reminder) }
        let includeCompleted = try request.bool("include_completed", default: false)
        let query = try request.string("query")
        let after = try request.string("due_after").map { try Dates.date(Dates.components($0, field: "due_after", zone: .current))! }
        let before = try request.string("due_before").map { try Dates.date(Dates.components($0, field: "due_before", zone: .current))! }
        if let after, let before { try Dates.interval(after, before, bounded: true) }
        _ = try page([Int](), request: request)
        let predicate = store.predicateForReminders(in: list.map { [$0] })
        let fetched: [EKReminder]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { continuation.resume(returning: $0) }
        }
        guard var results = fetched else { throw BridgeError("eventkit_error", "EventKit could not fetch reminders.") }
        results = results.filter { item in
            if !includeCompleted && item.isCompleted { return false }
            if let query, !query.isEmpty, ![item.title, item.notes].compactMap({ $0 }).contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return false }
            if after != nil || before != nil {
                guard let due = Dates.date(item.dueDateComponents) else { return false }
                if let after, due < after { return false }
                if let before, due >= before { return false }
            }
            return true
        }
        results.sort {
            let left = Dates.date($0.dueDateComponents) ?? .distantFuture
            let right = Dates.date($1.dueDateComponents) ?? .distantFuture
            if left != right { return left < right }
            if ($0.title ?? "") != ($1.title ?? "") { return ($0.title ?? "") < ($1.title ?? "") }
            return $0.calendarItemIdentifier < $1.calendarItemIdentifier
        }
        let (values, paging) = try page(results, request: request)
        var result = paging
        result["reminders"] = values.map(reminderJSON)
        result["due_filter_semantics"] = "due_after inclusive; due_before exclusive; undated items excluded when a due filter is supplied"
        return result
    }

    public func execute(_ request: Request) async throws -> [String: Any] {
        let operation = try request.string("operation", required: true, nonempty: true)!
        guard let fields = operationFields[operation] else { throw BridgeError("unsupported", "Unknown operation: \(operation).") }
        try request.checkKeys(fields.union(["operation"]))
        if operation == "bridge_status" { return statusJSON() }
        if operation == "bridge_request_access" {
            let domain = try request.string("domain", required: true)!
            guard ["calendar", "reminders", "all"].contains(domain) else { throw BridgeError("invalid_argument", "domain must be calendar, reminders, or all.") }
            if domain == "calendar" || domain == "all" { _ = try await store.requestFullAccessToEvents() }
            if domain == "reminders" || domain == "all" { _ = try await store.requestFullAccessToReminders() }
            store.reset()
            return statusJSON()
        }
        if operation == "calendar_sources" {
            let domain = try request.string("domain") ?? "calendar"
            guard ["calendar", "reminders", "all"].contains(domain) else { throw BridgeError("invalid_argument", "domain must be calendar, reminders, or all.") }
            if domain != "reminders" { try requireAccess(.event) }
            if domain != "calendar" { try requireAccess(.reminder) }
            let eventCalendars = EKEventStore.authorizationStatus(for: .event) == .fullAccess ? store.calendars(for: .event) : []
            let reminderLists = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess ? store.calendars(for: .reminder) : []
            return ["sources": store.sources.sorted { $0.title < $1.title }.map { source in
                ["source_id": source.sourceIdentifier, "title": source.title, "type": sourceType(source),
                 "calendar_count": eventCalendars.filter { $0.source.sourceIdentifier == source.sourceIdentifier }.count,
                 "reminder_list_count": reminderLists.filter { $0.source.sourceIdentifier == source.sourceIdentifier }.count,
                 "calendar_count_available": EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                 "reminder_list_count_available": EKEventStore.authorizationStatus(for: .reminder) == .fullAccess] as [String: Any]
            }]
        }
        let entity: EKEntityType = operation.hasPrefix("reminders_") ? .reminder : .event
        try requireAccess(entity)
        switch operation {
        case "calendar_list_calendars", "reminders_list_lists":
            let values = store.calendars(for: entity).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map { calendarJSON($0, entity: entity) }
            return [entity == .event ? "calendars" : "lists": values,
                    "default_id": jsonValue(entity == .event ? store.defaultCalendarForNewEvents?.calendarIdentifier : store.defaultCalendarForNewReminders()?.calendarIdentifier)]
        case "calendar_create_calendar", "reminders_create_list": return try createCalendar(request, entity: entity)
        case "calendar_update_calendar", "reminders_update_list": return try updateCalendar(request, entity: entity)
        case "calendar_delete_calendar", "reminders_delete_list": return try deleteCalendar(request, entity: entity)
        case "calendar_list_events":
            _ = try page([Int](), request: request)
            let (_, _, values) = try events(request)
            let (results, paging) = try page(values, request: request)
            var result = paging; result["events"] = results.map(eventJSON); return result
        case "calendar_get_event": return ["event": eventJSON(try event(request))]
        case "calendar_create_event":
            let calendar = try calendar(request.string("calendar_id", required: true, nonempty: true)!, entity: .event, writable: true)
            _ = try request.string("title", required: true, nonempty: true)
            let item = EKEvent(eventStore: store); item.calendar = calendar
            try applyEvent(request, to: item, creating: true)
            try store.save(item, span: .thisEvent, commit: true)
            return ["event": eventJSON(item)]
        case "calendar_update_event":
            let item = try event(request, mutating: true)
            try writableEvent(item)
            let span = try span(request)
            guard !Set(request.data.keys).intersection(eventFields).isEmpty else { throw BridgeError("invalid_argument", "Supply at least one event field to update.") }
            if let id = try request.string("calendar_id", nonempty: true) { item.calendar = try calendar(id, entity: .event, writable: true) }
            try applyEvent(request, to: item, creating: false)
            try store.save(item, span: span, commit: true)
            return ["event": eventJSON(item), "span": span == .thisEvent ? "this" : "future"]
        case "calendar_delete_event":
            let item = try event(request, mutating: true); try writableEvent(item)
            let span = try span(request)
            let id = item.eventIdentifier ?? ""; let occurrence = Dates.iso(item.occurrenceDate ?? item.startDate)
            try store.remove(item, span: span, commit: true)
            return ["deleted": true, "event_id": id, "occurrence_start": occurrence, "span": span == .thisEvent ? "this" : "future"]
        case "calendar_availability":
            guard let minimum = try request.number("minimum_minutes", default: 30), minimum > 0, minimum <= 366 * 1440 else {
                throw BridgeError("invalid_argument", "minimum_minutes must be positive and no greater than 527040.")
            }
            let (start, end, values) = try events(request)
            let blocking = values.filter {
                $0.status != .canceled && $0.availability != .free && !($0.attendees ?? []).contains(where: { $0.isCurrentUser && $0.participantStatus == .declined })
            }
            let busy = mergedIntervals(blocking.map { ($0.startDate, $0.endDate) }, start: start, end: end)
            let free = freeIntervals(busy, start: start, end: end, minimumSeconds: minimum * 60)
            func json(_ values: [(Date, Date)]) -> [[String: Any]] {
                values.map { ["start": Dates.iso($0.0), "end": Dates.iso($0.1), "minutes": $0.1.timeIntervalSince($0.0) / 60] }
            }
            return ["start": Dates.iso(start), "end": Dates.iso(end), "busy": json(busy), "free": json(free),
                    "minimum_minutes": minimum, "blocking_event_count": blocking.count,
                    "semantics": "All-day and unknown/tentative availability block time. Free, canceled, and current-user declined events do not block time. Gaps cover the entire supplied range."]
        case "reminders_list_reminders": return try await listReminders(request)
        case "reminders_get_reminder": return ["reminder": reminderJSON(try reminder(request))]
        case "reminders_create_reminder":
            let list = try calendar(request.string("list_id", required: true, nonempty: true)!, entity: .reminder, writable: true)
            _ = try request.string("title", required: true, nonempty: true)
            let item = EKReminder(eventStore: store); item.calendar = list
            try applyReminder(request, to: item, creating: true)
            try store.save(item, commit: true)
            return ["reminder": reminderJSON(item)]
        case "reminders_update_reminder":
            let item = try reminder(request, writable: true)
            guard !Set(request.data.keys).intersection(reminderFields.union(["completed"])).isEmpty else { throw BridgeError("invalid_argument", "Supply at least one reminder field to update.") }
            if let id = try request.string("list_id", nonempty: true) { item.calendar = try calendar(id, entity: .reminder, writable: true) }
            try applyReminder(request, to: item, creating: false)
            try store.save(item, commit: true)
            return ["reminder": reminderJSON(item)]
        case "reminders_complete_reminder":
            let item = try reminder(request, writable: true)
            item.isCompleted = try request.bool("completed", default: true)
            try store.save(item, commit: true)
            return ["reminder": reminderJSON(item)]
        case "reminders_delete_reminder":
            let item = try reminder(request, writable: true); let id = item.calendarItemIdentifier
            try store.remove(item, commit: true)
            return ["deleted": true, "reminder_id": id]
        default: throw BridgeError("unsupported", "Operation is not implemented.")
        }
    }
}
