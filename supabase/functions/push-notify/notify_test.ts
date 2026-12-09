// Run: deno test supabase/functions/push-notify/
import { build, claim, sameSecret } from "./notify.ts";
import { encrypt, vapidHeader, b64u, unb64u } from "./webpush.ts";

type Row = Record<string, unknown>;
// Tiny stand-in for the supabase-js query builder: enough for the calls notify.ts makes.
function fakeDb(tables: Record<string, Row[]>) {
  return {
    from(t: string) {
      let rows = [...(tables[t] ??= [])];
      let head = false, upsertRow: Row | null = null, single = false;
      const q: Record<string, unknown> = {
        select(_c?: string, o?: { head?: boolean }) { head = !!o?.head; return q; },
        eq(c: string, v: unknown) { rows = rows.filter((r) => r[c] === v); return q; },
        in(c: string, v: unknown[]) { rows = rows.filter((r) => v.includes(r[c])); return q; },
        maybeSingle() { single = true; return q; },
        upsert(r: Row) { upsertRow = r; return q; },
        then(res: (x: unknown) => unknown) {
          if (upsertRow) {
            const dup = tables[t].some((x) => x.key === upsertRow!.key);
            if (!dup) tables[t].push(upsertRow);
            return Promise.resolve(res({ data: dup ? [] : [upsertRow], error: null }));
          }
          if (head) return Promise.resolve(res({ count: rows.length, data: null }));
          return Promise.resolve(res({ data: single ? rows[0] ?? null : rows, error: null }));
        },
      };
      return q;
    },
  } as never;
}

const A = "a", B = "b", C = "c", L = "L1";
const base = () => ({
  profiles: [{ id: A, display_name: "Andreas" }, { id: B, display_name: "Andy" }, { id: C, display_name: "" }],
  bookings: [{ id: "bk", league_id: L, owner_id: B, course_name: "Fancourt Links", play_on: "2026-12-06", spots: 4, created_at: "2026-12-04T07:00:00Z" }],
  booking_players: [{ booking_id: "bk", user_id: B }],
  push_log: [] as Row[],
});
const eq = (a: unknown, b: unknown) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`\n${JSON.stringify(a)}\n!=\n${JSON.stringify(b)}`); };

Deno.test("pinned round", async () => {
  const p = await build(fakeDb(base()), "bookings", { id: "bk", league_id: L, owner_id: B, course_name: "Fancourt Links", play_on: "2026-12-06", tee_time: "07:30:00", spots: 4, is_open: true });
  eq(p!.actor, B);
  eq(p!.msg.body, "Andy pinned Fancourt Links, Sun 6 Dec at 07:30. 3 spots open.");
  eq(p!.msg.url, "https://andreaskatsouris.github.io/the_hundred/?b=bk");
});

Deno.test("invite-only round", async () => {
  const p = await build(fakeDb(base()), "bookings", { id: "bk", league_id: L, owner_id: B, course_name: "Fancourt Links", play_on: "2026-12-06", tee_time: "07:30", spots: 4, is_open: false });
  eq(p!.msg.body.endsWith("Invite only."), true);
});

Deno.test("match result, pairs, blank name falls back", async () => {
  const p = await build(fakeDb(base()), "matches", { id: "m1", league_id: L, created_by: A, course_name: "Leopard Creek", played_on: "2026-12-03", side_a: [A, C], side_b: [B, "zz"], result: "b" });
  eq(p!.msg.body, "Andy & A mate beat Andreas & A mate at Leopard Creek.");
  eq(p!.msg.url, "https://andreaskatsouris.github.io/the_hundred/?lg=L1&tab=L");
  const h = await build(fakeDb(base()), "matches", { id: "m2", league_id: L, created_by: A, course_name: null, played_on: "2026-12-03", side_a: [A], side_b: [B], result: "half" });
  eq(h!.msg.body, "Andreas halved with Andy.");
});

Deno.test("join: owner and players told, joiner excluded; roster at pin time skipped", async () => {
  const t = base();
  t.booking_players.push({ booking_id: "bk", user_id: A });
  const p = await build(fakeDb(t), "booking_players", { booking_id: "bk", user_id: A, joined_at: "2026-12-04T09:00:00Z" });
  eq(p!.actor, A); eq(p!.only, [B, A]);
  eq(p!.msg.body, "Andreas joined Fancourt Links, Sun 6 Dec. 2 spots left.");
  eq(await build(fakeDb(t), "booking_players", { booking_id: "bk", user_id: A, joined_at: "2026-12-04T07:00:03Z" }), null);
  eq(await build(fakeDb(t), "booking_players", { booking_id: "bk", user_id: B, joined_at: "2026-12-04T09:00:00Z" }), null);
});

Deno.test("reaction on a round: only the player is told, own round skipped", async () => {
  const t = { ...base(), rounds: [{ id: "r1", league_id: L, user_id: A, course_name: "Blair Atholl", points: 37 }] };
  const p = await build(fakeDb(t), "reactions", { round_id: "r1", match_id: null, user_id: B, emoji: "fire" });
  eq(p!.only, [A]); eq(p!.actor, B); eq(p!.key, "x:r1:b");
  eq(p!.msg.title, "Andy reacted 🔥");
  eq(p!.msg.body, "Andy reacted 🔥 to your 37 pts at Blair Atholl.");
  eq(await build(fakeDb(t), "reactions", { round_id: "r1", match_id: null, user_id: A, emoji: "fire" }), null);
  eq(await build(fakeDb(t), "reactions", { round_id: "r1", match_id: null, user_id: B, emoji: "nope" }), null);
});

Deno.test("reaction on a match: the players minus the reactor", async () => {
  const t = { ...base(), matches: [{ id: "m1", league_id: L, course_name: null, side_a: [A, C], side_b: [B, "zz"], result: "a" }] };
  const p = await build(fakeDb(t), "reactions", { round_id: null, match_id: "m1", user_id: B, emoji: "haha" });
  eq(p!.only, [A, C, "zz"]);
  eq(p!.msg.body, "Andy reacted 😂 to your match.");
});

Deno.test("dedupe: first claim wins", async () => {
  const db = fakeDb(base());
  eq(await claim(db, "m:x"), true);
  eq(await claim(db, "m:x"), false);
});

Deno.test("secret compare", () => {
  eq(sameSecret("abc", "abc"), true); eq(sameSecret("abc", "abd"), false); eq(sameSecret("", ""), false);
});

Deno.test("encrypt + VAPID round trip", async () => {
  const ua = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]) as CryptoKeyPair;
  const uaPub = new Uint8Array(await crypto.subtle.exportKey("raw", ua.publicKey));
  const auth = crypto.getRandomValues(new Uint8Array(16));
  const sub = { endpoint: "https://web.push.apple.com/abc", p256dh: b64u(uaPub), auth: b64u(auth) };
  const body = await encrypt(sub, new TextEncoder().encode("hello"));
  eq(body.length, 16 + 4 + 1 + 65 + 5 + 1 + 16);
  const vk = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
  const jwk = await crypto.subtle.exportKey("jwk", vk.privateKey);
  const pub = b64u(await crypto.subtle.exportKey("raw", vk.publicKey));
  const h = await vapidHeader(sub.endpoint, { publicKey: pub, privateKey: jwk.d!, subject: "https://x.test/" });
  const [a, b, s] = h.slice(8, h.indexOf(",")).split(".");
  eq(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, vk.publicKey, unb64u(s) as BufferSource, new TextEncoder().encode(a + "." + b)), true);
  eq(JSON.parse(new TextDecoder().decode(unb64u(b))).aud, "https://web.push.apple.com");
});
