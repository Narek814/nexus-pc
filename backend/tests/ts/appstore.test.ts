// node --test: App Store (E7-2): JWS/x5c verification, ASC JWT, status
// mapping, appstore-notify and appstore-verify with mocked db and fetch.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  APPLE_ROOT_CA_G3_SHA256, appStoreConfig, ascJwt, ascKeyFromEnv, mapNotification, productFor, verifyAppleJws,
  JwsError, ASC_JWT_TTL_SEC, CHAIN_CACHE_MAX, chainCacheSize, type AppStoreConfig, type AscKey,
} from "../../supabase/functions/_shared/appstore.ts";
import { createHandler as notifyHandler, NOTIFY_IP_BUCKET } from "../../supabase/functions/appstore-notify/index.ts";
import { createHandler as verifyHandler, VERIFY_BUCKETS } from "../../supabase/functions/appstore-verify/index.ts";
import { makeChain, signJws, type Chain } from "./_appstore_chain.ts";
import { captureConsole, deps, FakeDb, NOW, post, USER_A, USER_B } from "./_helpers.ts";

const BUNDLE = "io.example.nexustest";
const APP_ID = 1234567890;
const MONTHLY = BUNDLE + ".pro.monthly";
const NOW_MS = NOW * 1000;
const DAY = 86400000;
const CFG: AppStoreConfig = { bundleId: BUNDLE, appAppleId: APP_ID, allowSandbox: false };
const SANDBOX_CFG: AppStoreConfig = { ...CFG, allowSandbox: true };

const chain = await makeChain({ now: NOW });
const other = await makeChain({ now: NOW });

const rejects = (p: Promise<unknown>, why?: RegExp) =>
  assert.rejects(p, (e: unknown) => e instanceof JwsError && (!why || why.test((e as Error).message)));

// ---------- JWS / x5c ----------

test("jws: valid chain -> payload", async () => {
  const p = await verifyAppleJws(await signJws({ a: 1 }, chain), NOW, chain.rootSha256);
  assert.deepEqual(p, { a: 1 });
});

test("jws: pinned Apple root constant is the published G3 fingerprint; test root rejected by default", async () => {
  assert.equal(APPLE_ROOT_CA_G3_SHA256, "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179");
  await rejects(verifyAppleJws(await signJws({ a: 1 }, chain), NOW), /root pin/);
});

test("jws: tampered payload / signature by another key / foreign root -> rejected", async () => {
  const jws = await signJws({ a: 1 }, chain);
  const [h, , s] = jws.split(".");
  const forged = h + "." + Buffer.from(JSON.stringify({ a: 2 })).toString("base64url") + "." + s;
  await rejects(verifyAppleJws(forged, NOW, chain.rootSha256), /jws signature/);
  // Other leaf key signs, but the header claims our chain.
  const mixed = await signJws({ a: 1 }, other, chain.x5c);
  await rejects(verifyAppleJws(mixed, NOW, chain.rootSha256), /jws signature/);
  // Complete foreign chain: root pin mismatch.
  await rejects(verifyAppleJws(await signJws({ a: 1 }, other), NOW, chain.rootSha256), /root pin/);
  // Pinned root, but leaf+intermediate from a foreign chain: chain break.
  const spliced = await signJws({ a: 1 }, other, [other.x5c[0], other.x5c[1], chain.x5c[2]]);
  await rejects(verifyAppleJws(spliced, NOW, chain.rootSha256), /chain/);
});

test("jws: wrong intermediate OID / missing leaf OID -> rejected", async () => {
  const c1 = await makeChain({ now: NOW, intermediateOid: "1.2.840.113635.100.6.2.99" });
  await rejects(verifyAppleJws(await signJws({}, c1), NOW, c1.rootSha256), /intermediate oid/);
  const c2 = await makeChain({ now: NOW, leafOid: "1.2.3.4" });
  await rejects(verifyAppleJws(await signJws({}, c2), NOW, c2.rootSha256), /leaf oid/);
});

test("jws: expired leaf / intermediate / root -> rejected; not yet valid -> rejected", async () => {
  for (const which of ["leaf", "intermediate", "root"] as const) {
    const c = await makeChain({ now: NOW, expired: which });
    await rejects(verifyAppleJws(await signJws({}, c), NOW, c.rootSha256), /cert time/);
  }
  await rejects(verifyAppleJws(await signJws({}, chain), NOW - 2 * 86400, chain.rootSha256), /cert time/);
});

test("jws: bad header (alg, x5c length/type) and malformed input -> rejected", async () => {
  const p = Buffer.from("{}").toString("base64url");
  const hdr = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  for (const h of [{ alg: "HS256", x5c: chain.x5c }, { alg: "ES256", x5c: chain.x5c.slice(0, 2) },
    { alg: "ES256", x5c: [...chain.x5c, chain.x5c[2]] }, { alg: "ES256", x5c: [1, 2, 3] }, { alg: "ES256" }]) {
    await rejects(verifyAppleJws(hdr(h) + "." + p + ".AAAA", NOW, chain.rootSha256));
  }
  for (const bad of ["", "a.b", "a.b.c.d", "!!.!!.!!"]) await rejects(verifyAppleJws(bad, NOW, chain.rootSha256));
  // Garbage certificate bytes.
  await rejects(verifyAppleJws(hdr({ alg: "ES256", x5c: ["AAAA", "AAAA", "AAAA"] }) + "." + p + ".AAAA",
    NOW, chain.rootSha256));
});

