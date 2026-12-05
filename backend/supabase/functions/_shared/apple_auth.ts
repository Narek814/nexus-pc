// Sign in with Apple: token revocation on account deletion (E7-3).
// Flow: the client re-signs in with Apple and sends the one-time
// authorization code; the server exchanges it at /auth/token (client secret =
// ES256 JWT, lifetime 300 s) and revokes the refresh token (or the access
// token if there is none) at /auth/revoke. Apple tokens are never stored,
// logged or returned. Hosts are fixed. Only fetch and WebCrypto are used.

import type { EnvGet } from "./db.ts";
import { es256Jwt, importP8 } from "./appstore.ts";

export const APPLE_ID_ORIGIN = "https://appleid.apple.com";
export const APPLE_TOKEN_URL = APPLE_ID_ORIGIN + "/auth/token";
export const APPLE_REVOKE_URL = APPLE_ID_ORIGIN + "/auth/revoke";
export const SIWA_SECRET_TTL_SEC = 300;
export const APPLE_TIMEOUT_MS = 5000;
export const MAX_APPLE_TOKEN_BODY = 16384;

// One-time authorization code from ASAuthorizationAppleIDCredential.
export const APPLE_CODE_RE = /^[A-Za-z0-9._-]{1,1024}$/;

export interface SiwaKey { teamId: string; keyId: string; clientId: string; key: CryptoKey }

// APPLE_TEAM_ID, APPLE_SIWA_KEY_ID, APPLE_SIWA_PRIVATE_KEY_P8, APPLE_BUNDLE_ID
// (client_id). Null if anything is missing or malformed.
export async function siwaKeyFromEnv(env: EnvGet): Promise<SiwaKey | null> {
  const teamId = env("APPLE_TEAM_ID");
  const keyId = env("APPLE_SIWA_KEY_ID");
  const clientId = env("APPLE_BUNDLE_ID");
  const p8 = env("APPLE_SIWA_PRIVATE_KEY_P8");
  if (!teamId || !/^[A-Z0-9]{10}$/.test(teamId) || !keyId || !/^[A-Z0-9]{10}$/.test(keyId)
      || !clientId || !/^[A-Za-z0-9.-]{1,155}$/.test(clientId) || !p8) {
    return null;
  }
  const key = await importP8(p8);
  return key ? { teamId, keyId, clientId, key } : null;
}

// client_secret for appleid.apple.com: ES256, kid; iss = team, sub = client_id,
// aud = https://appleid.apple.com, exp - iat = 300 s.
export function siwaClientSecret(k: SiwaKey, now: number): Promise<string> {
  return es256Jwt(k.key, { kid: k.keyId, typ: "JWT" }, {
    iss: k.teamId, iat: now, exp: now + SIWA_SECRET_TTL_SEC, aud: APPLE_ID_ORIGIN, sub: k.clientId,
  });
}

// Outcome without any token or code. stage/status are safe to log.
export type RevokeResult =
  | { kind: "ok" }
  | { kind: "code_invalid" } // /auth/token answered 4xx; nothing was revoked
  | { kind: "failed"; stage: "token" | "revoke"; status: number }; // status 0 = network/timeout/bad body

function post(fetchFn: typeof fetch, url: string, form: Record<string, string>): Promise<Response> {
  const init: RequestInit = {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded", "accept": "application/json" },
    body: new URLSearchParams(form).toString(),
    redirect: "error",
  };
  const t = (AbortSignal as { timeout?: (ms: number) => AbortSignal }).timeout;
  if (t) init.signal = t(APPLE_TIMEOUT_MS);
  return fetchFn(url, init);
}

// Reads at most `max` bytes from the body stream; null if larger (stream
// cancelled) or not UTF-8. Never buffers more than max + one chunk.
export async function readLimited(res: Response, max: number): Promise<string | null> {
  const len = Number(res.headers.get("content-length") ?? "0");
  if (!Number.isFinite(len) || len > max) { await res.body?.cancel(); return null; }
  if (!res.body) return "";
  const reader = res.body.getReader();
  const parts: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > max) { await reader.cancel(); return null; }
    parts.push(value);
  }
  const all = new Uint8Array(total);
  let at = 0;
  for (const p of parts) { all.set(p, at); at += p.byteLength; }
  try { return new TextDecoder("utf-8", { fatal: true }).decode(all); } catch { return null; }
}

// Claims of the id_token received directly from Apple over TLS in the
// /auth/token answer (the signature is not re-checked: it is not taken from
// the client). True if it binds the code to this user and this app.
export function idTokenMatches(idToken: unknown, clientId: string, appleSub: string, now: number): boolean {
  if (!appleSub || typeof idToken !== "string" || idToken.length > 8192) return false;
  const parts = idToken.split(".");
  if (parts.length !== 3) return false;
  let p: unknown;
  try {
    const s = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const bin = atob(s + "===".slice((s.length + 3) % 4));
    p = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(Uint8Array.from(bin, (c) => c.charCodeAt(0))));
  } catch {
    return false;
  }
  if (!p || typeof p !== "object" || Array.isArray(p)) return false;
  const c = p as Record<string, unknown>;
  const audOk = c.aud === clientId || (Array.isArray(c.aud) && c.aud.length === 1 && c.aud[0] === clientId);
  return c.iss === APPLE_ID_ORIGIN && audOk && typeof c.sub === "string" && c.sub === appleSub
    && typeof c.exp === "number" && c.exp > now;
}

