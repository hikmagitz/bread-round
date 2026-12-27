// Creates and manages driver accounts. It checks the caller itself, and only ever touches people listed in bread_people.
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const mail = (login: string) => login + "@bread-round.hikmagitz.github.io";

async function add(b: Record<string, unknown>, admin: boolean) {
  const name = String(b.name ?? "").trim(), login = String(b.login ?? "").trim().toLowerCase(), password = String(b.password ?? "");
  if (!name || name.length > 40) return { error: "Enter a name of up to 40 letters." };
  if (!/^[a-z0-9._-]{2,30}$/.test(login)) return { error: "The login name needs 2 to 30 letters or numbers, with no spaces." };
  if (password.length < 8) return { error: "The password needs at least 8 characters." };
  const { data, error } = await db.auth.admin.createUser({ email: mail(login), password, email_confirm: true });
  if (error) return { error: /already|exists/i.test(error.message) ? "This login name is taken." : "The password was refused. Try a longer one." };
  const r = await db.from("bread_people").insert({ uid: data.user.id, name, login, admin });
  if (r.error) { await db.auth.admin.deleteUser(data.user.id); return { error: "The account could not be saved. Try again." }; }
  return { ok: true };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Not found" }, 404);
  const b = await req.json().catch(() => ({}));

  if (b.action === "setup") {
    const code = String(b.code ?? "").trim();
    const used = await db.rpc("bread_use_setup", { code });
    if (used.error || !used.data) return reply({ error: "This setup code is not valid." }, 403);
    const r = await add(b, true);
    if (r.error) await db.rpc("bread_restore_setup", { code });
    return reply(r, r.error ? 400 : 200);
  }

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer /i, "");
  const { data: who } = await db.auth.getUser(token);
  const me = who?.user && (await db.from("bread_people").select("uid,admin,active").eq("uid", who.user.id).maybeSingle()).data;
  if (!me?.admin || !me.active) return reply({ error: "Only the office can manage accounts." }, 403);

  if (b.action === "add") { const r = await add(b, b.admin === true); return reply(r, r.error ? 400 : 200); }

  const { data: target } = await db.from("bread_people").select("uid").eq("uid", String(b.uid ?? "")).maybeSingle();
  if (!target) return reply({ error: "This driver was not found." }, 404);
  if (b.action === "edit") {
    const name = String(b.name ?? "").trim(), active = b.active !== false, password = String(b.password ?? "");
    if (!name || name.length > 40) return reply({ error: "Enter a name of up to 40 letters." }, 400);
    if (!active && target.uid === me.uid) return reply({ error: "You cannot switch off your own account." }, 400);
    if (password) {
      if (password.length < 8) return reply({ error: "The password needs at least 8 characters." }, 400);
      const r = await db.auth.admin.updateUserById(target.uid, { password });
      if (r.error) return reply({ error: "The password was refused. Try a longer one." }, 400);
    }
    const r = await db.from("bread_people").update({ name, active }).eq("uid", target.uid);
    return r.error ? reply({ error: "Not saved. Try again." }, 500) : reply({ ok: true });
  }
  return reply({ error: "Not found" }, 404);
});