test("jws: basicConstraints cA required on root/intermediate, forbidden on leaf; unknown critical ext rejected", async () => {
  for (const ca of [{ root: false }, { root: null }, { intermediate: false }, { intermediate: null }, { leaf: true }]) {
    const c = await makeChain({ now: NOW, ca });
    await rejects(verifyAppleJws(await signJws({}, c), NOW, c.rootSha256), /basicConstraints/);
  }
  // Leaf without basicConstraints is accepted (cA absent).
  const ok = await makeChain({ now: NOW, ca: { leaf: null } });
  assert.deepEqual(await verifyAppleJws(await signJws({ x: 1 }, ok), NOW, ok.rootSha256), { x: 1 });
  for (const w of ["leaf", "intermediate", "root"] as const) {
    const c = await makeChain({ now: NOW, criticalUnknown: w });
    await rejects(verifyAppleJws(await signJws({}, c), NOW, c.rootSha256), /unknown critical/);
  }
});

test("jws: chain cache is bounded and does not skip time / JWS signature checks", async () => {
  const c = await makeChain({ now: NOW });
  await verifyAppleJws(await signJws({}, c), NOW, c.rootSha256); // cached now
  await rejects(verifyAppleJws(await signJws({}, c), NOW + 400 * 86400, c.rootSha256), /cert time/);
  await rejects(verifyAppleJws(await signJws({}, other, c.x5c), NOW, c.rootSha256), /jws signature/);
  for (let i = 0; i < CHAIN_CACHE_MAX + 3; i++) {
    const x = await makeChain({ now: NOW });
    await verifyAppleJws(await signJws({}, x), NOW, x.rootSha256);
  }
  assert.ok(chainCacheSize() <= CHAIN_CACHE_MAX);
});

// ---------- mapping ----------

test("productFor: only <bundle>.pro.monthly / .pro.yearly", () => {
  assert.equal(productFor(MONTHLY, BUNDLE), "pro_monthly");
  assert.equal(productFor(BUNDLE + ".pro.yearly", BUNDLE), "pro_yearly");
  for (const p of ["other.pro.monthly", BUNDLE + ".pro.lifetime", null, 1]) assert.equal(productFor(p, BUNDLE), null);
});

test("mapNotification: all types and subtypes", () => {
  const tx = { expiresDate: NOW_MS + 30 * DAY };
  const g = NOW_MS + 6 * DAY;
  const m = (t: string, st?: string, ri: Record<string, unknown> | null = null, t2: Record<string, unknown> = tx) =>
    mapNotification(t, st, t2, ri, NOW_MS);
  assert.deepEqual(m("SUBSCRIBED", "INITIAL_BUY"), { status: "active", periodEnd: tx.expiresDate, revokedAt: null });
  assert.equal(m("SUBSCRIBED", "RESUBSCRIBE")!.status, "active");
  assert.equal(m("DID_RENEW")!.status, "active");
  assert.equal(m("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED")!.status, "canceled");
  assert.equal(m("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED")!.status, "active");
  assert.deepEqual(m("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED",
    { isInBillingRetryPeriod: true, gracePeriodExpiresDate: g }), { status: "grace", periodEnd: g, revokedAt: null });
  assert.equal(m("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", { isInBillingRetryPeriod: true })!.status,
    "billing_retry");
  assert.equal(m("DID_CHANGE_RENEWAL_STATUS", "X"), null);
  assert.deepEqual(m("DID_FAIL_TO_RENEW", "GRACE_PERIOD", { gracePeriodExpiresDate: g }),
    { status: "grace", periodEnd: g, revokedAt: null });
  assert.equal(m("DID_FAIL_TO_RENEW", "GRACE_PERIOD", {})!.status, "billing_retry");
  assert.deepEqual(m("DID_FAIL_TO_RENEW"), { status: "billing_retry", periodEnd: tx.expiresDate, revokedAt: null });
  assert.equal(m("GRACE_PERIOD_EXPIRED")!.status, "expired");
  assert.equal(m("EXPIRED", "VOLUNTARY")!.status, "expired");
  assert.deepEqual(m("REFUND", undefined, null, { ...tx, revocationDate: NOW_MS - 5 }),
    { status: "refunded", periodEnd: tx.expiresDate, revokedAt: NOW_MS - 5 });
  assert.deepEqual(m("REVOKE"), { status: "revoked", periodEnd: tx.expiresDate, revokedAt: NOW_MS });
  for (const t of ["RENEWAL_EXTENDED", "REFUND_REVERSED", "OFFER_REDEEMED"]) {
    assert.deepEqual(m(t), { status: "active", periodEnd: tx.expiresDate, revokedAt: null }, t);
  }
  assert.deepEqual(m("DID_CHANGE_RENEWAL_PREF", "UPGRADE"), { status: null, periodEnd: null, revokedAt: null });
  for (const t of ["TEST", "PRICE_INCREASE", "REFUND_DECLINED", "CONSUMPTION_REQUEST", "X"]) {
    assert.equal(m(t), null, t);
  }
  assert.equal(m("DID_RENEW", undefined, null, {}), null); // no expiresDate
});

// ---------- ASC JWT ----------

async function p8(): Promise<{ pem: string; kp: CryptoKeyPair }> {
  const kp = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", kp.privateKey)).toString("base64");
  return { pem: `-----BEGIN PRIVATE KEY-----\n${der.match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----\n`, kp };
}
const ASC = await p8();
const ASC_ENV = { ASC_ISSUER_ID: "57246542-96fe-1a63-e053-0824d011072a", ASC_KEY_ID: "2X9R4HXF34", ASC_PRIVATE_KEY_P8: ASC.pem };

