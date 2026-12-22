// App Store (E7-2): verification of Apple JWS (ES256, x5c chain to the pinned
// Apple Root CA - G3), App Store Server API JWT, product mapping and the
// notification -> subscription status mapping. WebCrypto and a minimal DER
// reader only, no packages. Secret values (ASC_PRIVATE_KEY_P8 etc.) are never
// logged or returned.

import type { EnvGet } from "./db.ts";
import { b64uEncode } from "./entitlement.ts";

// SHA-256 of the DER of "Apple Root CA - G3" (ECDSA P-384, valid to 2039-04-30),
// https://www.apple.com/certificateauthority/AppleRootCA-G3.cer and the Apple
// root store list (support.apple.com/121728). Tests pass their own root
// fingerprint as a parameter; there is no env override in production.
export const APPLE_ROOT_CA_G3_SHA256 =
  "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";
// Apple marker extensions: intermediate (WWDR) and leaf (receipt signing).
export const OID_APPLE_INTERMEDIATE = "1.2.840.113635.100.6.2.1";
export const OID_APPLE_LEAF = "1.2.840.113635.100.6.11.1";

const OID_EC_PUBLIC_KEY = "1.2.840.10045.2.1";
const CURVES: Record<string, { name: "P-256" | "P-384"; size: number }> = {
  "1.2.840.10045.3.1.7": { name: "P-256", size: 32 },
  "1.3.132.0.34": { name: "P-384", size: 48 },
};
const SIG_HASH: Record<string, "SHA-256" | "SHA-384"> = {
  "1.2.840.10045.4.3.2": "SHA-256",
  "1.2.840.10045.4.3.3": "SHA-384",
};

export class JwsError extends Error {}
const fail = (why: string): never => { throw new JwsError(why); };

// ---- base64 ----

const B64U_RE = /^[A-Za-z0-9_-]*$/;
const B64_RE = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

export function b64uDecode(s: string): Uint8Array {
  if (!B64U_RE.test(s) || s.length % 4 === 1) fail("b64u");
  const b = atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4));
  return Uint8Array.from(b, (c) => c.charCodeAt(0));
}

function b64Decode(s: string): Uint8Array {
  if (s.length === 0 || !B64_RE.test(s)) fail("b64");
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}

function hexOf(b: Uint8Array): string {
  let h = "";
  for (const x of b) h += x.toString(16).padStart(2, "0");
  return h;
}

function eq(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i];
  return d === 0;
}

// ---- minimal DER reader ----

interface Tlv { tag: number; start: number; hdr: number; len: number; end: number }

function readTlv(b: Uint8Array, at: number, limit = b.length): Tlv {
  if (at + 2 > limit) fail("der");
  const tag = b[at];
  if ((tag & 0x1f) === 0x1f) fail("der tag");
  let len = b[at + 1];
  let hdr = 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n === 0 || n > 3 || at + 2 + n > limit) fail("der len");
    len = 0;
    for (let i = 0; i < n; i++) len = len * 256 + b[at + 2 + i];
    if (len < 128 || (n > 1 && b[at + 2] === 0)) fail("der len form");
    hdr = 2 + n;
  }
  const end = at + hdr + len;
  if (end > limit) fail("der overflow");
  return { tag, start: at, hdr, len, end };
}

function children(b: Uint8Array, t: Tlv): Tlv[] {
  const out: Tlv[] = [];
  for (let at = t.start + t.hdr; at < t.end;) {
    const c = readTlv(b, at, t.end);
    out.push(c);
    at = c.end;
  }
  return out;
}

const body = (b: Uint8Array, t: Tlv): Uint8Array => b.subarray(t.start + t.hdr, t.end);
const raw = (b: Uint8Array, t: Tlv): Uint8Array => b.subarray(t.start, t.end);

function expect(t: Tlv | undefined, tag: number): Tlv {
  if (!t || t.tag !== tag) fail("der shape");
  return t as Tlv;
}

