// node --test: delete-account accepts a fresh Google (oauth) sign-in (G-1).
import { test } from "node:test";
import assert from "node:assert/strict";
import { createHandler, GoTrueApi, type AuthApi, type AuthUser } from "../../supabase/functions/delete-account/index.ts";
import { appleIdentity, googleIdentity } from "../../supabase/functions/_shared/apple_auth.ts";
import { deps, FakeDb, NOW, post, USER_A } from "./_helpers.ts";

const b64u = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
const jwtOf = (claims: Record<string, unknown>) => `${b64u({ alg: "HS256", typ: "JWT" })}.${b64u(claims)}.c2ln`;
const signIn = (method: string, age = 10) => jwtOf({ sub: USER_A, iat: NOW - age, amr: [{ method, timestamp: NOW - age }] });

class FakeAuth implements AuthApi {
  calls: string[] = [];
  users: Record<string, AuthUser>;
  constructor(users: Record<string, AuthUser>) { this.users = users; }
  async getUser(jwt: string) { this.calls.push("getUser"); return this.users[jwt] ?? null; }
  async deleteUser(id: string) { this.calls.push("delete:" + id); }
}

function setup(jwt: string, u: Partial<AuthUser>) {
  const db = new FakeDb({ account_purge: () => "ok", account_subscription_active: () => false });
  const auth = new FakeAuth({ [jwt]: { id: USER_A, lastSignInAt: NOW - 10, hasVerifiedFactor: false, ...u } });
  const fetched: string[] = [];
  const fetchFn = (async (url: string) => { fetched.push(url); throw new Error("no external call expected"); }) as unknown as typeof fetch;
  const h = createHandler({ ...deps(db), auth, sleep: async () => {}, siwaKey: async () => null, fetchFn });
  return { h, db, auth, fetched };
}
const req = (jwt: string, body: unknown = {}) => post(body, { authorization: "Bearer " + jwt });

test("Google user with fresh oauth sign-in -> 200, body {}, no revoke, no google_revoke field", async () => {
  const jwt = signIn("oauth");
  const s = setup(jwt, { google: true, googleLastSignInAt: NOW - 10 });
  const r = await s.h(req(jwt));
  assert.equal(r.status, 200);
  const b = await r.json();
  assert.deepEqual(b, {});
  assert.ok(!("google_revoke" in b) && !("apple_revoke" in b));
  assert.equal(s.fetched.length, 0);
  assert.deepEqual(s.auth.calls, ["getUser", "delete:" + USER_A]);
});

test("Google user with stale identity last_sign_in_at -> 401 reauth.required, no purge", async () => {
  for (const g of [NOW - 301, null]) {
    const jwt = signIn("oauth");
    const s = setup(jwt, { google: true, googleLastSignInAt: g });
    const r = await s.h(req(jwt));
    assert.equal(r.status, 401);
    assert.deepEqual(await r.json(), { error: "reauth.required" });
    assert.equal(s.db.calls.length, 0);
  }
  // Boundary 300 s is fresh.
  const jwt = signIn("oauth", 300);
  const s = setup(jwt, { google: true, googleLastSignInAt: NOW - 300, lastSignInAt: NOW - 300 });
  assert.equal((await s.h(req(jwt))).status, 200);
});

test("Google user with stale oauth amr / iat still -> 401 (other checks unchanged)", async () => {
  const jwt = signIn("oauth", 301);
  const s = setup(jwt, { google: true, googleLastSignInAt: NOW - 10 });
  assert.equal((await s.h(req(jwt))).status, 401);
});

test("amr oauth without google or apple identity -> 401 reauth.required", async () => {
  const jwt = signIn("oauth");
  const s = setup(jwt, {});
  const r = await s.h(req(jwt));
  assert.equal(r.status, 401);
  assert.deepEqual(await r.json(), { error: "reauth.required" });
});

