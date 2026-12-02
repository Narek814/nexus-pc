// node --test: delete-account for Sign in with Apple users (E7-3).
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  APPLE_REAUTH_METHODS, createHandler, GoTrueApi, type AuthApi, type AuthUser,
} from "../../supabase/functions/delete-account/index.ts";
import {
  APPLE_REVOKE_URL, APPLE_TOKEN_URL, hasAppleIdentity, readLimited, revokeWithCode, SIWA_SECRET_TTL_SEC, siwaClientSecret,
  siwaKeyFromEnv, type SiwaKey,
} from "../../supabase/functions/_shared/apple_auth.ts";
import { captureConsole, deps, FakeDb, NOW, post, USER_A } from "./_helpers.ts";

const b64u = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
const jwtOf = (claims: Record<string, unknown>) => `${b64u({ alg: "HS256", typ: "JWT" })}.${b64u(claims)}.c2ln`;
const fromB64u = (s: string) => JSON.parse(Buffer.from(s, "base64url").toString("utf8"));

// Test-only key, generated per run (never in the repository).
const KP = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const DER = Buffer.from(await crypto.subtle.exportKey("pkcs8", KP.privateKey)).toString("base64");
const PEM = `-----BEGIN PRIVATE KEY-----\n${DER.match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----\n`;
const ENV: Record<string, string | undefined> = {
  APPLE_TEAM_ID: "ABCDE12345", APPLE_SIWA_KEY_ID: "KEY1234567", APPLE_BUNDLE_ID: "com.example.nexus",
  APPLE_SIWA_PRIVATE_KEY_P8: PEM,
};
const SIWA = (await siwaKeyFromEnv((n) => ENV[n]))!;

const CODE = "c0de.AppleOneTime-abc_123";
const REFRESH = "r.apple-refresh-token-SECRET";
const ACCESS = "a.apple-access-token-SECRET";

const fresh = (method: string, age = 10) => jwtOf({ sub: USER_A, iat: NOW - age, amr: [{ method, timestamp: NOW - age }] });

type Seen = { url: string; form: URLSearchParams; init: RequestInit };
function appleFetch(token: () => Response | Promise<Response>, revoke: () => Response | Promise<Response>) {
  const seen: Seen[] = [];
  const f = (async (url: string, init: RequestInit) => {
    seen.push({ url, form: new URLSearchParams(String(init.body)), init });
    if (url === APPLE_TOKEN_URL) return token();
    if (url === APPLE_REVOKE_URL) return revoke();
    throw new Error("unexpected host");
  }) as unknown as typeof fetch;
  return { f, seen };
}
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status });
const APPLE_SUB = "001234.0123456789abcdef0123456789abcdef.1234";
const idTok = (over: Record<string, unknown> = {}) => jwtOf({ iss: "https://appleid.apple.com", aud: "com.example.nexus",
  sub: APPLE_SUB, iat: NOW - 1, exp: NOW + 600, ...over });
const okToken = () => json({ access_token: ACCESS, refresh_token: REFRESH, id_token: idTok(), token_type: "Bearer", expires_in: 3600 });

class FakeAuth implements AuthApi {
  calls: string[] = [];
  users: Record<string, AuthUser>;
  constructor(users: Record<string, AuthUser>) { this.users = users; }
  async getUser(jwt: string) { this.calls.push("getUser"); return this.users[jwt] ?? null; }
  async deleteUser(id: string) { this.calls.push("delete:" + id); }
}

