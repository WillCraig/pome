import Contacts
import Foundation

public final class ContactsStoreClient: ContactsStore, @unchecked Sendable {
    // Lazy so an authorization status check does not initialize the store or read the address book.
    private lazy var store = CNContactStore()

    public init() {}

    public func authorization() -> ContactsAuthorization {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        switch status {
        case .notDetermined:
            return ContactsAuthorization(status: "not_determined", fullAccess: false)
        case .restricted:
            return ContactsAuthorization(status: "restricted", fullAccess: false)
        case .denied:
            return ContactsAuthorization(status: "denied", fullAccess: false)
        case .authorized:
            return .authorized
        @unknown default:
            return ContactsAuthorization(status: status.rawValue == 4 ? "limited" : "unknown", fullAccess: false)
        }
    }

    public func requestAccess() async throws -> ContactsAuthorization {
        do {
            _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
                store.requestAccess(for: .contacts) { granted, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: granted)
                    }
                }
            }
        } catch {
            throw mapError(error, permission: true)
        }
        return authorization()
    }

    public func listContacts(_ query: ListContactsQuery) throws -> ContactPage {
        do {
            if let groupID = query.groupID {
                let predicate = CNContact.predicateForContactsInGroup(withIdentifier: groupID)
                var records = try store.unifiedContacts(matching: predicate, keysToFetch: contactKeys).map(record(from:))
                if let text = query.query {
                    records = records.filter { record in
                        [record.givenName, record.familyName, record.middleName, record.nickname, record.organization]
                            .compactMap { $0 }
                            .contains { $0.localizedCaseInsensitiveContains(text) }
                    }
                }
                return page(sorted(records), query: query)
            }
            if let text = query.query {
                let predicate = CNContact.predicateForContacts(matchingName: text)
                let records = try store.unifiedContacts(matching: predicate, keysToFetch: contactKeys).map(record(from:))
                return page(sorted(records), query: query)
            }
            let request = CNContactFetchRequest(keysToFetch: contactKeys)
            request.sortOrder = .familyName
            var collected: [ContactRecord] = []
            var seen = 0
            var hasMore = false
            try store.enumerateContacts(with: request) { contact, stop in
                if seen >= query.offset {
                    if collected.count < query.limit {
                        collected.append(record(from: contact))
                    } else {
                        hasMore = true
                        stop.pointee = true
                        return
                    }
                }
                seen += 1
            }
            return ContactPage(contacts: collected, hasMore: hasMore)
        } catch {
            throw mapError(error)
        }
    }

    public func getContact(identifier: String) throws -> ContactRecord? {
        do {
            return record(from: try store.unifiedContact(withIdentifier: identifier, keysToFetch: contactKeys))
        } catch {
            let failure = mapError(error)
            if failure.code == "not_found" { return nil }
            throw failure
        }
    }

    public func listGroups() throws -> [ContactGroupRecord] {
        do {
            return try store.groups(matching: nil)
                .map { ContactGroupRecord(identifier: $0.identifier, name: $0.name) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            throw mapError(error)
        }
    }

    public func listContainers() throws -> [ContactContainerRecord] {
        do {
            return try store.containers(matching: nil)
                .map { ContactContainerRecord(identifier: $0.identifier, name: $0.name, type: containerTypeName($0.type)) }
                .sorted { left, right in
                    let order = left.name.localizedStandardCompare(right.name)
                    if order != .orderedSame { return order == .orderedAscending }
                    return left.identifier < right.identifier
                }
        } catch {
            throw mapError(error)
        }
    }

    public func createContact(_ record: ContactRecord, containerID: String?) throws -> ContactRecord {
        do {
            if let containerID {
                let matches = try containers(withIdentifier: containerID)
                if matches.isEmpty {
                    throw ContactsFailure(code: "not_found", message: "No contacts container exists with this exact ID.")
                }
            }
            let mutable = CNMutableContact()
            apply(record, to: mutable)
            let request = CNSaveRequest()
            request.add(mutable, toContainerWithIdentifier: containerID)
            try store.execute(request)
            if let fetched = try? getContact(identifier: mutable.identifier) {
                return fetched
            }
            var created = record
            created.identifier = mutable.identifier
            return created
        } catch let failure as ContactsFailure {
            throw failure
        } catch {
            throw mapError(error)
        }
    }

    public func updateContact(_ record: ContactRecord) throws -> ContactRecord {
        do {
            let existing = try store.unifiedContact(withIdentifier: record.identifier, keysToFetch: contactKeys)
            guard let mutable = existing.mutableCopy() as? CNMutableContact else {
                throw ContactsFailure(code: "contacts_error", message: "The contact could not be prepared for update.")
            }
            apply(record, to: mutable)
            let request = CNSaveRequest()
            request.update(mutable)
            try store.execute(request)
            if let fetched = try? getContact(identifier: record.identifier) {
                return fetched
            }
            return record
        } catch let failure as ContactsFailure {
            throw failure
        } catch {
            throw mapError(error)
        }
    }

    private func containers(withIdentifier identifier: String) throws -> [CNContainer] {
        do {
            return try store.containers(matching: CNContainer.predicateForContainers(withIdentifiers: [identifier]))
        } catch {
            let failure = mapError(error)
            if failure.code == "not_found" {
                throw ContactsFailure(code: "not_found", message: "No contacts container exists with this exact ID.")
            }
            throw failure
        }
    }

    public func deleteContact(identifier: String) throws {
        do {
            let existing = try store.unifiedContact(withIdentifier: identifier, keysToFetch: contactKeys)
            guard let mutable = existing.mutableCopy() as? CNMutableContact else {
                throw ContactsFailure(code: "contacts_error", message: "The contact could not be prepared for deletion.")
            }
            let request = CNSaveRequest()
            request.delete(mutable)
            try store.execute(request)
        } catch let failure as ContactsFailure {
            throw failure
        } catch {
            throw mapError(error)
        }
    }
}

