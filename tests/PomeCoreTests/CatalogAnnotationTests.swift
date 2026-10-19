import XCTest
@testable import PomeCore

final class CatalogAnnotationTests: XCTestCase {
    func testDestructiveHintsCoverRemovalNotPureAdds() {
        let tools = publicTools()
        XCTAssertEqual(tools.count, 44)
        var hints: [String: Bool] = [:]
        for tool in tools {
            guard case .object(let object) = tool,
                  case .string(let name) = object["name"],
                  case .object(let annotations) = object["annotations"],
                  case .bool(let destructive) = annotations["destructiveHint"] else {
                XCTFail("Tool is missing a destructiveHint annotation")
                continue
            }
            hints[name] = destructive
        }

        let destructive = [
            "calendar_delete_calendar",
            "calendar_delete_event",
            "calendar_update_calendar",
            "calendar_update_event",
            "notes_delete_folder",
            "notes_delete_note",
            "notes_move_note",
            "notes_update_folder",
            "notes_update_note",
            "reminders_complete_reminder",
            "reminders_delete_list",
            "reminders_delete_reminder",
            "reminders_update_list",
            "reminders_update_reminder",
            "contacts_delete_contact",
            "contacts_update_contact"
        ]
        let nonDestructive = [
            "calendar_availability",
            "maps_directions",
            "maps_search_places",
            "calendar_create_calendar",
            "calendar_create_event",
            "calendar_get_event",
            "calendar_list_calendars",
            "calendar_list_events",
            "calendar_sources",
            "pome_health",
            "pome_request_access",
            "notes_append_note",
            "notes_create_folder",
            "notes_create_note",
            "notes_export_note",
            "notes_get_note",
            "notes_list_accounts",
            "notes_list_folders",
            "notes_list_notes",
            "reminders_create_list",
            "reminders_create_reminder",
            "reminders_get_reminder",
            "reminders_list_lists",
            "reminders_list_reminders",
            "contacts_create_contact",
            "contacts_get_contact",
            "contacts_list_contacts",
            "contacts_list_groups"
        ]
        XCTAssertEqual(destructive.count + nonDestructive.count, 44)
        XCTAssertEqual(Set(destructive + nonDestructive), Set(hints.keys))
        for name in destructive {
            XCTAssertEqual(hints[name], true, name)
        }
        for name in nonDestructive {
            XCTAssertEqual(hints[name], false, name)
        }
        for tool in tools {
            guard case .object(let object) = tool,
                  case .string(let name) = object["name"],
                  case .object(let annotations) = object["annotations"],
                  case .bool(let openWorld) = annotations["openWorldHint"] else {
                XCTFail("Tool is missing an openWorldHint annotation")
                continue
            }
            XCTAssertEqual(openWorld, name.hasPrefix("maps_"), name)
        }
    }
}
