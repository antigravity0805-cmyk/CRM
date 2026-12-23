// Owner adds a master: creates the login and the staff row. Only an owner may call it.
// Deploy: supabase functions deploy create-staff
// The service role key is provided to the function by Supabase, it never reaches the browser.
import { createClient } from "npm:@supabase/supabase-js@2";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  // who is calling
  const token = (req.headers.get("Authorization") || "").replace("Bearer ", "");
  const { data: { user } } = await admin.auth.getUser(token);
  if (!user) return json({ error: "not signed in" }, 401);

  // only the owner may add staff
  const { data: me } = await admin.from("staff").select("role").eq("user_id", user.id).maybeSingle();
  if (me?.role !== "owner") return json({ error: "только владелец может добавлять сотрудников" }, 403);

  const { name, login, password } = await req.json();
  if (!name || !login || !password || String(password).length < 6) {
    return json({ error: "заполните имя, логин и пароль (не короче 6 символов)" }, 400);
  }
  const clean = String(login).trim().toLowerCase();
  if (!/^[a-z0-9._-]{3,30}$/.test(clean)) {
    return json({ error: "логин: латинские буквы, цифры, точка, дефис или подчёркивание (3–30 символов)" }, 400);
  }

  // same domain the CRM adds to a login without @
  const email = clean + "@autoservice-crm.app";
  const { data: created, error } = await admin.auth.admin.createUser({
    email, password, email_confirm: true,
  });
  if (error) return json({ error: error.message }, 400);

  const { error: insErr } = await admin.from("staff").insert({
    user_id: created.user.id, role: "master", display_name: String(name).trim(), must_change_password: true,
  });
  if (insErr) return json({ error: insErr.message }, 400);

  return json({ ok: true });
});
