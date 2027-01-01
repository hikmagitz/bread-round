// The monthly subscription of the drivers, paid on the web site with Stripe.
// Deploy it with "Verify JWT" switched off: Stripe signs its messages, and this file checks everyone else itself.
// Secrets: STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET.
import { createClient } from "npm:@supabase/supabase-js@2";
import Stripe from "npm:stripe@23.4.0";

// Stripe sends the driver back to the address they came from: one of these two, and nothing else.
const OLD = "https://hikmagitz.github.io/bread-round/", NEW = "https://amadrive-app.com/";
const site = (req: Request) => req.headers.get("Origin") === "https://amadrive-app.com" ? NEW : OLD;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const URL_ = Deno.env.get("SUPABASE_URL")!, SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const KEY = Deno.env.get("STRIPE_SECRET_KEY") ?? "", SIGN = Deno.env.get("STRIPE_WEBHOOK_SECRET") ?? "";
const auth = { persistSession: false, autoRefreshToken: false };
const db = createClient(URL_, SERVICE, { auth });
const stripe = KEY ? new Stripe(KEY) : null;
const crypto_ = Stripe.createSubtleCryptoProvider();
const day = (s: number) => new Date(s * 1000).toISOString();
const idOf = (x: unknown) => typeof x === "string" ? x : (x as { id?: string } | null)?.id ?? null;
async function must<T>(q: PromiseLike<{ data: T; error: { message: string } | null }>) {
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data;
}

// A debit or a card payment that the bank took back.
async function returned(s: Stripe, invoice: string) {
  const l = await s.invoicePayments.list({ invoice, status: "paid", limit: 10 });
  for (const p of l.data) {
    const pi = idOf(p.payment?.payment_intent);
    if (!pi) continue;
    const d = await s.disputes.list({ payment_intent: pi, limit: 10 });
    if (d.data.some((x) => !["won", "prevented"].includes(x.status) && !x.status.startsWith("warning"))) return true;
  }
  return false;
}

// Messages can come twice or in the wrong order, so each one only says "look again": the truth is read from Stripe.
async function refresh(s: Stripe, id: string) {
  const at = new Date().toISOString();
  const sub = await s.subscriptions.retrieve(id, { expand: ["latest_invoice"] });
  const driver = sub.metadata?.driver, item = sub.items.data[0];
  // An incomplete subscription never started: nothing was paid and nothing is owed.
  if (!driver || !item || sub.status === "incomplete" || sub.status === "incomplete_expired") return;
  const inv = sub.latest_invoice as Stripe.Invoice | null;
  const starts = item.current_period_start, ends = item.current_period_end;
  const charged = !!inv && inv.amount_due > 0 && inv.status === "paid";
  const settled = !inv || inv.status === "paid" || inv.status === "void";
  const back = charged && await returned(s, inv!.id!);
  let state = "paid", until = ends;
  if (sub.status === "canceled" || sub.status === "paused") {
    state = "ended";
    until = settled && !back ? Math.max(starts, Math.min(ends, sub.ended_at ?? ends)) : starts;
  } else if (sub.status === "past_due" || sub.status === "unpaid" || back) state = "failed";
  else if (!settled) state = "paying";
  await must(db.rpc("bread_pass_set", {
    source: "stripe", ref: sub.id, driver, starts: day(starts), until: day(until), state, at,
    renews: state !== "ended" && !sub.cancel_at_period_end && !sub.cancel_at, due: charged || state === "failed",
  }));
}

async function webhook(req: Request, s: Stripe) {
  let e: Stripe.Event;
  try {
    e = await s.webhooks.constructEventAsync(await req.text(), req.headers.get("stripe-signature")!, SIGN, undefined, crypto_);
  } catch (x) {
    console.error("signature", (x as Error).message);
    return reply({ error: "bad signature" }, 400);
  }
  // deno-lint-ignore no-explicit-any
  const o = e.data.object as any;
  if (e.type.startsWith("customer.subscription.")) await refresh(s, o.id);
  else if (e.type.startsWith("invoice.")) {
    const id = idOf(o.parent?.subscription_details?.subscription ?? o.subscription);
    if (id) await refresh(s, id);
  } else if (e.type.startsWith("charge.dispute.")) {
    const pi = idOf(o.payment_intent);
    const p = pi && (await s.invoicePayments.list({ payment: { type: "payment_intent", payment_intent: pi }, limit: 1 })).data[0];
    const inv = p && await s.invoices.retrieve(idOf(p.invoice)!);
    const id = inv && idOf(inv.parent?.subscription_details?.subscription);
    if (inv && id) {
      await refresh(s, id);
      // The month of an older invoice is opened again, or closed again when the dispute is won.
      const sub = await s.subscriptions.retrieve(id), from = inv.lines.data[0]?.period.start;
      if (sub.metadata?.driver && from && idOf(sub.latest_invoice) !== inv.id) {
        await must(db.rpc("bread_pass_due", { source: "stripe", driver: sub.metadata.driver, starts: day(from), paid: !await returned(s, inv.id!) }));
      }
    }
  }
  return reply({ ok: true });
}

