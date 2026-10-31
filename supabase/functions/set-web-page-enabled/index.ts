import { createClient } from "jsr:@supabase/supabase-js@2";

// Turns ONE card's web page on or off (cards.web_page_enabled). Off = the card's
// page shows "The sender has chosen not to share this card on the web" and
// replies, reactions, opens and link extension stop. Never changes expires_at,
// and never deletes anything: turning it back on restores the page.
// Only the card's sender can call it. Body: { cardID: string, enabled: boolean }.
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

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
    if (typeof body.enabled !== "boolean") return json({ error: "enabled required" }, 400);
    const cardID = typeof body.cardID === "string" ? body.cardID.toLowerCase() : "";
    if (!UUID_RE.test(cardID)) return json({ error: "invalid" }, 400);

    const { data: card } = await supabase
      .from("cards")
      .select("id, sender_id")
      .eq("id", cardID)
      .maybeSingle();
    if (!card) return json({ status: "not_found" });
    if (card.sender_id !== user.id) return json({ error: "unauthorized" }, 403);

    const { error } = await supabase
      .from("cards")
      .update({ web_page_enabled: body.enabled })
      .eq("id", card.id);
    if (error) {
      console.error("set-web-page-enabled update error:", error);
      return json({ error: "update_failed" }, 500);
    }
    return json({ status: "ok" });
  } catch (err) {
    console.error("set-web-page-enabled error:", err);
    return json({ error: "Internal server error" }, 500);
  }
});

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