function setup(o: { jwt: string; apple?: boolean; appleLast?: number | null; last?: number; sub?: boolean; siwa?: SiwaKey | null;
  fetch?: ReturnType<typeof appleFetch>; useConsole?: boolean } ) {
  const db = new FakeDb({ account_purge: () => "ok", account_subscription_active: () => o.sub ?? false });
  const auth = new FakeAuth({ [o.jwt]: { id: USER_A, lastSignInAt: o.last ?? NOW - 10, hasVerifiedFactor: false, apple: o.apple ?? true,
    appleSub: APPLE_SUB, appleLastSignInAt: o.appleLast === undefined ? NOW - 10 : o.appleLast } });
  const af = o.fetch ?? appleFetch(okToken, () => new Response(null, { status: 200 }));
  const base = deps(db);
  const secLines: string[] = [];
  const d = { ...base, auth, sleep: async () => {}, siwaKey: async () => (o.siwa === undefined ? SIWA : o.siwa),
    fetchFn: af.f, secLog: (l: string) => secLines.push(l) };
  if (o.useConsole) { delete (d as { log?: unknown }).log; delete (d as { secLog?: unknown }).secLog; }
  return { h: createHandler(d), db, auth, seen: af.seen, secLines };
}
const req = (jwt: string, body: unknown = { apple_authorization_code: CODE }) => post(body, { authorization: "Bearer " + jwt });

test("amr method for Apple id_token sign-in is configured as 'oauth'", () => {
  assert.deepEqual([...APPLE_REAUTH_METHODS], ["oauth"]);
});

test("Apple user: sign-in older than 300 s -> 401 reauth.required, no Apple call, no rpc", async () => {
  for (const [jwt, last] of [[fresh("oauth", 301), NOW - 10], [fresh("oauth", 10), NOW - 301]] as const) {
    const s = setup({ jwt, last });
    const r = await s.h(req(jwt));
    assert.equal(r.status, 401);
    assert.deepEqual(await r.json(), { error: "reauth.required" });
    assert.equal(s.seen.length, 0);
    assert.equal(s.db.calls.length, 0);
  }
  // Boundary 300 s is still fresh.
  const jwt = fresh("oauth", 300);
  assert.equal((await setup({ jwt, last: NOW - 300 }).h(req(jwt))).status, 200);
});

test("non-Apple user: fresh oauth amr is not a re-auth (password/otp unchanged)", async () => {
  const jwt = fresh("oauth");
  const s = setup({ jwt, apple: false });
  const r = await s.h(req(jwt, {}));
  assert.equal(r.status, 401);
  assert.equal(s.db.calls.length, 0);
  const pw = fresh("password");
  const p = setup({ jwt: pw, apple: false });
  const ok = await p.h(req(pw, {}));
  assert.equal(ok.status, 200);
  assert.equal(await ok.text(), "{}");
  assert.equal(p.seen.length, 0);
});

test("Apple user, fresh, no code -> 400 apple.code_required before limits; no Apple call", async () => {
  for (const m of ["oauth", "password"]) {
    const jwt = fresh(m);
    const s = setup({ jwt });
    const r = await s.h(req(jwt, {}));
    assert.equal(r.status, 400);
    assert.deepEqual(await r.json(), { error: "apple.code_required" });
    assert.equal(s.db.calls.length, 0);
    assert.equal(s.seen.length, 0);
  }
});

test("Apple user, fresh + code -> token, revoke (refresh_token), then purge and delete; 200 apple_revoke ok", async () => {
  const jwt = fresh("oauth");
  const s = setup({ jwt });
  const r = await s.h(req(jwt));
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), { apple_revoke: "ok" });
  assert.deepEqual(s.seen.map((x) => x.url), [APPLE_TOKEN_URL, APPLE_REVOKE_URL]);
  const [t, v] = s.seen;
  assert.equal(t.init.method, "POST");
  assert.equal((t.init.headers as Record<string, string>)["content-type"], "application/x-www-form-urlencoded");
  assert.deepEqual([...t.form.keys()].sort(), ["client_id", "client_secret", "code", "grant_type"]);
  assert.equal(t.form.get("client_id"), "com.example.nexus");
  assert.equal(t.form.get("code"), CODE);
  assert.equal(t.form.get("grant_type"), "authorization_code");
  assert.deepEqual([...v.form.keys()].sort(), ["client_id", "client_secret", "token", "token_type_hint"]);
  assert.equal(v.form.get("token"), REFRESH);
  assert.equal(v.form.get("token_type_hint"), "refresh_token");
  assert.deepEqual(s.db.names(), ["rate_limit_hit", "rate_limit_hit", "account_subscription_active", "account_purge"]);
  assert.deepEqual(s.auth.calls, ["getUser", "delete:" + USER_A]);
  // Nothing Apple-related reaches the database (refresh token never stored).
  const dbArgs = JSON.stringify(s.db.calls);
  for (const x of [REFRESH, ACCESS, CODE]) assert.ok(!dbArgs.includes(x));
});