test("ascKeyFromEnv: PEM (also with literal \\n); missing/malformed -> null", async () => {
  assert.ok(await ascKeyFromEnv((n) => (ASC_ENV as Record<string, string>)[n]));
  const esc = { ...ASC_ENV, ASC_PRIVATE_KEY_P8: ASC.pem.replace(/\n/g, "\\n") };
  assert.ok(await ascKeyFromEnv((n) => (esc as Record<string, string>)[n]));
  for (const over of [{ ASC_ISSUER_ID: "" }, { ASC_KEY_ID: "bad id" }, { ASC_PRIVATE_KEY_P8: "x" },
    { ASC_PRIVATE_KEY_P8: "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----" }]) {
    const e = { ...ASC_ENV, ...over } as Record<string, string>;
    assert.equal(await ascKeyFromEnv((n) => e[n]), null);
  }
});

test("ascJwt: ES256, kid, iss, aud, bid, ttl 300 s, valid signature", async () => {
  const k = (await ascKeyFromEnv((n) => (ASC_ENV as Record<string, string>)[n]))!;
  const jwt = await ascJwt(k, BUNDLE, NOW);
  const [h, p, s] = jwt.split(".");
  assert.deepEqual(JSON.parse(Buffer.from(h, "base64url").toString()), { alg: "ES256", kid: ASC_ENV.ASC_KEY_ID, typ: "JWT" });
  const pl = JSON.parse(Buffer.from(p, "base64url").toString());
  assert.deepEqual(pl, { iss: ASC_ENV.ASC_ISSUER_ID, iat: NOW, exp: NOW + 300, aud: "appstoreconnect-v1", bid: BUNDLE });
  assert.ok(ASC_JWT_TTL_SEC <= 300);
  assert.ok(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, ASC.kp.publicKey,
    Buffer.from(s, "base64url"), new TextEncoder().encode(h + "." + p)));
});

test("appStoreConfig: bundle required, sandbox only with exact 'true'", () => {
  const c = (e: Record<string, string>) => appStoreConfig((n) => e[n]);
  assert.equal(c({}), null);
  assert.deepEqual(c({ APPLE_BUNDLE_ID: BUNDLE, APPLE_APP_APPLE_ID: "42", APPSTORE_ALLOW_SANDBOX: "true" }),
    { bundleId: BUNDLE, appAppleId: 42, allowSandbox: true });
  for (const v of ["1", "TRUE", "yes", ""]) {
    assert.equal(c({ APPLE_BUNDLE_ID: BUNDLE, APPSTORE_ALLOW_SANDBOX: v })!.allowSandbox, false);
  }
});

// ---------- appstore-notify ----------

const OTID = "2000000123456789";
const TXID = "2000000999999999";

function txPayload(over: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    transactionId: TXID, originalTransactionId: OTID, bundleId: BUNDLE, productId: MONTHLY,
    purchaseDate: NOW_MS - DAY, expiresDate: NOW_MS + 30 * DAY, appAccountToken: USER_A.toUpperCase(),
    environment: "Production", signedDate: NOW_MS, type: "Auto-Renewable Subscription", ...over,
  };
}

async function notification(o: {
  type?: string; subtype?: string; uuid?: string; env?: string; tx?: Record<string, unknown> | null;
  ri?: Record<string, unknown> | null; data?: Record<string, unknown>; c?: Chain; signedDate?: number;
} = {}): Promise<string> {
  const c = o.c ?? chain;
  const env = o.env ?? "Production";
  const data: Record<string, unknown> = { appAppleId: APP_ID, bundleId: BUNDLE, environment: env, ...o.data };
  if (o.tx !== null) data.signedTransactionInfo = await signJws(txPayload({ environment: env, ...o.tx }), c);
  if (o.ri) data.signedRenewalInfo = await signJws({ originalTransactionId: OTID, environment: env, ...o.ri }, c);
  return await signJws({
    notificationType: o.type ?? "SUBSCRIBED", subtype: o.subtype, notificationUUID: o.uuid ?? "6c0c9a5c-1f0e-4b1d-9a1e-0d3b8e1f2a3b",
    data, version: "2.0", signedDate: o.signedDate ?? NOW_MS,
  }, c);
}

// Stateful ledger: second event id -> 'duplicate'.
function ledgerDb(result?: (a: Record<string, unknown>) => unknown) {
  const seen = new Set<string>();
  return new FakeDb({
    apply_appstore_event: (a) => {
      if (result) return result(a);
      if (seen.has(a.p_event_id as string)) return "duplicate";
      seen.add(a.p_event_id as string);
      return "applied";
    },
  });
}

function notify(db: FakeDb | null = ledgerDb(), cfg: AppStoreConfig | null = CFG, root = chain.rootSha256) {
  const lines: string[] = [];
  return { h: notifyHandler({ db, config: deps(null).config, appstore: cfg, now: () => NOW, log: (l) => lines.push(l), rootSha256: root }), db, lines };
}

