import XCTest
@testable import ContactsBridge
import PomeCore

final class ContactsTests: XCTestCase {
    func testListReturnsFixtureContactsWithinTheCap() {
        let first = ContactRecord(identifier: "contact-1", givenName: "Ada", familyName: "Example", emails: [LabeledValueRecord(label: "home", value: "ada@example.invalid")])
        let second = ContactRecord(identifier: "contact-2", givenName: "Ben", familyName: "Example")
        let store = FixtureContactsStore(contacts: [first, second])
        let value = contactsResult(
            operation: "contacts_list_contacts",
            arguments: ["query": .string("Example"), "limit": .int(1)],
            store: store
        )
        XCTAssertEqual(value["ok"], .bool(true))
        XCTAssertEqual(value["limit"], .int(1))
        XCTAssertEqual(value["offset"], .int(0))
        XCTAssertEqual(value["contacts"]?.array?.count, 1)
        XCTAssertEqual(value["contacts"]?.array?.first?["contact_id"], .string("contact-1"))
        XCTAssertEqual(value["contacts"]?.array?.first?["given_name"], .string("Ada"))
        XCTAssertEqual(value["contacts"]?.array?.first?["family_name"], .string("Example"))
        XCTAssertEqual(value["contacts"]?.array?.first?["emails"]?.array?.first?["value"], .string("ada@example.invalid"))
        XCTAssertEqual(value["contacts"]?.array?.first?["organization"], .null)
        XCTAssertEqual(value["has_more"], .bool(true))
        XCTAssertEqual(store.lists.count, 1)
        XCTAssertEqual(store.lists.first?.query, "Example")
    }

    func testListCapsResultsEvenWhenStoreReturnsMore() {
        let contacts = (1...5).map { ContactRecord(identifier: "contact-\($0)", givenName: "Synthetic\($0)") }
        let store = FixtureContactsStore(contacts: contacts, pageHasMore: false, ignoresLimit: true)
        let value = contactsResult(operation: "contacts_list_contacts", arguments: ["limit": .int(2)], store: store)
        XCTAssertEqual(value["contacts"]?.array?.count, 2)
        XCTAssertEqual(value["has_more"], .bool(true))
        let rejected = contactsResult(operation: "contacts_list_contacts", arguments: ["limit": .int(101)], store: store)
        XCTAssertEqual(rejected["error"]?["code"], .string("invalid_argument"))
        XCTAssertEqual(store.lists.count, 1)
    }

    func testGetAndListGroupsUseSyntheticIdentifiers() {
        let store = FixtureContactsStore(
            contacts: [ContactRecord(identifier: "contact-9", givenName: "Cyd", organization: "Example Org", contactType: "organization")],
            groups: [ContactGroupRecord(identifier: "group-1", name: "Synthetic Group")]
        )
        let found = contactsResult(operation: "contacts_get_contact", arguments: ["contact_id": .string("contact-9")], store: store)
        XCTAssertEqual(found["contact"]?["contact_id"], .string("contact-9"))
        XCTAssertEqual(found["contact"]?["contact_type"], .string("organization"))
        let missing = contactsResult(operation: "contacts_get_contact", arguments: ["contact_id": .string("missing")], store: store)
        XCTAssertEqual(missing["error"]?["code"], .string("not_found"))
        let groups = contactsResult(operation: "contacts_list_groups", arguments: [:], store: store)
        XCTAssertEqual(groups["groups"], .array([.object(["group_id": .string("group-1"), "name": .string("Synthetic Group")])]))
    }

