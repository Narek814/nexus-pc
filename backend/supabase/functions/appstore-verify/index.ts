// POST /functions/v1/appstore-verify (E7-2): the signed-in user reports a
// StoreKit 2 transaction. Body: {"transactionId": "<digits>"} (strict JSON).
// Order: config -> method -> JWT shape -> body -> GoTrue GET /auth/v1/user
// per-IP limit -> GoTrue GET /auth/v1/user (verifies the JWT, returns the
// user id) -> per-user limit -> App Store Server API Get Transaction Info (Production; on 4040010 Sandbox,
// only with APPSTORE_ALLOW_SANDBOX=true) -> JWS check (pinned Apple root) ->
// bundleId / environment -> appAccountToken == caller -> apply_appstore_event
// (service_role, event_id 'verify:<transactionId>:<signedDate>') ->
// entitlement_for_user.
// The user passed to SQL is ONLY the appAccountToken of the verified
// transaction; the caller's id (from GoTrue) is used only for the comparison.
// verify never downgrades: a transaction with revocationDate, isUpgraded=true
// or a past expiresDate is not applied (only the current entitlement is
// returned); refunds and revocations come only from REFUND/REVOKE
// notifications. SQL 'orphan' (caller deleted meanwhile) -> 401 auth.required.
// Answers: 200 {"plan","state","expires"} | 400 bad.request | 401 auth.required |
// 403 appstore.account_mismatch | 429 rate.limited | 503 appstore.unavailable |
// 500 internal. Logs: fn/status/ms per request; before each 503 one extra
// {"fn","diag":"apple_api"|"jws"|"env",...} line with safe fields only (env,
// HTTP status, Apple errorCode, error class/message <= 120 chars, environment
// values) - no JWT, JWS, ids, tokens.

import {
  configDiagParts, configOnce, dbFromEnv, dbMissingEnv, firstRow, logConfigDiag, ready, type Deps, type EnvGet,
} from "../_shared/db.ts";
import { appStoreConfigProblem, type AscKeyFailReason } from "../_shared/appstore.ts";
import { endpoint, HttpError, jsonResponse, readJsonObject } from "../_shared/http.ts";
import { bearerJwt } from "../_shared/auth.ts";
import { clientIp, hit, ipKey, type Bucket } from "../_shared/ratelimit.ts";
import { hmac } from "../_shared/codes.ts";
import { b64uEncode } from "../_shared/entitlement.ts";
import {
  accountToken, APPLE_ROOT_CA_G3_SHA256, appStoreConfig, type AppStoreConfig, type AppleEnvironment,
  ascJwt, type AscKey, ascKeyFromEnv, environmentAllowed, getTransactionInfo, isoMs, productFor, verifyAppleJws,
} from "../_shared/appstore.ts";

export const VERIFY_BUCKETS = {
  user: { name: "edge_user_appstore_verify", limit: 30, windowSec: 600 },
  ip: { name: "edge_ip_appstore_verify", limit: 60, windowSec: 600 },
} as const satisfies Record<string, Bucket>;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

const unavailable = () => new HttpError(503, "appstore.unavailable");
const mismatch = () => new HttpError(403, "appstore.account_mismatch");
const bad = () => new HttpError(400, "bad.request");

// Verified user id of a JWT, or null if GoTrue rejects it.
export type UserLookup = (jwt: string) => Promise<string | null>;

export function userLookupFromEnv(env: EnvGet, fetchFn: typeof fetch = fetch): UserLookup | null {
  const url = env("SUPABASE_URL");
  const anon = env("SUPABASE_ANON_KEY");
  if (!url || !anon) return null;
  return async (jwt) => {
    const res = await fetchFn(`${url.replace(/\/+$/, "")}/auth/v1/user`, {
      method: "GET", headers: { "accept": "application/json", "apikey": anon, "authorization": `Bearer ${jwt}` },
    });
    if (res.status === 401 || res.status === 403) {
      await res.body?.cancel();
      return null;
    }
    if (!res.ok) {
      await res.body?.cancel();
      throw new Error(`auth user failed: ${res.status}`);
    }
    const u = (await res.json()) as { id?: unknown } | null;
    if (!u || typeof u.id !== "string" || !UUID_RE.test(u.id)) throw new Error("bad auth user");
    return u.id;
  };
}

export interface VerifyDeps extends Deps {
  user: UserLookup | null;
  appstore: AppStoreConfig | null;
  ascKey: () => Promise<AscKey | null>;
  appstoreProblem?: string | null; // diagnostics: "APPLE_BUNDLE_ID:missing|format"
  ascKeyReason?: () => AscKeyFailReason | undefined; // diagnostics: name and kind only
  fetchFn?: typeof fetch; // App Store Server API
  rootSha256?: string; // tests only; production uses the pinned Apple root
}

