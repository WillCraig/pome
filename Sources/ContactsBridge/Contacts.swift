import Foundation
import PomeCore

public enum ContactsOperation: String, CaseIterable, Sendable {
    case listContacts = "contacts_list_contacts"
    case getContact = "contacts_get_contact"
    case listGroups = "contacts_list_groups"
    case listContainers = "contacts_list_containers"
    case createContact = "contacts_create_contact"
    case updateContact = "contacts_update_contact"
    case deleteContact = "contacts_delete_contact"
}

public struct ContactsAuthorization: Equatable, Sendable {
    public var status: String
    public var fullAccess: Bool

    public init(status: String, fullAccess: Bool) {
        self.status = status
        self.fullAccess = fullAccess
    }

    public static let authorized = ContactsAuthorization(status: "authorized", fullAccess: true)
    public static let notDetermined = ContactsAuthorization(status: "not_determined", fullAccess: false)
}

public struct LabeledValueRecord: Equatable, Sendable {
    public var label: String?
    public var value: String

    public init(label: String?, value: String) {
        self.label = label
        self.value = value
    }
}

public struct PostalAddressRecord: Equatable, Sendable {
    public var label: String?
    public var street: String?
    public var city: String?
    public var state: String?
    public var postalCode: String?
    public var country: String?

    public init(label: String? = nil, street: String? = nil, city: String? = nil, state: String? = nil, postalCode: String? = nil, country: String? = nil) {
        self.label = label
        self.street = street
        self.city = city
        self.state = state
        self.postalCode = postalCode
        self.country = country
    }
}

public struct ContactRecord: Equatable, Sendable {
    public var identifier: String
    public var givenName: String?
    public var familyName: String?
    public var middleName: String?
    public var namePrefix: String?
    public var nameSuffix: String?
    public var nickname: String?
    public var organization: String?
    public var jobTitle: String?
    public var department: String?
    public var contactType: String
    public var birthday: String?
    public var emails: [LabeledValueRecord]
    public var phoneNumbers: [LabeledValueRecord]
    public var postalAddresses: [PostalAddressRecord]
    public var urls: [LabeledValueRecord]
    public var hasImage: Bool

    public init(
        identifier: String = "", givenName: String? = nil, familyName: String? = nil,
        middleName: String? = nil, namePrefix: String? = nil, nameSuffix: String? = nil,
        nickname: String? = nil, organization: String? = nil, jobTitle: String? = nil,
        department: String? = nil, contactType: String = "person", birthday: String? = nil,
        emails: [LabeledValueRecord] = [], phoneNumbers: [LabeledValueRecord] = [],
        postalAddresses: [PostalAddressRecord] = [], urls: [LabeledValueRecord] = [], hasImage: Bool = false
    ) {
        self.identifier = identifier
        self.givenName = givenName
        self.familyName = familyName
        self.middleName = middleName
        self.namePrefix = namePrefix
        self.nameSuffix = nameSuffix
        self.nickname = nickname
        self.organization = organization
        self.jobTitle = jobTitle
        self.department = department
        self.contactType = contactType
        self.birthday = birthday
        self.emails = emails
        self.phoneNumbers = phoneNumbers
        self.postalAddresses = postalAddresses
        self.urls = urls
        self.hasImage = hasImage
    }
}

public struct ContactGroupRecord: Equatable, Sendable {
    public var identifier: String
    public var name: String

    public init(identifier: String, name: String) {
        self.identifier = identifier
        self.name = name
    }
}

public struct ContactContainerRecord: Equatable, Sendable {
    public var identifier: String
    public var name: String
    public var type: String

    public init(identifier: String, name: String, type: String) {
        self.identifier = identifier
        self.name = name
        self.type = type
    }
}

public struct ContactPage: Equatable, Sendable {
    public var contacts: [ContactRecord]
    public var hasMore: Bool

    public init(contacts: [ContactRecord], hasMore: Bool) {
        self.contacts = contacts
        self.hasMore = hasMore
    }
}

public struct ListContactsQuery: Equatable, Sendable {
    public var query: String?
    public var groupID: String?
    public var limit: Int
    public var offset: Int

