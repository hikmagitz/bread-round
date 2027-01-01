// The monthly subscription of the drivers, paid in the phone app: App Store and Google Play.
// Deploy it with "Verify JWT" switched off: Apple signs its messages, and this file checks everyone else itself.
// Secrets: GOOGLE_PLAY_KEY (the whole JSON file of the service account), only for Android.
// STORE_TEST=1 accepts purchases made with the stores' test accounts. Only for the demo project, never for the real one.
import { createClient } from "npm:@supabase/supabase-js@2";
import "npm:reflect-metadata@0.2.2";
import { X509Certificate } from "npm:@peculiar/x509@3.1.1";

const APP = "io.github.hikmagitz.amadrive", ITEM = "io.github.hikmagitz.amadrive.monthly";
// SHA-256 of "Apple Root CA - G3", as listed on support.apple.com/121672.
const APPLE_ROOT = "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";
const TEST = Deno.env.get("STORE_TEST") === "1";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
async function must<T>(q: PromiseLike<{ data: T; error: { message: string } | null }>) {
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data;
}
class No extends Error {} // the message is not genuine, or not for this app
// deno-lint-ignore no-explicit-any
type Any = any;
type Pass = { source: string; ref: string; driver: string; starts: string; until: string; state: string; renews: boolean; at: string };
const iso = (t: number | string) => new Date(t).toISOString();
const unb64 = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const uuid = (s: unknown) => typeof s === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(s) ? s.toLowerCase() : null;
const known = (source: string, ref: string): Promise<Pass | null> =>
  must(db.from("bread_passes").select("source,ref,driver,starts,until,state,renews,at").eq("source", source).eq("ref", ref).maybeSingle()) as Promise<Pass | null>;
const save = (p: Pass, due = true) => must(db.rpc("bread_pass_set", { ...p, due }));
const month = (source: string, driver: string, starts: string, paid: boolean) => must(db.rpc("bread_pass_due", { source, driver, starts, paid }));

/* ---- App Store ---- */
// Apple signs with a certificate that leads to its own root. All three are checked, then the signature.
async function signed(jws: unknown): Promise<Any> {
  const part = typeof jws === "string" ? jws.split(".") : [];
  if (part.length !== 3) throw new No("not a signed message");
  let head: Any, body: Any, chain: X509Certificate[];
  try {
    head = JSON.parse(new TextDecoder().decode(unb64(part[0])));
    body = JSON.parse(new TextDecoder().decode(unb64(part[1])));
    chain = head.x5c.map((c: string) => new X509Certificate(unb64(c)));
  } catch {
    throw new No("unreadable");
  }
  if (head.alg !== "ES256" || chain.length !== 3) throw new No("wrong kind of signature");
  const [leaf, mid, root] = chain;
  if (hex(await crypto.subtle.digest("SHA-256", root.rawData)) !== APPLE_ROOT) throw new No("not Apple's root");
  const date = new Date(body.signedDate ?? Date.now());
  const ok = mid.issuer === root.subject && leaf.issuer === mid.subject &&
    await mid.verify({ publicKey: root.publicKey, date }) && await leaf.verify({ publicKey: mid.publicKey, date }) &&
    !!leaf.getExtension("1.2.840.113635.100.6.11.1") && !!mid.getExtension("1.2.840.113635.100.6.2.1");
  if (!ok) throw new No("bad certificate");
  const key = await leaf.publicKey.export({ name: "ECDSA", namedCurve: "P-256" }, ["verify"]);
  const right = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, unb64(part[2]), new TextEncoder().encode(part[0] + "." + part[1]));
  if (!right) throw new No("bad signature");
  return body;
}
async function bought(jws: unknown) {
  const t = await signed(jws);
  if (t.bundleId !== APP || t.productId !== ITEM) throw new No("another app or product");
  if (t.environment !== "Production" && !TEST) return null;
  return t;
}
const applePass = (t: Any, driver: string, at: number): Pass => ({
  source: "apple", ref: String(t.originalTransactionId), driver, starts: iso(t.purchaseDate), until: iso(t.expiresDate),
  state: t.expiresDate > Date.now() ? "paid" : "ended", renews: t.expiresDate > Date.now(), at: iso(at),
});
// Money given back. Only the period of that payment counts, and a newer one goes on.
async function refunded(t: Any, driver: string, at: number) {
  const old = await known("apple", String(t.originalTransactionId)), starts = iso(t.purchaseDate);
  await month("apple", driver, starts, false);
  if (!old || Date.parse(old.starts) <= t.purchaseDate) await save({ ...applePass(t, driver, at), until: starts, state: "ended", renews: false }, false);
}
// Writes a period that Apple was paid for. Its month stays paid when the period is over.
async function keep(p: Pass, t: Any) {
  const charged = t.offerDiscountType !== "FREE_TRIAL" && t.price !== 0;
  await save(p, charged);
  if (charged && p.state === "ended") await month("apple", p.driver, p.starts, true);
}

