import SwiftUI
import Combine

struct ProfileView: View {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var appSettings: AppSettings
    @EnvironmentObject var draftManager: DraftManager
    @EnvironmentObject var addressBook: AddressBookManager

    @Binding var isDirty: Bool

    @State private var showSignOutConfirmation = false
    @StateObject private var deleteFlow = DeleteAccountFlow()
    @State private var showOTPVerification = false
    #if DEBUG
    @State private var showTypeSizes = false
    @State private var typeSizesUnlocked = false
    #endif
    @State private var showSignInGate = false
    @State private var showRepliesOffChoice = false
    @State private var repliesErrorShown = false
    @ObservedObject private var push = PushNotificationManager.shared
    @State private var notifyErrorShown = false
    @State private var notifySettingsShown = false

    @State private var senderNickname = ""
    @State private var nicknameSyncTask: Task<Void, Never>?

    @State private var firstName = ""
    @State private var lastName = ""
    @State private var profilePhone = ""
    @State private var street = ""
    @State private var city = ""
    @State private var stateField = ""
    @State private var zip = ""
    @State private var country = ""

    private func turnRepliesOff(deleteExisting: Bool) {
        Task {
            if !(await authManager.setRepliesEnabled(false, deleteExisting: deleteExisting)) {
                repliesErrorShown = true
            }
        }
    }

    private var profileIsDirty: Bool {
        firstName    != authManager.firstName    ||
        lastName     != authManager.lastName     ||
        street       != authManager.profileStreet ||
        city         != authManager.profileCity  ||
        stateField   != authManager.profileState ||
        zip          != authManager.profileZip   ||
        country      != authManager.profileCountry
    }