    func testCreateParsesLabeledValuesAndBirthday() {
        let store = FixtureContactsStore()
        let value = contactsResult(operation: "contacts_create_contact", arguments: [
            "given_name": .string("Dana"), "family_name": .string("Fixture"),
            "birthday": .string("--02-29"),
            "emails": .array([.object(["label": .string("work"), "value": .string("dana@example.invalid")])]),
            "phone_numbers": .array([.object(["label": .string("mobile"), "value": .string("+1-555-0100")])]),
            "postal_addresses": .array([.object(["label": .string("home"), "city": .string("Exampletown"), "postal_code": .string("00000")])])
        ], store: store)
        XCTAssertEqual(value["ok"], .bool(true))
        XCTAssertEqual(value["contact"]?["contact_id"], .string("created-1"))
        XCTAssertEqual(value["contact"]?["birthday"], .string("--02-29"))
        XCTAssertEqual(store.created.first?.emails.first?.label, "work")
        XCTAssertEqual(store.created.first?.phoneNumbers.first?.value, "+1-555-0100")
        XCTAssertEqual(store.created.first?.postalAddresses.first?.city, "Exampletown")

        let invalidBirthday = contactsResult(operation: "contacts_create_contact", arguments: [
            "given_name": .string("Dana"), "birthday": .string("2025-02-30")
        ], store: store)
        XCTAssertEqual(invalidBirthday["error"]?["code"], .string("invalid_argument"))
        let unnamed = contactsResult(operation: "contacts_create_contact", arguments: [
            "job_title": .string("Fixture")
        ], store: store)
        XCTAssertEqual(unnamed["error"]?["code"], .string("invalid_argument"))
        XCTAssertEqual(store.created.count, 1)
        let company = contactsResult(operation: "contacts_create_contact", arguments: [
            "organization": .string("Example Org")
        ], store: store)
        XCTAssertEqual(company["contact"]?["contact_type"], .string("organization"))
        XCTAssertEqual(company["contact"]?["given_name"], .null)
        let named = contactsResult(operation: "contacts_create_contact", arguments: [
            "given_name": .string("Dana"), "organization": .string("Example Org")
        ], store: store)
        XCTAssertEqual(named["contact"]?["contact_type"], .string("person"))
    }

    func testBirthdayStringFormatsYearWithoutAnObjectSpecifier() {
        var components = DateComponents()
        components.year = 2024
        components.month = 2
        components.day = 29
        XCTAssertEqual(birthdayString(components), "2024-02-29")
        components.year = nil
        XCTAssertEqual(birthdayString(components), "--02-29")
        XCTAssertNil(parseBirthday("2025-02-30"))
        XCTAssertEqual(parseBirthday("--02-29")?.month, 2)
        XCTAssertNil(parseBirthday("--02-29")?.year)
    }

    func testUpdatePatchesOnlySuppliedFieldsAndNullClears() {
        let existing = ContactRecord(
            identifier: "contact-3", givenName: "Eli", familyName: "Fixture", nickname: "E",
            jobTitle: "Old title", emails: [LabeledValueRecord(label: "home", value: "eli@example.invalid")]
        )
        let store = FixtureContactsStore(contacts: [existing])
        let value = contactsResult(operation: "contacts_update_contact", arguments: [
            "contact_id": .string("contact-3"), "job_title": .string("New title"), "nickname": .null, "emails": .array([])
        ], store: store)
        XCTAssertEqual(value["contact"]?["given_name"], .string("Eli"))
        XCTAssertEqual(value["contact"]?["job_title"], .string("New title"))
        XCTAssertEqual(value["contact"]?["nickname"], .null)
        XCTAssertEqual(value["contact"]?["emails"], .array([]))
        XCTAssertEqual(store.updated.first?.familyName, "Fixture")

        let empty = contactsResult(operation: "contacts_update_contact", arguments: ["contact_id": .string("contact-3")], store: store)
        XCTAssertEqual(empty["error"]?["code"], .string("invalid_argument"))
        let missing = contactsResult(operation: "contacts_update_contact", arguments: ["contact_id": .string("nope"), "job_title": .string("X")], store: store)
        XCTAssertEqual(missing["error"]?["code"], .string("not_found"))
        XCTAssertEqual(store.updated.count, 1)
    }

