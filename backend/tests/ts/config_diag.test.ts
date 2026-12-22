// node --test: CFG-DIAG. Configuration failures log one
// {"fn","diag":"config","missing":[names]} line before the 500; names and the
// kind of problem only, never values, lengths or prefixes.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  configOnce, dbFromEnv, dbMissingEnv, loadConfig, type ConfigFailReason,
} from "../../supabase/functions/_shared/db.ts";
import { appStoreConfigProblem, ascKeyFromEnv, type AscKeyFailReason } from "../../supabase/functions/_shared/appstore.ts";
import { createHandler as verifyHandler } from "../../supabase/functions/appstore-verify/index.ts";
import { createHandler as notifyHandler } from "../../supabase/functions/appstore-notify/index.ts";
import { createHandler as pcTokenHandler } from "../../supabase/functions/pc-token/index.ts";
import { FakeDb, PKCS8, post, randomSecret, testEnv } from "./_helpers.ts";

const CFG = { bundleId: "io.example.nexustest", appAppleId: null, allowSandbox: true };

async function reasonOf(env: Record<string, string | undefined>): Promise<ConfigFailReason | undefined> {
  let r: ConfigFailReason | undefined;
  const c = await loadConfig((n) => env[n], (x) => { r = x; });
  if (c) assert.equal(r, undefined);
  else assert.ok(r);
  return r;
}

// Every value of env (and its prefixes/lengths) must be absent from the lines.
function assertNoValues(lines: string[], env: Record<string, string | undefined>): void {
  const text = lines.join("\n");
  for (const v of Object.values(env)) {
    if (!v || v.length < 4) continue;
    assert.ok(!text.includes(v), "value leaked");
    assert.ok(!text.includes(v.slice(0, 8)), "prefix leaked");
  }
  // Only fn/status/ms and fn/diag/missing lines; missing holds names only.
  for (const l of lines) {
    const o = JSON.parse(l);
    const keys = Object.keys(o).sort().join(",");
    assert.ok(keys === "fn,ms,status" || keys === "diag,fn,missing", keys);
    if (o.missing) for (const m of o.missing) assert.match(m, /^[a-z_]+(?::[A-Z0-9_]+(?::[a-z]+)?)?$|^[a-z_]+:hmac_import$/);
  }
}

function diagLines(lines: string[]): Record<string, unknown>[] {
  return lines.map((l) => JSON.parse(l)).filter((o) => o.diag === "config");
}

test("loadConfig: onFail names the first problem; ok config -> no reason", async () => {
  assert.equal(await reasonOf(testEnv()), undefined);
  const cases: [Record<string, string | undefined>, ConfigFailReason][] = [
    [{ CODE_HASH_PEPPER: undefined }, "CODE_HASH_PEPPER"],
    [{ CODE_HASH_PEPPER: randomSecret(16) }, "CODE_HASH_PEPPER"],
    [{ REFRESH_HASH_PEPPER: "not base64!" }, "REFRESH_HASH_PEPPER"],
    [{ REFRESH_DERIVE_KEY: "" }, "REFRESH_DERIVE_KEY"],
    [{ ENT_SUB_KEY: undefined }, "ENT_SUB_KEY"],
    [{ ENT_KID: undefined }, "ENT_KID"],
    [{ ENT_KID: "bad kid" }, "ENT_KID"],
    [{ ENT_ISS: undefined }, "ENT_ISS"],
    [{ ENT_ISS: "has space" }, "ENT_ISS"],
    [{ ENT_SIGNING_KEY_PKCS8_B64: undefined }, "ENT_SIGNING_KEY_PKCS8_B64:missing"],
    [{ ENT_SIGNING_KEY_PKCS8_B64: "AAAA" }, "ENT_SIGNING_KEY_PKCS8_B64:import"],
    [{ ENT_SIGNING_KEY_PKCS8_B64: "%%%" }, "ENT_SIGNING_KEY_PKCS8_B64:import"],
  ];
  for (const [over, want] of cases) assert.equal(await reasonOf(testEnv(over)), want, want);
  // A throwing callback does not change the result.
  assert.equal(await loadConfig((n) => testEnv({ ENT_KID: undefined })[n], () => { throw new Error("x"); }), null);
});

test("dbMissingEnv: names of missing db variables only", () => {
  const full = { SUPABASE_URL: "http://127.0.0.1:1", SUPABASE_SERVICE_ROLE_KEY: "svc-secret-value", SUPABASE_ANON_KEY: "anon-secret-value" };
  assert.deepEqual(dbMissingEnv((n) => (full as Record<string, string>)[n]), []);
  assert.ok(dbFromEnv((n) => (full as Record<string, string>)[n]));
  const part = { SUPABASE_URL: "http://127.0.0.1:1", SUPABASE_SERVICE_ROLE_KEY: "" } as Record<string, string>;
  assert.deepEqual(dbMissingEnv((n) => part[n]), ["SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_ANON_KEY"]);
});