test("no refresh_token in Apple answer -> revoke the access_token", async () => {
  const jwt = fresh("oauth");
  const af = appleFetch(() => json({ access_token: ACCESS, token_type: "Bearer", id_token: idTok() }), () => new Response(null, { status: 200 }));
  const s = setup({ jwt, fetch: af });
  assert.deepEqual(await (await s.h(req(jwt))).json(), { apple_revoke: "ok" });
  assert.equal(af.seen[1].form.get("token"), ACCESS);
  assert.equal(af.seen[1].form.get("token_type_hint"), "access_token");
});

test("client secret: ES256, kid, iss=team, sub=client_id, aud=appleid, exp-iat=300, valid signature", async () => {
  const jwt = fresh("oauth");
  const s = setup({ jwt });
  await s.h(req(jwt));
  const secret = s.seen[0].form.get("client_secret")!;
  assert.equal(s.seen[1].form.get("client_secret"), secret);
  const [h, c, sig] = secret.split(".");
  assert.deepEqual(fromB64u(h), { alg: "ES256", kid: "KEY1234567", typ: "JWT" });
  assert.deepEqual(fromB64u(c), { iss: "ABCDE12345", iat: NOW, exp: NOW + 300, aud: "https://appleid.apple.com",
    sub: "com.example.nexus" });
  assert.ok(SIWA_SECRET_TTL_SEC <= 300);
  const okSig = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, KP.publicKey,
    Buffer.from(sig, "base64url"), new TextEncoder().encode(h + "." + c));
  assert.ok(okSig);
  // ECDSA signatures are randomized: same signing input, different signature.
  const again = await siwaClientSecret(SIWA, NOW);
  assert.equal(again.split(".").slice(0, 2).join("."), h + "." + c);
});

test("revoke/token failure (5xx, 4xx, network, bad body) -> still deleted, apple_revoke failed, safe log", async () => {
  const cases: [string, ReturnType<typeof appleFetch>, string][] = [
    ["revoke 503", appleFetch(okToken, () => new Response("err", { status: 503 })), '"stage":"revoke","status":503'],
    ["revoke network", appleFetch(okToken, () => { throw new TypeError("fetch failed " + REFRESH); }), '"stage":"revoke","status":0'],
    ["token 500", appleFetch(() => new Response("x", { status: 500 }), () => new Response(null)), '"stage":"token","status":500'],
    ["token network", appleFetch(() => { throw new TypeError("down"); }, () => new Response(null)), '"stage":"token","status":0'],
    ["token bad body", appleFetch(() => new Response("not json"), () => new Response(null)), '"stage":"token","status":0'],
    ["token no tokens", appleFetch(() => json({ id_token: "x" }), () => new Response(null)), '"stage":"token","status":0'],
  ];
  for (const [name, af, want] of cases) {
    const jwt = fresh("oauth");
    const s = setup({ jwt, fetch: af });
    const r = await s.h(req(jwt));
    assert.equal(r.status, 200, name);
    const body = await r.text();
    assert.deepEqual(JSON.parse(body), { apple_revoke: "failed" }, name);
    assert.ok(s.db.names().includes("account_purge"), name);
    assert.deepEqual(s.auth.calls, ["getUser", "delete:" + USER_A], name);
    assert.equal(s.secLines.length, 1, name);
    assert.ok(s.secLines[0].includes(want), name + " " + s.secLines[0]);
    for (const x of [REFRESH, ACCESS, CODE, jwt, USER_A, "BEGIN PRIVATE KEY", DER.slice(10, 40)]) {
      assert.ok(!s.secLines[0].includes(x) && !body.includes(x), name);
    }
  }
});

