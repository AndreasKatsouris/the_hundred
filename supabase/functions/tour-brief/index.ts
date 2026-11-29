// Supabase Edge Function: tour-brief. Needs the secret ANTHROPIC_API_KEY. JWT verification stays ON.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const ORIGIN = "https://andreaskatsouris.github.io";
const DAILY_LIMIT = 5;
const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

const SYSTEM = `You write a short, friendly trip brief for a group of golfers, from a plan you are given as JSON.
Rules:
- Use ONLY the facts in the JSON. Do not invent fees, clubhouse facilities, course details, weather, road conditions, closures or distances.
- You may add brief, general, clearly hedged tips (for example "check the club's dress code", "early starts suit winter daylight").
- Do not mention prices at all.
- South African English. Plain text only: no markdown, no bullet symbols, no headings, no em dashes.
- 3 short paragraphs at most, 150 words maximum in total. First paragraph: the shape of the trip. Second: the key day or the hardest drive. Third: one thing to confirm before booking.`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const authHeader = req.headers.get("Authorization") ?? "";
  const userClient = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: authHeader } } });
  const { data: u } = await userClient.auth.getUser();
  if (!u?.user) return json({ error: "auth" }, 401);

  let body: unknown;
  try { body = await req.json(); } catch { return json({ error: "body" }, 400); }
  const plan = JSON.stringify(body);
  if (plan.length > 6000) return json({ error: "too large" }, 413);

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const day = new Date().toLocaleDateString("en-CA", { timeZone: "Africa/Johannesburg" });
  const { data: row } = await admin.from("tour_brief_usage").select("n").eq("user_id", u.user.id).eq("day", day).maybeSingle();
  if ((row?.n ?? 0) >= DAILY_LIMIT) return json({ error: "limit" }, 429);

  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": Deno.env.get("ANTHROPIC_API_KEY")!, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({ model: "claude-sonnet-5", max_tokens: 500, system: SYSTEM, messages: [{ role: "user", content: plan }] }),
  });
  if (!r.ok) return json({ error: "upstream" }, 502);
  const out = await r.json();
  const text = (out?.content ?? []).filter((c: { type: string }) => c.type === "text").map((c: { text: string }) => c.text).join("\n").trim();
  if (!text) return json({ error: "empty" }, 502);

  await admin.from("tour_brief_usage").upsert({ user_id: u.user.id, day, n: (row?.n ?? 0) + 1 }, { onConflict: "user_id,day" });
  return json({ text });
});
