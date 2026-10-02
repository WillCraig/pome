import Foundation
import EventKit
import AppKit

func jsonValue(_ value: Any?) -> Any { value ?? NSNull() }

func sourceType(_ source: EKSource) -> String {
    switch source.sourceType {
    case .local: return "local"
    case .exchange: return "exchange"
    case .calDAV: return "caldav"
    case .mobileMe: return "mobileme"
    case .subscribed: return "subscribed"
    case .birthdays: return "birthdays"
    @unknown default: return "unknown"
    }
}

func calendarType(_ calendar: EKCalendar) -> String {
    switch calendar.type {
    case .local: return "local"
    case .calDAV: return "caldav"
    case .exchange: return "exchange"
    case .subscription: return "subscription"
    case .birthday: return "birthday"
    @unknown default: return "unknown"
    }
}

func calendarJSON(_ calendar: EKCalendar, entity: EKEntityType) -> [String: Any] {
    var result: [String: Any] = [
        entity == .event ? "calendar_id" : "list_id": calendar.calendarIdentifier,
        "title": calendar.title,
        "source_id": calendar.source.sourceIdentifier,
        "source_title": calendar.source.title,
        "source_type": sourceType(calendar.source),
        "type": calendarType(calendar),
        "writable": calendar.allowsContentModifications,
        "editable_metadata": !calendar.isImmutable,
        "subscribed": calendar.isSubscribed,
        "supported_event_availabilities": [EKEventAvailability.busy, .free, .tentative, .unavailable].filter { value in
            switch value {
            case .busy: return calendar.supportedEventAvailabilities.contains(.busy)
            case .free: return calendar.supportedEventAvailabilities.contains(.free)
            case .tentative: return calendar.supportedEventAvailabilities.contains(.tentative)
            case .unavailable: return calendar.supportedEventAvailabilities.contains(.unavailable)
            default: return false
            }
        }.map(availabilityName)
    ]
    if let color = calendar.color?.usingColorSpace(.sRGB) {
        result["color_hex"] = String(format: "#%02X%02X%02X",
                                     Int((color.redComponent * 255).rounded()),
                                     Int((color.greenComponent * 255).rounded()),
                                     Int((color.blueComponent * 255).rounded()))
    } else { result["color_hex"] = NSNull() }
    return result
}

func alarmsJSON(_ alarms: [EKAlarm]?) -> [[String: Any]] {
    (alarms ?? []).map { alarm in
        var value: [String: Any] = [
            "type": alarm.absoluteDate != nil ? "absolute" : "relative",
            "minutes_before": alarm.absoluteDate == nil ? -alarm.relativeOffset / 60 : NSNull(),
            "absolute_date": jsonValue(alarm.absoluteDate.map(Dates.iso)),
            "has_location": alarm.structuredLocation != nil
        ]
        if let location = alarm.structuredLocation {
            value["location"] = location.title ?? ""
            value["proximity"] = alarm.proximity.rawValue
        }
        return value
    }
}

func recurrenceJSON(_ rules: [EKRecurrenceRule]?) -> [[String: Any]] {
    (rules ?? []).map { rule in
        let frequency: String
        switch rule.frequency {
        case .daily: frequency = "daily"
        case .weekly: frequency = "weekly"
        case .monthly: frequency = "monthly"
        case .yearly: frequency = "yearly"
        @unknown default: frequency = "unknown"
        }
        var value: [String: Any] = ["frequency": frequency, "interval": rule.interval]
        value["weekdays"] = (rule.daysOfTheWeek ?? []).filter { $0.weekNumber == 0 }.map { $0.dayOfTheWeek.rawValue }
        value["weekday_ordinals"] = (rule.daysOfTheWeek ?? []).filter { $0.weekNumber != 0 }.map { ["day": $0.dayOfTheWeek.rawValue, "week_number": $0.weekNumber] }
        value["days_of_month"] = (rule.daysOfTheMonth ?? []).map(\.intValue)
        value["months_of_year"] = (rule.monthsOfTheYear ?? []).map(\.intValue)
        value["weeks_of_year"] = (rule.weeksOfTheYear ?? []).map(\.intValue)
        value["days_of_year"] = (rule.daysOfTheYear ?? []).map(\.intValue)
        value["set_positions"] = (rule.setPositions ?? []).map(\.intValue)
        value["first_day_of_week"] = rule.firstDayOfTheWeek
        value["count"] = rule.recurrenceEnd?.occurrenceCount ?? 0
        value["until"] = jsonValue(rule.recurrenceEnd?.endDate.map(Dates.iso))
        return value
    }
}