test("token 4xx (invalid_grant etc.) -> 400 apple.code_invalid, account NOT deleted, no revoke", async () => {
  for (const st of [400, 401, 403, 429, 499]) {
    const jwt = fresh("oauth");
    const af = appleFetch(() => json({ error: "invalid_grant" }, st), () => new Response(null));
    const s = setup({ jwt, fetch: af });
    const r = await s.h(req(jwt));
    assert.equal(r.status, 400, String(st));
    const body = await r.text();
    assert.deepEqual(JSON.parse(body), { error: "apple.code_invalid" });
    assert.ok(!s.db.names().includes("account_purge"), String(st));
    assert.deepEqual(s.auth.calls, ["getUser"]);
    assert.deepEqual(af.seen.map((x) => x.url), [APPLE_TOKEN_URL]);
    assert.ok(!body.includes(CODE));
  }
  // 5xx at /auth/token is still "delete + failed" (covered above); boundary 500 here too.
  const jwt = fresh("oauth");
  const s = setup({ jwt, fetch: appleFetch(() => new Response("x", { status: 500 }), () => new Response(null)) });
  assert.deepEqual(await (await s.h(req(jwt))).json(), { apple_revoke: "failed" });
});

test("active App Store subscription does not block deletion -> subscription_active true (Apple and password users)", async () => {
  const jwt = fresh("oauth");
  const s = setup({ jwt, sub: true });
  const r = await s.h(req(jwt));
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), { apple_revoke: "ok", subscription_active: true });
  assert.ok(s.db.names().includes("account_purge"));
  assert.deepEqual(s.db.calls.find((c) => c.name === "account_subscription_active")!.args, { p_user_id: USER_A });
  const pw = fresh("password");
  const p = setup({ jwt: pw, apple: false, sub: true });
  assert.deepEqual(await (await p.h(req(pw, {}))).json(), { subscription_active: true });
  // Only a strict true counts.
  for (const v of [null, "true", 1]) {
    const db = new FakeDb({ account_purge: () => "ok", account_subscription_active: () => v });
    const auth = new FakeAuth({ [pw]: { id: USER_A, lastSignInAt: NOW - 10, hasVerifiedFactor: false } });
    const h = createHandler({ ...deps(db), auth, sleep: async () => {} });
    assert.equal(await (await h(req(pw, {}))).text(), "{}");
  }
});

test("Apple user without SIWA config -> 500 before limits, purge and Apple calls", async () => {
  const jwt = fresh("oauth");
  for (const siwa of [null]) {
    const s = setup({ jwt, siwa });
    const r = await s.h(req(jwt));
    assert.equal(r.status, 500);
    assert.equal(s.db.calls.length, 0);
    assert.equal(s.seen.length, 0);
  }
  const db = new FakeDb({});
  const auth = new FakeAuth({ [jwt]: { id: USER_A, lastSignInAt: NOW - 10, hasVerifiedFactor: false, apple: true, appleLastSignInAt: NOW - 10 } });
  assert.equal((await createHandler({ ...deps(db), auth })(req(jwt))).status, 500); // no siwaKey dep
  assert.equal(db.calls.length, 0);
});

