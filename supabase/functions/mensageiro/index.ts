// Envia a fila de mensagens. E-mail pelo Gmail da academia; WhatsApp pela API oficial, se configurada.
// Sem os segredos, as mensagens continuam na fila e a equipe envia o WhatsApp por botão.
import { createClient } from "npm:@supabase/supabase-js@2.120.1";
import nodemailer from "npm:nodemailer@10.6.7";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });
const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
const env = (k: string) => Deno.env.get(k)?.trim() || "";

const html = (subject: string, body: string, nome: string) => `<div style="background:#f1eee8;padding:32px 16px;font-family:Arial,sans-serif;color:#1c1c1c">
<div style="max-width:520px;margin:auto;background:#fff;border-top:4px solid #e4a93c;padding:28px"><p style="margin:0 0 4px;font-size:12px;color:#6e6a64">${esc(nome)}</p>
<h1 style="font-size:22px;margin:0 0 16px">${esc(subject)}</h1><p style="font-size:16px;line-height:1.55;margin:0;white-space:pre-line">${esc(body)}</p></div></div>`;

// chaves novas do Supabase (as antigas deixam de funcionar no fim de 2026)
const chave = (nova: string, antiga: string) => { const j = Deno.env.get(nova); return j ? JSON.parse(j).default as string : Deno.env.get(antiga)!; };
const PUB = chave("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY"), SECRET = chave("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const url = env("SUPABASE_URL"), db = createClient(url, SECRET, { auth: { persistSession: false } });
  const secret = req.headers.get("x-cron-secret");
  let allowed = false;
  if (secret) allowed = (await db.rpc("check_cron", { p_secret: secret })).data === true;
  else {
    const caller = createClient(url, PUB, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
    allowed = (await caller.rpc("can", { p_area: "avisos", p_act: "edit" })).data === true || (await caller.rpc("can", { p_area: "financeiro", p_act: "edit" })).data === true;
  }
  if (!allowed) return json({ error: "Sem permissão." }, 403);

  const gmail = env("GMAIL_USER") && env("GMAIL_APP_PASSWORD"), zap = env("WHATSAPP_TOKEN") && env("WHATSAPP_PHONE_ID") && env("WHATSAPP_TEMPLATE");
  if ((await req.json().catch(() => ({})))?.estado) return json({ email: !!gmail, whatsapp: !!zap, ia: !!env("OPENAI_API_KEY") });
  const out = { email: gmail ? "ligado" : "sem configuração", whatsapp: zap ? "ligado" : "sem configuração", enviados: 0, erros: 0 };
  const { data: ac } = await db.from("settings").select("value").eq("key", "academia").single();
  const nome = ac?.value?.nome ?? "Academia";
  const done = (id: string, attempts: number, error?: string) => { error ? out.erros++ : out.enviados++;
    return db.from("outbox").update(error ? { status: attempts >= 4 ? "erro" : "pendente", error: error.slice(0, 300) } : { status: "enviado", sent_at: new Date().toISOString(), error: null }).eq("id", id); };

  if (gmail) {
    const smtp = nodemailer.createTransport({ host: "smtp.gmail.com", port: 465, secure: true, auth: { user: env("GMAIL_USER"), pass: env("GMAIL_APP_PASSWORD").replace(/\s/g, "") } });
    const { data } = await db.rpc("claim_outbox", { p_channel: "email", p_limit: 25 });
    for (const m of data ?? []) {
      try { await smtp.sendMail({ from: { name: nome, address: env("GMAIL_USER") }, to: { name: m.to_name ?? "", address: m.to_address }, subject: m.subject, text: m.body, html: html(m.subject, m.body, nome) }); await done(m.id, m.attempts); }
      catch (e) { await done(m.id, m.attempts, String((e as Error).message)); }
    }
    smtp.close();
  }
  if (zap) {
    const { data } = await db.rpc("claim_outbox", { p_channel: "whatsapp", p_limit: 25 });
    for (const m of data ?? []) {
      try {
        // Fora da janela de 24h a Meta só aceita modelo aprovado. O modelo tem uma variável: o texto da mensagem.
        const r = await fetch(`https://graph.facebook.com/${env("WHATSAPP_VERSION") || "v23.0"}/${env("WHATSAPP_PHONE_ID")}/messages`, { method: "POST",
          headers: { Authorization: `Bearer ${env("WHATSAPP_TOKEN")}`, "Content-Type": "application/json" },
          body: JSON.stringify({ messaging_product: "whatsapp", to: m.to_address, type: "template", template: { name: env("WHATSAPP_TEMPLATE"), language: { code: "pt_BR" },
            components: [{ type: "body", parameters: [{ type: "text", text: m.body.replace(/\s+/g, " ").trim() }] }] } }) });
        if (!r.ok) throw new Error((await r.json().catch(() => null))?.error?.message ?? `HTTP ${r.status}`);
        await done(m.id, m.attempts);
      } catch (e) { await done(m.id, m.attempts, String((e as Error).message)); }
    }
  }
  return json(out);
});
