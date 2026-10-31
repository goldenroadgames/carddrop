import { createClient } from "jsr:@supabase/supabase-js@2";

// The sender chose to make an expired card's web page live again (from the Sent
// Card sheet's "View Digital Postcard"). Sets expires_at to now + card_link_days
// (zz_config, default 90), never shortening a later date. Only the card's sender
// can call it, and only for a card that is live otherwise: not deleted, reported,
// on legal hold, or hidden by the sender (turn the web page on first). It is a
// real authenticated call on purpose: the page's ?mode=app is just text in a
// link and must never be able to revive a card.
// Body: { cardID }. Answers { status: "ok", expiresAt } or { status: "unavailable" }.
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DEFAULT_LINK_DAYS = 90;
const DAY_MS = 24 * 60 * 60 * 1000;

Deno.serve(async (req) => {
  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { auth: { persistSession: false, autoRefreshToken: false } },
    );

    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "unauthorized" }, 401);
    const { data: { user }, error: authError } = await supabase.auth.getUser(authHeader.replace("Bearer ", ""));
    if (authError || !user) return json({ error: "unauthorized" }, 401);

    const body = await req.json().catch(() => ({}));
    const cardID = typeof body.cardID === "string" ? body.cardID.toLowerCase() : "";
    if (!UUID_RE.test(cardID)) return json({ error: "invalid" }, 400);

    const { data: card } = await supabase
      .from("cards")
      .select("sender_id, deleted_at, reported_at, legal_hold, web_page_enabled, expires_at")
      .eq("id", cardID)
      .maybeSingle();
    if (!card || card.sender_id !== user.id) return json({ status: "unavailable" });
    if (card.deleted_at || card.reported_at || card.legal_hold || card.web_page_enabled === false) {
      return json({ status: "unavailable" });
    }

    const { data: cfg } = await supabase
      .from("zz_config")
      .select("value")
      .eq("key", "card_link_days")
      .maybeSingle();
    const parsed = parseInt(cfg?.value ?? "", 10);
    const days = parsed > 0 ? parsed : DEFAULT_LINK_DAYS;
    const target = Date.now() + days * DAY_MS;

    let expiresAt: string | null = card.expires_at;
    if (!card.expires_at || target > new Date(card.expires_at).getTime()) {
      expiresAt = new Date(target).toISOString();
      const { error } = await supabase
        .from("cards")
        .update({ expires_at: expiresAt })
        .eq("id", cardID);
      if (error) {
        console.error("revive-card-link update error:", error.message);
        return json({ error: "update_failed" }, 500);
      }
    }
    return json({ status: "ok", expiresAt });
  } catch (err) {
    console.error("revive-card-link error:", err);
    return json({ error: "Internal server error" }, 500);
  }
});

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
