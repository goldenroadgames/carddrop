import Foundation
import Supabase

enum CardRestoreService {

    private struct ReportedRow: Decodable { let id: UUID }

    /// Loads which of this user's cards were reported, so the lists can hide
    /// them. Keeps the previous answer if the fetch fails.
    static func refreshReported(userID: String, draftManager: DraftManager) async {
        guard !userID.isEmpty else { return }
        guard let rows = try? await supabase
            .from("cards")
            .select("id")
            .eq("sender_id", value: userID)
            .filter("reported_at", operator: "not.is", value: "null")
            .execute()
            .value as [ReportedRow]
        else { return }
        let ids = Set(rows.map { $0.id })
        await MainActor.run { draftManager.reportedCardIDs = ids }
    }
}
