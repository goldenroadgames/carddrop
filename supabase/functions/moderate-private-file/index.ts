import { createClient } from "jsr:@supabase/supabase-js@2";
import { moderateContent } from "../_shared/moderation.ts";

// Content check for ONE private print-scale file ({userId}/{cardId}_full.jpg or
// _before_full.jpg in the card-private bucket). send-card no longer checks these at
// send time (they are never public); the admin marketing tool calls this just before
// it copies them to the public marketing-cards bucket. Called by the admin web app's
// server code with the SERVICE ROLE key; nothing else may call it.
// Body: { path }. Reply: { status: "clean" | "flagged" | "missing" } or { status: "error" }.
// Records no strike and no content block: a flag only stops the marketing copy.
const PATH_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(_full|_before_full)\.jpg$/;
const BUCKET = "card-private";

Deno.serve(async (req) => {
  try {
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const given = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
    if (!given || given !== serviceKey) return json({ status: "error", error: "unauthorized" }, 401);

    const { path } = await req.json().catch(() => ({}));
    if (typeof path !== "string" || !PATH_RE.test(path)) return json({ status: "error", error: "invalid" }, 400);

    const supabase = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const slash = path.indexOf("/");
    const folder = path.slice(0, slash);
    const name = path.slice(slash + 1);

    // Does the file exist? (Older cards have no _full / _before_full.)
    const { data: found, error: listError } = await supabase.storage
      .from(BUCKET)
      .list(folder, { limit: 100, search: name });
    if (listError) {
      console.error("moderate-private-file list error:", listError.message);
      return json({ status: "error" }, 500);
    }
    if (!(found ?? []).some((o) => o.name === name && o.id !== null)) return json({ status: "missing" });

    const { data: signed, error: signError } = await supabase.storage.from(BUCKET).createSignedUrl(path, 600);
    if (signError || !signed?.signedUrl) {
      console.error("moderate-private-file sign error:", signError?.message);
      return json({ status: "error" }, 500);
    }

    const verdict = await moderateContent(supabase, {
      imageUrls: [{ url: signed.signedUrl, key: path }],
      blocklist: false,
    });
    if (verdict.status === "error") return json({ status: "error" }, 503);
    if (verdict.status === "flagged") {
      console.error("moderate-private-file: flagged", path);
      return json({ status: "flagged" });
    }
    return json({ status: "clean" });
  } catch (err) {
    console.error("moderate-private-file error:", err);
    return json({ status: "error" }, 500);
  }
});

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}