    public init(arguments: [String: JSONValue]) throws {
        let limit = intValue(arguments["limit"]) ?? 50
        guard (1...100).contains(limit) else {
            throw ContactsFailure(code: "invalid_argument", message: "limit must be an integer from 1 to 100.")
        }
        let offset = intValue(arguments["offset"]) ?? 0
        guard (0...100_000).contains(offset) else {
            throw ContactsFailure(code: "invalid_argument", message: "offset must be an integer from 0 to 100000.")
        }
        var query: String?
        if case .string(let raw) = arguments["query"] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= 200 else {
                throw ContactsFailure(code: "invalid_argument", message: "query must be at most 200 characters.")
            }
            query = trimmed.isEmpty ? nil : trimmed
        } else if arguments["query"] != nil {
            throw ContactsFailure(code: "invalid_argument", message: "query must be a string.")
        }
        var groupID: String?
        if case .string(let raw) = arguments["group_id"] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ContactsFailure(code: "invalid_argument", message: "group_id cannot be blank.")
            }
            groupID = trimmed
        } else if arguments["group_id"] != nil {
            throw ContactsFailure(code: "invalid_argument", message: "group_id must be a string.")
        }
        self.query = query
        self.groupID = groupID
        self.limit = limit
        self.offset = offset
    }
}

public enum ContactField<Value: Equatable & Sendable>: Equatable, Sendable {
    case absent
    case clear
    case value(Value)

    var isAbsent: Bool { self == .absent }
}

public struct ContactPatch: Equatable, Sendable {
    public var givenName: ContactField<String> = .absent
    public var familyName: ContactField<String> = .absent
    public var middleName: ContactField<String> = .absent
    public var namePrefix: ContactField<String> = .absent
    public var nameSuffix: ContactField<String> = .absent
    public var nickname: ContactField<String> = .absent
    public var organization: ContactField<String> = .absent
    public var jobTitle: ContactField<String> = .absent
    public var department: ContactField<String> = .absent
    public var contactType: ContactField<String> = .absent
    public var birthday: ContactField<String> = .absent
    public var emails: ContactField<[LabeledValueRecord]> = .absent
    public var phoneNumbers: ContactField<[LabeledValueRecord]> = .absent
    public var postalAddresses: ContactField<[PostalAddressRecord]> = .absent
    public var urls: ContactField<[LabeledValueRecord]> = .absent

    public var isEmpty: Bool {
        givenName.isAbsent && familyName.isAbsent && middleName.isAbsent && namePrefix.isAbsent
            && nameSuffix.isAbsent && nickname.isAbsent && organization.isAbsent && jobTitle.isAbsent
            && department.isAbsent && contactType.isAbsent && birthday.isAbsent && emails.isAbsent
            && phoneNumbers.isAbsent && postalAddresses.isAbsent && urls.isAbsent
    }

    public init(arguments: [String: JSONValue]) throws {
        givenName = try stringField(arguments, "given_name")
        familyName = try stringField(arguments, "family_name")
        middleName = try stringField(arguments, "middle_name")
        namePrefix = try stringField(arguments, "name_prefix", maximum: 200)
        nameSuffix = try stringField(arguments, "name_suffix", maximum: 200)
        nickname = try stringField(arguments, "nickname")
        organization = try stringField(arguments, "organization")
        jobTitle = try stringField(arguments, "job_title")
        department = try stringField(arguments, "department")
        birthday = try stringField(arguments, "birthday", maximum: 20)
        if case .value(let value) = birthday, parseBirthday(value) == nil {
            throw ContactsFailure(code: "invalid_argument", message: "birthday must be YYYY-MM-DD or --MM-DD with a valid month and day.")
        }
        if case .string(let raw) = arguments["contact_type"] {
            guard raw == "person" || raw == "organization" else {
                throw ContactsFailure(code: "invalid_argument", message: "contact_type must be person or organization.")
            }
            contactType = .value(raw)
        } else if arguments["contact_type"] != nil {
            throw ContactsFailure(code: "invalid_argument", message: "contact_type must be person or organization.")
        }
        emails = try labeledField(arguments, "emails", maxItems: 20, valueMaximum: 500)
        phoneNumbers = try labeledField(arguments, "phone_numbers", maxItems: 20, valueMaximum: 100)
        urls = try labeledField(arguments, "urls", maxItems: 20, valueMaximum: 2000)
        postalAddresses = try postalField(arguments, "postal_addresses")
    }

    public func applying(to record: ContactRecord) -> ContactRecord {
        var result = record
        Self.apply(givenName, to: &result.givenName)
        Self.apply(familyName, to: &result.familyName)
        Self.apply(middleName, to: &result.middleName)
        Self.apply(namePrefix, to: &result.namePrefix)
        Self.apply(nameSuffix, to: &result.nameSuffix)
        Self.apply(nickname, to: &result.nickname)
        Self.apply(organization, to: &result.organization)
        Self.apply(jobTitle, to: &result.jobTitle)
        Self.apply(department, to: &result.department)
        Self.apply(birthday, to: &result.birthday)
        if case .value(let value) = contactType { result.contactType = value }
        Self.apply(emails, to: &result.emails)
        Self.apply(phoneNumbers, to: &result.phoneNumbers)
        Self.apply(urls, to: &result.urls)
        Self.apply(postalAddresses, to: &result.postalAddresses)
        return result
    }

