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

type Person = { name: string; login: string; password: string };
type Result = { ok?: true; error?: string };

function check(b: Record<string, unknown>): { person: Person; error?: string } {
  const person = { name: String(b.name ?? "").trim(), login: String(b.login ?? "").trim().toLowerCase(), password: String(b.password ?? "") };
  let error;
  if (!person.name || person.name.length > 40) error = "Enter a name of up to 40 letters.";
  else if (!/^[a-z0-9._-]{2,30}$/.test(person.login)) error = "The login name needs 2 to 30 letters or numbers, with no spaces.";
  else if (person.password.length < 8) error = "The password needs at least 8 characters.";
  return { person, error };
}

// An earlier attempt that was cut off can leave a sign-in with no person behind it. Remove it so the name can be used.
async function removeLeftover(login: string) {
  const known = await db.from("bread_people").select("uid").eq("login", login).maybeSingle();
  if (known.error || known.data) return false;
  for (let page = 1; page <= 20; page++) {
    const { data, error } = await db.auth.admin.listUsers({ page, perPage: 1000 });
    if (error) return false;
    const user = data.users.find((u) => u.email === mail(login));
    if (user) return !(await db.auth.admin.deleteUser(user.id)).error;
    if (data.users.length < 1000) return false;
  }
  return false;
}

async function add({ name, login, password }: Person, admin: boolean): Promise<Result> {
  const create = () => db.auth.admin.createUser({ email: mail(login), password, email_confirm: true });
  const taken = (e: { message: string } | null) => !!e && /already|exists/i.test(e.message);
  let { data, error } = await create();
  if (taken(error) && await removeLeftover(login)) ({ data, error } = await create());
  if (error || !data.user) {
    console.error("createUser", error?.message);
    return { error: taken(error) ? "This login name is taken." : "The account could not be created. Try a longer password, or try again." };
  }
  const r = await db.from("bread_people").insert({ uid: data.user.id, name, login, admin });
  if (r.error) {
    console.error("bread_people", r.error.message);
    await db.auth.admin.deleteUser(data.user.id);
    return { error: "The account could not be saved. Try again." };
  }
  return { ok: true };
}

async function setup(b: Record<string, unknown>) {
  const { person, error } = check(b);
  if (error) return reply({ error }, 400);
  const code = String(b.code ?? "").trim().toUpperCase();
  const office = await db.from("bread_people").select("uid").eq("admin", true).limit(1);
  if (office.error) return reply({ error: "The database did not answer. Try again." }, 500);
  if (office.data.length) return reply({ error: "The office account already exists. Sign in instead." }, 403);
  const used = await db.rpc("bread_use_setup", { code });
  if (used.error) return reply({ error: "The database did not answer. Try again." }, 500);
  if (!used.data) return reply({ error: "This setup code is not valid." }, 403);
  let r: Result;
  try { r = await add(person, true); } catch (e) { console.error(e); r = { error: "The account could not be created. Try again." }; }
  if (!r.error) return reply(r);
  // Give the code back, so that a failed attempt does not use it up.
  for (let i = 0; i < 3; i++) if (!(await db.rpc("bread_restore_setup", { code })).error) return reply(r, 400);
  console.error("The setup code could not be put back.");
  return reply({ error: r.error + " The setup code has to be added again first." }, 500);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Not found" }, 404);
  const b = await req.json().catch(() => ({}));

  if (b.action === "setup") return await setup(b);

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer /i, "");
  const { data: who } = await db.auth.getUser(token);
  const me = who?.user && (await db.from("bread_people").select("uid,admin,active").eq("uid", who.user.id).maybeSingle()).data;
  if (!me?.admin || !me.active) return reply({ error: "Only the office can manage accounts." }, 403);

  if (b.action === "add") {
    const { person, error } = check(b);
    const r = error ? { error } : await add(person, b.admin === true);
    return reply(r, r.error ? 400 : 200);
  }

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