test("notify: SUBSCRIBED -> apply with values only from verified JWS; 200 {}", async () => {
  const { h, db, lines } = notify();
  const res = await h(post({ signedPayload: await notification({ ri: { autoRenewStatus: 1 } }) }));
  assert.equal(res.status, 200);
  assert.equal(await res.text(), "{}");
  assert.equal(db!.writes().length, 1);
  assert.deepEqual(db!.writes()[0].args, {
    p_event_id: "6c0c9a5c-1f0e-4b1d-9a1e-0d3b8e1f2a3b", p_env: "Production", p_type: "SUBSCRIBED",
    p_signed_at: new Date(NOW_MS).toISOString(), p_user: USER_A, p_otid: OTID, p_product: "pro_monthly",
    p_status: "active", p_period_end: new Date(NOW_MS + 30 * DAY).toISOString(), p_revoked_at: null,
    p_auto_renew: true, p_txid: TXID,
  });
  assert.equal(db!.writes()[0].opts, undefined); // service_role
  assert.deepEqual(Object.keys(JSON.parse(lines[0])).sort(), ["fn", "ms", "status"]);
});

test("notify: duplicate notificationUUID -> 200, second call 'duplicate' only", async () => {
  const { h, db } = notify();
  const body = { signedPayload: await notification() };
  assert.equal((await h(post(body))).status, 200);
  const r2 = await h(post(body));
  assert.equal(r2.status, 200);
  assert.equal(await r2.text(), "{}");
  assert.equal(db!.writes().length, 2);
});

test("notify: forged signature, foreign root, bad bundleId, appAppleId -> 400, no write", async () => {
  const good = await notification();
  const [hh, , s] = good.split(".");
  const forgedPayload = hh + "." + Buffer.from(JSON.stringify({ notificationType: "SUBSCRIBED" })).toString("base64url") + "." + s;
  const cases = [
    forgedPayload,
    await notification({ c: other }),
    await notification({ data: { bundleId: "evil.app" } }),
    await notification({ tx: { bundleId: "evil.app" } }),
    await notification({ data: { appAppleId: 1 } }),
    await notification({ tx: { environment: "Sandbox" } }), // tx env != notification env
    await notification({ ri: { originalTransactionId: "1" } }),
  ];
  for (const sp of cases) {
    const { h, db } = notify();
    const res = await h(post({ signedPayload: sp }));
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { error: "bad.request" });
    assert.equal(db!.writes().length, 0);
  }
  // Default (production) pin rejects the test chain as well.
  const { h, db } = notify(ledgerDb(), CFG, APPLE_ROOT_CA_G3_SHA256);
  assert.equal((await h(post({ signedPayload: good }))).status, 400);
  assert.equal(db!.writes().length, 0);
});

test("notify: forged inner transaction (other chain) inside a valid outer JWS -> 400, no write", async () => {
  const forgedTx = await signJws(txPayload(), other);
  const sp = await signJws({ notificationType: "SUBSCRIBED", notificationUUID: "u-1", signedDate: NOW_MS,
    data: { appAppleId: APP_ID, bundleId: BUNDLE, environment: "Production", signedTransactionInfo: forgedTx } }, chain);
  const { h, db } = notify();
  assert.equal((await h(post({ signedPayload: sp }))).status, 400);
  assert.equal(db!.writes().length, 0);
});

test("notify: Sandbox rejected unless APPSTORE_ALLOW_SANDBOX; allowed -> applied with env Sandbox", async () => {
  const sp = await notification({ env: "Sandbox", data: { appAppleId: undefined } });
  const a = notify();
  assert.equal((await a.h(post({ signedPayload: sp }))).status, 400);
  assert.equal(a.db!.writes().length, 0);
  const b = notify(ledgerDb(), SANDBOX_CFG);
  assert.equal((await b.h(post({ signedPayload: sp }))).status, 200);
  assert.equal(b.db!.writes()[0].args.p_env, "Sandbox");
  const x = await notification({ env: "Xcode" });
  const c = notify(ledgerDb(), SANDBOX_CFG);
  assert.equal((await c.h(post({ signedPayload: x }))).status, 400);
});

test("notify: Production without APPLE_APP_APPLE_ID -> 500 (Apple retries), no write", async () => {
  const { h, db } = notify(ledgerDb(), { ...CFG, appAppleId: null });
  const res = await h(post({ signedPayload: await notification() }));
  assert.equal(res.status, 500);
  assert.equal(db!.writes().length, 0);
});

test("notify: grace -> period_end = gracePeriodExpiresDate; REFUND -> refunded + revocationDate", async () => {
  const g = NOW_MS + 16 * DAY;
  const a = notify();
  await a.h(post({ signedPayload: await notification({ type: "DID_FAIL_TO_RENEW", subtype: "GRACE_PERIOD",
    tx: { expiresDate: NOW_MS - DAY }, ri: { gracePeriodExpiresDate: g, autoRenewStatus: 1 } }) }));
  assert.equal(a.db!.writes()[0].args.p_status, "grace");
  assert.equal(a.db!.writes()[0].args.p_period_end, new Date(g).toISOString());
  const b = notify();
  await b.h(post({ signedPayload: await notification({ type: "REFUND", tx: { revocationDate: NOW_MS - 1000 } }) }));
  assert.equal(b.db!.writes()[0].args.p_status, "refunded");
  assert.equal(b.db!.writes()[0].args.p_revoked_at, new Date(NOW_MS - 1000).toISOString());
  assert.equal(b.db!.writes()[0].args.p_auto_renew, null);
});