    public func makeRecord() -> ContactRecord {
        var record = applying(to: ContactRecord())
        if case .absent = contactType,
           record.givenName == nil,
           record.familyName == nil,
           record.organization != nil {
            record.contactType = "organization"
        }
        return record
    }

    private static func apply(_ field: ContactField<String>, to target: inout String?) {
        switch field {
        case .absent: break
        case .clear: target = nil
        case .value(let value): target = value
        }
    }

    private static func apply<T: Equatable>(_ field: ContactField<[T]>, to target: inout [T]) {
        switch field {
        case .absent: break
        case .clear: target = []
        case .value(let value): target = value
        }
    }
}

public protocol ContactsStore: Sendable {
    func authorization() -> ContactsAuthorization
    func requestAccess() async throws -> ContactsAuthorization
    func listContacts(_ query: ListContactsQuery) throws -> ContactPage
    func getContact(identifier: String) throws -> ContactRecord?
    func listGroups() throws -> [ContactGroupRecord]
    func listContainers() throws -> [ContactContainerRecord]
    func createContact(_ record: ContactRecord, containerID: String?) throws -> ContactRecord
    func updateContact(_ record: ContactRecord) throws -> ContactRecord
    func deleteContact(identifier: String) throws
}

public struct ContactsFailure: Error, Equatable, Sendable {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

public func contactsResult(operation: String, arguments: [String: JSONValue], store: any ContactsStore) -> JSONValue {
    guard let operation = ContactsOperation(rawValue: operation) else {
        return ToolError(code: "invalid_argument", message: "Unknown contacts operation.").result()
    }
    do {
        guard store.authorization().fullAccess else {
            throw ContactsFailure(code: "access_required", message: "Full contacts access is required. Run pome_request_access with domain=contacts on this Mac, then approve the macOS prompt. If denied, enable access in System Settings > Privacy & Security > Contacts.")
        }
        switch operation {
        case .listContacts:
            let query = try ListContactsQuery(arguments: arguments)
            let page = try store.listContacts(query)
            return .object([
                "ok": .bool(true),
                "contacts": .array(page.contacts.prefix(query.limit).map(contactJSON)),
                "limit": .int(Int64(query.limit)),
                "offset": .int(Int64(query.offset)),
                "has_more": .bool(page.hasMore || page.contacts.count > query.limit)
            ])
        case .getContact:
            let identifier = try contactID(arguments)
            guard let record = try store.getContact(identifier: identifier) else {
                throw ContactsFailure(code: "not_found", message: "No contact exists with this exact ID. IDs may change after sync; search again.")
            }
            return .object(["ok": .bool(true), "contact": contactJSON(record)])
        case .listGroups:
            let groups = try store.listGroups()
            return .object([
                "ok": .bool(true),
                "groups": .array(groups.map { .object(["group_id": .string($0.identifier), "name": .string($0.name)]) })
            ])
        case .listContainers:
            let containers = try store.listContainers()
            return .object([
                "ok": .bool(true),
                "containers": .array(containers.map {
                    .object(["container_id": .string($0.identifier), "name": .string($0.name), "type": .string($0.type)])
                })
            ])
        case .createContact:
            let record = try ContactPatch(arguments: arguments).makeRecord()
            guard record.givenName != nil || record.familyName != nil || record.organization != nil else {
                throw ContactsFailure(code: "invalid_argument", message: "Create requires given_name, family_name, or organization.")
            }
            let containerID = try optionalContainerID(arguments)
            let created = try store.createContact(record, containerID: containerID)
            return .object(["ok": .bool(true), "contact": contactJSON(created)])
        case .updateContact:
            let identifier = try contactID(arguments)
            let patch = try ContactPatch(arguments: arguments)
            guard !patch.isEmpty else {
                throw ContactsFailure(code: "invalid_argument", message: "Update requires at least one field to change.")
            }
            guard let existing = try store.getContact(identifier: identifier) else {
                throw ContactsFailure(code: "not_found", message: "No contact exists with this exact ID. IDs may change after sync; search again.")
            }
            let updated = try store.updateContact(patch.applying(to: existing))
            return .object(["ok": .bool(true), "contact": contactJSON(updated)])
        case .deleteContact:
            let identifier = try contactID(arguments)
            guard try store.getContact(identifier: identifier) != nil else {
                throw ContactsFailure(code: "not_found", message: "No contact exists with this exact ID. IDs may change after sync; search again.")
            }
            try store.deleteContact(identifier: identifier)
            return .object(["ok": .bool(true), "deleted": .bool(true), "contact_id": .string(identifier)])
        }
    } catch let failure as ContactsFailure {
        return ToolError(code: failure.code, message: failure.message).result()
    } catch {
        return ToolError(code: "contacts_error", message: error.localizedDescription).result()
    }
}

public func contactsStatusResult(store: any ContactsStore) -> JSONValue {
    let authorization = store.authorization()
    return .object([
        "ok": .bool(true),
        "permissions": .object([
            "contacts": .object(["status": .string(authorization.status), "full_access": .bool(authorization.fullAccess)])
        ]),
        "backend": .string("Contacts")
    ])
}

public func contactsRequestAccessResult(store: any ContactsStore) async -> JSONValue {
    do {
        _ = try await store.requestAccess()
        return contactsStatusResult(store: store)
    } catch let failure as ContactsFailure {
        return ToolError(code: failure.code, message: failure.message).result()
    } catch {
        return ToolError(code: "permission_request_failed", message: "Native contacts permission request failed. No app contents were changed.").result()
    }
}

private func contactJSON(_ record: ContactRecord) -> JSONValue {
    .object([
        "contact_id": .string(record.identifier),
        "given_name": record.givenName.map(JSONValue.string) ?? .null,
        "family_name": record.familyName.map(JSONValue.string) ?? .null,
        "middle_name": record.middleName.map(JSONValue.string) ?? .null,
        "name_prefix": record.namePrefix.map(JSONValue.string) ?? .null,
        "name_suffix": record.nameSuffix.map(JSONValue.string) ?? .null,
        "nickname": record.nickname.map(JSONValue.string) ?? .null,
        "organization": record.organization.map(JSONValue.string) ?? .null,
        "job_title": record.jobTitle.map(JSONValue.string) ?? .null,
        "department": record.department.map(JSONValue.string) ?? .null,
        "contact_type": .string(record.contactType),
        "birthday": record.birthday.map(JSONValue.string) ?? .null,
        "emails": .array(record.emails.map(labeledJSON)),
        "phone_numbers": .array(record.phoneNumbers.map(labeledJSON)),
        "postal_addresses": .array(record.postalAddresses.map(postalJSON)),
        "urls": .array(record.urls.map(labeledJSON)),
        "has_image": .bool(record.hasImage)
    ])
}

private func labeledJSON(_ item: LabeledValueRecord) -> JSONValue {
    .object(["label": item.label.map(JSONValue.string) ?? .null, "value": .string(item.value)])
}

private func postalJSON(_ item: PostalAddressRecord) -> JSONValue {
    .object([
        "label": item.label.map(JSONValue.string) ?? .null,
        "street": item.street.map(JSONValue.string) ?? .null,
        "city": item.city.map(JSONValue.string) ?? .null,
        "state": item.state.map(JSONValue.string) ?? .null,
        "postal_code": item.postalCode.map(JSONValue.string) ?? .null,
        "country": item.country.map(JSONValue.string) ?? .null
    ])
}

private func optionalContainerID(_ arguments: [String: JSONValue]) throws -> String? {
    guard let value = arguments["container_id"] else { return nil }
    guard case .string(let raw) = value else {
        throw ContactsFailure(code: "invalid_argument", message: "container_id must be a string.")
    }
    if raw.utf8.contains(0) {
        throw ContactsFailure(code: "invalid_argument", message: "container_id cannot contain an embedded NUL character.")
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        throw ContactsFailure(code: "invalid_argument", message: "container_id cannot be blank.")
    }
    return trimmed
}

private func contactID(_ arguments: [String: JSONValue]) throws -> String {
    guard case .string(let raw) = arguments["contact_id"] else {
        throw ContactsFailure(code: "invalid_argument", message: "contact_id must be a string.")
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        throw ContactsFailure(code: "invalid_argument", message: "contact_id cannot be blank.")
    }
    return trimmed
}

private func stringField(_ arguments: [String: JSONValue], _ key: String, maximum: Int = 1000) throws -> ContactField<String> {
    switch arguments[key] {
    case nil: return .absent
    case .null: return .clear
    case .string(let raw):
        guard raw.count <= maximum else {
            throw ContactsFailure(code: "invalid_argument", message: "\(key) must be at most \(maximum) characters.")
        }
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ContactsFailure(code: "invalid_argument", message: "\(key) cannot be blank. Pass null to clear it on update.")
        }
        return .value(raw)
    default:
        throw ContactsFailure(code: "invalid_argument", message: "\(key) must be a string or null.")
    }
}