async function customer(s: Stripe, driver: string, name: string) {
  const known = await must(db.from("bread_payers").select("customer").eq("driver", driver).maybeSingle());
  // A customer made with the test key does not exist with the real one.
  const there = known && await s.customers.retrieve(known.customer).catch((e) => {
    if (e.code === "resource_missing") return null;
    throw e;
  });
  if (there && !there.deleted) return there.id;
  const c = await s.customers.create({ name, metadata: { driver } });
  await must(db.from("bread_payers").upsert({ driver, customer: c.id }));
  return c.id;
}

async function checkout(s: Stripe, token: string, uid: string, name: string, lang: string, app: string) {
  const mine = createClient(URL_, SERVICE, { auth, global: { headers: { Authorization: "Bearer " + token } } });
  const pass = await must(mine.rpc("bread_my_pass"));
  if (!pass.amount) return reply({ error: "none" }, 409);
  if (pass.running) return reply({ error: "running" }, 409);
  const who = await customer(s, uid, name);
  // Stripe may know a payment that has not reached the database yet. A page left open elsewhere is closed.
  const all = await s.subscriptions.list({ customer: who, limit: 20 });
  for (const x of all.data) if (["active", "trialing", "past_due", "unpaid"].includes(x.status)) {
    await refresh(s, x.id);
    return reply({ error: "running" }, 409);
  }
  for (const x of (await s.checkout.sessions.list({ customer: who, status: "open", limit: 10 })).data) await s.checkout.sessions.expire(x.id);
  // Days already paid another way are not paid twice: the first debit waits for their end, at midday.
  const now = Date.now(), wait = pass.paid && Math.max(Date.parse(pass.until) + 12 * 36e5, now + 49 * 36e5);
  const session = await s.checkout.sessions.create({
    mode: "subscription",
    customer: who,
    customer_update: { name: "auto", address: "auto" },
    billing_address_collection: "required",
    locale: ["fr", "de", "nl", "en"].includes(lang) ? lang as "fr" : "auto",
    line_items: [{
      quantity: 1,
      price_data: { currency: "eur", unit_amount: Math.round(Number(pass.amount) * 100), recurring: { interval: "month" }, product_data: { name: "AMAdrive" } },
    }],
    subscription_data: { metadata: { driver: uid }, ...(wait ? { trial_end: Math.floor(wait / 1000) } : {}) },
    success_url: app + "?paid=1",
    cancel_url: app,
  });
  return reply({ url: session.url });
}

// After the office changes or stops a subscription: the same at Stripe, from the next month.
async function follow(s: Stripe, driver: string) {
  const person = await must(db.from("bread_people").select("active").eq("uid", driver).maybeSingle());
  const plan = await must(db.from("bread_subs").select("amount,until").eq("driver", driver).maybeSingle());
  const runs = await must(db.from("bread_passes").select("ref").eq("driver", driver).eq("source", "stripe").neq("state", "ended")) ?? [];
  for (const { ref } of runs) {
    const sub = await s.subscriptions.retrieve(ref), item = sub.items.data[0];
    if (sub.status === "canceled") { await refresh(s, ref); continue; }
    if (!person?.active || !plan || plan.until) await s.subscriptions.update(ref, { cancel_at_period_end: true, metadata: { stopped: "1" } });
    else {
      const cents = Math.round(Number(plan.amount) * 100);
      await s.subscriptions.update(ref, {
        ...(sub.metadata.stopped ? { cancel_at_period_end: false, metadata: { stopped: "" } } : {}),
        ...(item.price.unit_amount === cents ? {} : {
          proration_behavior: "none" as const,
          items: [{ id: item.id, price_data: { currency: "eur", product: idOf(item.price.product)!, unit_amount: cents, recurring: { interval: "month" as const } } }],
        }),
      });
    }
    await refresh(s, ref);
  }
  return reply({ ok: true });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Not found" }, 404);
  try {
    if (req.headers.has("stripe-signature")) return stripe && SIGN ? await webhook(req, stripe) : reply({ error: "not ready" }, 503);
    const b = await req.json().catch(() => ({}));
    const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer /i, "");
    const { data: who } = await db.auth.getUser(token);
    const me = who?.user && await must(db.from("bread_people").select("uid,name,admin,accountant,coordinator,customer,active").eq("uid", who.user.id).maybeSingle());
    if (!me?.active || me.customer || me.coordinator || me.accountant) return reply({ error: "not allowed" }, 403);
    if (b.action === "ready") return reply({ ready: !!stripe && !!SIGN });
    if (!stripe || !SIGN) return reply({ error: "not ready" }, 503);
    if (me.admin) return b.action === "follow" ? await follow(stripe, String(b.driver ?? "")) : reply({ error: "Not found" }, 404);
    if (b.action === "checkout") return await checkout(stripe, token, me.uid, me.name, String(b.lang ?? ""), site(req));
    if (b.action === "portal") {
      const known = await must(db.from("bread_payers").select("customer").eq("driver", me.uid).maybeSingle());
      if (!known) return reply({ error: "none" }, 409);
      return reply({ url: (await stripe.billingPortal.sessions.create({ customer: known.customer, return_url: site(req) })).url });
    }
    return reply({ error: "Not found" }, 404);
  } catch (e) {
    // Stripe sends its message again after an error, for up to three days.
    console.error(e);
    return reply({ error: "failed" }, 500);
  }
});
