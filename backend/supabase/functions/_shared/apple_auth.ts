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

async function readToken(res: Response): Promise<{ token: string; hint: string } | null> {
  const len = Number(res.headers.get("content-length") ?? "0");
  if (len > MAX_APPLE_TOKEN_BODY) { await res.body?.cancel(); return null; }
  const text = await res.text();
  if (text.length > MAX_APPLE_TOKEN_BODY) return null;
  let v: unknown;
  try { v = JSON.parse(text); } catch { return null; }
  if (!v || typeof v !== "object" || Array.isArray(v)) return null;
  const o = v as Record<string, unknown>;
  const ok = (s: unknown): s is string => typeof s === "string" && s.length > 0 && s.length <= 4096;
  if (ok(o.refresh_token)) return { token: o.refresh_token, hint: "refresh_token" };
  if (ok(o.access_token)) return { token: o.access_token, hint: "access_token" };
  return null;
}

// Exchanges the code and revokes the resulting token. Never throws; the
// tokens live only in local variables of this call.
export async function revokeWithCode(fetchFn: typeof fetch, k: SiwaKey, code: string,
  now: number): Promise<RevokeResult> {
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

// GoTrue identities of /auth/v1/user: true if any has provider "apple".
// Absent or null (Go nil slice) = false; any other non-array -> throws (fail closed).
export function hasAppleIdentity(u: Record<string, unknown>): boolean {
  if (u.identities === undefined || u.identities === null) return false;
  if (!Array.isArray(u.identities)) throw new Error("bad auth identities");
  return u.identities.some((i) => i !== null && typeof i === "object" && !Array.isArray(i)
    && (i as { provider?: unknown }).provider === "apple");
}
