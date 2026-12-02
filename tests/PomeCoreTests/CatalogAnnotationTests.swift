import XCTest
@testable import PomeCore

final class CatalogAnnotationTests: XCTestCase {
    func testDestructiveHintsCoverRemovalNotPureAdds() {
        let tools = publicTools()
        XCTAssertEqual(tools.count, 53)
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
            "contacts_update_contact",
            "mail_delete_message",
            "mail_move_message",
            "mail_send_message"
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
            "contacts_list_containers",
            "contacts_list_groups",
            "mail_create_draft",
            "mail_get_message",
            "mail_list_accounts",
            "mail_list_mailboxes",
            "mail_list_messages"
        ]
        XCTAssertEqual(destructive.count + nonDestructive.count, 53)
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
            XCTAssertEqual(openWorld, name.hasPrefix("maps_") || name == "mail_send_message", name)
        }
    }

    func testMailHintsFollowAccessAndContentSideEffects() {
        let tools = publicTools()
        for tool in tools {
            guard case .object(let object) = tool,
                  case .string(let name) = object["name"],
                  name.hasPrefix("mail_"),
                  case .object(let annotations) = object["annotations"],
                  case .object(let schema) = object["inputSchema"],
                  case .object(let properties) = schema["properties"] else {
                if case .object(let object) = tool, case .string(let name) = object["name"], name.hasPrefix("mail_") {
                    XCTFail("Mail tool \(name) is missing annotations or a schema")
                }
                continue
            }
            let reads = ["mail_list_accounts", "mail_list_mailboxes", "mail_list_messages"]
            let mutations = ["mail_move_message", "mail_create_draft", "mail_send_message", "mail_delete_message"]
            if name == "mail_get_message" {
                XCTAssertEqual(annotations["readOnlyHint"], .bool(false), name)
                XCTAssertEqual(annotations["idempotentHint"], .bool(false), name)
                XCTAssertEqual(annotations["openWorldHint"], .bool(false), name)
            } else if reads.contains(name) {
                XCTAssertEqual(annotations["readOnlyHint"], .bool(true), name)
                XCTAssertEqual(annotations["idempotentHint"], .bool(true), name)
                XCTAssertEqual(annotations["openWorldHint"], .bool(false), name)
            }
            if name == "mail_send_message" {
                XCTAssertEqual(annotations["openWorldHint"], .bool(true), name)
                XCTAssertEqual(annotations["destructiveHint"], .bool(true), name)
            }
            if mutations.contains(name) {
                XCTAssertNotNil(properties["dry_run"], name)
                XCTAssertNotNil(properties["request_id"], name)
            } else {
                XCTAssertNil(properties["dry_run"], name)
                XCTAssertNil(properties["request_id"], name)
            }
        }
    }
}