test("e-mail user with auto-linked Google identity is deleted after fresh Google sign-in", async () => {
  const t = new Date((NOW - 10) * 1000).toISOString();
  const old = new Date((NOW - 86400) * 1000).toISOString();
  const f = (async () => new Response(JSON.stringify({ id: USER_A, last_sign_in_at: t, identities: [
    { provider: "email", provider_id: USER_A, last_sign_in_at: old },
    { provider: "google", provider_id: "1234567890", identity_data: { sub: "1234567890" }, last_sign_in_at: t },
  ] }))) as unknown as typeof fetch;
  const u = (await new GoTrueApi("https://p.example", "s", "a", f).getUser("j.w.t"))!;
  assert.equal(u.google, true);
  assert.equal(u.apple, false);
  assert.equal(u.googleLastSignInAt, NOW - 10);
  const jwt = signIn("oauth");
  const s = setup(jwt, u);
  assert.equal((await s.h(req(jwt))).status, 200);
});

test("Apple + Google user without code -> 400 apple.code_required", async () => {
  const jwt = signIn("oauth");
  const s = setup(jwt, { google: true, googleLastSignInAt: NOW - 10, apple: true, appleSub: "x", appleLastSignInAt: NOW - 10 });
  const r = await s.h(req(jwt));
  assert.equal(r.status, 400);
  assert.deepEqual(await r.json(), { error: "apple.code_required" });
  assert.equal(s.db.calls.length, 0);
});

test("Google user with verified TOTP factor and aal1 -> 401 (aal2 rule unchanged)", async () => {
  const jwt = jwtOf({ sub: USER_A, iat: NOW - 10, aal: "aal1", amr: [{ method: "oauth", timestamp: NOW - 10 }] });
  const s = setup(jwt, { google: true, googleLastSignInAt: NOW - 10, hasVerifiedFactor: true });
  assert.equal((await s.h(req(jwt))).status, 401);
});

test("GoTrue: Google identity last_sign_in_at stale, updated_at fresh -> 200; both stale -> 401", async () => {
  const t = new Date((NOW - 10) * 1000).toISOString();
  const old = new Date((NOW - 480) * 1000).toISOString();
  for (const [upd, status] of [[t, 200], [old, 401]] as const) {
    const f = (async () => new Response(JSON.stringify({ id: USER_A, last_sign_in_at: t, identities: [
      { provider: "google", provider_id: "1234567890", identity_data: { sub: "1234567890" },
        last_sign_in_at: old, updated_at: upd },
    ] }))) as unknown as typeof fetch;
    const u = (await new GoTrueApi("https://p.example", "s", "a", f).getUser("j.w.t"))!;
    const jwt = signIn("oauth");
    const s = setup(jwt, u);
    const r = await s.h(req(jwt));
    assert.equal(r.status, status);
    if (status === 401) {
      assert.deepEqual(await r.json(), { error: "reauth.required" });
      assert.equal(s.db.calls.length, 0);
    }
  }
});

test("updated_at counts for Google only; Apple freshness unchanged", () => {
  const old = new Date((NOW - 480) * 1000).toISOString();
  const t = new Date((NOW - 10) * 1000).toISOString();
  assert.equal(appleIdentity({ identities: [{ provider: "apple", provider_id: "a", last_sign_in_at: old, updated_at: t }] })!.lastSignInAt, NOW - 480);
  assert.equal(googleIdentity({ identities: [{ provider: "google", provider_id: "a", updated_at: t }] })!.lastSignInAt, NOW - 10);
  assert.equal(googleIdentity({ identities: [{ provider: "google", provider_id: "a", last_sign_in_at: t, updated_at: old }] })!.lastSignInAt, NOW - 10);
});

test("googleIdentity: none / non-array / sub mismatch", () => {
  assert.equal(googleIdentity({}), null);
  assert.equal(googleIdentity({ identities: null }), null);
  assert.equal(googleIdentity({ identities: [{ provider: "apple" }] }), null);
  assert.throws(() => googleIdentity({ identities: {} }));
  assert.deepEqual(googleIdentity({ identities: [{ provider: "google", provider_id: "a", identity_data: { sub: "b" } }] }),
    { sub: null, lastSignInAt: null });
});