// The phone hands over what it just bought. Apple's own messages say the rest, such as the end of a subscription.
async function fromPhone(jws: unknown, me: string) {
  const t = await bought(jws);
  if (!t) return reply({ error: "test" }, 409);
  if (uuid(t.appAccountToken) !== me) return reply({ error: "other" }, 409);
  if (t.revocationDate) await refunded(t, me, t.signedDate);
  else {
    const old = await known("apple", String(t.originalTransactionId));
    // The same period again, or an older one, is not news.
    if (!old || Date.parse(old.starts) < t.purchaseDate || (old.state === "failed" && Date.parse(old.starts) <= t.purchaseDate)) {
      await keep(applePass(t, me, t.signedDate), t);
    }
  }
  return reply({ ok: true });
}
async function fromApple(payload: unknown) {
  const n = await signed(payload), d = n.data;
  if (n.notificationType === "TEST" || !d?.signedTransactionInfo) return reply({ ok: true });
  if (d.bundleId !== APP) throw new No("another app");
  const t = await bought(d.signedTransactionInfo), r = d.signedRenewalInfo ? await signed(d.signedRenewalInfo) : null;
  const driver = t && uuid(t.appAccountToken);
  if (!driver) return reply({ ok: true });
  if (n.notificationType === "REFUND" || n.notificationType === "REVOKE") await refunded(t, driver, n.signedDate);
  else {
    const old = await known("apple", String(t.originalTransactionId)), p = applePass(t, driver, n.signedDate);
    // A message about an older payment does not change the present one.
    if (old && t.purchaseDate < Date.parse(old.starts) && !(old.state === "failed" && t.expiresDate <= Date.parse(old.starts))) {
      if (n.notificationType === "REFUND_REVERSED") await month("apple", driver, p.starts, true);
      return reply({ ok: true });
    }
    if (t.revocationDate) await refunded(t, driver, n.signedDate);
    // The renewal was refused and Apple tries again: the period that is not paid begins where the last one ended.
    else if (p.state === "ended" && r?.isInBillingRetryPeriod) {
      const next = new Date(t.expiresDate);
      next.setUTCMonth(next.getUTCMonth() + 1);
      await save({ ...p, starts: p.until, until: next.toISOString(), state: "failed", renews: true });
    } else {
      await keep({ ...p, renews: p.state === "paid" && r?.autoRenewStatus !== 0 }, t);
    }
  }
  return reply({ ok: true });
}

/* ---- Google Play ---- */
let pass: { token: string; end: number } | null = null;
async function google(path: string, init: RequestInit = {}) {
  const k = JSON.parse(Deno.env.get("GOOGLE_PLAY_KEY")!);
  if (!pass || pass.end < Date.now()) {
    const e = (o: unknown) => btoa(typeof o === "string" ? o : JSON.stringify(o)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
    const now = Math.floor(Date.now() / 1000);
    const text = e({ alg: "RS256", typ: "JWT" }) + "." +
      e({ iss: k.client_email, scope: "https://www.googleapis.com/auth/androidpublisher", aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600 });
    const key = await crypto.subtle.importKey("pkcs8", unb64(k.private_key.replace(/-----[^-]+-----|\s/g, "")), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
    const sign = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(text));
    const r = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: text + "." + e(String.fromCharCode(...new Uint8Array(sign))) }),
    });
    if (!r.ok) throw new Error("google sign-in " + r.status);
    const j = await r.json();
    pass = { token: j.access_token, end: Date.now() + (j.expires_in - 120) * 1000 };
  }
  return await fetch(`https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${APP}/purchases/${path}`, {
    ...init, headers: { Authorization: "Bearer " + pass.token, "Content-Type": "application/json" },
  });
}
const short = async (token: string) => hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token)));

