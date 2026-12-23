// Contas: qualquer pessoa cria conta de aluno ou responsável; só o professor sênior cria contas da equipe e redefine senhas.
import { createClient } from "npm:@supabase/supabase-js@2.120.1";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });
const STAFF = ["senior", "professor", "funcionario", "financeiro"];

// chaves novas do Supabase (as antigas deixam de funcionar no fim de 2026)
const chave = (nova: string, antiga: string) => { const j = Deno.env.get(nova); return j ? JSON.parse(j).default as string : Deno.env.get(antiga)!; };
const PUB = chave("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY"), SECRET = chave("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const url = Deno.env.get("SUPABASE_URL")!;
  const admin = createClient(url, SECRET, { auth: { persistSession: false } });
  const b = await req.json().catch(() => ({}));
  const senha = String(b.password ?? "");
  if (senha.length < 8 || senha.length > 72) return json({ error: "A senha precisa ter de 8 a 72 caracteres." }, 400);

  if (b.action === "cadastro") {
    const nome = String(b.name ?? "").trim().slice(0, 120), email = String(b.email ?? "").trim();
    if (nome.length < 3 || !["aluno", "responsavel"].includes(b.tipo)) return json({ error: "Confira o nome e o tipo de conta." }, 400);
    const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
    if ((await admin.rpc("signup_allowed", { p_ip: ip })).data !== true) return json({ error: "Muitos cadastros agora. Tente de novo em uma hora." }, 429);
    const { error } = await admin.auth.admin.createUser({ email, password: senha, email_confirm: true, user_metadata: { nome, telefone: String(b.phone ?? "").slice(0, 30), tipo: b.tipo } });
    if (error) return json({ error: /already/i.test(error.message) ? "Já existe uma conta com este e-mail." : /email/i.test(error.message) ? "Confira o e-mail." : "Não foi possível criar a conta. Tente outra senha." }, 400);
    return json({ ok: true });
  }

  const caller = createClient(url, PUB, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  if ((await caller.rpc("can", { p_area: "acessos", p_act: "edit" })).data !== true) return json({ error: "Sua conta não gerencia acessos." }, 403);

  if (b.action === "criar") {
    if (!STAFF.includes(b.role)) return json({ error: "Escolha o tipo de conta." }, 400);
    const { data, error } = await admin.auth.admin.createUser({ email: String(b.email ?? "").trim(), password: senha, email_confirm: true, user_metadata: { nome: b.name, telefone: b.phone ?? "" } });
    if (error) return json({ error: /already/i.test(error.message) ? "Já existe uma conta com este e-mail." : error.message }, 400);
    // passa pela mesma regra da tela, com a identidade de quem pediu
    const { error: e2 } = await caller.rpc("set_access", { p_user: data.user.id, p_role: b.role, p_grants: b.grants ?? [], p_active: true });
    if (e2) { await admin.auth.admin.deleteUser(data.user.id); return json({ error: e2.message }, 400); }
    if (b.staff_id) await caller.rpc("link_staff_user", { p_staff: b.staff_id, p_user: data.user.id });
    return json({ id: data.user.id });
  }
  if (b.action === "senha") {
    const { data: p } = await admin.from("profiles").select("is_owner").eq("id", b.user_id).single();
    if (!p || p.is_owner) return json({ error: "A senha do dono só pode ser trocada por ele." }, 403);
    const { error } = await admin.auth.admin.updateUserById(b.user_id, { password: senha });
    return error ? json({ error: error.message }, 400) : json({ ok: true });
  }
  return json({ error: "Ação desconhecida." }, 400);
});
