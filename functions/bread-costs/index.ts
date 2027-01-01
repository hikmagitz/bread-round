// What the company buys, read from Sellsy, for administrators and accountants.
// Deploy it with "Verify JWT" switched off: this file checks every caller itself.
// Secrets: SELLSY_CLIENT_ID and SELLSY_CLIENT_SECRET, from the developer page of Sellsy. They never leave this server.
// It only reads. Sellsy gives the supplier invoices it has scanned or received electronically.
import { createClient } from "npm:@supabase/supabase-js@2";

const API = Deno.env.get("SELLSY_API") ?? "https://api.sellsy.com/v2";
const LOGIN = Deno.env.get("SELLSY_LOGIN") ?? "https://login.sellsy.com/oauth2/access-tokens";
const KEY = Deno.env.get("SELLSY_CLIENT_ID") ?? "", SECRET = Deno.env.get("SELLSY_CLIENT_SECRET") ?? "";
const PAGE = 100, MOST = 50; // rows a page, pages a run
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
class Keys extends Error {} // Sellsy refuses the access keys
// deno-lint-ignore no-explicit-any
type Any = any;

async function caller(req: Request): Promise<string | null> {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer /i, "");
  if (!token) return null;
  const { data } = await db.auth.getUser(token);
  if (!data?.user) return null;
  const { data: p } = await db.from("bread_people").select("admin,accountant,active").eq("uid", data.user.id).maybeSingle();
  return p?.active && (p.admin || p.accountant) ? data.user.id : null;
}

async function open(): Promise<string> {
  const r = await fetch(LOGIN, {
    method: "POST",
    body: new URLSearchParams({ grant_type: "client_credentials", client_id: KEY, client_secret: SECRET }), // sent as a form, as OAuth asks
    signal: AbortSignal.timeout(20000),
  });
  if (r.status === 400 || r.status === 401 || r.status === 403) throw new Keys();
  if (!r.ok) throw new Error("login " + r.status);
  const t = (await r.json()).access_token;
  if (!t) throw new Keys();
  return t;
}

async function page(token: string, offset: number): Promise<Any[]> {
  const r = await fetch(`${API}/ocr/pur-invoice?limit=${PAGE}&offset=${offset}&order=created_at&direction=desc`, {
    headers: { Authorization: "Bearer " + token, Accept: "application/json" },
    signal: AbortSignal.timeout(20000),
  });
  if (r.status === 401 || r.status === 403) throw new Keys();
  if (!r.ok) throw new Error("list " + r.status);
  const { data } = await r.json();
  return Array.isArray(data) ? data : [];
}

const name = (s: Any) => String(typeof s === "string" ? s : s?.name ?? s?.company_name ?? "").slice(0, 120);
function cost(x: Any) {
  const n = Number(x?.total_excl_tax), date = String(x?.created_at ?? "").slice(0, 10);
  // Only what Sellsy has finished reading. A credit note takes money off.
  if (!x?.id || x.state !== "completed" || x.total_excl_tax == null || !Number.isFinite(n) || !/^\d{4}-\d\d-\d\d$/.test(date)) return null;
  const back = x.linked_type === "purCreditNote";
  return {
    id: "sellsy:ocr:" + x.id, date, supplier: name(x.supplier), label: String(x.file_name ?? "").slice(0, 200),
    amount: back ? -Math.abs(n) : n, currency: /^[A-Z]{3}$/.test(x.currency ?? "") ? x.currency : "EUR",
  };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const who = await caller(req);
    if (!who) return reply({ error: "not allowed" }, 403);
    const { action } = await req.json().catch(() => ({}));
    const ready = !!(KEY && SECRET);
    if (action === "ready") return reply({ ready });
    if (action !== "sync") return reply({ error: "what?" }, 400);
    if (!ready) return reply({ error: "off" }, 400);
    const token = await open(), rows: Any[] = [];
    let all = false;
    for (let i = 0; i < MOST && !all; i++) {
      const list = await page(token, i * PAGE);
      rows.push(...list.map(cost).filter(Boolean));
      all = list.length < PAGE;
    }
    const { data: n, error } = await db.rpc("bread_costs_take", { rows, who });
    if (error) throw new Error(error.message);
    return reply({ n, all });
  } catch (e) {
    if (e instanceof Keys) return reply({ error: "keys" }, 400);
    console.error(e); // never the keys: they are in no message above
    return reply({ error: "failed" }, 500);
  }
});