function oidOf(b: Uint8Array, t: Tlv): string {
  expect(t, 0x06);
  const v = body(b, t);
  if (v.length === 0) fail("oid");
  const parts: number[] = [];
  let acc = 0;
  for (let i = 0; i < v.length; i++) {
    acc = acc * 128 + (v[i] & 0x7f);
    if (acc > Number.MAX_SAFE_INTEGER / 128) fail("oid");
    if (!(v[i] & 0x80)) { parts.push(acc); acc = 0; }
  }
  if (v[v.length - 1] & 0x80) fail("oid");
  const first = parts.shift()!;
  const head = first < 80 ? [Math.floor(first / 40), first % 40] : [2, first - 80];
  return [...head, ...parts].join(".");
}

function timeOf(b: Uint8Array, t: Tlv): number {
  const s = new TextDecoder().decode(body(b, t));
  let m: RegExpExecArray | null;
  let y: number;
  if (t.tag === 0x17 && (m = /^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(s))) {
    y = Number(m[1]);
    y += y < 50 ? 2000 : 1900;
  } else if (t.tag === 0x18 && (m = /^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(s))) {
    y = Number(m[1]);
  } else {
    return fail("time");
  }
  return Date.UTC(y, Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6])) / 1000;
}

export interface Cert {
  der: Uint8Array;
  tbs: Uint8Array;
  sigHash: "SHA-256" | "SHA-384";
  sig: Uint8Array; // DER Ecdsa-Sig-Value
  issuer: Uint8Array; // raw Name
  subject: Uint8Array; // raw Name
  notBefore: number; // Unix seconds
  notAfter: number;
  spki: Uint8Array;
  curve: { name: "P-256" | "P-384"; size: number };
  extOids: Set<string>;
  ca: boolean | null; // basicConstraints cA; null if the extension is absent
}

const OID_BASIC_CONSTRAINTS = "2.5.29.19";
// Critical extensions this verifier understands (RFC 5280: an unknown
// critical extension makes the certificate invalid).
const KNOWN_CRITICAL: ReadonlySet<string> = new Set([
  OID_BASIC_CONSTRAINTS, "2.5.29.15" /* keyUsage */, "2.5.29.37" /* extKeyUsage */,
  OID_APPLE_INTERMEDIATE, OID_APPLE_LEAF,
]);

export function parseCert(der: Uint8Array): Cert {
  const top = readTlv(der, 0);
  if (top.tag !== 0x30 || top.end !== der.length) fail("cert");
  const [tbsT, algT, sigT, ...rest] = children(der, top);
  if (rest.length) fail("cert");
  expect(tbsT, 0x30);
  const sigHash = SIG_HASH[oidOf(der, children(der, expect(algT, 0x30))[0])] ?? fail("sig alg");
  const sigBits = body(der, expect(sigT, 0x03));
  if (sigBits[0] !== 0) fail("bitstring");
  const f = children(der, tbsT);
  let i = 0;
  if (f[i]?.tag === 0xa0) i++; // version
  expect(f[i++], 0x02); // serial
  const innerAlg = SIG_HASH[oidOf(der, children(der, expect(f[i++], 0x30))[0])];
  if (innerAlg !== sigHash) fail("alg mismatch");
  const issuer = raw(der, expect(f[i++], 0x30));
  const val = children(der, expect(f[i++], 0x30));
  if (val.length !== 2) fail("validity");
  const subject = raw(der, expect(f[i++], 0x30));
  const spkiT = expect(f[i++], 0x30);
  const algId = children(der, expect(children(der, spkiT)[0], 0x30));
  if (oidOf(der, algId[0]) !== OID_EC_PUBLIC_KEY || !algId[1]) fail("key type");
  const curve = CURVES[oidOf(der, algId[1])] ?? fail("curve");
  const extOids = new Set<string>();
  let ca: boolean | null = null; // null: no basicConstraints
  for (; i < f.length; i++) {
    if (f[i].tag !== 0xa3) continue;
    const exts = children(der, expect(children(der, f[i])[0], 0x30));
    for (const e of exts) {
      const parts = children(der, expect(e, 0x30));
      const id = oidOf(der, parts[0]);
      if (extOids.has(id)) fail("duplicate extension");
      extOids.add(id);
      let k = 1;
      let critical = false;
      if (parts[k]?.tag === 0x01) {
        const v = body(der, parts[k++]);
        if (v.length !== 1) fail("bool");
        critical = v[0] !== 0;
      }
      const value = body(der, expect(parts[k], 0x04));
      if (critical && !KNOWN_CRITICAL.has(id)) fail("unknown critical extension");
      if (id === OID_BASIC_CONSTRAINTS) {
        const bc = readTlv(value, 0);
        if (bc.tag !== 0x30 || bc.end !== value.length) fail("basicConstraints");
        const first = children(value, bc)[0];
        ca = false;
        if (first?.tag === 0x01) {
          const v = body(value, first);
          if (v.length !== 1) fail("bool");
          ca = v[0] !== 0;
        }
      }
    }
  }
  return {
    der, tbs: raw(der, tbsT), sigHash, sig: sigBits.subarray(1), issuer, subject,
    notBefore: timeOf(der, val[0]), notAfter: timeOf(der, val[1]),
    spki: raw(der, spkiT), curve, extOids, ca,
  };
}

