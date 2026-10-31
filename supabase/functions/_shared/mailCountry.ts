import type { SupabaseClient } from "jsr:@supabase/supabase-js@2";

// Which countries a postcard may be mailed to or from. zz_config.mail_allowed_countries
// is a comma-separated list of two-letter codes; missing or empty = US only.
// Checked BEFORE anything that costs money (Lob address verification, OpenAI
// moderation, Stripe), and again just before the Lob postcard call.

const US_NAMES = new Set(["us", "usa", "u.s.", "u.s.a.", "united states", "united states of america"]);

export const NOT_SUPPORTED_DETAIL = "We can only mail postcards to addresses in the United States right now.";

// Two-letter code for a stored country value. Blank means US (the app's default);
// US spellings map to US; any other two letters are taken as a code. Anything
// else ("Canada", "Deutschland") returns null, which is never allowed.
export function countryCode(value: string | null | undefined): string | null {
  const v = (value ?? "").trim();
  if (v === "") return "US";
  if (/^[A-Za-z]{2}$/.test(v)) return v.toUpperCase();
  return US_NAMES.has(v.toLowerCase()) ? "US" : null;
}

export async function allowedMailCountries(supabase: SupabaseClient): Promise<string[]> {
  const { data } = await supabase
    .from("zz_config")
    .select("value")
    .eq("key", "mail_allowed_countries")
    .maybeSingle();
  const codes = String(data?.value ?? "")
    .split(",")
    .map((c) => c.trim().toUpperCase())
    .filter((c) => /^[A-Z]{2}$/.test(c));
  return codes.length > 0 ? codes : ["US"];
}

// The first stored country value that may not be mailed to or from, or null
// when every one is allowed.
export async function firstUnsupportedCountry(
  supabase: SupabaseClient,
  values: (string | null | undefined)[],
): Promise<string | null> {
  const allowed = await allowedMailCountries(supabase);
  for (const value of values) {
    const code = countryCode(value);
    if (code === null || !allowed.includes(code)) return String(value ?? "");
  }
  return null;
}
