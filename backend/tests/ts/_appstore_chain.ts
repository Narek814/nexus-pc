// Test-only Apple-like certificate chain: self-signed root (P-384, SHA-384),
// intermediate (P-384) with the Apple WWDR marker OID, leaf (P-256) with the
// receipt-signing marker OID. Keys are generated per run; nothing is stored.
import { b64uEncode } from "../../supabase/functions/_shared/entitlement.ts";
import { OID_APPLE_INTERMEDIATE, OID_APPLE_LEAF } from "../../supabase/functions/_shared/appstore.ts";

type Curve = "P-256" | "P-384";

function len(n: number): number[] {
  if (n < 128) return [n];
  const out: number[] = [];
  while (n > 0) { out.unshift(n & 0xff); n >>= 8; }
  return [0x80 | out.length, ...out];
}
function tlv(tag: number, ...parts: Uint8Array[]): Uint8Array {
  const total = parts.reduce((a, p) => a + p.length, 0);
  const out = new Uint8Array([tag, ...len(total), ...new Uint8Array(total)]);
  let o = out.length - total;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
}
const seq = (...p: Uint8Array[]) => tlv(0x30, ...p);
function oid(s: string): Uint8Array {
  const n = s.split(".").map(Number);
  const bytes = [n[0] * 40 + n[1]];
  for (const v of n.slice(2)) {
    const enc = [v & 0x7f];
    for (let x = Math.floor(v / 128); x > 0; x = Math.floor(x / 128)) enc.unshift(0x80 | (x & 0x7f));
    bytes.push(...enc);
  }
  return tlv(0x06, new Uint8Array(bytes));
}
function int(b: Uint8Array): Uint8Array {
  let v = b;
  while (v.length > 1 && v[0] === 0 && !(v[1] & 0x80)) v = v.subarray(1);
  if (v[0] & 0x80) v = new Uint8Array([0, ...v]);
  return tlv(0x02, v);
}
function utc(sec: number): Uint8Array {
  const d = new Date(sec * 1000).toISOString(); // YYYY-MM-DDTHH:MM:SS.sssZ
  const s = d.slice(2, 4) + d.slice(5, 7) + d.slice(8, 10) + d.slice(11, 13) + d.slice(14, 16) + d.slice(17, 19) + "Z";
  return tlv(0x17, new TextEncoder().encode(s));
}
const name = (cn: string) => seq(tlv(0x31, seq(oid("2.5.4.3"), tlv(0x0c, new TextEncoder().encode(cn)))));
const SIG_OID: Record<Curve, string> = { "P-256": "1.2.840.10045.4.3.2", "P-384": "1.2.840.10045.4.3.3" };
const HASH: Record<Curve, string> = { "P-256": "SHA-256", "P-384": "SHA-384" };

function p1363ToDer(sig: Uint8Array): Uint8Array {
  const h = sig.length / 2;
  return seq(int(sig.subarray(0, h)), int(sig.subarray(h)));
}

export interface Node { cert: Uint8Array; key: CryptoKeyPair; curve: Curve; subject: Uint8Array }

async function makeCert(cn: string, curve: Curve, issuer: Node | null, opts: {
  notBefore: number; notAfter: number; extOids?: string[]; ca?: boolean | null; criticalOid?: string;
}): Promise<Node> {
  const key = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: curve }, true, ["sign", "verify"]);
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", key.publicKey));
  const subject = name(cn);
  const signer = issuer ?? { key, curve, subject };
  const alg = seq(oid(SIG_OID[signer.curve]));
  const bc = opts.ca === undefined || opts.ca === null ? [] : [seq(oid("2.5.29.19"), tlv(0x01, new Uint8Array([0xff])),
    tlv(0x04, opts.ca ? seq(tlv(0x01, new Uint8Array([0xff]))) : seq()))];
  const crit = opts.criticalOid ? [seq(oid(opts.criticalOid), tlv(0x01, new Uint8Array([0xff])), tlv(0x04, new Uint8Array([0x05, 0x00])))] : [];
  const exts = [...bc, ...crit, ...(opts.extOids ?? []).map((o) => seq(oid(o), tlv(0x04, new Uint8Array([0x05, 0x00]))))];
  const tbs = seq(
    tlv(0xa0, int(new Uint8Array([2]))),
    int(crypto.getRandomValues(new Uint8Array(8))),
    alg, signer.subject, seq(utc(opts.notBefore), utc(opts.notAfter)), subject, spki,
    ...(exts.length ? [tlv(0xa3, seq(...exts))] : []),
  );
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: HASH[signer.curve] },
    signer.key.privateKey, tbs));
  const cert = seq(tbs, alg, tlv(0x03, new Uint8Array([0, ...p1363ToDer(sig)])));
  return { cert, key, curve, subject };
}

export interface Chain { x5c: string[]; leaf: Node; rootSha256: string }

export interface ChainOpts {
  now: number;
  intermediateOid?: string; // default: Apple WWDR marker
  leafOid?: string; // default: Apple leaf marker
  expired?: "leaf" | "intermediate" | "root";
  // basicConstraints cA per certificate (null: extension absent).
  // Defaults: root true, intermediate true, leaf false.
  ca?: { root?: boolean | null; intermediate?: boolean | null; leaf?: boolean | null };
  criticalUnknown?: "leaf" | "intermediate" | "root"; // adds critical OID 1.2.3.4.5
}

const b64 = (b: Uint8Array) => Buffer.from(b).toString("base64");

export async function makeChain(o: ChainOpts): Promise<Chain> {
  const v = (which: string) => o.expired === which
    ? { notBefore: o.now - 86400 * 400, notAfter: o.now - 60 }
    : { notBefore: o.now - 86400, notAfter: o.now + 86400 * 365 };
  const ca = (w: "root" | "intermediate" | "leaf", d: boolean) => (o.ca && w in o.ca ? o.ca[w] : d);
  const cr = (w: string) => (o.criticalUnknown === w ? "1.2.3.4.5" : undefined);
  const root = await makeCert("Test Root CA G3", "P-384", null,
    { ...v("root"), ca: ca("root", true), criticalOid: cr("root") });
  const inter = await makeCert("Test WWDR G6", "P-384", root,
    { ...v("intermediate"), extOids: [o.intermediateOid ?? OID_APPLE_INTERMEDIATE],
      ca: ca("intermediate", true), criticalOid: cr("intermediate") });
  const leaf = await makeCert("Test StoreKit Leaf", "P-256", inter,
    { ...v("leaf"), extOids: [o.leafOid ?? OID_APPLE_LEAF], ca: ca("leaf", false), criticalOid: cr("leaf") });
  const rootSha256 = Buffer.from(await crypto.subtle.digest("SHA-256", root.cert)).toString("hex");
  return { x5c: [b64(leaf.cert), b64(inter.cert), b64(root.cert)], leaf, rootSha256 };
}

const enc = (o: unknown) => b64uEncode(new TextEncoder().encode(JSON.stringify(o)));

export async function signJws(payload: unknown, chain: Chain, x5c = chain.x5c): Promise<string> {
  const input = enc({ alg: "ES256", x5c }) + "." + enc(payload);
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" },
    chain.leaf.key.privateKey, new TextEncoder().encode(input)));
  return input + "." + b64uEncode(sig);
}
