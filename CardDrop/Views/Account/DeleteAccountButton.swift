import SwiftUI
import Combine
import Supabase

/// State and work for account deletion, owned by the screen that shows the
/// button (Profile, Suspended) so the dialogs can be attached to a
/// screen-sized view; an overlay on the small button itself would be clipped.
@MainActor
final class DeleteAccountFlow: ObservableObject {
    @Published var showConfirm = false
    @Published var showSure = false
    @Published var isDeleting = false
    @Published var showFailed = false

    func deleteAccount(authManager: AuthManager, draftManager: DraftManager, addressBook: AddressBookManager) async {
        isDeleting = true
        defer { isDeleting = false }

        var appleCode: String? = nil
        if authManager.isAppleAccount {
            appleCode = await authManager.requestAppleAuthorizationCode()
            if appleCode == nil {
                // Cancelled or failed at the Apple prompt: don't delete.
                showFailed = true
                return
            }
        }

        guard await AccountDeleteService.delete(appleAuthorizationCode: appleCode) else {
            showFailed = true
            return
        }

        draftManager.clearAllData()
        addressBook.clearAllData()
        // The login no longer exists server-side, so clear the local session
        // without asking the server to revoke it.
        try? await supabase.auth.signOut(scope: .local)
    }
}


/// "Delete Account" with its confirmation, Apple re-authorization (Apple
/// accounts only, so the server can revoke the grant), progress and failure
/// handling. On success the local data is wiped and the user is signed out.
/// Used on Profile and on the suspended-account screen.
struct DeleteAccountButton: View {
    @ObservedObject var flow: DeleteAccountFlow

    var body: some View {
        Button(role: .destructive) {
            flow.showConfirm = true
        } label: {
            Text(flow.isDeleting ? "Deleting…" : "Delete Account")
        }
        .disabled(flow.isDeleting)
    }
}

/// The confirmation and failure dialogs for `DeleteAccountButton`. Apply to a
/// screen-sized container on any screen that shows the button.
private struct DeleteAccountDialogs: ViewModifier {
    @EnvironmentObject var authManager: AuthManager
    @EnvironmentObject var draftManager: DraftManager
    @EnvironmentObject var addressBook: AddressBookManager
    @ObservedObject var flow: DeleteAccountFlow

    func body(content: Content) -> some View {
        content
            .appDialog(
                "Delete Account?",
                isPresented: $flow.showConfirm,
                message: "This permanently deletes your account, your cards and their shared links, and your saved addresses. Cannot be undone.",
                actions: [
                    AppDialogAction("Delete Account") { flow.showSure = true },
                    AppDialogAction("Cancel", .secondary)
                ]
            )
            // Second confirmation: nothing is deleted until this one's Delete Account.
            .appDialog(
                "Are you sure?",
                isPresented: $flow.showSure,
                message: "Your account will be permanently deleted.",
                actions: [
                    AppDialogAction("Delete Account") {
                        Task { await flow.deleteAccount(authManager: authManager, draftManager: draftManager, addressBook: addressBook) }
                    },
                    AppDialogAction("Cancel", .secondary)
                ]
            )
            .appDialog(
                "Couldn't Delete Account",
                isPresented: $flow.showFailed,
                message: "Check your connection and try again. Your account has not been fully deleted.",
                dismissOnBackdrop: true,
                actions: [AppDialogAction("OK")]
            )
    }
}

extension View {
    func deleteAccountDialogs(_ flow: DeleteAccountFlow) -> some View {
        modifier(DeleteAccountDialogs(flow: flow))
    }
}
