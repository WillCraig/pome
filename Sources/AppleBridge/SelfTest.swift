import Foundation

public func runSelfTests() throws -> [String: Any] {
    var passed: [String] = []
    func check(_ name: String, _ condition: @autoclosure () throws -> Bool) throws {
        guard try condition() else { throw BridgeError("self_test_failed", name) }
        passed.append(name)
    }
    func rejects(_ name: String, _ action: () throws -> Void) throws {
        do { try action() }
        catch let error as BridgeError where error.code == "invalid_argument" { passed.append(name); return }
        throw BridgeError("self_test_failed", "Expected invalid_argument: \(name)")
    }
    let ny = TimeZone(identifier: "America/New_York")!
    let utc = TimeZone(secondsFromGMT: 0)!
    try check("leap day is accepted", Dates.dayString(try Dates.day("2024-02-29", zone: utc, field: "date"), zone: utc) == "2024-02-29")
    try rejects("invalid leap day is rejected") { _ = try Dates.day("2025-02-29", zone: ny, field: "date") }
    try rejects("timestamp requires offset") { _ = try Dates.timed("2026-10-01T09:00:00", field: "date") }
    try rejects("invalid timed calendar date") { _ = try Dates.timed("2026-02-30T09:00:00Z", field: "date") }
    try rejects("invalid clock time") { _ = try Dates.timed("2026-10-01T25:00:00Z", field: "date") }
    try rejects("invalid UTC offset") { _ = try Dates.timed("2026-10-01T09:00:00+25:00", field: "date") }
    try check("offset and UTC refer to same instant", try Dates.timed("2026-10-01T09:00:00-04:00", field: "date") == Dates.timed("2026-10-01T13:00:00Z", field: "date"))
    let springStart = try Dates.day("2026-03-08", zone: ny, field: "start")
    let springEnd = try Dates.day("2026-03-09", zone: ny, field: "end")
    try check("all-day spring DST uses 23 hours", springEnd.timeIntervalSince(springStart) == 23 * 3600)
    let fallStart = try Dates.day("2026-11-01", zone: ny, field: "start")
    let fallEnd = try Dates.day("2026-11-02", zone: ny, field: "end")
    try check("all-day fall DST uses 25 hours", fallEnd.timeIntervalSince(fallStart) == 25 * 3600)
    let allDay = try Dates.components("2026-10-01", field: "due", zone: ny)
    try check("date-only reminder omits clock components", allDay.hour == nil && allDay.calendar?.identifier == .gregorian)
    try check("date-only reminder preserves calendar date", Dates.rendered(allDay) as? String == "2026-10-01")
    let timed = try Dates.components("2026-10-01T13:00:00Z", field: "due", zone: ny)
    try check("timed reminder honors selected zone", timed.hour == 9 && timed.timeZone == ny)
    try rejects("all-day reminder rejects timed due input") { _ = try Dates.components("2026-10-01T13:00:00Z", field: "due", zone: ny, allDay: true) }
    try rejects("timed reminder rejects date-only due input") { _ = try Dates.components("2026-10-01", field: "due", zone: ny, allDay: false) }
    try rejects("zero-length event rejected") { try Dates.interval(springStart, springStart) }
    try rejects("reversed event rejected") { try Dates.interval(springEnd, springStart) }
    try rejects("oversized query range rejected") { try Dates.interval(springStart, springStart.addingTimeInterval(367 * 86400), bounded: true) }
    try rejects("numeric boolean rejected") { _ = try Request(data: ["all_day": 1]).bool("all_day", default: false) }
    try rejects("boolean numeric value rejected") { _ = try Request(data: ["priority": true]).integer("priority", default: 0, range: 0...9) }
    try rejects("fractional integer rejected") { _ = try Request(data: ["priority": 1.5]).integer("priority", default: 0, range: 0...9) }
    try rejects("invalid timezone rejected") { _ = try Request(data: ["time_zone": "EST-invalid"]).timeZone() }
    try rejects("empty calendar selector rejected") { _ = try Request(data: ["calendar_ids": []]).strings("calendar_ids") }
    try rejects("unknown top-level argument rejected") { try Request(data: ["operation": "bridge_status", "tags": []]).checkKeys(["operation"]) }
    try rejects("overflowing integer rejected") { _ = try Request(data: ["offset": Double(Int.max)]).integer("offset", default: 0, range: 0...Int.max) }
    try rejects("malformed color rejected") { _ = try Request(data: ["color_hex": "#ABC"]).color() }
    try rejects("URL without scheme rejected") { _ = try Request(data: ["url": "example.com"]).url("url") }
    try rejects("nonpositive recurrence interval rejected") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "weekly", "interval": 0]]), zone: ny, anchor: nil) }
    try rejects("conflicting recurrence end rejected") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "weekly", "count": 5, "until": "2027-01-01T00:00:00Z"]]), zone: ny, anchor: nil) }
    try rejects("duplicate recurrence weekdays rejected") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "weekly", "weekdays": [2, 2]]]), zone: ny, anchor: nil) }
    try rejects("daily weekday filter rejected") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "daily", "weekdays": [2]]]), zone: ny, anchor: nil) }
    let weekly = try parseRecurrence(Request(data: ["recurrence": ["frequency": "weekly", "weekdays": [2, 4], "count": 10]]), zone: ny, anchor: nil)!
    try check("weekly recurrence preserves weekday and count", weekly[0].daysOfTheWeek?.map { $0.dayOfTheWeek.rawValue } == [2, 4] && weekly[0].recurrenceEnd?.occurrenceCount == 10)
    let lastFriday = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "weekday_ordinals": [["day": 6, "week_number": -1]]]]), zone: ny, anchor: nil)!
    try check("monthly last Friday ordinal is retained", lastFriday[0].daysOfTheWeek?.first?.dayOfTheWeek.rawValue == 6 && lastFriday[0].daysOfTheWeek?.first?.weekNumber == -1)
    let monthly = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "days_of_month": [1, 15, -1]]]), zone: ny, anchor: nil)!
    try check("monthly signed day selectors are retained", Set((monthly[0].daysOfTheMonth ?? []).map(\.intValue)) == Set([1, 15, -1]))
    let lastWeekday = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "weekdays": [2, 3, 4, 5, 6], "set_positions": [-1]]]), zone: ny, anchor: nil)!
    try check("last weekday set-position selector is retained", lastWeekday[0].setPositions?.map(\.intValue) == [-1] && lastWeekday[0].daysOfTheWeek?.count == 5)
    let yearly = try parseRecurrence(Request(data: ["recurrence": ["frequency": "yearly", "months_of_year": [3, 9], "weekday_ordinals": [["day": 6, "week_number": -1]]]]), zone: ny, anchor: nil)!
    try check("yearly month and ordinal selectors are retained", yearly[0].monthsOfTheYear?.map(\.intValue) == [3, 9] && yearly[0].daysOfTheWeek?.first?.weekNumber == -1)
    let yearWeeks = try parseRecurrence(Request(data: ["recurrence": ["frequency": "yearly", "weeks_of_year": [1, -1], "weekdays": [2]]]), zone: ny, anchor: nil)!
    try check("yearly signed week selectors are retained", yearWeeks[0].weeksOfTheYear?.map(\.intValue) == [1, -1])
    let yearDays = try parseRecurrence(Request(data: ["recurrence": ["frequency": "yearly", "days_of_year": [1, -1]]]), zone: ny, anchor: nil)!
    try check("yearly signed day selectors are retained", yearDays[0].daysOfTheYear?.map(\.intValue) == [1, -1])
    let lastFridayJSON = recurrenceJSON(lastFriday)[0]
    try check("ordinal recurrence serializes readable fields", lastFridayJSON["weekday_ordinals"] as? [[String: Int]] == [["day": 6, "week_number": -1]] && lastFridayJSON["weekdays"] as? [Int] == [])
    try rejects("weekly ordinal rejected before native constructor") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "weekly", "weekday_ordinals": [["day": 6, "week_number": -1]]]]), zone: ny, anchor: nil) }
    try rejects("monthly out-of-range ordinal rejected before native constructor") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "weekday_ordinals": [["day": 6, "week_number": 6]]]]), zone: ny, anchor: nil) }
    try rejects("zero ordinal rejected") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "weekday_ordinals": [["day": 6, "week_number": 0]]]]), zone: ny, anchor: nil) }
    try rejects("plain and ordinal weekday selectors cannot conflict") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "weekdays": [6], "weekday_ordinals": [["day": 6, "week_number": -1]]]]), zone: ny, anchor: nil) }
    try rejects("monthly selector rejected for yearly EventKit rules") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "yearly", "days_of_month": [1]]]), zone: ny, anchor: nil) }
    try rejects("yearly selector rejected for monthly EventKit rules") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "months_of_year": [1]]]), zone: ny, anchor: nil) }
    try rejects("zero signed selector rejected") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "days_of_month": [0]]]), zone: ny, anchor: nil) }
    try rejects("duplicate signed selector rejected") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "yearly", "days_of_year": [-1, -1]]]), zone: ny, anchor: nil) }
    try rejects("set positions require a candidate selector") { _ = try parseRecurrence(Request(data: ["recurrence": ["frequency": "monthly", "set_positions": [-1]]]), zone: ny, anchor: nil) }
    try check("availability strings preserve native enum", try parseAvailability(Request(data: ["availability": "free"])) == .free && parseAvailability(Request(data: ["availability": "busy"])) == .busy && parseAvailability(Request(data: ["availability": "tentative"])) == .tentative && parseAvailability(Request(data: ["availability": "unavailable"])) == .unavailable)
    try rejects("unknown availability rejected") { _ = try parseAvailability(Request(data: ["availability": "sometimes"])) }
    try check("negative minutes means alarm after", try parseAlarms(Request(data: ["alarms": [["minutes_before": -5]]]))?[0].relativeOffset == 300)
    try rejects("alarm missing offset rejected") { _ = try parseAlarms(Request(data: ["alarms": [[:]]])) }
    let origin = Date(timeIntervalSince1970: 0)
    let busy = mergedIntervals([(origin.addingTimeInterval(-30), origin.addingTimeInterval(10)),
                                (origin.addingTimeInterval(5), origin.addingTimeInterval(20)),
                                (origin.addingTimeInterval(20), origin.addingTimeInterval(30)),
                                (origin.addingTimeInterval(50), origin.addingTimeInterval(110))],
                               start: origin, end: origin.addingTimeInterval(100))
    try check("availability clips and merges overlaps and adjacency", busy.count == 2 && busy[0].0 == origin && busy[0].1 == origin.addingTimeInterval(30) && busy[1].1 == origin.addingTimeInterval(100))
    let gaps = freeIntervals(busy, start: origin, end: origin.addingTimeInterval(100), minimumSeconds: 10)
    try check("availability free gap is exact", gaps.count == 1 && gaps[0].0 == origin.addingTimeInterval(30) && gaps[0].1 == origin.addingTimeInterval(50))
    try check("availability minimum duration filters gaps", freeIntervals(busy, start: origin, end: origin.addingTimeInterval(100), minimumSeconds: 21).isEmpty)
    let (values, metadata) = try page([0, 1, 2, 3], request: Request(data: ["limit": 2, "offset": 1]))
    try check("paging returns stable slice and has_more", values == [1, 2] && metadata["has_more"] as? Bool == true && metadata["total_count"] as? Int == 4)
    try check("paging past end is empty", try page([1, 2], request: Request(data: ["offset": 100])).0.isEmpty)
    return ["self_test": "passed", "checks": passed, "check_count": passed.count, "permissions_requested": false, "personal_data_accessed": false]
}