test("notify: DID_CHANGE_RENEWAL_PREF -> p_status/p_period_end null, product from JWS; RENEWAL_EXTENDED -> active", async () => {
  const a = notify();
  await a.h(post({ signedPayload: await notification({ type: "DID_CHANGE_RENEWAL_PREF", subtype: "UPGRADE",
    tx: { productId: BUNDLE + ".pro.yearly" }, ri: { autoRenewStatus: 1 } }) }));
  const x = a.db!.writes()[0].args;
  assert.equal(x.p_status, null);
  assert.equal(x.p_period_end, null);
  assert.equal(x.p_product, "pro_yearly");
  const b = notify();
  await b.h(post({ signedPayload: await notification({ type: "RENEWAL_EXTENDED", tx: { expiresDate: NOW_MS + 40 * DAY } }) }));
  assert.equal(b.db!.writes()[0].args.p_status, "active");
  assert.equal(b.db!.writes()[0].args.p_period_end, new Date(NOW_MS + 40 * DAY).toISOString());
});

test("notify: IP limit (300/min) checked first; limited -> 429 without write", async () => {
  assert.deepEqual(NOTIFY_IP_BUCKET, { name: "edge_ip_appstore_notify", limit: 300, windowSec: 60 });
  const ok = notify();
  await ok.h(post({ signedPayload: await notification() }));
  assert.deepEqual(ok.db!.names(), ["rate_limit_hit", "apply_appstore_event"]);
  assert.equal(ok.db!.calls[0].args.p_bucket, NOTIFY_IP_BUCKET.name);
  assert.ok(!String(ok.db!.calls[0].args.p_key).includes("198.51.100.7"));
  const db = new FakeDb({ rate_limit_hit: () => false, apply_appstore_event: () => "applied" });
  const { h } = notify(db);
  assert.equal((await h(post({ signedPayload: await notification() }))).status, 429);
  assert.equal(db.writes().length, 0);
});

test("logs (default console): bad payload / bad ASC key leak no JWT, txid, uid, PEM, signedPayload", async () => {
  const sp = await notification();
  const broken = sp.slice(0, -10) + "AAAAAAAAAA";
  const n = notifyHandler({ db: ledgerDb(), config: deps(null).config, appstore: CFG, now: () => NOW,
    rootSha256: chain.rootSha256 });
  const a = await captureConsole(() => n(post({ signedPayload: broken })));
  assert.equal(a.result.status, 400);
  const badEnv = { ...ASC_ENV, ASC_PRIVATE_KEY_P8: ASC.pem.replace(/[A-Za-z]{10}/, "!!!!!!!!!!") } as Record<string, string>;
  const v = verifyHandler({ ...deps(new FakeDb({ apply_appstore_event: () => "applied", entitlement_for_user: () => ENT_PRO })),
    log: undefined, user: async () => USER_A, appstore: CFG, ascKey: () => ascKeyFromEnv((k) => badEnv[k]),
    fetchFn: appleFetch({ [PROD]: json(200, await signedTx()) }).f, rootSha256: chain.rootSha256 });
  const b = await captureConsole(() => v(post({ transactionId: TXID }, BEARER)));
  assert.equal(b.result.status, 500);
  const all = [...a.out, ...b.out].map((o) => o.line).join("\n") + (await a.result.text()) + (await b.result.text());
  // CFG-DIAG: the bad ASC key adds exactly one diag line with names only.
  assert.equal(a.out.length + b.out.length, 3);
  assert.deepEqual(b.out.map((o) => JSON.parse(o.line)).filter((o) => o.diag),
    [{ fn: "appstore-verify", diag: "config", missing: ["asc_key"] }]);
  for (const s of [JWT, TXID, OTID, USER_A, sp.slice(0, 40), broken.slice(-40), ASC.pem.split("\n")[1],
    badEnv.ASC_PRIVATE_KEY_P8.split("\n")[1], "BEGIN PRIVATE KEY"]) {
    assert.ok(!all.includes(s), "leak");
  }
});

test("notify: no appAccountToken -> p_user null (row found by otid in SQL)", async () => {
  const { h, db } = notify();
  await h(post({ signedPayload: await notification({ type: "DID_RENEW", tx: { appAccountToken: undefined } }) }));
  assert.equal(db!.writes()[0].args.p_user, null);
  assert.equal(db!.writes()[0].args.p_otid, OTID);
});

test("notify: TEST -> ledger only; unknown product / type / no data -> 200 without write", async () => {
  const t = notify();
  assert.equal((await t.h(post({ signedPayload: await notification({ type: "TEST", tx: null }) }))).status, 200);
  assert.equal(t.db!.writes()[0].args.p_otid, null);
  assert.equal(t.db!.writes()[0].args.p_status, null);
  for (const sp of [await notification({ tx: { productId: BUNDLE + ".coins" } }),
    await notification({ type: "PRICE_INCREASE" }), await notification({ tx: null }),
    await signJws({ notificationType: "SUBSCRIBED", notificationUUID: "u", signedDate: NOW_MS, summary: {} }, chain)]) {
    const { h, db } = notify();
    const res = await h(post({ signedPayload: sp }));
    assert.equal(res.status, 200);
    assert.equal(db!.writes().length, 0);
  }
});

test("notify: SQL results -> stale/owner_mismatch/orphan 200; rejected 400; db failure 500", async () => {
  const sp = await notification();
  for (const [r, st] of [["stale", 200], ["owner_mismatch", 200], ["orphan", 200], ["rejected", 400],
    ["weird", 500]] as const) {
    const { h } = notify(ledgerDb(() => r));
    assert.equal((await h(post({ signedPayload: sp }))).status, st, r);
  }
  const { h } = notify(ledgerDb(() => { throw new Error("db down"); }));
  const res = await h(post({ signedPayload: sp }));
  assert.equal(res.status, 500);
  assert.deepEqual(await res.json(), { error: "internal" });
});