// DER Ecdsa-Sig-Value -> IEEE P1363 r||s (what WebCrypto verifies).
export function derSigToP1363(sig: Uint8Array, size: number): Uint8Array {
  const top = readTlv(sig, 0);
  if (top.tag !== 0x30 || top.end !== sig.length) fail("sig");
  const ints = children(sig, top);
  if (ints.length !== 2) fail("sig");
  const out = new Uint8Array(2 * size);
  ints.forEach((t, k) => {
    let v = body(sig, expect(t, 0x02));
    while (v.length > 1 && v[0] === 0) v = v.subarray(1);
    if (v.length > size) fail("sig int");
    out.set(v, (k + 1) * size - v.length);
  });
  return out;
}

async function importSpki(c: Cert): Promise<CryptoKey> {
  return await crypto.subtle.importKey("spki", c.spki, { name: "ECDSA", namedCurve: c.curve.name },
    false, ["verify"]);
}

async function signedBy(child: Cert, parent: Cert): Promise<boolean> {
  if (!eq(child.issuer, parent.subject)) return false;
  const key = await importSpki(parent);
  return await crypto.subtle.verify({ name: "ECDSA", hash: child.sigHash }, key,
    derSigToP1363(child.sig, parent.curve.size), child.tbs);
}

export const CHAIN_CACHE_MAX = 64;
const chainCache = new Set<string>(); // insertion order = eviction order
export const chainCacheSize = (): number => chainCache.size;

// Verifies an Apple JWS (signedPayload, signedTransactionInfo,
// signedRenewalInfo, Server API responses) and returns its payload.
// x5c = [leaf, intermediate, root]: root DER pinned by SHA-256; every
// certificate valid at `now`; intermediate carries OID 1.2.840.113635.100.6.2.1,
// leaf 1.2.840.113635.100.6.11.1; leaf <- intermediate <- root signatures;
// JWS signature (ES256, raw r||s) by the leaf P-256 key. Any failure -> JwsError.
export async function verifyAppleJws(jws: string, now: number,
  rootSha256: string = APPLE_ROOT_CA_G3_SHA256): Promise<Record<string, unknown>> {
  if (typeof jws !== "string" || jws.length > 32768) fail("jws");
  const parts = jws.split(".");
  if (parts.length !== 3) fail("jws parts");
  const header = jsonObject(b64uDecode(parts[0]));
  if (header.alg !== "ES256" || !Array.isArray(header.x5c) || header.x5c.length !== 3
      || !header.x5c.every((c) => typeof c === "string")) fail("jws header");
  const [leaf, inter, root] = (header.x5c as string[]).map((c) => parseCert(b64Decode(c)));
  const rootHash = new Uint8Array(await crypto.subtle.digest("SHA-256", root.der));
  if (hexOf(rootHash) !== rootSha256.toLowerCase()) fail("root pin");
  for (const c of [leaf, inter, root]) if (now < c.notBefore || now > c.notAfter) fail("cert time");
  if (!inter.extOids.has(OID_APPLE_INTERMEDIATE)) fail("intermediate oid");
  if (!leaf.extOids.has(OID_APPLE_LEAF)) fail("leaf oid");
  if (root.ca !== true || inter.ca !== true || leaf.ca === true) fail("basicConstraints");
  // Chain signatures are cached per exact x5c bytes + root pin (process
  // lifetime, bounded). Times, OIDs, constraints and the JWS signature are
  // still checked on every call.
  const cacheKey = rootSha256.toLowerCase() + ":" + hexOf(new Uint8Array(await crypto.subtle.digest("SHA-256",
    new TextEncoder().encode((header.x5c as string[]).join(".")))));
  if (!chainCache.has(cacheKey)) {
    if (!(await signedBy(root, root)) || !(await signedBy(inter, root)) || !(await signedBy(leaf, inter))) {
      fail("chain");
    }
    if (chainCache.size >= CHAIN_CACHE_MAX) chainCache.delete(chainCache.values().next().value as string);
    chainCache.add(cacheKey);
  }
  if (leaf.curve.name !== "P-256") fail("leaf curve");
  const sig = b64uDecode(parts[2]);
  if (sig.length !== 64) fail("jws sig");
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, await importSpki(leaf), sig,
    new TextEncoder().encode(parts[0] + "." + parts[1]));
  if (!ok) fail("jws signature");
  return jsonObject(b64uDecode(parts[1]));
}