test("body: only {} or {apple_authorization_code: string}; malformed code -> 400 bad.request", async () => {
  const jwt = fresh("oauth");
  for (const body of [{ apple_authorization_code: 1 }, { apple_authorization_code: "" },
    { apple_authorization_code: "a b" }, { apple_authorization_code: "x".repeat(1025) },
    { apple_authorization_code: CODE, extra: 1 }, { code: CODE }, [], null]) {
    const s = setup({ jwt });
    const r = await s.h(req(jwt, body));
    assert.equal(r.status, 400, JSON.stringify(body));
    assert.deepEqual(await r.json(), { error: "bad.request" });
    assert.equal(s.auth.calls.length, 0);
    assert.equal(s.seen.length, 0);
  }
});

test("siwaKeyFromEnv: missing / malformed values -> null", async () => {
  for (const over of [{ APPLE_TEAM_ID: undefined }, { APPLE_TEAM_ID: "short" }, { APPLE_SIWA_KEY_ID: "bad id!!!!" },
    { APPLE_BUNDLE_ID: undefined }, { APPLE_BUNDLE_ID: "a/b" }, { APPLE_SIWA_PRIVATE_KEY_P8: undefined },
    { APPLE_SIWA_PRIVATE_KEY_P8: PEM.replace(/[A-Za-z]{10}/, "!!!!!!!!!!") }]) {
    const e = { ...ENV, ...over };
    assert.equal(await siwaKeyFromEnv((n) => e[n]), null, JSON.stringify(Object.keys(over)));
  }
  const esc = { ...ENV, APPLE_SIWA_PRIVATE_KEY_P8: PEM.replace(/\n/g, "\\n") };
  assert.ok(await siwaKeyFromEnv((n) => esc[n]));
});

test("revokeWithCode: only fixed appleid.apple.com hosts, no redirects followed", async () => {
  const af = appleFetch(okToken, () => new Response(null, { status: 200 }));
  assert.deepEqual(await revokeWithCode(af.f, SIWA, CODE, NOW, APPLE_SUB), { kind: "ok" });
  for (const x of af.seen) {
    assert.ok(x.url.startsWith("https://appleid.apple.com/auth/"));
    assert.equal(x.init.redirect, "error");
  }
});

test("GoTrue identities: provider apple -> apple true; null/absent -> false; non-array -> 500 (fail closed)", async () => {
  assert.equal(hasAppleIdentity({ identities: [{ provider: "email" }, { provider: "apple" }] }), true);
  for (const u of [{}, { identities: null }, { identities: [] }, { identities: [{ provider: "email" }, null, "apple", { provider: "Apple" }] }]) {
    assert.equal(hasAppleIdentity(u), false, JSON.stringify(u));
  }
  for (const bad of ["apple", { provider: "apple" }, 1]) assert.throws(() => hasAppleIdentity({ identities: bad }));
  const f = (async () => json({ id: USER_A, identities: [{ provider: "apple" }] })) as unknown as typeof fetch;
  assert.equal((await new GoTrueApi("https://p.example", "s", "a", f).getUser("j.w.t"))!.apple, true);
});

test("default console: one access line + one security line; no code, Apple tokens, secret, PEM, JWT, user id", async () => {
  const jwt = fresh("oauth");
  let secret = "";
  const af = appleFetch(okToken, () => new Response("boom " + REFRESH, { status: 502 }));
  const s = setup({ jwt, fetch: af, useConsole: true });
  const { result, out } = await captureConsole(() => s.h(req(jwt)));
  secret = af.seen[0].form.get("client_secret")!;
  const all = out.map((o) => o.line).join("\n") + (await result.text());
  assert.equal(result.status, 200);
  assert.equal(out.length, 2);
  for (const x of [CODE, REFRESH, ACCESS, secret, secret.split(".")[2], jwt, USER_A, "BEGIN PRIVATE KEY", DER.slice(10, 40)]) {
    assert.ok(!all.includes(x), "leak");
  }
});