test("notify: bad body (shape, extra field, not JSON, too large) -> 400/413; not configured -> 500", async () => {
  const sp = await notification();
  for (const b of [{}, { signedPayload: 1 }, { signedPayload: sp, x: 1 }, "nope", '{"signedPayload":"a","signedPayload":"b"}']) {
    const { h, db } = notify();
    assert.equal((await h(post(b))).status, 400);
    assert.equal(db!.writes().length, 0);
  }
  const { h } = notify();
  assert.equal((await h(post({ signedPayload: "a".repeat(70000) }))).status, 413);
  assert.equal((await notify(null).h(post({ signedPayload: sp }))).status, 500);
  assert.equal((await notify(ledgerDb(), null).h(post({ signedPayload: sp }))).status, 500);
});

// ---------- appstore-verify ----------

const ENT_PRO = [{ state: "active", plan: "pro", features: ["profiles"] }];

interface FetchCall { url: string; auth: string }

function appleFetch(answers: Record<string, () => Response>) {
  const calls: FetchCall[] = [];
  const f = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    calls.push({ url, auth: String((init?.headers as Record<string, string>)?.authorization ?? "") });
    for (const [prefix, fn] of Object.entries(answers)) if (url.startsWith(prefix)) return fn();
    throw new Error("unexpected fetch " + url);
  }) as typeof fetch;
  return { f, calls };
}
const PROD = "https://api.storekit.itunes.apple.com/inApps/v1/transactions/";
const SBX = "https://api.storekit-sandbox.itunes.apple.com/inApps/v1/transactions/";
const json = (status: number, o: unknown) => () => new Response(JSON.stringify(o), { status });
const NOT_FOUND = json(404, { errorCode: 4040010, errorMessage: "Transaction id not found." });

const JWT = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.c2ln";
const BEARER = { authorization: "Bearer " + JWT };

async function verifySetup(o: {
  answers?: Record<string, () => Response>; cfg?: AppStoreConfig; db?: FakeDb; uid?: string | null;
} = {}) {
  const db = o.db ?? new FakeDb({
    apply_appstore_event: () => "applied",
    entitlement_for_user: () => ENT_PRO,
  });
  const { f, calls } = appleFetch(o.answers ?? {});
  const key: AscKey | null = await ascKeyFromEnv((n) => (ASC_ENV as Record<string, string>)[n]);
  const d = deps(db);
  const h = verifyHandler({
    ...d, user: async (j) => (j === JWT ? (o.uid === undefined ? USER_A : o.uid) : null),
    appstore: o.cfg ?? CFG, ascKey: async () => key, fetchFn: f, rootSha256: chain.rootSha256,
  });
  return { h, db, calls, lines: d.lines };
}

const signedTx = async (over: Record<string, unknown> = {}, c: Chain = chain) =>
  ({ signedTransactionInfo: await signJws(txPayload(over), c) });

test("verify: production 200 -> applied with token user, returns plan from entitlement_for_user", async () => {
  const { h, db, calls } = await verifySetup({ answers: { [PROD]: json(200, await signedTx()) } });
  const res = await h(post({ transactionId: TXID }, BEARER));
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { plan: "pro", state: "active", expires: new Date(NOW_MS + 30 * DAY).toISOString() });
  assert.deepEqual(calls.map((c) => c.url), [PROD + TXID]);
  // ASC JWT sent to Apple, not the user JWT.
  const asc = calls[0].auth.replace(/^Bearer /, "");
  assert.notEqual(asc, JWT);
  assert.equal(JSON.parse(Buffer.from(asc.split(".")[1], "base64url").toString()).aud, "appstoreconnect-v1");
  assert.deepEqual(db.names(), ["rate_limit_hit", "rate_limit_hit", "apply_appstore_event", "entitlement_for_user"]);
  assert.equal(db.calls[0].args.p_bucket, VERIFY_BUCKETS.ip.name);
  assert.equal(db.calls[1].args.p_bucket, VERIFY_BUCKETS.user.name);
  assert.deepEqual(db.calls[2].args, {
    p_event_id: `verify:${TXID}:${NOW_MS}`, p_env: "Production", p_type: "VERIFY", p_user: USER_A, p_otid: OTID,
    p_product: "pro_monthly", p_status: "active", p_period_end: new Date(NOW_MS + 30 * DAY).toISOString(),
    p_revoked_at: null, p_auto_renew: null, p_signed_at: new Date(NOW_MS).toISOString(), p_txid: TXID,
  });
  assert.deepEqual(db.calls[3].args, { p_user_id: USER_A });
});

test("verify: 4040010 -> sandbox only with APPSTORE_ALLOW_SANDBOX=true", async () => {
  const sbx = await signedTx({ environment: "Sandbox" });
  const a = await verifySetup({ answers: { [PROD]: NOT_FOUND, [SBX]: json(200, sbx) }, cfg: SANDBOX_CFG });
  const ra = await a.h(post({ transactionId: TXID }, BEARER));
  assert.equal(ra.status, 200);
  assert.deepEqual(a.calls.map((c) => c.url), [PROD + TXID, SBX + TXID]);
  assert.equal(a.db.calls[2].args.p_env, "Sandbox");
  const b = await verifySetup({ answers: { [PROD]: NOT_FOUND, [SBX]: json(200, sbx) } });
  const rb = await b.h(post({ transactionId: TXID }, BEARER));
  assert.equal(rb.status, 400);
  assert.deepEqual(b.calls.map((c) => c.url), [PROD + TXID]);
  assert.deepEqual(b.db.names(), ["rate_limit_hit", "rate_limit_hit"]);
  // Sandbox transaction returned by the production endpoint: rejected.
  const c = await verifySetup({ answers: { [PROD]: json(200, sbx) }, cfg: SANDBOX_CFG });
  assert.equal((await c.h(post({ transactionId: TXID }, BEARER))).status, 503);
  assert.ok(!c.db.names().includes("apply_appstore_event"));
});