func availabilityName(_ value: EKEventAvailability) -> String {
    switch value {
    case .busy: return "busy"
    case .free: return "free"
    case .tentative: return "tentative"
    case .unavailable: return "unavailable"
    case .notSupported: return "not_supported"
    @unknown default: return "unknown"
    }
}

func participantJSON(_ participant: EKParticipant) -> [String: Any] {
    ["name": jsonValue(participant.name), "url": participant.url.absoluteString,
     "is_current_user": participant.isCurrentUser,
     "status": participant.participantStatus.rawValue,
     "role": participant.participantRole.rawValue,
     "type": participant.participantType.rawValue]
}

func eventJSON(_ event: EKEvent) -> [String: Any] {
    let zone = event.timeZone ?? .current
    return [
        "event_id": event.eventIdentifier ?? "",
        "calendar_item_id": event.calendarItemIdentifier,
        "external_id": jsonValue(event.calendarItemExternalIdentifier),
        "calendar_id": event.calendar.calendarIdentifier,
        "calendar_title": event.calendar.title,
        "title": event.title ?? "",
        "start": event.isAllDay ? Dates.dayString(event.startDate, zone: zone) : Dates.iso(event.startDate),
        "end": event.isAllDay ? Dates.dayString(event.endDate, zone: zone) : Dates.iso(event.endDate),
        "all_day": event.isAllDay,
        "time_zone": jsonValue(event.timeZone?.identifier),
        "notes": jsonValue(event.notes), "location": jsonValue(event.location),
        "url": jsonValue(event.url?.absoluteString),
        "alarms": alarmsJSON(event.alarms), "recurrence": recurrenceJSON(event.recurrenceRules),
        "recurring": event.hasRecurrenceRules, "detached": event.isDetached,
        "occurrence_start": Dates.iso(event.occurrenceDate ?? event.startDate),
        "status": event.status.rawValue, "availability": availabilityName(event.availability),
        "writable": event.calendar.allowsContentModifications,
        "organizer": jsonValue(event.organizer.map(participantJSON)),
        "attendees": (event.attendees ?? []).map(participantJSON),
        "created_at": jsonValue(event.creationDate.map(Dates.iso)),
        "modified_at": jsonValue(event.lastModifiedDate.map(Dates.iso))
    ]
}

func reminderJSON(_ reminder: EKReminder) -> [String: Any] {
    [
        "reminder_id": reminder.calendarItemIdentifier,
        "external_id": jsonValue(reminder.calendarItemExternalIdentifier),
        "list_id": reminder.calendar.calendarIdentifier,
        "list_title": reminder.calendar.title,
        "title": reminder.title ?? "", "notes": jsonValue(reminder.notes),
        "priority": reminder.priority, "completed": reminder.isCompleted,
        "completion_date": jsonValue(reminder.completionDate.map(Dates.iso)),
        "due_date": Dates.rendered(reminder.dueDateComponents),
        "due_all_day": reminder.dueDateComponents.map { $0.hour == nil } ?? false,
        "start_date": Dates.rendered(reminder.startDateComponents),
        "time_zone": jsonValue(reminder.dueDateComponents?.timeZone?.identifier ?? reminder.timeZone?.identifier),
        "url": jsonValue(reminder.url?.absoluteString),
        "alarms": alarmsJSON(reminder.alarms),
        "recurrence": recurrenceJSON(reminder.recurrenceRules),
        "writable": reminder.calendar.allowsContentModifications,
        "created_at": jsonValue(reminder.creationDate.map(Dates.iso)),
        "modified_at": jsonValue(reminder.lastModifiedDate.map(Dates.iso))
    ]
}