test("F1: id_token from Apple must match the user's Apple sub, aud, iss, exp; else 400 code_invalid, no revoke, no delete", async () => {
  const bad: [string, () => Response][] = [
    ["other sub", () => json({ refresh_token: REFRESH, id_token: idTok({ sub: "009999.other.0001" }) })],
    ["wrong aud", () => json({ refresh_token: REFRESH, id_token: idTok({ aud: "com.other.app" }) })],
    ["aud array of 2", () => json({ refresh_token: REFRESH, id_token: idTok({ aud: ["com.example.nexus", "x"] }) })],
    ["wrong iss", () => json({ refresh_token: REFRESH, id_token: idTok({ iss: "https://evil.example" }) })],
    ["expired", () => json({ refresh_token: REFRESH, id_token: idTok({ exp: NOW }) })],
    ["no exp", () => json({ refresh_token: REFRESH, id_token: idTok({ exp: undefined }) })],
    ["no id_token", () => json({ refresh_token: REFRESH })],
    ["garbage id_token", () => json({ refresh_token: REFRESH, id_token: "a.%%%.c" })],
    ["id_token not string", () => json({ refresh_token: REFRESH, id_token: 5 })],
  ];
  for (const [name, tok] of bad) {
    const jwt = fresh("oauth");
    const af = appleFetch(tok, () => new Response(null));
    const s = setup({ jwt, fetch: af });
    const r = await s.h(req(jwt));
    assert.equal(r.status, 400, name);
    assert.deepEqual(await r.json(), { error: "apple.code_invalid" }, name);
    assert.deepEqual(af.seen.map((x) => x.url), [APPLE_TOKEN_URL], name);
    assert.ok(!s.db.names().includes("account_purge"), name);
    assert.deepEqual(s.auth.calls, ["getUser"], name);
  }
  // User without a usable Apple sub -> never matches.
  const jwt = fresh("oauth");
  const db = new FakeDb({ account_purge: () => "ok", account_subscription_active: () => false });
  const auth = new FakeAuth({ [jwt]: { id: USER_A, lastSignInAt: NOW - 10, hasVerifiedFactor: false, apple: true,
    appleSub: null, appleLastSignInAt: NOW - 10 } });
  const af = appleFetch(okToken, () => new Response(null));
  const h = createHandler({ ...deps(db), auth, siwaKey: async () => SIWA, fetchFn: af.f });
  assert.equal((await h(req(jwt))).status, 400);
  assert.equal(af.seen.length, 1);
  assert.ok(!db.names().includes("account_purge"));
  // aud as a one-element array is accepted.
  const ok = setup({ jwt, fetch: appleFetch(() => json({ refresh_token: REFRESH, id_token: idTok({ aud: ["com.example.nexus"] }) }),
    () => new Response(null)) });
  assert.deepEqual(await (await ok.h(req(jwt))).json(), { apple_revoke: "ok" });
});

test("F2: fresh oauth amr but stale Apple identity last_sign_in_at -> 401 reauth.required", async () => {
  for (const appleLast of [NOW - 301, NOW - 4000, null]) {
    const jwt = fresh("oauth");
    const s = setup({ jwt, appleLast });
    const r = await s.h(req(jwt));
    assert.equal(r.status, 401, String(appleLast));
    assert.deepEqual(await r.json(), { error: "reauth.required" });
    assert.equal(s.db.calls.length, 0);
    assert.equal(s.seen.length, 0);
  }
  // Password re-auth of an Apple user does not depend on the Apple identity time.
  const pw = fresh("password");
  assert.equal((await setup({ jwt: pw, appleLast: NOW - 4000 }).h(req(pw))).status, 200);
  // Boundary: identity signed in exactly 300 s ago.
  const jwt = fresh("oauth");
  assert.equal((await setup({ jwt, appleLast: NOW - 300 }).h(req(jwt))).status, 200);
});

