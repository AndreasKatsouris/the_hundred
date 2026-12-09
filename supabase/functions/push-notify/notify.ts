// Message building for push-notify: who to tell and what to say. Kept apart from index.ts so it can be tested.
// Structural stand-in for SupabaseClient, so this file has no network import (and tests run offline).
// deno-lint-ignore no-explicit-any
export type Db = { from(table: string): any };

export const APP = "https://andreaskatsouris.github.io/the_hundred/";

export type Rec = Record<string, unknown>;
export interface Msg { title: string; body: string; url: string; tag: string }

// Formatted by hand so the text does not depend on the runtime's locale data. "2026-12-06" -> "Sun 6 Dec"
const DOW = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const day = (d: string) => { const t = new Date(d + "T12:00:00Z"); return `${DOW[t.getUTCDay()]} ${t.getUTCDate()} ${MON[t.getUTCMonth()]}`; };
const hhmm = (t: string) => String(t || "").slice(0, 5);
export const EMOJI: Record<string, string> = { fire: "🔥", clap: "👏", flag: "⛳", haha: "😂", ouch: "😬", beer: "🍺" };
const join = (names: string[]) => names.length < 2 ? names.join("") : names.slice(0, -1).join(", ") + " & " + names[names.length - 1];

export function sameSecret(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let x = 0;
  for (let i = 0; i < a.length; i++) x |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return x === 0;
}

async function names(db: Db, ids: string[]): Promise<Record<string, string>> {
  const out: Record<string, string> = {};
  if (!ids.length) return out;
  const { data } = await db.from("profiles").select("id, display_name").in("id", ids);
  for (const p of data ?? []) out[p.id] = (p.display_name || "").trim() || "A mate";
  return out;
}

// First caller wins; later inserts with the same key within a day send nothing.
export async function claim(db: Db, key: string): Promise<boolean> {
  const { data, error } = await db.from("push_log").upsert({ key }, { onConflict: "key", ignoreDuplicates: true }).select("key");
  if (error) { console.error("push_log", error.message); return true; }
  return (data ?? []).length > 0;
}

// Work out who to tell and what to say. Returns null when nothing should be sent.
export async function build(db: Db, table: string, r: Rec): Promise<{ league: string; actor: string; only?: string[]; key: string; msg: Msg } | null> {
  if (table === "bookings") {
    const b = r as { id: string; league_id: string; owner_id: string; course_name: string; play_on: string; tee_time: string; spots: number; is_open: boolean };
    const n = await names(db, [b.owner_id]);
    const { count } = await db.from("booking_players").select("user_id", { count: "exact", head: true }).eq("booking_id", b.id);
    const left = Math.max(0, b.spots - (count ?? 1));
    const tail = !b.is_open ? " Invite only." : left ? ` ${left} spot${left === 1 ? "" : "s"} open.` : " The round is full.";
    return {
      league: b.league_id, actor: b.owner_id, key: "b:" + b.id,
      msg: { title: "New round pinned", body: `${n[b.owner_id]} pinned ${b.course_name}, ${day(b.play_on)} at ${hhmm(b.tee_time)}.${tail}`, url: APP + "?b=" + b.id, tag: "b-" + b.id },
    };
  }
  if (table === "matches") {
    const m = r as { id: string; league_id: string; created_by: string; course_name: string | null; played_on: string; side_a: string[]; side_b: string[]; result: string };
    const n = await names(db, [...m.side_a, ...m.side_b, m.created_by]);
    const A = join(m.side_a.map((u) => n[u] ?? "A mate")), B = join(m.side_b.map((u) => n[u] ?? "A mate"));
    const line = m.result === "half" ? `${A} halved with ${B}` : m.result === "a" ? `${A} beat ${B}` : `${B} beat ${A}`;
    const sides = [...m.side_a].sort().join(",") + "|" + [...m.side_b].sort().join(",");
    return {
      league: m.league_id, actor: m.created_by, key: `m:${m.league_id}:${m.played_on}:${sides}:${m.result}`,
      msg: { title: "New match result", body: `${line}${m.course_name ? " at " + m.course_name : ""}.`, url: APP + "?lg=" + m.league_id + "&tab=L", tag: "m-" + m.id },
    };
  }
  if (table === "booking_players") {
    const p = r as { booking_id: string; user_id: string; joined_at: string };
    const { data: b } = await db.from("bookings").select("id, league_id, owner_id, course_name, play_on, spots, created_at").eq("id", p.booking_id).maybeSingle();
    if (!b || p.user_id === b.owner_id) return null;
    // Players added by the owner when pinning are covered by the "new round" alert.
    if (Math.abs(Date.parse(p.joined_at) - Date.parse(b.created_at)) < 15000) return null;
    const { data: ps } = await db.from("booking_players").select("user_id").eq("booking_id", b.id);
    const players = (ps ?? []).map((x: { user_id: string }) => x.user_id as string);
    const left = Math.max(0, b.spots - players.length);
    const n = await names(db, [p.user_id]);
    return {
      league: b.league_id, actor: p.user_id, only: players, key: `j:${b.id}:${p.user_id}`,
      msg: { title: "Your round is filling up", body: `${n[p.user_id]} joined ${b.course_name}, ${day(b.play_on)}. ${left ? left + " spot" + (left === 1 ? "" : "s") + " left." : "The round is full."}`, url: APP + "?b=" + b.id, tag: "b-" + b.id },
    };
  }
  if (table === "reactions") {
    const x = r as { round_id: string | null; match_id: string | null; user_id: string; emoji: string };
    const e = EMOJI[x.emoji];
    if (!e) return null;
    const n = await names(db, [x.user_id]);
    const who = n[x.user_id] ?? "A mate";
    if (x.round_id) {
      const { data: rd } = await db.from("rounds").select("id, league_id, user_id, course_name, points").eq("id", x.round_id).maybeSingle();
      if (!rd || rd.user_id === x.user_id) return null;
      return {
        league: rd.league_id, actor: x.user_id, only: [rd.user_id], key: `x:${rd.id}:${x.user_id}`,
        msg: { title: `${who} reacted ${e}`, body: `${who} reacted ${e} to your ${rd.points} pts at ${rd.course_name}.`, url: APP + "?lg=" + rd.league_id + "&tab=L", tag: "x-" + rd.id },
      };
    }
    const { data: m } = await db.from("matches").select("id, league_id, course_name, side_a, side_b, result").eq("id", x.match_id).maybeSingle();
    if (!m) return null;
    const players = [...m.side_a, ...m.side_b].filter((u: string) => u !== x.user_id);
    if (!players.length) return null;
    return {
      league: m.league_id, actor: x.user_id, only: players, key: `x:${m.id}:${x.user_id}`,
      msg: { title: `${who} reacted ${e}`, body: `${who} reacted ${e} to your match${m.course_name ? " at " + m.course_name : ""}.`, url: APP + "?lg=" + m.league_id + "&tab=L", tag: "x-" + m.id },
    };
  }
  return null;
}