export function createHandler(deps: VerifyDeps): (req: Request) => Promise<Response> {
  const log = deps.log ?? ((l: string) => console.log(l));
  const diag = (d: Record<string, unknown>) => log(JSON.stringify({ fn: "appstore-verify", ...d }));
  return endpoint("appstore-verify", async (req) => {
    const conf = await deps.config();
    const as = deps.appstore;
    const key = await deps.ascKey();
    if (!conf || !deps.db || !deps.user || !as || !key) {
      // One diag line with names of the missing parts only (no values).
      const missing = configDiagParts(deps, conf);
      if (!deps.user) missing.push("user");
      if (!as) missing.push("appstore:" + (deps.appstoreProblem ?? "APPLE_BUNDLE_ID"));
      if (!key) {
        const r = deps.ascKeyReason?.();
        missing.push(r ? "asc_key:" + r : "asc_key");
      }
      logConfigDiag("appstore-verify", missing, deps.log);
      throw new Error("not configured");
    }
    const { db, cfg, now } = await ready(deps);
    const jwt = bearerJwt(req);
    const { transactionId } = await readJsonObject(req, { transactionId: "string" });
    if (typeof transactionId !== "string" || !/^\d{1,32}$/.test(transactionId)) throw bad();
    // IP limit before GoTrue (no auth lookups for floods), user limit after.
    await hit(db, VERIFY_BUCKETS.ip, await ipKey(cfg.codePepper, clientIp(req)));
    const uid = await deps.user(jwt);
    if (!uid) throw new HttpError(401, "auth.required");
    await hit(db, VERIFY_BUCKETS.user, b64uEncode(await hmac(cfg.codePepper, "nexus-user-v1|" + uid)));

    const fetchFn = deps.fetchFn ?? fetch;
    const token = await ascJwt(key, as.bundleId, now);
    let env: AppleEnvironment = "Production";
    let r = await getTransactionInfo(fetchFn, token, env, transactionId);
    let prodStatus: number | undefined;
    // Production answers 401 for apps not yet released on the App Store; with
    // sandbox allowed, retry in Sandbox exactly as for not_found.
    const prod401 = r.kind === "error" && r.status === 401;
    if ((r.kind === "not_found" || prod401) && as.allowSandbox) {
      if (prod401) prodStatus = 401;
      env = "Sandbox";
      r = await getTransactionInfo(fetchFn, token, env, transactionId);
    }
    if (r.kind === "not_found") throw bad();
    if (r.kind === "error") {
      const d: Record<string, unknown> = { diag: "apple_api", env: r.env, status: r.status };
      if (r.errorCode !== undefined) d.errorCode = r.errorCode;
      if (prodStatus !== undefined) d.prodStatus = prodStatus;
      diag(d);
      throw unavailable();
    }

    let tx: Record<string, unknown>;
    try {
      tx = await verifyAppleJws(r.signed, now, deps.rootSha256 ?? APPLE_ROOT_CA_G3_SHA256);
    } catch (e) {
      // Error class and message only; never the JWS itself.
      const m = e instanceof Error ? `${e.constructor?.name || e.name}: ${e.message}` : "non-error";
      diag({ diag: "jws", error: m.slice(0, 120) });
      throw unavailable(); // a response not signed by Apple is not the client's fault
    }
    if (tx.environment !== env || !environmentAllowed(tx.environment, as)) {
      const got = typeof tx.environment === "string" ? tx.environment.slice(0, 32) : typeof tx.environment;
      diag({ diag: "env", txEnvironment: got, expected: env });
      throw unavailable();
    }
    if (tx.bundleId !== as.bundleId || tx.transactionId !== transactionId) throw bad();
    const owner = accountToken(tx);
    if (owner === null || owner !== uid) throw mismatch();
    const product = productFor(tx.productId, as.bundleId);
    const otid = tx.originalTransactionId;
    const signedAt = typeof tx.signedDate === "number" && Number.isSafeInteger(tx.signedDate) ? tx.signedDate : null;
    const exp = typeof tx.expiresDate === "number" && Number.isSafeInteger(tx.expiresDate) ? tx.expiresDate : null;
    if (!product || typeof otid !== "string" || !/^\d{1,32}$/.test(otid) || signedAt === null || exp === null) {
      throw bad();
    }
    // Only an unrevoked, not upgraded, unexpired transaction is applied (as
    // 'active'). Revocation/refund comes only from REFUND/REVOKE notifications.
    const applies = tx.revocationDate === undefined && tx.isUpgraded !== true && exp > now * 1000;
    if (applies) {
      const res = await db.rpc("apply_appstore_event", {
        p_event_id: `verify:${transactionId}:${signedAt}`, p_env: env, p_type: "VERIFY",
        p_user: owner, p_otid: otid, p_product: product, p_status: "active",
        p_period_end: isoMs(exp), p_revoked_at: null, p_auto_renew: null,
        p_signed_at: isoMs(signedAt), p_txid: transactionId,
      });
      if (res === "owner_mismatch") throw mismatch();
      if (res === "rejected") throw bad();
      // The caller's account vanished between GoTrue and SQL.
      if (res === "orphan") throw new HttpError(401, "auth.required");
      if (res !== "applied" && res !== "duplicate" && res !== "stale") throw new Error("unexpected apply result");
    }
    const e = firstRow(await db.rpc("entitlement_for_user", { p_user_id: uid }));
    if (!e || (e.plan !== "pro" && e.plan !== "free") || (e.state !== "active" && e.state !== "revoked")) {
      throw new Error("unexpected entitlement row");
    }
    return jsonResponse(200, {
      plan: e.plan, state: e.state,
      expires: e.plan === "pro" && applies ? isoMs(exp) : null,
    });
  }, deps.log);
}

interface DenoLike {
  env: { get(n: string): string | undefined };
  serve(h: (req: Request) => Promise<Response>): unknown;
}

const D = (globalThis as { Deno?: DenoLike }).Deno;
if (D) {
  const env = (n: string) => D.env.get(n);
  let k: Promise<AscKey | null> | null = null;
  let ascReason: AscKeyFailReason | undefined;
  D.serve(createHandler({
    db: dbFromEnv(env), dbMissing: dbMissingEnv(env), config: configOnce(env), user: userLookupFromEnv(env),
    appstore: appStoreConfig(env), appstoreProblem: appStoreConfigProblem(env),
    ascKey: () => (k ??= ascKeyFromEnv(env, (r) => { ascReason = r; })), ascKeyReason: () => ascReason,
  }));
}