function jsonObject(b: Uint8Array): Record<string, unknown> {
  let v: unknown;
  try {
    v = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(b));
  } catch {
    return fail("json");
  }
  if (!v || typeof v !== "object" || Array.isArray(v)) fail("json object");
  return v as Record<string, unknown>;
}

// ---- configuration ----

export type AppleEnvironment = "Production" | "Sandbox";

export interface AppStoreConfig {
  bundleId: string;
  appAppleId: number | null; // required to accept Production events
  allowSandbox: boolean; // APPSTORE_ALLOW_SANDBOX=true (owner: until release)
}

const BUNDLE_RE = /^[A-Za-z0-9.-]{1,155}$/;

export function appStoreConfig(env: EnvGet): AppStoreConfig | null {
  const bundleId = env("APPLE_BUNDLE_ID");
  if (!bundleId || !BUNDLE_RE.test(bundleId)) return null;
  const app = env("APPLE_APP_APPLE_ID");
  const appAppleId = app && /^[1-9]\d{0,15}$/.test(app) ? Number(app) : null;
  return { bundleId, appAppleId, allowSandbox: env("APPSTORE_ALLOW_SANDBOX") === "true" };
}

export function environmentAllowed(e: unknown, cfg: AppStoreConfig): e is AppleEnvironment {
  return e === "Production" || (e === "Sandbox" && cfg.allowSandbox);
}

export interface AscKey { issuerId: string; keyId: string; key: CryptoKey }

// App Store Server API key from ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY_P8
// (PEM "BEGIN PRIVATE KEY", literal "\n" accepted). Null if anything is wrong.
// onFail gets the name and kind of the first problem (diagnostics only, never
// values): "ASC_ISSUER_ID:missing|format", "ASC_KEY_ID:missing|format",
// "ASC_PRIVATE_KEY_P8:missing|pem|import".
export type AscKeyFailReason =
  | "ASC_ISSUER_ID:missing" | "ASC_ISSUER_ID:format" | "ASC_KEY_ID:missing" | "ASC_KEY_ID:format"
  | "ASC_PRIVATE_KEY_P8:missing" | "ASC_PRIVATE_KEY_P8:pem" | "ASC_PRIVATE_KEY_P8:import";

export async function ascKeyFromEnv(env: EnvGet,
  onFail?: (reason: AscKeyFailReason) => void): Promise<AscKey | null> {
  const fail = (r: AscKeyFailReason): null => {
    try {
      onFail?.(r);
    } catch { /* diagnostics must not change the result */ }
    return null;
  };
  const issuerId = env("ASC_ISSUER_ID");
  const keyId = env("ASC_KEY_ID");
  const p8 = env("ASC_PRIVATE_KEY_P8");
  if (!issuerId) return fail("ASC_ISSUER_ID:missing");
  if (!/^[A-Za-z0-9-]{1,64}$/.test(issuerId)) return fail("ASC_ISSUER_ID:format");
  if (!keyId) return fail("ASC_KEY_ID:missing");
  if (!/^[A-Z0-9]{1,32}$/.test(keyId)) return fail("ASC_KEY_ID:format");
  if (!p8) return fail("ASC_PRIVATE_KEY_P8:missing");
  const r = await importP8Checked(p8);
  if (r === "pem") return fail("ASC_PRIVATE_KEY_P8:pem");
  if (r === "import") return fail("ASC_PRIVATE_KEY_P8:import");
  return { issuerId, keyId, key: r };
}