    func testDeleteRequiresAnExistingContact() {
        let store = FixtureContactsStore(contacts: [ContactRecord(identifier: "contact-4", givenName: "Fay")])
        let value = contactsResult(operation: "contacts_delete_contact", arguments: ["contact_id": .string("contact-4")], store: store)
        XCTAssertEqual(value, .object(["ok": .bool(true), "deleted": .bool(true), "contact_id": .string("contact-4")]))
        XCTAssertEqual(store.deleted, ["contact-4"])
        let missing = contactsResult(operation: "contacts_delete_contact", arguments: ["contact_id": .string("contact-4")], store: store)
        XCTAssertEqual(missing["error"]?["code"], .string("not_found"))
        XCTAssertEqual(store.deleted, ["contact-4"])
    }

    func testUnauthorizedStoreIsRejectedBeforeAnyOperation() {
        let store = FixtureContactsStore(contacts: [ContactRecord(identifier: "c", givenName: "Gus")])
        store.currentAuthorization = .notDetermined
        for operation in ContactsOperation.allCases.map(\.rawValue) {
            let value = contactsResult(operation: operation, arguments: ["contact_id": .string("c")], store: store)
            XCTAssertEqual(value["error"]?["code"], .string("access_required"), operation)
        }
        XCTAssertTrue(store.lists.isEmpty)
        XCTAssertTrue(store.created.isEmpty)
        XCTAssertTrue(store.updated.isEmpty)
        XCTAssertTrue(store.deleted.isEmpty)
        XCTAssertEqual(store.gets, 0)
        XCTAssertEqual(store.containerLists, 0)
    }

    func testStatusAndRequestAccessDoNotReadContacts() async {
        let store = FixtureContactsStore(contacts: [ContactRecord(identifier: "c", givenName: "Hal")])
        store.currentAuthorization = .notDetermined
        let status = contactsStatusResult(store: store)
        XCTAssertEqual(status["permissions"]?["contacts"]?["status"], .string("not_determined"))
        XCTAssertEqual(status["permissions"]?["contacts"]?["full_access"], .bool(false))
        store.grantedOnRequest = .authorized
        let requested = await contactsRequestAccessResult(store: store)
        XCTAssertEqual(requested["permissions"]?["contacts"]?["status"], .string("authorized"))
        XCTAssertEqual(requested["permissions"]?["contacts"]?["full_access"], .bool(true))
        XCTAssertEqual(store.accessRequests, 1)
        XCTAssertTrue(store.lists.isEmpty)
        XCTAssertEqual(store.gets, 0)
        XCTAssertEqual(store.groupLists, 0)
    }

    func testCreateUsesANamedContainerAndRefusesAMissingOneBeforeSave() {
        let store = FixtureContactsStore(containers: [
            ContactContainerRecord(identifier: "container-local", name: "On My Mac", type: "local"),
            ContactContainerRecord(identifier: "container-card", name: "Card", type: "carddav")
        ])
        let listed = contactsResult(operation: "contacts_list_containers", arguments: [:], store: store)
        XCTAssertEqual(listed["containers"], .array([
            .object(["container_id": .string("container-local"), "name": .string("On My Mac"), "type": .string("local")]),
            .object(["container_id": .string("container-card"), "name": .string("Card"), "type": .string("carddav")])
        ]))

        let omitted = contactsResult(operation: "contacts_create_contact", arguments: [
            "given_name": .string("Ada")
        ], store: store)
        XCTAssertEqual(omitted["ok"], .bool(true))
        XCTAssertEqual(store.createdContainers, [nil])

        let named = contactsResult(operation: "contacts_create_contact", arguments: [
            "given_name": .string("Bea"), "container_id": .string("container-card")
        ], store: store)
        XCTAssertEqual(named["ok"], .bool(true))
        XCTAssertEqual(store.createdContainers, [nil, "container-card"])

        let missing = contactsResult(operation: "contacts_create_contact", arguments: [
            "given_name": .string("Cyd"), "container_id": .string("missing")
        ], store: store)
        XCTAssertEqual(missing["error"]?["code"], .string("not_found"))
        XCTAssertEqual(store.createdContainers, [nil, "container-card"])
        XCTAssertEqual(store.created.count, 2)
        let blank = contactsResult(operation: "contacts_create_contact", arguments: [
            "given_name": .string("Dee"), "container_id": .string("  ")
        ], store: store)
        XCTAssertEqual(blank["error"]?["code"], .string("invalid_argument"))
        XCTAssertEqual(store.created.count, 2)
    }