private let contactKeys: [CNKeyDescriptor] = [
    CNContactIdentifierKey as CNKeyDescriptor,
    CNContactGivenNameKey as CNKeyDescriptor,
    CNContactFamilyNameKey as CNKeyDescriptor,
    CNContactMiddleNameKey as CNKeyDescriptor,
    CNContactNamePrefixKey as CNKeyDescriptor,
    CNContactNameSuffixKey as CNKeyDescriptor,
    CNContactNicknameKey as CNKeyDescriptor,
    CNContactOrganizationNameKey as CNKeyDescriptor,
    CNContactJobTitleKey as CNKeyDescriptor,
    CNContactDepartmentNameKey as CNKeyDescriptor,
    CNContactTypeKey as CNKeyDescriptor,
    CNContactBirthdayKey as CNKeyDescriptor,
    CNContactEmailAddressesKey as CNKeyDescriptor,
    CNContactPhoneNumbersKey as CNKeyDescriptor,
    CNContactPostalAddressesKey as CNKeyDescriptor,
    CNContactUrlAddressesKey as CNKeyDescriptor,
    CNContactImageDataAvailableKey as CNKeyDescriptor
]

private func page(_ records: [ContactRecord], query: ListContactsQuery) -> ContactPage {
    let start = min(query.offset, records.count)
    let end = start + min(query.limit, records.count - start)
    return ContactPage(contacts: Array(records[start..<end]), hasMore: end < records.count)
}

private func sorted(_ records: [ContactRecord]) -> [ContactRecord] {
    records.sorted {
        let leftFamily = ($0.familyName ?? "").lowercased()
        let rightFamily = ($1.familyName ?? "").lowercased()
        if leftFamily != rightFamily { return leftFamily < rightFamily }
        let leftGiven = ($0.givenName ?? "").lowercased()
        let rightGiven = ($1.givenName ?? "").lowercased()
        if leftGiven != rightGiven { return leftGiven < rightGiven }
        let leftOrg = ($0.organization ?? "").lowercased()
        let rightOrg = ($1.organization ?? "").lowercased()
        if leftOrg != rightOrg { return leftOrg < rightOrg }
        return $0.identifier < $1.identifier
    }
}

private func containerTypeName(_ type: CNContainerType) -> String {
    switch type {
    case .local:
        return "local"
    case .exchange:
        return "exchange"
    case .cardDAV:
        return "carddav"
    case .unassigned:
        return "unassigned"
    @unknown default:
        return "unknown"
    }
}

private func nonempty(_ value: String) -> String? {
    value.isEmpty ? nil : value
}

