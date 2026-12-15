// POST /functions/v1/delete-account (E3-8): the signed-in user deletes the
// account. Body: {} or {"apple_authorization_code": "..."} (strict JSON).
// Answers 200 {[apple_revoke: "ok"|"failed"], [subscription_active: true]} |
// 401 auth.required | 401 reauth.required | 400 apple.code_required |
// 429 rate.limited | 400 bad.request | 500 internal.
// E7-3 (Apple users = GoTrue identity provider "apple"): amr "oauth" also
// counts as a fresh sign-in (same 300 s); the code is required; after the
// limits the code is exchanged and the Apple token revoked (never stored);
// a failed revoke does not stop the deletion (apple_revoke: "failed").
// An active App Store subscription does not block deletion
// (account_subscription_active -> subscription_active: true).
// Order: config -> method -> JWT shape -> body -> GoTrue GET /auth/v1/user
// (GoTrue verifies the JWT signature and expiry and returns the user id) ->
// freshness (amr password/otp timestamp, iat and last_sign_in_at, all <= 5 min;
// if the user has a verified MFA factor, the JWT aal must be "aal2") ->
// per-user limit 3/h -> per-IP limit -> account_purge (service_role) ->
// GoTrue admin DELETE /auth/v1/admin/users/{id} (3 attempts, 1 s backoff total;
// on final failure the user-limit hit is refunded).
// The user id is never taken from the request body. A failed admin delete
// after purge answers 500; a retry is safe (account_purge is idempotent, a
// 404 from the admin delete counts as already deleted).
// Logs: only fn/status/ms (no JWT, email, user id).

import { ready, type Deps, type EnvGet, dbFromEnv, dbMissingEnv, configOnce } from "../_shared/db.ts";
import { b64uEncode } from "../_shared/entitlement.ts";
import { hmac } from "../_shared/codes.ts";
import { endpoint, HttpError, jsonResponse, readJsonObject } from "../_shared/http.ts";
import { bearerJwt } from "../_shared/auth.ts";
import { clientIp, hit, ipKey, type Bucket } from "../_shared/ratelimit.ts";
import { APPLE_CODE_RE, appleIdentity, googleIdentity, revokeWithCode, siwaKeyFromEnv, type SiwaKey } from "../_shared/apple_auth.ts";

export const REAUTH_MAX_AGE_SEC = 300;
// Allowed clock skew for timestamps in the future.
export const CLOCK_SKEW_SEC = 60;

export const DELETE_BUCKETS = {
  user: { name: "edge_user_delete", limit: 3, windowSec: 3600 },
  ip: { name: "edge_ip_delete", limit: 10, windowSec: 3600 },
} as const satisfies Record<string, Bucket>;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export interface AuthUser {
  id: string;
  lastSignInAt: number | null; // Unix seconds
  hasVerifiedFactor: boolean; // any MFA factor with status "verified"
  apple?: boolean; // has an identity with provider "apple" (E7-3)
  appleSub?: string | null; // sub of that identity (provider_id / identity_data.sub)
  appleLastSignInAt?: number | null; // last_sign_in_at of that identity, Unix seconds
  google?: boolean; // has an identity with provider "google" (G-1)
  googleLastSignInAt?: number | null; // max(last_sign_in_at, updated_at) of that identity, Unix seconds
}

export interface AuthApi {
  // Verified user of the JWT, or null if GoTrue rejects it.
  getUser(jwt: string): Promise<AuthUser | null>;
  // Deletes the auth user; resolves if deleted or already absent.
  deleteUser(id: string): Promise<void>;
}

// GoTrue over fetch (no packages).
export class GoTrueApi implements AuthApi {
  private readonly base: string;
  private readonly serviceKey: string;
  private readonly anonKey: string;
  private readonly fetchFn: typeof fetch;
  constructor(url: string, serviceKey: string, anonKey: string, fetchFn: typeof fetch = fetch) {
    this.base = url.replace(/\/+$/, "") + "/auth/v1";
    this.serviceKey = serviceKey;
    this.anonKey = anonKey;
    this.fetchFn = fetchFn;
  }

  async getUser(jwt: string): Promise<AuthUser | null> {
    const res = await this.fetchFn(`${this.base}/user`, {
      method: "GET",
      headers: { "accept": "application/json", "apikey": this.anonKey, "authorization": `Bearer ${jwt}` },
    });
    if (res.status === 401 || res.status === 403) {
      await res.body?.cancel();
      return null;
    }
    if (!res.ok) {
      await res.body?.cancel();
      throw new Error(`auth user failed: ${res.status}`);
    }
    const u = (await res.json()) as Record<string, unknown> | null;
    if (!u || typeof u !== "object" || typeof u.id !== "string" || !UUID_RE.test(u.id)) {
      throw new Error("bad auth user");
    }
    // GoTrue serializes factors with omitempty: absent = no factors.
    // Present but not an array (incl. null) is not a GoTrue shape -> fail closed.
    if ("factors" in u && !Array.isArray(u.factors)) throw new Error("bad auth factors");
    let last: number | null = null;
    if (typeof u.last_sign_in_at === "string") {
      const t = Date.parse(u.last_sign_in_at);
      if (Number.isFinite(t)) last = Math.floor(t / 1000);
    }
    const ai = appleIdentity(u);
    const gi = googleIdentity(u);
    return { id: u.id, lastSignInAt: last, hasVerifiedFactor: verifiedFactor(u.factors), apple: ai !== null,
      appleSub: ai?.sub ?? null, appleLastSignInAt: ai?.lastSignInAt ?? null,
      google: gi !== null, googleLastSignInAt: gi?.lastSignInAt ?? null };
  }