test("verify: Production 401 -> Sandbox retry only with APPSTORE_ALLOW_SANDBOX=true", async () => {
  const sbx = await signedTx({ environment: "Sandbox" });
  const P401 = json(401, { errorCode: 4010001 });
  const a = await verifySetup({ answers: { [PROD]: P401, [SBX]: json(200, sbx) }, cfg: SANDBOX_CFG });
  assert.equal((await a.h(post({ transactionId: TXID }, BEARER))).status, 200);
  assert.deepEqual(a.calls.map((c) => c.url), [PROD + TXID, SBX + TXID]);
  assert.equal(a.db.calls[2].args.p_env, "Sandbox");
  const b = await verifySetup({ answers: { [PROD]: P401, [SBX]: json(200, sbx) } });
  const rb = await b.h(post({ transactionId: TXID }, BEARER));
  assert.equal(rb.status, 503);
  assert.deepEqual(await rb.json(), { error: "appstore.unavailable" });
  assert.deepEqual(b.calls.map((c) => c.url), [PROD + TXID]);
  const c = await verifySetup({ answers: { [PROD]: P401, [SBX]: json(401, {}) }, cfg: SANDBOX_CFG });
  const rc = await c.h(post({ transactionId: TXID }, BEARER));
  assert.equal(rc.status, 503);
  assert.deepEqual(await rc.json(), { error: "appstore.unavailable" });
  assert.deepEqual(c.calls.map((x) => x.url), [PROD + TXID, SBX + TXID]);
  const d = c.lines.map((l) => JSON.parse(l)).filter((o) => o.diag);
  assert.deepEqual(d, [{ fn: "appstore-verify", diag: "apple_api", env: "Sandbox", status: 401, prodStatus: 401 }]);
  for (const s of [TXID, JWT, USER_A, "Bearer", "eyJ"]) assert.ok(!c.lines.join("\n").includes(s), "leak: " + s);
  assert.ok(!c.db.names().includes("apply_appstore_event"));
});

test("verify: foreign appAccountToken / none -> 403 appstore.account_mismatch, no write", async () => {
  for (const over of [{ appAccountToken: USER_B }, { appAccountToken: undefined }, { appAccountToken: "nope" }]) {
    const { h, db } = await verifySetup({ answers: { [PROD]: json(200, await signedTx(over)) } });
    const res = await h(post({ transactionId: TXID }, BEARER));
    assert.equal(res.status, 403);
    assert.deepEqual(await res.json(), { error: "appstore.account_mismatch" });
    assert.ok(!db.names().includes("apply_appstore_event"));
  }
  // SQL says the subscription belongs to another account (first buyer keeps Pro).
  const db = new FakeDb({ apply_appstore_event: () => "owner_mismatch", entitlement_for_user: () => ENT_PRO });
  const { h } = await verifySetup({ answers: { [PROD]: json(200, await signedTx()) }, db });
  const res = await h(post({ transactionId: TXID }, BEARER));
  assert.equal(res.status, 403);
  assert.deepEqual(await res.json(), { error: "appstore.account_mismatch" });
});

test("verify: Apple errors / forged response -> 503 appstore.unavailable; wrong bundle/txid -> 400", async () => {
  for (const ans of [json(500, {}), json(401, {}), json(200, { x: 1 }), () => new Response("not json", { status: 200 }),
    json(200, await signedTx({}, other))]) {
    const { h, db } = await verifySetup({ answers: { [PROD]: ans } });
    const res = await h(post({ transactionId: TXID }, BEARER));
    assert.equal(res.status, 503);
    assert.deepEqual(await res.json(), { error: "appstore.unavailable" });
    assert.ok(!db.names().includes("apply_appstore_event"));
  }
  for (const over of [{ bundleId: "evil.app" }, { transactionId: "1" }, { productId: "evil.app.pro.monthly" }]) {
    const { h, db } = await verifySetup({ answers: { [PROD]: json(200, await signedTx(over)) } });
    assert.equal((await h(post({ transactionId: TXID }, BEARER))).status, 400);
    assert.ok(!db.names().includes("apply_appstore_event"));
  }
});

test("verify: each 503 logs one safe diag line (apple_api / jws / env), response unchanged", async () => {
  const diags = async (ans: () => Response, cfg?: AppStoreConfig) => {
    const { h, lines } = await verifySetup({ answers: { [PROD]: ans }, cfg });
    const res = await h(post({ transactionId: TXID }, BEARER));
    assert.equal(res.status, 503);
    assert.deepEqual(await res.json(), { error: "appstore.unavailable" });
    const all = lines.join("\n");
    for (const s of [TXID, JWT, USER_A, "Bearer", "eyJ"]) assert.ok(!all.includes(s), "leak: " + s);
    const d = lines.map((l) => JSON.parse(l)).filter((o) => o.diag);
    assert.equal(d.length, 1);
    assert.equal(d[0].fn, "appstore-verify");
    return d[0];
  };
  assert.deepEqual(await diags(json(401, { errorCode: 4010001, errorMessage: "secret-ish text" })),
    { fn: "appstore-verify", diag: "apple_api", env: "Production", status: 401, errorCode: 4010001 });
  assert.deepEqual(await diags(json(500, {})),
    { fn: "appstore-verify", diag: "apple_api", env: "Production", status: 500 });
  assert.deepEqual(await diags(() => { throw new TypeError("net down"); }),
    { fn: "appstore-verify", diag: "apple_api", env: "Production", status: "network" });
  assert.deepEqual(await diags(() => new Response("x".repeat(70000), { status: 200 })),
    { fn: "appstore-verify", diag: "apple_api", env: "Production", status: "too_large" });
  const j = await diags(json(200, await signedTx({}, other)));
  assert.equal(j.diag, "jws");
  assert.ok(typeof j.error === "string" && j.error.length <= 120 && j.error.startsWith("JwsError"), j.error);
  assert.deepEqual(Object.keys(j).sort(), ["diag", "error", "fn"]);
  const e = await diags(json(200, await signedTx({ environment: "Sandbox" })));
  assert.deepEqual(e, { fn: "appstore-verify", diag: "env", txEnvironment: "Sandbox", expected: "Production" });
});