const P8_RE = /^(?:\s|\\n)*-----BEGIN PRIVATE KEY-----([\s\S]{1,4096}?)-----END PRIVATE KEY-----(?:\s|\\n)*$/;

async function importP8Checked(p8: string): Promise<CryptoKey | "pem" | "import"> {
  const m = P8_RE.exec(p8);
  if (!m) return "pem";
  try {
    const der = b64Decode(m[1].replace(/\\n/g, "").replace(/\s+/g, ""));
    return await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  } catch {
    return "import";
  }
}

// ECDSA P-256 signing key from a .p8 PEM ("BEGIN PRIVATE KEY", literal "\n"
// accepted). Null if anything is wrong; the PEM never appears in errors.
export async function importP8(p8: string): Promise<CryptoKey | null> {
  const r = await importP8Checked(p8);
  return typeof r === "string" ? null : r;
}

// Name and kind of the APPLE_BUNDLE_ID problem (diagnostics only).
export function appStoreConfigProblem(env: EnvGet): string | null {
  const bundleId = env("APPLE_BUNDLE_ID");
  if (!bundleId) return "APPLE_BUNDLE_ID:missing";
  return BUNDLE_RE.test(bundleId) ? null : "APPLE_BUNDLE_ID:format";
}

// Compact ES256 JWT (P1363 signature from WebCrypto) for Apple APIs.
export async function es256Jwt(key: CryptoKey, header: Record<string, unknown>,
  claims: Record<string, unknown>): Promise<string> {
  const enc = (o: unknown) => b64uEncode(new TextEncoder().encode(JSON.stringify(o)));
  const input = enc({ alg: "ES256", ...header }) + "." + enc(claims);
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key,
    new TextEncoder().encode(input)));
  return input + "." + b64uEncode(sig);
}

export const ASC_JWT_TTL_SEC = 300;

// JWT for the App Store Server API: ES256, kid, iss, aud, bid, exp - iat = 300.
export async function ascJwt(k: AscKey, bundleId: string, now: number): Promise<string> {
  return es256Jwt(k.key, { kid: k.keyId, typ: "JWT" }, {
    iss: k.issuerId, iat: now, exp: now + ASC_JWT_TTL_SEC, aud: "appstoreconnect-v1", bid: bundleId,
  });
}

// ---- App Store Server API: Get Transaction Info ----

export const API_BASE: Record<AppleEnvironment, string> = {
  Production: "https://api.storekit.itunes.apple.com",
  Sandbox: "https://api.storekit-sandbox.itunes.apple.com",
};
export const ERR_TRANSACTION_NOT_FOUND = 4040010;
export const MAX_APPLE_BODY = 65536;

// Safe diagnostics only: environment, HTTP status (or "network"/"too_large"/
// "bad_id"), Apple errorCode. Never tokens, bodies, transaction or user ids.
export type TxLookupDiag = {
  env: AppleEnvironment; status: number | "network" | "too_large" | "bad_id"; errorCode?: number;
};
export type TxLookup = { kind: "ok"; signed: string } | { kind: "not_found" } | ({ kind: "error" } & TxLookupDiag);

export async function getTransactionInfo(fetchFn: typeof fetch, jwt: string, env: AppleEnvironment,
  transactionId: string): Promise<TxLookup> {
  if (!/^\d{1,32}$/.test(transactionId)) return { kind: "error", env, status: "bad_id" };
  let res: Response;
  try {
    res = await fetchFn(`${API_BASE[env]}/inApps/v1/transactions/${transactionId}`, {
      method: "GET", headers: { "authorization": `Bearer ${jwt}`, "accept": "application/json" },
    });
  } catch {
    return { kind: "error", env, status: "network" };
  }
  let text: string;
  try {
    text = await res.text();
  } catch {
    return { kind: "error", env, status: "network" };
  }
  if (text.length > MAX_APPLE_BODY) return { kind: "error", env, status: "too_large" };
  let j: Record<string, unknown> | null = null;
  try {
    const v = JSON.parse(text);
    if (v && typeof v === "object" && !Array.isArray(v)) j = v as Record<string, unknown>;
  } catch { /* j stays null */ }
  if (res.status === 200 && j && typeof j.signedTransactionInfo === "string") {
    return { kind: "ok", signed: j.signedTransactionInfo };
  }
  if (res.status === 404 && j && j.errorCode === ERR_TRANSACTION_NOT_FOUND) return { kind: "not_found" };
  const code = j && typeof j.errorCode === "number" && Number.isSafeInteger(j.errorCode) ? j.errorCode : undefined;
  return code === undefined ? { kind: "error", env, status: res.status }
    : { kind: "error", env, status: res.status, errorCode: code };
}