  async deleteUser(id: string): Promise<void> {
    if (!UUID_RE.test(id)) throw new Error("bad user id");
    const res = await this.fetchFn(`${this.base}/admin/users/${id}`, {
      method: "DELETE",
      headers: { "accept": "application/json", "apikey": this.serviceKey, "authorization": `Bearer ${this.serviceKey}` },
    });
    await res.body?.cancel();
    if (res.ok || res.status === 404) return;
    throw new Error(`admin delete failed: ${res.status}`); // no body, no id
  }
}

// True if factors is an array with an object element whose status is
// "verified". Malformed elements are ignored. getUser rejects a present
// non-array factors field before this is called.
export function verifiedFactor(factors: unknown): boolean {
  if (!Array.isArray(factors)) return false;
  return factors.some((f) => f !== null && typeof f === "object" && !Array.isArray(f)
    && (f as { status?: unknown }).status === "verified");
}

export function authFromEnv(env: EnvGet, fetchFn: typeof fetch = fetch): GoTrueApi | null {
  const url = env("SUPABASE_URL");
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  const anon = env("SUPABASE_ANON_KEY");
  return url && key && anon ? new GoTrueApi(url, key, anon, fetchFn) : null;
}

// Claims of a JWT that GoTrue has already accepted (signature checked there).
// Only sub, iat, amr and aal are read; anything malformed -> reauth.required.
export function jwtClaims(jwt: string): { sub: unknown; iat: unknown; amr: unknown; aal: unknown } | null {
  try {
    const p = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(b64uDecode(jwt.split(".")[1])));
    return p && typeof p === "object" && !Array.isArray(p) ? { sub: p.sub, iat: p.iat, amr: p.amr, aal: p.aal } : null;
  } catch {
    return null;
  }
}

// Sign-in methods that prove the user just re-entered a secret of this
// account. oauth/sso/magic links/recovery/totp/anonymous are not accepted:
// the product signs in by email + password or email code only, and a factor
// held by a third party (oauth) or a second factor alone is not a re-auth.
export const REAUTH_METHODS: ReadonlySet<string> = new Set(["password", "otp"]);

// E7-3: amr methods GoTrue writes for a Sign in with Apple id_token grant.
// supabase/auth internal/api/token_oidc.go issues the session with
// models.OAuth -> amr method "oauth". Accepted only for users that have an
// identity with provider "apple" whose own last_sign_in_at is fresh (<= 300 s)
// G-1: also accepted for users with a "google" identity whose own
// last_sign_in_at is fresh (oauthFresh). Google users send {}; nothing is
// revoked for Google.
export const APPLE_REAUTH_METHODS: ReadonlySet<string> = new Set(["oauth"]);

// Freshness of the session itself (S-1): amr entries are fixed per session
// and are not renewed by a refresh, unlike iat. True if any entry with an
// accepted method has a fresh timestamp.
export function freshAmr(amr: unknown, now: number, methods: ReadonlySet<string> = REAUTH_METHODS): boolean {
  if (!Array.isArray(amr)) return false;
  return amr.some((e) => e !== null && typeof e === "object" && !Array.isArray(e)
    && typeof (e as { method?: unknown }).method === "string"
    && methods.has((e as { method: string }).method)
    && fresh((e as { timestamp?: unknown }).timestamp, now));
}

const APPLE_USER_METHODS: ReadonlySet<string> = new Set([...REAUTH_METHODS, ...APPLE_REAUTH_METHODS]);

// G-1: "oauth" counts if the user has an Apple identity or a Google identity
// (incl. one auto-linked to an e-mail account) whose own last_sign_in_at is
// fresh. The Apple code requirement stays Apple-only.
export function oauthFresh(user: AuthUser, now: number): boolean {
  return (user.apple === true && fresh(user.appleLastSignInAt, now))
    || (user.google === true && fresh(user.googleLastSignInAt, now));
}

function b64uDecode(s: string): Uint8Array {
  const b = atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4));
  return Uint8Array.from(b, (c) => c.charCodeAt(0));
}

function fresh(ts: unknown, now: number): boolean {
  return typeof ts === "number" && Number.isSafeInteger(ts)
    && ts >= now - REAUTH_MAX_AGE_SEC && ts <= now + CLOCK_SKEW_SEC;
}

export async function userKey(pepper: CryptoKey, userId: string): Promise<string> {
  return b64uEncode(await hmac(pepper, "nexus-user-v1|" + userId));
}

