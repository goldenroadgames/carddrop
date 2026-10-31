import Foundation
import Supabase

// A sent card's web page: whether the sender has hidden it (cards.web_page_enabled)
// and when its link expires (cards.expires_at). Hiding never changes the expiry.
enum CardWebPageService {

    struct State {
        var enabled: Bool
        var expiresAt: Date?
    }

    private struct StateRow: Decodable {
        let web_page_enabled: Bool?
        let expires_at: Date?
    }

    /// Falls back to "on, no known expiry" if the lookup fails.
    static func fetchState(for cardID: UUID) async -> State {
        let row = try? await supabase
            .from("cards")
            .select("web_page_enabled, expires_at")
            .eq("id", value: cardID.uuidString)
            .single()
            .execute()
            .value as StateRow
        return State(enabled: row?.web_page_enabled ?? true, expiresAt: row?.expires_at)
    }

    private struct SetBody: Encodable { let cardID: String; let enabled: Bool }

    /// Turns the card's web page on or off (set-web-page-enabled). False if the call failed.
    static func setEnabled(_ enabled: Bool, cardID: UUID) async -> Bool {
        do {
            try await supabase.functions.invoke(
                "set-web-page-enabled",
                options: FunctionInvokeOptions(body: SetBody(cardID: cardID.uuidString.lowercased(), enabled: enabled))
            )
            return true
        } catch {
            return false
        }
    }

    private struct ReviveBody: Encodable { let cardID: String }
    private struct ReviveResponse: Decodable { let status: String? }

    /// Makes an expired link live again (revive-card-link, owner only). True only if
    /// the server says it did.
    static func reviveLink(cardID: UUID) async -> Bool {
        do {
            let response: ReviveResponse = try await supabase.functions.invoke(
                "revive-card-link",
                options: FunctionInvokeOptions(body: ReviveBody(cardID: cardID.uuidString.lowercased()))
            )
            return response.status == "ok"
        } catch {
            return false
        }
    }
}