    func testUnknownOperationNeverCallsTheStore() {
        let store = FixtureContactsStore()
        let value = contactsResult(operation: "contacts_export_vcard", arguments: [:], store: store)
        XCTAssertEqual(value["error"]?["code"], .string("invalid_argument"))
        XCTAssertTrue(store.lists.isEmpty)
    }

    func testContactsSourcesDoNotScriptOrFetchNotes() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ContactsBridge")
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertEqual(Set(files.map(\.lastPathComponent)), Set(["Contacts.swift", "ContactsStoreClient.swift"]))
        let banned = ["NSAppleScript", "osascript", "CNContactNoteKey", "CNContactImageDataKey", "Process()"]
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for symbol in banned {
                XCTAssertFalse(source.contains(symbol), "\(file.lastPathComponent) contains \(symbol)")
            }
        }
    }
}

private extension JSONValue {
    var array: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }
}

private final class FixtureContactsStore: ContactsStore, @unchecked Sendable {
    var contacts: [ContactRecord]
    var groups: [ContactGroupRecord]
    var containers: [ContactContainerRecord]
    var currentAuthorization: ContactsAuthorization = .authorized
    var grantedOnRequest: ContactsAuthorization?
    var pageHasMore: Bool?
    var ignoresLimit = false
    var lists: [ListContactsQuery] = []
    var created: [ContactRecord] = []
    var createdContainers: [String?] = []
    var updated: [ContactRecord] = []
    var deleted: [String] = []
    var gets = 0
    var groupLists = 0
    var containerLists = 0
    var accessRequests = 0
    private var nextID = 1

    init(contacts: [ContactRecord] = [], groups: [ContactGroupRecord] = [], containers: [ContactContainerRecord] = [], pageHasMore: Bool? = nil, ignoresLimit: Bool = false) {
        self.contacts = contacts
        self.groups = groups
        self.containers = containers
        self.pageHasMore = pageHasMore
        self.ignoresLimit = ignoresLimit
    }

    func authorization() -> ContactsAuthorization { currentAuthorization }

    func requestAccess() async throws -> ContactsAuthorization {
        accessRequests += 1
        if let grantedOnRequest { currentAuthorization = grantedOnRequest }
        return currentAuthorization
    }

    func listContacts(_ query: ListContactsQuery) throws -> ContactPage {
        lists.append(query)
        var matches = contacts
        if let text = query.query {
            matches = matches.filter {
                [$0.givenName, $0.familyName, $0.organization].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(text) }
            }
        }
        if ignoresLimit { return ContactPage(contacts: matches, hasMore: pageHasMore ?? false) }
        let start = min(query.offset, matches.count)
        let end = start + min(query.limit, matches.count - start)
        return ContactPage(contacts: Array(matches[start..<end]), hasMore: pageHasMore ?? (end < matches.count))
    }

    func getContact(identifier: String) throws -> ContactRecord? {
        gets += 1
        return contacts.first { $0.identifier == identifier }
    }

    func listGroups() throws -> [ContactGroupRecord] {
        groupLists += 1
        return groups
    }

    func listContainers() throws -> [ContactContainerRecord] {
        containerLists += 1
        return containers
    }

    func createContact(_ record: ContactRecord, containerID: String?) throws -> ContactRecord {
        if let containerID, !containers.contains(where: { $0.identifier == containerID }) {
            throw ContactsFailure(code: "not_found", message: "No contacts container exists with this exact ID.")
        }
        var created = record
        created.identifier = "created-\(nextID)"
        nextID += 1
        self.created.append(record)
        createdContainers.append(containerID)
        contacts.append(created)
        return created
    }

    func updateContact(_ record: ContactRecord) throws -> ContactRecord {
        updated.append(record)
        if let index = contacts.firstIndex(where: { $0.identifier == record.identifier }) {
            contacts[index] = record
        }
        return record
    }

    func deleteContact(identifier: String) throws {
        deleted.append(identifier)
        contacts.removeAll { $0.identifier == identifier }
    }
}
