import SwiftUI
import ContactsUI

/// Full contact info captured when the "To" nickname field's contact picker is
/// used, so the rest of the create flow (address step, digital-send recipient
/// slots) already has this recipient's details in memory without asking again.
struct PickedContactInfo {
    let nickname: String       // contact's nickname, else given name, else organization name
    let contactNickname: String // ONLY the contact's real iOS Nickname field, trimmed; "" if none (saved to the address book nickname)
    let firstName: String
    let lastName: String
    let street: String
    let city: String
    let state: String
    let zip: String
    let country: String
    let email: String
    let phone: String

    /// Mailing is US-only for now (zz_config.mail_allowed_countries): a blank
    /// country counts as US, matching the server.
    var isUSAddress: Bool {
        let c = country.trimmingCharacters(in: .whitespaces)
        return c.isEmpty || c.uppercased() == "US"
    }
}

/// Wraps CNContactPickerViewController for the Names step's "To" field. Resolves
/// a nickname-priority display name (nickname → given name → organization name)
/// while also capturing the contact's formal name, address, email, and phone —
/// so a contact picked here fully populates the recipient in memory, ready to
/// prefill the To/From address step and the digital-send recipient sheets.
///
/// CNContactPickerViewController's didSelect delegate hands back a CNContact that
/// isn't guaranteed to include nickname/organization — those aren't part of the
/// default set the picker fetches — so this re-fetches the contact by identifier
/// with the exact keys needed.
struct ContactNamePickerView: UIViewControllerRepresentable {
    var onSelect: (PickedContactInfo) -> Void
    /// When set, contacts not matching are disabled (grayed out, not hidden —
    /// CNContactPickerViewController has no full-hide filter). Used to steer
    /// users toward contacts that actually have a postal address on file.
    var enablingPredicate: NSPredicate? = nil

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        picker.predicateForEnablingContact = enablingPredicate
        return picker
    }

    func updateUIViewController(_ uiViewController: CNContactPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, CNContactPickerDelegate {
        let parent: ContactNamePickerView
        init(_ parent: ContactNamePickerView) { self.parent = parent }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) {}

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            let keysToFetch: [CNKeyDescriptor] = [
                CNContactNicknameKey as CNKeyDescriptor,
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactPostalAddressesKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let resolved = (try? CNContactStore().unifiedContact(withIdentifier: contact.identifier, keysToFetch: keysToFetch)) ?? contact

            let nickname = [resolved.nickname, resolved.givenName, resolved.organizationName]
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""

            let postal = resolved.postalAddresses.first?.value

            let emailPriority = [CNLabelHome, CNLabelWork]
            var email = ""
            for label in emailPriority {
                if let match = resolved.emailAddresses.first(where: { $0.label == label }) {
                    email = match.value as String; break
                }
            }
            if email.isEmpty { email = resolved.emailAddresses.first.map { $0.value as String } ?? "" }

            let phonePriority = [CNLabelPhoneNumberiPhone, CNLabelPhoneNumberMobile, CNLabelHome, CNLabelWork]
            var phone = ""
            for label in phonePriority {
                if let match = resolved.phoneNumbers.first(where: { $0.label == label }) {
                    phone = match.value.stringValue; break
                }
            }
            if phone.isEmpty { phone = resolved.phoneNumbers.first.map { $0.value.stringValue } ?? "" }

            parent.onSelect(PickedContactInfo(
                nickname: nickname,
                contactNickname: resolved.nickname.trimmingCharacters(in: .whitespacesAndNewlines),
                firstName: resolved.givenName,
                lastName: resolved.familyName,
                street: postal?.street ?? "",
                city: postal?.city ?? "",
                state: postal?.state ?? "",
                zip: postal?.postalCode ?? "",
                // isoCountryCode (e.g. "us"), not the localized display name
                // (e.g. "United States") — LOB's Postcards API requires a
                // real ISO-3166 alpha-2 code, and this is what CNPostalAddress
                // actually stores it as internally.
                country: postal?.isoCountryCode.uppercased() ?? "",
                email: email,
                phone: phone
            ))
        }
    }
}