test("ascKeyFromEnv / appStoreConfigProblem: name and kind of the problem", async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
  const pem = `-----BEGIN PRIVATE KEY-----\n${der}\n-----END PRIVATE KEY-----\n`;
  const ok = { ASC_ISSUER_ID: "57246542-96fe-1a63-e053-0824d011072a", ASC_KEY_ID: "2X9R4HXF34", ASC_PRIVATE_KEY_P8: pem };
  const run = async (over: Record<string, string | undefined>) => {
    let r: AscKeyFailReason | undefined;
    const env = { ...ok, ...over } as Record<string, string | undefined>;
    const k = await ascKeyFromEnv((n) => env[n], (x) => { r = x; });
    assert.equal(k === null, r !== undefined);
    return r;
  };
  assert.equal(await run({}), undefined);
  assert.equal(await run({ ASC_ISSUER_ID: undefined }), "ASC_ISSUER_ID:missing");
  assert.equal(await run({ ASC_ISSUER_ID: "bad id!" }), "ASC_ISSUER_ID:format");
  assert.equal(await run({ ASC_KEY_ID: "" }), "ASC_KEY_ID:missing");
  assert.equal(await run({ ASC_KEY_ID: "lower" }), "ASC_KEY_ID:format");
  assert.equal(await run({ ASC_PRIVATE_KEY_P8: undefined }), "ASC_PRIVATE_KEY_P8:missing");
  assert.equal(await run({ ASC_PRIVATE_KEY_P8: der }), "ASC_PRIVATE_KEY_P8:pem");
  assert.equal(await run({ ASC_PRIVATE_KEY_P8: "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----" }),
    "ASC_PRIVATE_KEY_P8:import");
  assert.equal(appStoreConfigProblem(() => undefined), "APPLE_BUNDLE_ID:missing");
  assert.equal(appStoreConfigProblem(() => "bad bundle/id"), "APPLE_BUNDLE_ID:format");
  assert.equal(appStoreConfigProblem(() => "io.example.app"), null);
});

test("appstore-verify: one diag line with all missing parts, no values; response unchanged", async () => {
  const env = testEnv({ ENT_SIGNING_KEY_PKCS8_B64: "AAAA" + PKCS8.slice(4, 40) });
  const lines: string[] = [];
  const h = verifyHandler({
    db: null, dbMissing: ["SUPABASE_SERVICE_ROLE_KEY"], config: configOnce((n) => env[n]), log: (l) => lines.push(l),
    user: null, appstore: null, appstoreProblem: "APPLE_BUNDLE_ID:missing",
    ascKey: async () => null, ascKeyReason: () => "ASC_PRIVATE_KEY_P8:pem",
  });
  const res = await h(post({ transactionId: "1" }, { authorization: "Bearer a.b.c" }));
  assert.equal(res.status, 500);
  assert.deepEqual(await res.json(), { error: "internal" });
  const d = diagLines(lines);
  assert.equal(d.length, 1);
  assert.deepEqual(d[0], {
    fn: "appstore-verify", diag: "config",
    missing: ["db:SUPABASE_SERVICE_ROLE_KEY", "config:ENT_SIGNING_KEY_PKCS8_B64:import", "user",
      "appstore:APPLE_BUNDLE_ID:missing", "asc_key:ASC_PRIVATE_KEY_P8:pem"],
  });
  assertNoValues(lines, env);
});

test("appstore-verify: only asc_key missing -> diag names only asc_key; without reason -> bare part names", async () => {
  const env = testEnv();
  const lines: string[] = [];
  const h = verifyHandler({
    db: new FakeDb(), config: configOnce((n) => env[n]), log: (l) => lines.push(l),
    user: async () => null, appstore: CFG, ascKey: async () => null,
  });
  assert.equal((await h(post({ transactionId: "1" }))).status, 500);
  assert.deepEqual(diagLines(lines)[0].missing, ["asc_key"]);
  const lines2: string[] = [];
  const h2 = verifyHandler({
    db: null, config: async () => null, log: (l) => lines2.push(l), user: null, appstore: null, ascKey: async () => null,
  });
  assert.equal((await h2(post({ transactionId: "1" }))).status, 500);
  assert.deepEqual(diagLines(lines2)[0].missing, ["db", "config", "user", "appstore:APPLE_BUNDLE_ID", "asc_key"]);
  assertNoValues([...lines, ...lines2], env);
});

test("appstore-notify: diag line db/config/appstore; ok config -> no diag line", async () => {
  const env = testEnv({ CODE_HASH_PEPPER: undefined });
  const lines: string[] = [];
  const h = notifyHandler({
    db: null, dbMissing: ["SUPABASE_URL", "SUPABASE_ANON_KEY"], config: configOnce((n) => env[n]),
    appstore: null, appstoreProblem: "APPLE_BUNDLE_ID:format", log: (l) => lines.push(l),
  });
  const res = await h(post({ signedPayload: "a" }));
  assert.equal(res.status, 500);
  assert.deepEqual(await res.json(), { error: "internal" });
  assert.deepEqual(diagLines(lines), [{
    fn: "appstore-notify", diag: "config",
    missing: ["db:SUPABASE_URL", "db:SUPABASE_ANON_KEY", "config:CODE_HASH_PEPPER", "appstore:APPLE_BUNDLE_ID:format"],
  }]);
  assertNoValues(lines, env);
  const okEnv = testEnv();
  const lines2: string[] = [];
  const h2 = notifyHandler({ db: new FakeDb(), config: configOnce((n) => okEnv[n]), appstore: CFG,
    log: (l) => lines2.push(l) });
  await h2(post({ signedPayload: "a" }));
  assert.equal(diagLines(lines2).length, 0);
});

test("ready(): other functions log the diag line with their fn; values absent", async () => {
  const env = testEnv({ ENT_ISS: undefined });
  const lines: string[] = [];
  const h = pcTokenHandler({ db: null, dbMissing: ["SUPABASE_URL"], config: configOnce((n) => env[n]),
    log: (l) => lines.push(l), secLog: (l) => lines.push(l) });
  const res = await h(post({}));
  assert.equal(res.status, 500);
  assert.deepEqual(diagLines(lines), [{ fn: "pc-token", diag: "config", missing: ["db:SUPABASE_URL", "config:ENT_ISS"] }]);
  assertNoValues(lines, env);
});
