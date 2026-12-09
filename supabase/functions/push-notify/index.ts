// Supabase Edge Function: push-notify.
// Called by the notify_push() database trigger (pg_net) after a round is pinned (bookings),
// a match is logged (matches), someone joins a pinned round (booking_players) or someone
// reacts to a round or match (reactions: only the player(s) on it are told).
// Sends a phone push to the other league members who switched alerts on.
//
// Deploy with JWT verification OFF (the database calls it, authenticated by a shared secret):
//   supabase functions deploy push-notify --no-verify-jwt
// Secrets: VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, PUSH_WEBHOOK_SECRET (same value as the Vault
// secret push_webhook_secret). Optional: VAPID_SUBJECT (defaults to the app URL).
//
// GET returns { publicKey } so the app can subscribe without the key being hard-coded.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { sendPush, Sub, Vapid } from "./webpush.ts";
import { APP, build, claim, Rec, sameSecret } from "./notify.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const vapid: Vapid = {
    publicKey: Deno.env.get("VAPID_PUBLIC_KEY") ?? "",
    privateKey: Deno.env.get("VAPID_PRIVATE_KEY") ?? "",
    subject: Deno.env.get("VAPID_SUBJECT") ?? APP,
  };
  if (req.method === "GET") return vapid.publicKey ? json({ publicKey: vapid.publicKey }) : json({ error: "not set up" }, 503);
  if (req.method !== "POST") return json({ error: "method" }, 405);
  if (!sameSecret(req.headers.get("x-push-secret") ?? "", Deno.env.get("PUSH_WEBHOOK_SECRET") ?? "")) return json({ error: "auth" }, 401);
  if (!vapid.publicKey || !vapid.privateKey) return json({ error: "vapid keys missing" }, 503);

  let ev: { table?: string; record?: Rec };
  try { ev = await req.json(); } catch { return json({ error: "body" }, 400); }
  if (!ev.table || !ev.record) return json({ error: "body" }, 400);

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const plan = await build(db, ev.table, ev.record);
  if (!plan) return json({ sent: 0, skipped: "n/a" });
  if (!(await claim(db, plan.key))) return json({ sent: 0, skipped: "duplicate" });
  // Housekeeping: dedupe keys only need to live a day.
  await db.from("push_log").delete().lt("sent_at", new Date(Date.now() - 86400000).toISOString());

  const [{ data: league }, { data: mem }] = await Promise.all([
    db.from("leagues").select("name").eq("id", plan.league).maybeSingle(),
    db.from("league_members").select("user_id").eq("league_id", plan.league),
  ]);
  let to = (mem ?? []).map((x) => x.user_id as string).filter((u) => u !== plan.actor);
  if (plan.only) to = to.filter((u) => plan.only!.includes(u));
  if (!to.length) return json({ sent: 0 });

  const { data: subs } = await db.from("push_subscriptions").select("id, user_id, endpoint, p256dh, auth").in("user_id", to);
  const payload = { ...plan.msg, league: league?.name ?? "" };
  let sent = 0;
  const dead: string[] = [], ok: string[] = [];
  await Promise.all((subs ?? []).map(async (s) => {
    try {
      const r = await sendPush(s as Sub, payload, vapid, { topic: plan.msg.tag });
      if (r.status === 404 || r.status === 410) dead.push(s.id);
      else if (r.ok) { sent++; ok.push(s.id); }
      else console.error("push", r.status, (await r.text()).slice(0, 200));
    } catch (e) { console.error("push", String(e)); }
  }));
  if (dead.length) await db.from("push_subscriptions").delete().in("id", dead);
  if (ok.length) await db.from("push_subscriptions").update({ last_ok_at: new Date().toISOString() }).in("id", ok);
  return json({ sent, removed: dead.length });
});