// Admin delete retries inside one request (S-2): 3 attempts, waits 250 + 750
// ms (total 1 s, below the 2 s budget).
export const ADMIN_DELETE_BACKOFF_MS = [250, 750] as const;

export interface DeleteDeps extends Deps {
  auth: AuthApi | null; // null: env missing -> 500
  sleep?: (ms: number) => Promise<void>; // tests inject a fake
  siwaKey?: () => Promise<SiwaKey | null>; // null/absent: Apple user -> 500
  fetchFn?: typeof fetch; // appleid.apple.com (tests inject a mock)
}

async function deleteWithRetry(auth: AuthApi, id: string, sleep: (ms: number) => Promise<void>): Promise<boolean> {
  for (let i = 0; ; i++) {
    try {
      await auth.deleteUser(id);
      return true;
    } catch {
      if (i >= ADMIN_DELETE_BACKOFF_MS.length) return false;
      await sleep(ADMIN_DELETE_BACKOFF_MS[i]);
    }
  }
}

export function createHandler(deps: DeleteDeps): (req: Request) => Promise<Response> {
  return endpoint("delete-account", async (req) => {
    const { db, cfg, now } = await ready(deps, "delete-account");
    if (!deps.auth) throw new Error("not configured");
    const jwt = bearerJwt(req);
    const code = await readBody(req);
    const user = await deps.auth.getUser(jwt);
    if (!user) throw new HttpError(401, "auth.required");
    const c = jwtClaims(jwt);
    if (!c || c.sub !== user.id || !freshAmr(c.amr, now, oauthFresh(user, now) ? APPLE_USER_METHODS : REAUTH_METHODS)
        || !fresh(c.iat, now) || !fresh(user.lastSignInAt, now)
        || (user.hasVerifiedFactor && c.aal !== "aal2")) {
      throw new HttpError(401, "reauth.required");
    }
    let siwa: SiwaKey | null = null;
    if (user.apple) {
      if (code === null) throw new HttpError(400, "apple.code_required");
      siwa = deps.siwaKey ? await deps.siwaKey() : null;
      if (!siwa) throw new Error("apple not configured");
    }
    const ukey = await userKey(cfg.codePepper, user.id);
    await hit(db, DELETE_BUCKETS.user, ukey);
    await hit(db, DELETE_BUCKETS.ip, await ipKey(cfg.codePepper, clientIp(req)));
    const subActive = (await db.rpc("account_subscription_active", { p_user_id: user.id })) === true;
    const out: Record<string, unknown> = {};
    if (siwa && code !== null) {
      const r = await revokeWithCode(deps.fetchFn ?? fetch, siwa, code, now, user.appleSub ?? "");
      // Owner decision E7-3: rejected code -> 400, account kept, client signs in again.
      if (r.kind === "code_invalid") throw new HttpError(400, "apple.code_invalid");
      out.apple_revoke = r.kind;
      if (r.kind === "failed") {
        (deps.secLog ?? ((l: string) => console.warn(l)))(JSON.stringify({
          fn: "delete-account", event: "apple_revoke_failed", stage: r.stage, status: r.status,
        }));
      }
    }
    if (subActive) out.subscription_active = true;
    const st = await db.rpc("account_purge", { p_user_id: user.id });
    if (st !== "ok") throw new Error("unexpected purge status");
    const sleep = deps.sleep ?? ((ms: number) => new Promise<void>((r) => setTimeout(r, ms)));
    if (!(await deleteWithRetry(deps.auth, user.id, sleep))) {
      // Purge done, GoTrue failed: this attempt does not count against the
      // user limit (the IP limit stays). Refund failure is ignored.
      try {
        await db.rpc("rate_limit_refund", {
          p_bucket: DELETE_BUCKETS.user.name, p_key: ukey, p_window_sec: DELETE_BUCKETS.user.windowSec,
        });
      } catch { /* keep 500 */ }
      throw new Error("admin delete failed");
    }
    return jsonResponse(200, out);
  }, deps.log);
}

// Body: {} or {"apple_authorization_code": "<code>"} (strict JSON, no other
// keys). Returns the code or null.
async function readBody(req: Request): Promise<string | null> {
  const copy = req.clone();
  try {
    await readJsonObject(req, {});
    return null;
  } catch (e) {
    if (!(e instanceof HttpError)) throw e;
  }
  const b = await readJsonObject(copy, { apple_authorization_code: "string" });
  const code = b.apple_authorization_code as string;
  if (!APPLE_CODE_RE.test(code)) throw new HttpError(400, "bad.request");
  return code;
}

interface DenoLike {
  env: { get(n: string): string | undefined };
  serve(h: (req: Request) => Promise<Response>): unknown;
}

const D = (globalThis as { Deno?: DenoLike }).Deno;
if (D) {
  const env = (n: string) => D.env.get(n);
  let siwa: Promise<SiwaKey | null> | null = null;
  D.serve(createHandler({ db: dbFromEnv(env), dbMissing: dbMissingEnv(env), config: configOnce(env), auth: authFromEnv(env),
    siwaKey: () => (siwa ??= siwaKeyFromEnv(env)) }));
}
