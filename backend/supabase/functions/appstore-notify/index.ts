// POST /functions/v1/appstore-notify (E7-2): App Store Server Notifications v2.
// Called by Apple (verify_jwt = false). Body: {"signedPayload": "<JWS>"}.
// Order: config -> per-IP limit (edge_ip_appstore_notify, 300/min, high:
// Apple retries) -> body (<= 64 KiB, strict JSON) -> outer JWS (x5c chain to
// the pinned Apple root) -> bundleId, environment (Sandbox only with
// APPSTORE_ALLOW_SANDBOX=true), appAppleId for Production -> signed
// transaction / renewal info (same checks) -> product -> status mapping ->
// apply_appstore_event (service_role).
// status, period end, otid, txid and product come ONLY from the verified
// signedTransactionInfo / signedRenewalInfo; the user ONLY from the
// appAccountToken inside the verified transaction (null -> the row is found
// by original_transaction_id in SQL).
// Answers: 200 {} on applied / duplicate / stale / owner_mismatch / orphan and
// on ignored events (unknown type or product, no transaction);
// 400 {"error":"bad.request"} on a bad body, signature, bundleId,
// environment or a period end rejected by SQL (nothing written);
// 500 {"error":"internal"} on configuration or database failure (Apple retries).
// Logs: only fn/status/ms; before a configuration 500 one extra
// {"fn","diag":"config","missing":[names]} line (names only, no values).

import {
  configDiagParts, configOnce, dbFromEnv, dbMissingEnv, logConfigDiag, type Config, type Db,
} from "../_shared/db.ts";
import { appStoreConfigProblem } from "../_shared/appstore.ts";
import { badRequest, endpoint, jsonResponse, parseStrictJson } from "../_shared/http.ts";
import { clientIp, hit, ipKey, type Bucket } from "../_shared/ratelimit.ts";

export const NOTIFY_IP_BUCKET: Bucket = { name: "edge_ip_appstore_notify", limit: 300, windowSec: 60 };
import {
  accountToken, APPLE_ROOT_CA_G3_SHA256, appStoreConfig, type AppStoreConfig, environmentAllowed, isoMs,
  JwsError, mapNotification, productFor, verifyAppleJws,
} from "../_shared/appstore.ts";

// Notifications carry three JWS with certificate chains: well above the
// 8 KiB limit of client endpoints.
export const MAX_NOTIFY_BYTES = 65536;

export interface NotifyDeps {
  db: Db | null;
  config: () => Promise<Config | null>; // CODE_HASH_PEPPER for the IP key
  appstore: AppStoreConfig | null;
  dbMissing?: string[]; // diagnostics: names of missing db variables
  appstoreProblem?: string | null; // diagnostics: "APPLE_BUNDLE_ID:missing|format"
  now?: () => number; // Unix seconds
  log?: (line: string) => void;
  rootSha256?: string; // tests only; production uses the pinned Apple root
}

async function readJson(req: Request): Promise<Record<string, unknown>> {
  const ct = (req.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
  if (ct !== "application/json") throw badRequest();
  const len = req.headers.get("content-length");
  if (len !== null && /^\d+$/.test(len) && Number(len) > MAX_NOTIFY_BYTES) throw badRequest(413);
  const buf = new Uint8Array(await req.arrayBuffer());
  if (buf.length > MAX_NOTIFY_BYTES) throw badRequest(413);
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(buf);
  } catch {
    throw badRequest();
  }
  const v = parseStrictJson(text);
  if (!v || typeof v !== "object" || Array.isArray(v)) throw badRequest();
  return v as Record<string, unknown>;
}

const OK = () => jsonResponse(200, {});
const ms = (v: unknown): number | null => (typeof v === "number" && Number.isSafeInteger(v) && v > 0 ? v : null);