test("F2: GoTrueApi reads Apple sub (provider_id / identity_data.sub) and identity last_sign_in_at", async () => {
  const run = async (identities: unknown) => {
    const f = (async () => json({ id: USER_A, identities })) as unknown as typeof fetch;
    return (await new GoTrueApi("https://p.example", "s", "a", f).getUser("j.w.t"))!;
  };
  const t = "2026-11-23T00:00:00Z";
  const u = await run([{ provider: "email", provider_id: "e", last_sign_in_at: t },
    { provider: "apple", provider_id: APPLE_SUB, identity_data: { sub: APPLE_SUB }, last_sign_in_at: t }]);
  assert.deepEqual([u.apple, u.appleSub, u.appleLastSignInAt], [true, APPLE_SUB, Date.parse(t) / 1000]);
  assert.equal((await run([{ provider: "apple", identity_data: { sub: APPLE_SUB } }])).appleSub, APPLE_SUB);
  assert.equal((await run([{ provider: "apple", provider_id: APPLE_SUB, identity_data: { sub: "other" } }])).appleSub, null);
  assert.equal((await run([{ provider: "apple" }])).appleLastSignInAt, null);
  const none = await run(null);
  assert.deepEqual([none.apple, none.appleSub], [false, null]);
});

test("F3: purge fails after revoke -> 500; retry with a new code revokes again and deletes", async () => {
  const jwt = fresh("oauth");
  let purge = "fail";
  const db = new FakeDb({ account_subscription_active: () => false,
    account_purge: () => { if (purge === "fail") throw new Error("db down"); return "ok"; } });
  const auth = new FakeAuth({ [jwt]: { id: USER_A, lastSignInAt: NOW - 10, hasVerifiedFactor: false, apple: true,
    appleSub: APPLE_SUB, appleLastSignInAt: NOW - 10 } });
  const af = appleFetch(okToken, () => new Response(null, { status: 200 }));
  const h = createHandler({ ...deps(db), auth, sleep: async () => {}, siwaKey: async () => SIWA, fetchFn: af.f });
  const r1 = await h(req(jwt));
  assert.equal(r1.status, 500);
  assert.deepEqual(auth.calls, ["getUser"]); // no admin delete
  assert.deepEqual(af.seen.map((x) => x.url), [APPLE_TOKEN_URL, APPLE_REVOKE_URL]);
  purge = "ok";
  const r2 = await h(req(jwt, { apple_authorization_code: "c0de.second" }));
  assert.equal(r2.status, 200);
  assert.deepEqual(await r2.json(), { apple_revoke: "ok" });
  assert.equal(af.seen[2].form.get("code"), "c0de.second");
  assert.equal(af.seen.length, 4);
  assert.deepEqual(auth.calls, ["getUser", "getUser", "delete:" + USER_A]);
});

test("F5: Apple body read as a bounded stream (no content-length) -> oversized = failed", async () => {
  const big = () => {
    let n = 0;
    const s = new ReadableStream<Uint8Array>({ pull(c) { n++; if (n > 100) { c.close(); return; } c.enqueue(new Uint8Array(1024).fill(32)); } });
    return new Response(s, { status: 200 });
  };
  const jwt = fresh("oauth");
  const af = appleFetch(big, () => new Response(null));
  const s = setup({ jwt, fetch: af });
  const r = await s.h(req(jwt));
  assert.deepEqual(await r.json(), { apple_revoke: "failed" });
  assert.equal(af.seen.length, 1);
});

test("F5: readLimited stops pulling past the limit; content-length over limit -> not read", async () => {
  let pulled = 0;
  const s = new ReadableStream<Uint8Array>({ pull(c) { pulled++; c.enqueue(new Uint8Array(1024)); } }); // endless
  assert.equal(await readLimited(new Response(s), 16384), null);
  assert.ok(pulled <= 18, String(pulled));
  assert.equal(await readLimited(new Response("x".repeat(10), { headers: { "content-length": "999999" } }), 16384), null);
  assert.equal(await readLimited(new Response('{"a":1}'), 16384), '{"a":1}');
  assert.equal(await readLimited(new Response(new Uint8Array([0xff, 0xfe])), 16384), null);
});