async function readToken(res: Response): Promise<{ token: string; hint: string; idToken: unknown } | null> {
  const text = await readLimited(res, MAX_APPLE_TOKEN_BODY);
  if (text === null) return null;
  let v: unknown;
  try { v = JSON.parse(text); } catch { return null; }
  if (!v || typeof v !== "object" || Array.isArray(v)) return null;
  const o = v as Record<string, unknown>;
  const ok = (s: unknown): s is string => typeof s === "string" && s.length > 0 && s.length <= 4096;
  if (ok(o.refresh_token)) return { token: o.refresh_token, hint: "refresh_token", idToken: o.id_token };
  if (ok(o.access_token)) return { token: o.access_token, hint: "access_token", idToken: o.id_token };
  return null;
}

// Exchanges the code and revokes the resulting token. Never throws; the
// tokens live only in local variables of this call.
// appleSub: sub of the user's Apple identity in GoTrue. An id_token for
// another Apple ID / app (or none) -> code_invalid, nothing is revoked.
export async function revokeWithCode(fetchFn: typeof fetch, k: SiwaKey, code: string,
  now: number, appleSub: string): Promise<RevokeResult> {
  let stage: "token" | "revoke" = "token";
  try {
    const secret = await siwaClientSecret(k, now);
    const r1 = await post(fetchFn, APPLE_TOKEN_URL, {
      client_id: k.clientId, client_secret: secret, code, grant_type: "authorization_code",
    });
    if (!r1.ok) {
      await r1.body?.cancel();
      // 4xx: the code was rejected (invalid_grant etc.) -> the client signs in again.
      if (r1.status >= 400 && r1.status < 500) return { kind: "code_invalid" };
      return { kind: "failed", stage, status: r1.status };
    }
    const t = await readToken(r1);
    if (!t) return { kind: "failed", stage, status: 0 };
    if (!idTokenMatches(t.idToken, k.clientId, appleSub, now)) return { kind: "code_invalid" };
    stage = "revoke";
    const r2 = await post(fetchFn, APPLE_REVOKE_URL, {
      client_id: k.clientId, client_secret: secret, token: t.token, token_type_hint: t.hint,
    });
    await r2.body?.cancel();
    return r2.ok ? { kind: "ok" } : { kind: "failed", stage, status: r2.status };
  } catch {
    return { kind: "failed", stage, status: 0 };
  }
}

export interface AppleIdentity { sub: string | null; lastSignInAt: number | null }

// The Apple identity of a GoTrue user: sub = provider_id (or identity_data.sub;
// both present and different -> null), last_sign_in_at of that identity.
// Several Apple identities -> the first (GoTrue allows one per provider).
export function appleIdentity(u: Record<string, unknown>): AppleIdentity | null {
  return providerIdentity(u, "apple");
}

// G-1: the Google identity of a GoTrue user (same shape), null if none.
// GoTrue does not refresh identities[].last_sign_in_at on a repeat Google
// (PKCE) sign-in, only identities[].updated_at, so freshness for Google is
// max(last_sign_in_at, updated_at). Apple keeps last_sign_in_at only.
export function googleIdentity(u: Record<string, unknown>): AppleIdentity | null {
  return providerIdentity(u, "google", true);
}

// First identity with the given provider. Absent/null identities -> null;
// any other non-array -> throws (fail closed).
export function providerIdentity(u: Record<string, unknown>, provider: string,
  useUpdatedAt = false): AppleIdentity | null {
  if (u.identities === undefined || u.identities === null) return null;
  if (!Array.isArray(u.identities)) throw new Error("bad auth identities");
  const i = (u.identities as unknown[]).find((x) => x !== null && typeof x === "object"
    && !Array.isArray(x) && (x as { provider?: unknown }).provider === provider) as Record<string, unknown> | undefined;
  if (!i) return null;
  const pid = typeof i.provider_id === "string" && i.provider_id ? i.provider_id : null;
  const d = i.identity_data;
  const dsub = d && typeof d === "object" && !Array.isArray(d) && typeof (d as { sub?: unknown }).sub === "string"
    && (d as { sub: string }).sub ? (d as { sub: string }).sub : null;
  const sub = pid && dsub && pid !== dsub ? null : (pid ?? dsub);
  let last: number | null = null;
  if (typeof i.last_sign_in_at === "string") {
    const t = Date.parse(i.last_sign_in_at);
    if (Number.isFinite(t)) last = Math.floor(t / 1000);
  }
  if (useUpdatedAt && typeof i.updated_at === "string") {
    const t = Date.parse(i.updated_at);
    if (Number.isFinite(t)) {
      const upd = Math.floor(t / 1000);
      if (last === null || upd > last) last = upd;
    }
  }
  return { sub, lastSignInAt: last };
}

// GoTrue identities of /auth/v1/user: true if any has provider "apple".
// Absent or null (Go nil slice) = false; any other non-array -> throws (fail closed).
export function hasAppleIdentity(u: Record<string, unknown>): boolean {
  if (u.identities === undefined || u.identities === null) return false;
  if (!Array.isArray(u.identities)) throw new Error("bad auth identities");
  return u.identities.some((i) => i !== null && typeof i === "object" && !Array.isArray(i)
    && (i as { provider?: unknown }).provider === "apple");
}
