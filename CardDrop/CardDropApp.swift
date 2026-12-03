import SwiftUI
import Combine
import Supabase
import CoreText
import StripePaymentSheet

@main
struct CardDropApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var authManager = AuthManager()
    @StateObject private var addressBook = AddressBookManager()
    @StateObject private var draftManager = DraftManager()
    @StateObject private var appSettings = AppSettings()
    @State private var didSkipAuth = false
    @ObservedObject private var suspension = SuspensionMonitor.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        registerCustomFonts()
        clearKeychainOnFreshInstall()
        StripeAPI.defaultPublishableKey = StripeConfig.publishableKey

        // Semi-bold titles on every segmented picker (Sent/Drafts/Rings,
        // Postcards/Profile, Canvas Setup). SwiftUI ignores .fontWeight on
        // these, so it has to go through UIKit's appearance proxy. Delete
        // this block to revert.
        let segmentFont: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13, weight: .semibold)]
        UISegmentedControl.appearance().setTitleTextAttributes(segmentFont, for: .normal)
        UISegmentedControl.appearance().setTitleTextAttributes(segmentFont, for: .selected)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if suspension.isSuspended || suspension.devicePermanent {
                    // A permanently disabled phone is always the minimal "Account
                    // Disabled" screen, signed in or not.
                    SuspendedView(forceFinal: suspension.devicePermanent)
                        .environmentObject(authManager)
                        .environmentObject(draftManager)
                        .environmentObject(addressBook)
                } else if authManager.isAuthenticated && (!authManager.isAnonymous || didSkipAuth) {
                    if suspension.hasChecked {
                        MainTabView()
                            .environmentObject(authManager)
                            .environmentObject(addressBook)
                            .environmentObject(draftManager)
                            .environmentObject(appSettings)
                    } else {
                        // Held for the first suspension answer so a suspended
                        // account never flashes the gallery (2-second cap).
                        ZStack {
                            Color(uiColor: .systemBackground).ignoresSafeArea()
                            ProgressView()
                        }
                    }
                } else {
                    AuthView(onSkip: { didSkipAuth = true })
                        .environmentObject(authManager)
                        .environmentObject(draftManager)
                        .environmentObject(addressBook)
                }
            }
            // Lock text to the system's standard size app-wide, ignoring the user's
            // accessibility "Larger Text" setting — this app's layouts are pixel-tuned
            // and don't tolerate Dynamic Type scaling.
            .dynamicTypeSize(.large)
            .animation(.easeIn(duration: 0.2), value: suspension.hasChecked)
            .task {
                // Never hold the app on the spinner if the server is slow or offline.
                try? await Task.sleep(for: .seconds(2))
                suspension.markChecked()
            }
            // A suspension can land while the app is backgrounded (the 3rd complaint),
            // so recheck whenever it comes back to the foreground.
            // Get Inspired list + first 20 cards' images: fetched at launch, and again when the
            // app returns to the foreground after 6 hours (the store skips it when fresh).
            .task { await InspireGalleryStore.shared.loadInitial() }
            .onChange(of: scenePhase) {
                guard scenePhase == .active else { return }
                Task { await InspireGalleryStore.shared.loadInitial() }
                Task { await suspension.recheck(force: true) }
                // Cards reported while the app was in the background.
                if let idString = authManager.currentUserID {
                    Task { await CardRestoreService.refreshReported(userID: idString, draftManager: draftManager) }
                }
            }
            .task(id: authManager.currentUserID) {
                if let idString = authManager.currentUserID,
                   let id = UUID(uuidString: idString) {
                    // Ask about suspension FIRST, in parallel with the setup below.
                    // It used to be the last step, so a suspended account saw the
                    // gallery until all the syncing finished.
                    Task { await suspension.recheck(force: true) }
                    if authManager.isAnonymous {
                        UserService.handleNewAnonymousSession(newID: idString)
                    }
                    draftManager.setUser(idString)
                    addressBook.setUser(idString)
                    // Anonymous senders can have reported cards too.
                    await CardRestoreService.refreshReported(userID: idString, draftManager: draftManager)
                    let sessionValid = await UserService.upsertUser(id: id)
                    if !sessionValid {
                        try? await supabase.auth.signOut()
                        return
                    }
                    if !authManager.isAnonymous && !authManager.isEmailVerified {
                        await authManager.refreshSessionAsync()
                    }
                    await suspension.recheck(force: true)
                } else {
                    draftManager.clearUser()
                    addressBook.clearUser()
                    // Signed out: ask about the phone itself, before any account exists.
                    await suspension.recheckDevice()
                }
            }
        }
    }
}

// MARK: - Fresh install Keychain wipe

private func clearKeychainOnFreshInstall() {
    let key = "hasLaunchedBefore"
    guard !UserDefaults.standard.bool(forKey: key) else { return }
    UserDefaults.standard.set(true, forKey: key)
    Task { try? await supabase.auth.signOut() }
}

// MARK: - Custom font registration
// Registers bundled TTFs (burst captions + Greetings overlay script) so Font.custom() can find them.
// The font files must be added to the Xcode project target (Build Phases > Copy Bundle Resources).
// Typical Xcode bundle paths: root of bundle, or inside "fonts" or "Assets/fonts" subfolder.

private func registerCustomFonts() {
    let names = ["Bangers-Regular", "Creepster-Regular", "DancingScript-VariableFont_wght", "BowlbyOneSC-Regular", "SpecialElite-Regular", "CourierPrime-Regular", "LobsterTwo-Regular", "LobsterTwo-Bold", "LobsterTwo-Italic", "LobsterTwo-BoldItalic", "Caprasimo-Regular", "LibreFranklin-Black", "BalooBhaijaan2-ExtraBold", "ComicNeue-Bold"]
    let subdirs: [String?] = [nil, "fonts", "Assets/fonts"]
    for name in names {
        for subdir in subdirs {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: subdir) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
                break
            }
        }
    }
}