    var body: some View {
        NavigationStack {
            List {
                if !authManager.isAnonymous {
                    emailSection
                    nicknameSection
                    profileSection
                    mailingAddressesSection
                }

                Section {
                    NavigationLink {
                        LegalDocumentView(title: "Help", document: .help)
                    } label: {
                        Text("Help")
                    }
                    NavigationLink {
                        LegalDocumentView(title: "Terms of Service", document: .termsOfService)
                    } label: {
                        Text("Terms of Service")
                    }
                    NavigationLink {
                        LegalDocumentView(title: "Privacy Policy", document: .privacyPolicy)
                    } label: {
                        Text("Privacy Policy")
                    }
                    Button {
                        if authManager.repliesEnabled {
                            showRepliesOffChoice = true
                        } else {
                            Task {
                                if !(await authManager.setRepliesEnabled(true)) { repliesErrorShown = true }
                            }
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: authManager.repliesEnabled ? "checkmark.square" : "square")
                                .font(.system(size: 22))
                                .foregroundStyle(.primary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Allow replies")
                                    .foregroundStyle(.primary)
                                Text("Let people react to your cards with messages, photos and emojis")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Button {
                        Task {
                            switch await push.setNotifyReplies(!push.notifyReplies) {
                            case .ok: break
                            case .failed: notifyErrorShown = true
                            case .needsSystemSettings: notifySettingsShown = true
                            }
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: push.notifyReplies ? "checkmark.square" : "square")
                                .font(.system(size: 22))
                                .foregroundStyle(.primary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Notify me about my cards")
                                    .foregroundStyle(.primary)
                                Text("Get a notification when a card you sent is opened, or when someone replies to it or reacts to it")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    if !authManager.isAnonymous {
                        Button {
                            authManager.setAllowMarketingUse(!authManager.allowMarketingUse)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: authManager.allowMarketingUse ? "checkmark.square" : "square")
                                    .font(.system(size: 22))
                                    .foregroundStyle(.primary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Allow limited marketing use of my cards")
                                        .foregroundStyle(.primary)
                                    Text("See the Terms of Service and Privacy Policy above.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text("Settings")
                            .font(.system(size: 13, weight: .regular))
                        Spacer()
                        // Also up in the Email header for signed-in users;
                        // anonymous users have no Email section, so this is
                        // theirs.
                        Button("Sign Out") {
                            showSignOutConfirmation = true
                        }
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(.red)
                    }
                    .textCase(.none)
                } footer: {
                    if !authManager.isAnonymous {
                        Text("Turning this off only affects cards you create going forward — any already selected for marketing stay in use.")
                    }
                }

                #if DEBUG
                Section {
                    Button("Text sizes - as the app shows them (debug)") { typeSizesUnlocked = false; showTypeSizes = true }
                    Button("Text sizes - at my device setting (debug)") { typeSizesUnlocked = true; showTypeSizes = true }
                }
                #endif

                Section {
                    DeleteAccountButton(flow: deleteFlow)
                }

                // Clears the bottom Postcards/Profile bar (an inset on an
                // ancestor, invisible to this List) so Delete Account can
                // scroll fully into view.
                Section {
                    Color.clear
                        .frame(height: 96)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if authManager.isAnonymous {
                    Button(action: { showSignInGate = true }) {
                        Text("Create an account for unlimited sending")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.brandBlue)
                            .foregroundColor(.white)
                            .cornerRadius(999)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                    .background(Color(uiColor: .systemBackground))
                }
            }
            .navigationBarHidden(true)
            // Solid strip behind the status bar (time, signal, battery) so rows scrolling up
            // disappear under it instead of showing through the icons.
            .overlay(alignment: .top) {
                GeometryReader { geo in
                    Color(uiColor: .systemGroupedBackground)
                        .frame(height: geo.safeAreaInsets.top)
                        .ignoresSafeArea(edges: .top)
                }
                .allowsHitTesting(false)
            }
            .onAppear {
                loadProfile()
                if !authManager.isAnonymous && !authManager.isEmailVerified {
                    Task { await authManager.refreshSessionAsync() }
                }
                Task {
                    if let saved = await UserService.fetchSenderNickname() {
                        senderNickname = saved
                    }
                }
            }
            .onChange(of: profileIsDirty) { isDirty = profileIsDirty }
            .appDialog(
                "Sign Out",
                isPresented: $showSignOutConfirmation,
                message: "You'll be signed out. Your drafts and addresses will be here when you sign back in.",
                actions: [
                    AppDialogAction("Sign Out") { authManager.signOut() },
                    AppDialogAction("Cancel", .secondary)
                ]
            )
            .appDialog(
                "Turn off replies?",
                isPresented: $showRepliesOffChoice,
                message: "Replies and reactions stop on all your cards. Hidden ones come back if you turn replies on again; deleted ones are gone for good.",
                actions: [
                    AppDialogAction("Hide existing replies") { turnRepliesOff(deleteExisting: false) },
                    AppDialogAction("Delete existing replies") { turnRepliesOff(deleteExisting: true) },
                    AppDialogAction("Cancel", .secondary)
                ]
            )
            .appDialog(
                "Couldn't update notifications",
                isPresented: $notifyErrorShown,
                message: "Check your connection and try again.",
                dismissOnBackdrop: true,
                actions: [AppDialogAction("OK")]
            )
            .appDialog(
                "Notifications are off",
                isPresented: $notifySettingsShown,
                message: "Notifications for CardDrop are turned off in your device's Settings. Turn them on there to get notified.",
                actions: [
                    AppDialogAction("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    },
                    AppDialogAction("Cancel", .secondary)
                ]
            )
            .appDialog(
                "Couldn't update replies",
                isPresented: $repliesErrorShown,
                message: "Check your connection and try again.",
                dismissOnBackdrop: true,
                actions: [AppDialogAction("OK")]
            )
            .deleteAccountDialogs(deleteFlow)
            .sheet(isPresented: $showOTPVerification) {
                OTPVerificationView()
                    .environmentObject(authManager)
                    .environmentObject(draftManager)
                    .environmentObject(addressBook)
            }
        }
        #if DEBUG
        .overlay {
            if showTypeSizes {
                TypeSizesDialog(unlocked: typeSizesUnlocked) { showTypeSizes = false }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showTypeSizes)
        #endif
        .sheet(isPresented: $showSignInGate) {
            SubscribeGateView(onSuccess: { showSignInGate = false })
                .environmentObject(authManager)
                .environmentObject(draftManager)
                .environmentObject(addressBook)
        }
    }

    // MARK: - Profile

    private func loadProfile() {
        firstName    = authManager.firstName
        lastName     = authManager.lastName
        profilePhone = authManager.profilePhone
        street       = authManager.profileStreet
        city         = authManager.profileCity
        stateField   = authManager.profileState
        zip          = authManager.profileZip
        country      = authManager.profileCountry
    }

    private func saveProfile() {
        authManager.saveProfile(
            firstName: firstName, lastName: lastName,
            phone: profilePhone, street: street,
            city: city, state: stateField,
            zip: zip, country: country
        )
        isDirty = false
    }

    @ViewBuilder
    private var nicknameSection: some View {
        Section {
            TextField("e.g. Pookie", text: $senderNickname)
                .onChange(of: senderNickname) { _, newValue in
                    nicknameSyncTask?.cancel()
                    nicknameSyncTask = Task {
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        guard !Task.isCancelled else { return }
                        await UserService.updateSenderNickname(newValue)
                    }
                }
        } header: {
            Text("Nickname")
                .font(.system(size: 13, weight: .regular))
                .textCase(.none)
        }
    }

    @ViewBuilder
    private var profileSection: some View {
        Section {
            TextField("First name", text: $firstName).autocapitalization(.words)
            TextField("Last name", text: $lastName).autocapitalization(.words)
            TextField("Street address", text: $street).autocapitalization(.words)
            HStack(spacing: 8) {
                TextField("City", text: $city).autocapitalization(.words)
                TextField("ST", text: $stateField)
                    .frame(width: 52)
                    .autocapitalization(.allCharacters)
                TextField("ZIP", text: $zip)
                    .frame(width: 80)
                    .keyboardType(.numbersAndPunctuation)
            }
            TextField("Country", text: $country).autocapitalization(.words)
            if profileIsDirty {
                Button("Save Profile", action: saveProfile)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.accentColor)
            }
        } header: {
            Text("Profile")
                .font(.system(size: 13, weight: .regular))
                .textCase(.none)
        }
    }

    // MARK: - Mailing addresses

    @ViewBuilder
    private var mailingAddressesSection: some View {
        Section {
            NavigationLink {
                MailingAddressBookView()
            } label: {
                Label("Saved Addresses", systemImage: "envelope.fill")
            }
        } footer: {
            Text("Saved, verified addresses for mailing real postcards.")
        }
    }

    // MARK: - Email section

    @ViewBuilder
    private var emailSection: some View {
        Section {
            HStack {
                Text(authManager.currentUserEmail ?? "—")
                    .foregroundColor(.primary)
                Spacer()
                if authManager.isEmailVerified {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(.green)
                } else {
                    Button(action: { showOTPVerification = true }) {
                        Text("Verify for unlimited sending")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.brandBlue)
                            .foregroundColor(.white)
                            .cornerRadius(999)
                    }
                }
            }
        } header: {
            HStack {
                Text("Email")
                    .font(.system(size: 13, weight: .regular))
                Spacer()
                Button("Sign Out") {
                    showSignOutConfirmation = true
                }
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(.red)
            }
            .textCase(.none)
        }
    }
}

#Preview {
    ProfileView(isDirty: .constant(false))
        .environmentObject(AuthManager())
        .environmentObject(AppSettings())
        .environmentObject(DraftManager())
        .environmentObject(AddressBookManager())
}

#if DEBUG
// Debug only: every system text style, in each weight from bold to light, named by style and weight.
private struct TypeSizesDialog: View {
    // false = the app's own lock (what screens really show); true = the device's Text Size setting.
    let unlocked: Bool
    let onClose: () -> Void

    private let styles: [(String, Font)] = [
        ("largeTitle", .largeTitle), ("title", .title), ("title2", .title2), ("title3", .title3),
        ("headline", .headline), ("body", .body), ("callout", .callout), ("subheadline", .subheadline),
        ("footnote", .footnote), ("caption", .caption), ("caption2", .caption2)
    ]

    private let weights: [(String, Font.Weight)] = [
        ("bold", .bold), ("semibold", .semibold), ("medium", .medium), ("regular", .regular), ("light", .light)
    ]

    // The device's real Text Size setting. The app locks every screen to .large, so this
    // dialog sets it back explicitly: the named styles below then show their true size
    // for this device.
    private var systemSize: DynamicTypeSize {
        unlocked ? (DynamicTypeSize(UIApplication.shared.preferredContentSizeCategory) ?? .large) : .large
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
                .onTapGesture(perform: onClose)
            VStack(spacing: 12) {
                Text("Text sizes")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                Text(unlocked
                     ? "At your device's text size: \(String(describing: systemSize))"
                     : "As the app shows them (locked to large)")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(styles, id: \.0) { name, font in
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(weights, id: \.0) { weightName, weight in
                                    Text("\(name) \(weightName)")
                                        .font(font.weight(weight))
                                        .dynamicTypeSize(systemSize)
                                        .foregroundColor(.primary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 520)
                Button(action: onClose) {
                    Text("OK")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.brandBlue)
                        .foregroundColor(.white)
                        .cornerRadius(999)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 32)
        }
    }
}
#endif
