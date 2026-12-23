// Contas: qualquer pessoa cria conta de aluno ou responsável; só o professor sênior cria contas da equipe e redefine senhas.
import { createClient } from "npm:@supabase/supabase-js@2.120.1";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });
const LOGIN_DOM = "equipe.tatamenarocha.online"; // igual ao de src/lib.ts: o "usuário" provisório vira um endereço sem caixa de e-mail
const TITULO: Record<string, string> = { senior: "Professor", professor: "Professor", funcionario: "Funcionário", financeiro: "Administrativo" };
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

  // primeiro acesso: a própria pessoa troca o usuário e a senha provisórios e completa os dados
  if (b.action === "completar") {
    const { data: { user } } = await caller.auth.getUser((req.headers.get("Authorization") ?? "").replace(/^Bearer /i, ""));
    if (!user) return json({ error: "Entre de novo na sua conta." }, 401);
    const { data: p } = await admin.from("profiles").select("active,must_complete").eq("id", user.id).single();
    if (!p?.active || !p.must_complete) return json({ error: "Esta conta já está completa." }, 400);
    const nome = String(b.name ?? "").trim().replace(/\s+/g, " ").slice(0, 120), email = String(b.email ?? "").trim().toLowerCase(), tel = String(b.phone ?? ""), nasc = String(b.birth_date ?? "");
    if (nome.split(" ").length < 2) return json({ error: "Escreva o nome e o sobrenome." }, 400);
    if (!/^[1-9]\d9\d{8}$/.test(tel.replace(/\D/g, ""))) return json({ error: "Confira o celular com DDD." }, 400);
    const anos = (Date.now() - Date.parse(nasc)) / 31557600000;
    if (!/^\d{4}-\d{2}-\d{2}$/.test(nasc) || !(anos >= 14 && anos < 100)) return json({ error: "Confira a data de nascimento." }, 400);
    if (!/^[^\s@]+@[^\s@]+\.[a-z]{2,}$/.test(email) || email.endsWith("@" + LOGIN_DOM)) return json({ error: "Escreva o seu e-mail de verdade." }, 400);
    // a mensagem de erro das regras do banco (faixa, graus e datas) já vem pronta para a pessoa
    const dados = { name: nome, phone: tel, email, birth_date: nasc, belt: b.belt, degree: b.degree, closed_tip: b.closed_tip, degree_dates: b.degree_dates ?? [], belt_date: b.belt_date, started_on: b.started_on, enrolled_at: b.enrolled_at };
    const igual = await createClient(url, PUB, { auth: { persistSession: false } }).auth.signInWithPassword({ email: user.email!, password: senha });
    if (igual.data.session) return json({ error: "Crie uma senha diferente da provisória." }, 400);
    const { error: e1 } = await admin.rpc("complete_staff", { p_user: user.id, p: dados });
    if (e1) return json({ error: e1.code === "P0001" ? e1.message : "Confira os dados e as datas." }, 400);
    const { error } = await admin.auth.admin.updateUserById(user.id, { email, password: senha, email_confirm: true });
    if (error) return json({ error: /already|registered/i.test(error.message) ? "Já existe uma conta com este e-mail. Use outro ou fale com a academia." : /email/i.test(error.message) ? "Confira o e-mail." : "Não foi possível salvar. Tente outra senha." }, 400);
    const e2 = (await admin.from("profiles").update({ full_name: nome, phone: tel, email, must_complete: false }).eq("id", user.id)).error;
    return e2 ? json({ error: "O e-mail e a senha novos já valem, mas os dados não foram salvos. Entre com eles e tente de novo." }, 500) : json({ ok: true });
  }

  if ((await caller.rpc("can", { p_area: "acessos", p_act: "edit" })).data !== true) return json({ error: "Sua conta não gerencia acessos." }, 403);

  if (b.action === "criar") {
    if (!STAFF.includes(b.role)) return json({ error: "Escolha o tipo de conta." }, 400);
    const { data, error } = await admin.auth.admin.createUser({ email: String(b.email ?? "").trim(), password: senha, email_confirm: true, user_metadata: { nome: b.name, telefone: b.phone ?? "" } });
    if (error) return json({ error: /already/i.test(error.message) ? "Já existe uma conta com este e-mail." : error.message }, 400);
    // passa pela mesma regra da tela, com a identidade de quem pediu
    const { error: e2 } = await caller.rpc("set_access", { p_user: data.user.id, p_role: b.role, p_grants: b.grants ?? [], p_active: true });
    if (e2) { await admin.auth.admin.deleteUser(data.user.id); return json({ error: e2.message }, 400); }
    let staff = b.staff_id;
    if (!staff) staff = (await admin.from("staff").insert({ full_name: b.name, title: TITULO[b.role], teaches: ["senior", "professor"].includes(b.role) }).select("id").single()).data?.id;
    if (staff) await caller.rpc("link_staff_user", { p_staff: staff, p_user: data.user.id });
    const { error: e3 } = await admin.from("profiles").update({ must_complete: true }).eq("id", data.user.id);
    if (e3) { await admin.auth.admin.deleteUser(data.user.id); return json({ error: "Não foi possível criar a conta. Tente de novo." }, 500); }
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