export function createHandler(deps: NotifyDeps): (req: Request) => Promise<Response> {
  return endpoint("appstore-notify", async (req) => {
    const db = deps.db;
    const cfg = deps.appstore;
    const conf = await deps.config();
    if (!db || !cfg || !conf) {
      // One diag line with names of the missing parts only (no values).
      const missing = configDiagParts(deps, conf);
      if (!cfg) missing.push("appstore:" + (deps.appstoreProblem ?? "APPLE_BUNDLE_ID"));
      logConfigDiag("appstore-notify", missing, deps.log);
      throw new Error("not configured");
    }
    await hit(db, NOTIFY_IP_BUCKET, await ipKey(conf.codePepper, clientIp(req)));
    const now = deps.now ? deps.now() : Math.floor(Date.now() / 1000);
    const root = deps.rootSha256 ?? APPLE_ROOT_CA_G3_SHA256;
    const b = await readJson(req);
    if (Object.keys(b).length !== 1 || typeof b.signedPayload !== "string") throw badRequest();

    const verify = async (jws: unknown) => {
      try {
        return await verifyAppleJws(jws as string, now, root);
      } catch (e) {
        if (e instanceof JwsError || e instanceof TypeError || e instanceof DOMException) throw badRequest();
        throw e;
      }
    };
    const n = await verify(b.signedPayload);
    const data = n.data;
    if (!data || typeof data !== "object" || Array.isArray(data)) return OK(); // summary etc.: not used
    const d = data as Record<string, unknown>;
    if (d.bundleId !== cfg.bundleId || !environmentAllowed(d.environment, cfg)) throw badRequest();
    const env = d.environment;
    if (env === "Production") {
      if (cfg.appAppleId === null) throw new Error("APPLE_APP_APPLE_ID missing");
      if (d.appAppleId !== cfg.appAppleId) throw badRequest();
    }
    const eventId = n.notificationUUID;
    const signedAt = ms(n.signedDate);
    if (typeof eventId !== "string" || !/^[0-9A-Za-z-]{1,64}$/.test(eventId) || signedAt === null) {
      throw badRequest();
    }
    const type = typeof n.notificationType === "string" ? n.notificationType.slice(0, 64) : null;

    const apply = async (a: Record<string, unknown>): Promise<Response> => {
      const r = await db.rpc("apply_appstore_event", {
        p_event_id: eventId, p_env: env, p_type: type, p_signed_at: isoMs(signedAt), ...a,
      });
      if (r === "rejected") throw badRequest();
      if (r === "applied" || r === "duplicate" || r === "stale" || r === "owner_mismatch" || r === "orphan") {
        return OK();
      }
      throw new Error("unexpected apply result");
    };
    const empty = {
      p_user: null, p_otid: null, p_product: null, p_status: null, p_period_end: null,
      p_revoked_at: null, p_auto_renew: null, p_txid: null,
    };

    if (type === "TEST") return await apply(empty);
    if (typeof d.signedTransactionInfo !== "string") return OK();
    const tx = await verify(d.signedTransactionInfo);
    if (tx.bundleId !== cfg.bundleId || tx.environment !== env) throw badRequest();
    let ri: Record<string, unknown> | null = null;
    if (d.signedRenewalInfo !== undefined) {
      ri = await verify(d.signedRenewalInfo);
      if (ri.environment !== env || ri.originalTransactionId !== tx.originalTransactionId) throw badRequest();
    }
    const product = productFor(tx.productId, cfg.bundleId);
    if (!product) return OK();
    if (typeof tx.originalTransactionId !== "string" || !/^\d{1,32}$/.test(tx.originalTransactionId)) return OK();
    const m = mapNotification(type, n.subtype, tx, ri, signedAt);
    if (!m) return OK();
    return await apply({
      p_user: accountToken(tx),
      p_otid: tx.originalTransactionId,
      p_product: product,
      p_status: m.status,
      p_period_end: isoMs(m.periodEnd),
      p_revoked_at: isoMs(m.revokedAt),
      p_auto_renew: ri ? ri.autoRenewStatus === 1 : null,
      p_txid: typeof tx.transactionId === "string" && /^\d{1,32}$/.test(tx.transactionId) ? tx.transactionId : null,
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
  D.serve(createHandler({
    db: dbFromEnv(env), dbMissing: dbMissingEnv(env), config: configOnce(env), appstore: appStoreConfig(env),
    appstoreProblem: appStoreConfigProblem(env),
  }));
}