private func record(from contact: CNContact) -> ContactRecord {
    ContactRecord(
        identifier: contact.identifier,
        givenName: nonempty(contact.givenName),
        familyName: nonempty(contact.familyName),
        middleName: nonempty(contact.middleName),
        namePrefix: nonempty(contact.namePrefix),
        nameSuffix: nonempty(contact.nameSuffix),
        nickname: nonempty(contact.nickname),
        organization: nonempty(contact.organizationName),
        jobTitle: nonempty(contact.jobTitle),
        department: nonempty(contact.departmentName),
        contactType: contact.contactType == .organization ? "organization" : "person",
        birthday: birthdayString(contact.birthday),
        emails: contact.emailAddresses.map { LabeledValueRecord(label: labelToken($0.label), value: $0.value as String) },
        phoneNumbers: contact.phoneNumbers.map { LabeledValueRecord(label: labelToken($0.label), value: $0.value.stringValue) },
        postalAddresses: contact.postalAddresses.map {
            PostalAddressRecord(
                label: labelToken($0.label), street: nonempty($0.value.street), city: nonempty($0.value.city),
                state: nonempty($0.value.state), postalCode: nonempty($0.value.postalCode), country: nonempty($0.value.country)
            )
        },
        urls: contact.urlAddresses.map { LabeledValueRecord(label: labelToken($0.label), value: $0.value as String) },
        hasImage: contact.imageDataAvailable
    )
}

private func apply(_ record: ContactRecord, to contact: CNMutableContact) {
    contact.givenName = record.givenName ?? ""
    contact.familyName = record.familyName ?? ""
    contact.middleName = record.middleName ?? ""
    contact.namePrefix = record.namePrefix ?? ""
    contact.nameSuffix = record.nameSuffix ?? ""
    contact.nickname = record.nickname ?? ""
    contact.organizationName = record.organization ?? ""
    contact.jobTitle = record.jobTitle ?? ""
    contact.departmentName = record.department ?? ""
    contact.contactType = record.contactType == "organization" ? .organization : .person
    contact.birthday = record.birthday.flatMap(parseBirthday)
    contact.emailAddresses = record.emails.map { CNLabeledValue(label: nativeLabel($0.label), value: $0.value as NSString) }
    contact.phoneNumbers = record.phoneNumbers.map { CNLabeledValue(label: nativeLabel($0.label), value: CNPhoneNumber(stringValue: $0.value)) }
    contact.urlAddresses = record.urls.map { CNLabeledValue(label: nativeLabel($0.label), value: $0.value as NSString) }
    contact.postalAddresses = record.postalAddresses.map { address in
        let postal = CNMutablePostalAddress()
        postal.street = address.street ?? ""
        postal.city = address.city ?? ""
        postal.state = address.state ?? ""
        postal.postalCode = address.postalCode ?? ""
        postal.country = address.country ?? ""
        return CNLabeledValue(label: nativeLabel(address.label), value: postal)
    }
}

private let labelTokens: [String: String] = [
    CNLabelHome: "home",
    CNLabelWork: "work",
    CNLabelOther: "other",
    CNLabelPhoneNumberMobile: "mobile",
    CNLabelPhoneNumberiPhone: "iphone",
    CNLabelPhoneNumberMain: "main",
    CNLabelPhoneNumberHomeFax: "home_fax",
    CNLabelPhoneNumberWorkFax: "work_fax",
    CNLabelPhoneNumberOtherFax: "other_fax",
    CNLabelPhoneNumberPager: "pager"
]

private let nativeLabels: [String: String] = Dictionary(uniqueKeysWithValues: labelTokens.map { ($0.value, $0.key) })

private func labelToken(_ label: String?) -> String? {
    guard let label, !label.isEmpty else { return nil }
    return labelTokens[label] ?? label
}

private func nativeLabel(_ label: String?) -> String? {
    guard let label, !label.isEmpty else { return nil }
    return nativeLabels[label.lowercased()] ?? label
}

private func mapError(_ error: Error, permission: Bool = false) -> ContactsFailure {
    if let failure = error as? ContactsFailure { return failure }
    let nsError = error as NSError
    if nsError.domain == CNErrorDomain {
        switch CNError.Code(rawValue: nsError.code) {
        case .authorizationDenied:
            return ContactsFailure(code: "access_required", message: "Full contacts access is required. Run pome_request_access with domain=contacts on this Mac, then approve the macOS prompt. If denied, enable access in System Settings > Privacy & Security > Contacts.")
        case .recordDoesNotExist, .recordIdentifierInvalid:
            return ContactsFailure(code: "not_found", message: "No contact or group exists with this exact ID.")
        case .recordNotWritable, .parentContainerNotWritable, .noAccessableWritableContainers:
            return ContactsFailure(code: "read_only", message: "This contact or its account is not writable.")
        default:
            break
        }
    }
    if permission {
        return ContactsFailure(code: "permission_request_failed", message: "Native contacts permission request failed. No app contents were changed.")
    }
    return ContactsFailure(code: "contacts_error", message: error.localizedDescription)
}