// ---- products and statuses ----

export type Product = "pro_monthly" | "pro_yearly";

// Product ids are "<bundle id>.pro.monthly" / ".pro.yearly" (E7-4); the one
// place where they map to plan products on the server.
export function productFor(productId: unknown, bundleId: string): Product | null {
  if (productId === `${bundleId}.pro.monthly`) return "pro_monthly";
  if (productId === `${bundleId}.pro.yearly`) return "pro_yearly";
  return null;
}

export type SubStatus = "active" | "canceled" | "grace" | "billing_retry" | "expired" | "refunded" | "revoked";

export interface Mapped {
  status: SubStatus | null; // null: keep status (DID_CHANGE_RENEWAL_PREF)
  periodEnd: number | null; // ms; null only with status null
  revokedAt: number | null; // ms
}

const ms = (v: unknown): number | null =>
  typeof v === "number" && Number.isSafeInteger(v) && v > 0 ? v : null;

// notificationType/subtype + verified transaction/renewal info -> status.
// null: not a status change handled by Nexus (answer 200, ignore).
export function mapNotification(type: unknown, subtype: unknown, tx: Record<string, unknown>,
  ri: Record<string, unknown> | null, signedAt: number): Mapped | null {
  const exp = ms(tx.expiresDate);
  if (exp === null) return null;
  const grace = ri ? ms(ri.gracePeriodExpiresDate) : null;
  switch (type) {
    case "SUBSCRIBED":
    case "DID_RENEW":
    case "RENEWAL_EXTENDED":
    case "REFUND_REVERSED":
    case "OFFER_REDEEMED":
      return { status: "active", periodEnd: exp, revokedAt: null };
    case "DID_CHANGE_RENEWAL_PREF":
      // Status, period and revocation unchanged in SQL; product updated.
      return { status: null, periodEnd: null, revokedAt: null };
    case "DID_CHANGE_RENEWAL_STATUS":
      // Toggling auto-renew during billing retry must not end the grace period.
      if (ri?.isInBillingRetryPeriod === true) {
        return grace !== null ? { status: "grace", periodEnd: grace, revokedAt: null }
          : { status: "billing_retry", periodEnd: exp, revokedAt: null };
      }
      if (subtype === "AUTO_RENEW_DISABLED") return { status: "canceled", periodEnd: exp, revokedAt: null };
      if (subtype === "AUTO_RENEW_ENABLED") return { status: "active", periodEnd: exp, revokedAt: null };
      return null;
    case "DID_FAIL_TO_RENEW":
      if (subtype === "GRACE_PERIOD" && grace !== null) return { status: "grace", periodEnd: grace, revokedAt: null };
      return { status: "billing_retry", periodEnd: exp, revokedAt: null };
    case "GRACE_PERIOD_EXPIRED":
    case "EXPIRED":
      return { status: "expired", periodEnd: exp, revokedAt: null };
    case "REFUND":
      return { status: "refunded", periodEnd: exp, revokedAt: ms(tx.revocationDate) ?? signedAt };
    case "REVOKE":
      return { status: "revoked", periodEnd: exp, revokedAt: ms(tx.revocationDate) ?? signedAt };
    default:
      return null;
  }
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

// appAccountToken of a verified transaction, lower case, or null.
export function accountToken(tx: Record<string, unknown>): string | null {
  const t = typeof tx.appAccountToken === "string" ? tx.appAccountToken.toLowerCase() : null;
  return t && UUID_RE.test(t) ? t : null;
}

export const isoMs = (v: number | null): string | null => (v === null ? null : new Date(v).toISOString());

// Results of apply_appstore_event (migrations 000016/000017).
export const APPLY_RESULTS = ["applied", "duplicate", "stale", "owner_mismatch", "orphan", "rejected"] as const;