test("verify never downgrades: old (expired), upgraded, revoked txid -> nothing applied, Pro kept", async () => {
  for (const over of [{ expiresDate: NOW_MS - 1 }, { isUpgraded: true }, { revocationDate: NOW_MS - 5 },
    { revocationDate: NOW_MS - 5, revocationReason: 1 }]) {
    const db = new FakeDb({ apply_appstore_event: () => "applied", entitlement_for_user: () => ENT_PRO });
    const { h } = await verifySetup({ answers: { [PROD]: json(200, await signedTx(over)) }, db });
    const res = await h(post({ transactionId: TXID }, BEARER));
    assert.equal(res.status, 200);
    // Current entitlement from SQL: Pro stays (expires null: this txid is not the active one).
    assert.deepEqual(await res.json(), { plan: "pro", state: "active", expires: null });
    assert.ok(!db.names().includes("apply_appstore_event"), JSON.stringify(over));
  }
});

test("verify: SQL orphan (caller deleted meanwhile) -> 401 auth.required", async () => {
  const db = new FakeDb({ apply_appstore_event: () => "orphan", entitlement_for_user: () => ENT_PRO });
  const { h } = await verifySetup({ answers: { [PROD]: json(200, await signedTx()) }, db });
  const res = await h(post({ transactionId: TXID }, BEARER));
  assert.equal(res.status, 401);
  assert.deepEqual(await res.json(), { error: "auth.required" });
});

test("verify: IP limit before GoTrue lookup, user limit after", async () => {
  let looked = 0;
  const run = async (limited: string | null) => {
    const db = new FakeDb({ rate_limit_hit: (a) => a.p_bucket !== limited,
      apply_appstore_event: () => "applied", entitlement_for_user: () => ENT_PRO });
    const d = deps(db);
    const key = await ascKeyFromEnv((n) => (ASC_ENV as Record<string, string>)[n]);
    const h = verifyHandler({ ...d, user: async () => { looked++; return USER_A; }, appstore: CFG,
      ascKey: async () => key, fetchFn: appleFetch({ [PROD]: json(200, await signedTx()) }).f, rootSha256: chain.rootSha256 });
    return (await h(post({ transactionId: TXID }, BEARER))).status;
  };
  assert.equal(await run(VERIFY_BUCKETS.ip.name), 429);
  assert.equal(looked, 0);
  assert.equal(await run(VERIFY_BUCKETS.user.name), 429);
  assert.equal(looked, 1);
});

test("verify: auth, body, rate limit, config", async () => {
  const { h, db } = await verifySetup();
  assert.equal((await h(post({ transactionId: TXID }))).status, 401);
  assert.equal((await h(post({ transactionId: TXID }, { authorization: "Bearer a.b.c" }))).status, 401);
  for (const b of [{}, { transactionId: 1 }, { transactionId: "abc" }, { transactionId: TXID, userId: USER_B }]) {
    assert.equal((await h(post(b, BEARER))).status, 400);
  }
  // Only the IP limit ran (for the JWT rejected by GoTrue); nothing else.
  assert.deepEqual(db.names(), ["rate_limit_hit"]);
  const rl = new FakeDb({ rate_limit_hit: () => false });
  const r = await verifySetup({ db: rl });
  const res = await r.h(post({ transactionId: TXID }, BEARER));
  assert.equal(res.status, 429);
  assert.equal(r.calls.length, 0);
  const nc = verifyHandler({ ...deps(new FakeDb()), user: null, appstore: CFG, ascKey: async () => null });
  assert.equal((await nc(post({ transactionId: TXID }, BEARER))).status, 500);
});

test("verify/notify: secrets, JWTs and ids never in logs or responses", async () => {
  const { h, lines } = await verifySetup({ answers: { [PROD]: json(200, await signedTx()) } });
  const { result, out } = await captureConsole(() => h(post({ transactionId: TXID }, BEARER)));
  const body = await result.text();
  const n = notify();
  await n.h(post({ signedPayload: await notification() }));
  const all = [...lines, ...n.lines, ...out.map((o) => o.line)].join("\n");
  for (const s of [ASC.pem.split("\n")[1], ASC_ENV.ASC_KEY_ID, ASC_ENV.ASC_ISSUER_ID, JWT, USER_A, TXID, OTID]) {
    assert.ok(!all.includes(s), "leak in logs");
  }
  for (const s of [ASC.pem.split("\n")[1], ASC_ENV.ASC_KEY_ID, JWT, USER_A, TXID]) assert.ok(!body.includes(s));
});