private func optionalString(_ value: JSONValue?, key: String, maximum: Int) throws -> String? {
    switch value {
    case nil, .null: return nil
    case .string(let raw):
        guard raw.count <= maximum else {
            throw ContactsFailure(code: "invalid_argument", message: "\(key) must be at most \(maximum) characters.")
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : raw
    default:
        throw ContactsFailure(code: "invalid_argument", message: "\(key) must be a string.")
    }
}

private func labeledField(_ arguments: [String: JSONValue], _ key: String, maxItems: Int, valueMaximum: Int) throws -> ContactField<[LabeledValueRecord]> {
    switch arguments[key] {
    case nil: return .absent
    case .null: return .clear
    case .array(let items):
        guard items.count <= maxItems else {
            throw ContactsFailure(code: "invalid_argument", message: "\(key) must have at most \(maxItems) items.")
        }
        var records: [LabeledValueRecord] = []
        for (index, item) in items.enumerated() {
            guard case .object(let fields) = item else {
                throw ContactsFailure(code: "invalid_argument", message: "\(key)[\(index)] must be an object.")
            }
            guard case .string(let raw) = fields["value"], !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, raw.count <= valueMaximum else {
                throw ContactsFailure(code: "invalid_argument", message: "\(key)[\(index)].value must be a nonempty string of at most \(valueMaximum) characters.")
            }
            records.append(LabeledValueRecord(label: try optionalString(fields["label"], key: "\(key)[\(index)].label", maximum: 100), value: raw))
        }
        return .value(records)
    default:
        throw ContactsFailure(code: "invalid_argument", message: "\(key) must be an array or null.")
    }
}

private func postalField(_ arguments: [String: JSONValue], _ key: String) throws -> ContactField<[PostalAddressRecord]> {
    switch arguments[key] {
    case nil: return .absent
    case .null: return .clear
    case .array(let items):
        guard items.count <= 10 else {
            throw ContactsFailure(code: "invalid_argument", message: "\(key) must have at most 10 items.")
        }
        var records: [PostalAddressRecord] = []
        for (index, item) in items.enumerated() {
            guard case .object(let fields) = item else {
                throw ContactsFailure(code: "invalid_argument", message: "\(key)[\(index)] must be an object.")
            }
            func part(_ name: String) throws -> String? {
                try optionalString(fields[name], key: "\(key)[\(index)].\(name)", maximum: 1000)
            }
            let record = PostalAddressRecord(
                label: try optionalString(fields["label"], key: "\(key)[\(index)].label", maximum: 100),
                street: try part("street"), city: try part("city"), state: try part("state"),
                postalCode: try part("postal_code"), country: try part("country")
            )
            guard record.street != nil || record.city != nil || record.state != nil || record.postalCode != nil || record.country != nil else {
                throw ContactsFailure(code: "invalid_argument", message: "\(key)[\(index)] must include a street, city, state, postal_code, or country.")
            }
            records.append(record)
        }
        return .value(records)
    default:
        throw ContactsFailure(code: "invalid_argument", message: "\(key) must be an array or null.")
    }
}

func parseBirthday(_ text: String) -> DateComponents? {
    var year: Int?
    var month: Int?
    var day: Int?
    if text.hasPrefix("--") {
        let parts = text.dropFirst(2).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2, let m = Int(parts[0]), let d = Int(parts[1]) else { return nil }
        month = m
        day = d
    } else {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        year = y
        month = m
        day = d
    }
    guard let month, let day, (1...12).contains(month) else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var components = DateComponents()
    components.year = year ?? 2000
    components.month = month
    components.day = day
    guard let date = calendar.date(from: components) else { return nil }
    let round = calendar.dateComponents([.year, .month, .day], from: date)
    guard round.year == year ?? 2000, round.month == month, round.day == day else { return nil }
    var result = DateComponents()
    result.year = year
    result.month = month
    result.day = day
    return result
}

func birthdayString(_ components: DateComponents?) -> String? {
    guard let components, let month = components.month, let day = components.day else { return nil }
    let tail = String(format: "%02d-%02d", month, day)
    if let year = components.year { return String(format: "%04d", year) + "-" + tail }
    return "--" + tail
}

private func intValue(_ value: JSONValue?) -> Int? {
    switch value {
    case .int(let int): return Int(exactly: int)
    case .double(let double): return Int(exactly: double)
    default: return nil
    }
}