// A message only says "look again": the truth is always read from Google. "me" is set when the phone asks.
async function look(token: string, me?: string, voided?: string) {
  const at = new Date().toISOString();
  const res = await google(`subscriptionsv2/tokens/${encodeURIComponent(token)}`);
  if (res.status === 400 || res.status === 404 || res.status === 410) throw new No("unknown purchase");
  if (!res.ok) throw new Error("google " + res.status);
  const s: Any = await res.json(), line = s.lineItems?.find((l: Any) => l.productId === ITEM);
  const driver = uuid(s.externalAccountIdentifiers?.obfuscatedExternalAccountId ?? s.outOfAppPurchaseContext?.expiredExternalAccountIdentifiers?.obfuscatedExternalAccountId);
  if (!line) throw new No("another product");
  if (me && driver !== me) return "other";
  if (s.testPurchase && !TEST) return "test";
  const kind = String(s.subscriptionState).replace("SUBSCRIPTION_STATE_", "");
  if (!driver || kind.startsWith("PENDING")) return kind.startsWith("PENDING") ? "pending" : "other";
  const ref = await short(token), old = await known("google", ref), from = new Date(line.expiryTime);
  from.setUTCMonth(from.getUTCMonth() - 1);
  const p: Pass = { source: "google", ref, driver, starts: from.toISOString(), until: iso(line.expiryTime), state: "paid", renews: !!line.autoRenewingPlan?.autoRenewEnabled, at };
  // Google says when a period ends, not when it began, and moves the end a little while it tries a card again.
  if (old && old.state === "paid" && Math.abs(Date.parse(old.starts) - from.getTime()) < 10 * 864e5) p.starts = old.starts;
  if (kind === "IN_GRACE_PERIOD" || kind === "ON_HOLD") {
    p.state = "failed";
    if (old) p.starts = old.state === "failed" ? old.starts : old.until;
    const next = new Date(p.starts);
    next.setUTCMonth(next.getUTCMonth() + 1);
    p.until = next.toISOString();
  } else if (kind === "EXPIRED" || kind === "PAUSED" || Date.parse(line.expiryTime) < Date.now()) {
    p.state = "ended";
    p.renews = false;
    if (old?.state === "failed") p.until = p.starts = old.starts;
  } else if (kind !== "ACTIVE" && kind !== "CANCELED") throw new Error("google state " + kind);
  await save(p, p.state !== "ended");
  if (voided && voided === line.latestSuccessfulOrderId) await month("google", driver, p.starts, false);
  // A purchase that takes the place of another one ends it.
  if (s.linkedPurchaseToken) {
    const before = await known("google", await short(s.linkedPurchaseToken));
    if (before && before.state !== "ended") await save({ ...before, state: "ended", renews: false, at }, false);
  }
  // Google gives the money back after three days if nobody says that the purchase arrived.
  if (s.acknowledgementState === "ACKNOWLEDGEMENT_STATE_PENDING" && p.state === "paid") {
    const a = await google(`subscriptions/${ITEM}/tokens/${encodeURIComponent(token)}:acknowledge`, { method: "POST", body: "{}" });
    if (!a.ok) throw new Error("acknowledge " + a.status);
  }
  return "ok";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Not found" }, 404);
  try {
    const b: Any = await req.json().catch(() => ({}));
    if (b?.signedPayload) return await fromApple(b.signedPayload);
    const play = !!Deno.env.get("GOOGLE_PLAY_KEY");
    if (b?.message?.data) { // Google, through Pub/Sub
      if (!play) return reply({ error: "not ready" }, 503);
      const n = JSON.parse(new TextDecoder().decode(unb64(b.message.data)));
      const v = n.voidedPurchaseNotification, token = n.subscriptionNotification?.purchaseToken ?? (v?.productType === 1 ? v.purchaseToken : null);
      if (n.packageName === APP && typeof token === "string") await look(token, undefined, v?.orderId);
      return reply({ ok: true });
    }
    const { data: who } = await db.auth.getUser((req.headers.get("Authorization") ?? "").replace(/^Bearer /i, ""));
    const me = who?.user && await must(db.from("bread_people").select("uid,admin,accountant,coordinator,customer,active").eq("uid", who.user.id).maybeSingle()) as Any;
    if (!me?.active || me.customer || me.coordinator || me.accountant || me.admin) return reply({ error: "not allowed" }, 403);
    if (b?.action === "ready") return reply({ apple: true, google: play, test: TEST });
    if (b?.apple) return await fromPhone(b.apple, me.uid);
    if (typeof b?.google === "string") {
      if (!play) return reply({ error: "not ready" }, 503);
      const r = await look(b.google, me.uid);
      return r === "ok" ? reply({ ok: true }) : reply({ error: r }, 409);
    }
    return reply({ error: "Not found" }, 404);
  } catch (e) {
    console.error(e);
    // A false message is refused for good. After any other error the store sends its message again.
    return e instanceof No ? reply({ error: "refused" }, 400) : reply({ error: "failed" }, 500);
  }
});
