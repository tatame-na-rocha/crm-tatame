// Robô do WhatsApp do CRM. Fica ligado num servidor com o chip da academia, busca as mensagens no CRM,
// entrega e devolve o que chega. Quem decide o que mandar e o que responder é o CRM.
import { mkdirSync, rmSync } from "node:fs";
import makeWASocket, { Browsers, DisconnectReason, areJidsSameUser, fetchLatestWaWebVersion, jidNormalizedUser, normalizeMessageContent, useMultiFileAuthState } from "baileys";
import pino from "pino";

process.umask(0o077);
const TOKEN = (process.env.ROBO_TOKEN ?? "").trim(), PASTA = process.env.ROBO_SESSAO || "./sessao", PASSO = Number(process.env.ROBO_PASSO_MS) || 6000;
const URL_CRM = process.env.CRM_URL || "https://dihxegmlmmrztqclrrpr.supabase.co", CHAVE = process.env.CRM_KEY || "sb_publishable_oM6s6GtKrq_28gJJ7Ww4gA_DNQXOGfb"; // chave pública, a mesma do site
if (!TOKEN) { console.error("Falta o ROBO_TOKEN. Gere em WhatsApp, Conexão, no CRM."); process.exit(1); }

const log = (...a) => console.log(new Date().toISOString(), ...a), espera = (ms) => new Promise((r) => setTimeout(r, ms));
async function chama(caminho, corpo, prazo = 20000) {
  const r = await fetch(URL_CRM + caminho, { method: "POST", headers: { apikey: CHAVE, "Content-Type": "application/json" }, body: JSON.stringify(corpo), signal: AbortSignal.timeout(prazo) });
  const j = await r.json().catch(() => null); if (!r.ok) throw new Error(j?.message ?? j?.error ?? `HTTP ${r.status}`); return j;
}
const rpc = (nome, dados = {}) => chama(`/rest/v1/rpc/${nome}`, { p_token: TOKEN, ...dados });
/** repete quando a internet falha: a confirmação de envio não pode se perder */
async function insiste(nome, dados) { for (let i = 0; ; i++) try { return await rpc(nome, dados); } catch (e) { if (i >= 5) { log("CRM não recebeu", nome, e.message); return null; } await espera(2000 * 2 ** i); } }

let sock, pronto = false, tentativas = 0, saindo = false;
const nossas = new Map(); // mensagens que o robô mandou: não são da equipe, e o WhatsApp pode pedir de novo
const lembra = (m) => { nossas.set(m.key.id, m.message); if (nossas.size > 500) nossas.delete(nossas.keys().next().value); };
let fila = Promise.resolve(); const emOrdem = (f) => (fila = fila.then(f, f));
const envia = (jid, text) => emOrdem(async () => { if (!pronto) throw new Error("WhatsApp desconectado."); const m = await sock.sendMessage(jid, { text }); lembra(m); return m; });

async function grupos() {
  const eu = [sock.user?.id, sock.user?.lid].filter(Boolean), todos = Object.values(await sock.groupFetchAllParticipating());
  return todos.filter((g) => !g.isCommunity).map((g) => { const s = g.participants.find((p) => [p.id, p.lid, p.phoneNumber].some((x) => x && eu.some((e) => areJidsSameUser(x, e)))); return { jid: g.id, nome: g.subject, pessoas: g.participants.length, pode: !g.announce || !!s?.admin }; });
}
async function contaEstado() {
  const g = await grupos().catch((e) => { log("grupos:", e.message); return null; });
  await insiste("robo_estado", { p_status: "conectado", p_numero: jidNormalizedUser(sock.user.id).split("@")[0], p_nome: sock.user.name ?? null, p_grupos: g });
}

async function liga() {
  mkdirSync(PASTA, { recursive: true, mode: 0o700 });
  const { state, saveCreds } = await useMultiFileAuthState(PASTA);
  const { version } = await fetchLatestWaWebVersion({}).catch(() => ({}));
  const s = (sock = makeWASocket({ auth: state, ...(version && { version }), logger: pino({ level: "silent" }), browser: Browsers.ubuntu("Chrome"), markOnlineOnConnect: false, syncFullHistory: false,
    shouldIgnoreJid: (j) => /@(broadcast|newsletter)$/.test(j ?? ""), getMessage: async (k) => nossas.get(k.id) }));
  s.ev.on("creds.update", saveCreds);
  s.ev.on("connection.update", async ({ connection, lastDisconnect, qr }) => {
    if (s !== sock) return;
    if (qr) { log("código novo para ler no CRM"); await insiste("robo_estado", { p_status: "aguardando_qr", p_qr: qr }); }
    if (connection === "open") { pronto = true; tentativas = 0; log("conectado"); await contaEstado(); }
    if (connection === "close") {
      pronto = false; const cod = lastDisconnect?.error?.output?.statusCode; log("conexão fechada", cod ?? "");
      if (cod === DisconnectReason.loggedOut) { rmSync(PASTA, { recursive: true, force: true }); await insiste("robo_estado", { p_status: "aguardando_qr", p_erro: "O WhatsApp desconectou o chip. Leia o código de novo." }); }
      else if (cod === DisconnectReason.connectionReplaced) await insiste("robo_estado", { p_status: "desligado", p_erro: "O robô foi aberto em outro lugar." });
      else if (cod === DisconnectReason.forbidden) await insiste("robo_estado", { p_status: "desligado", p_erro: "O WhatsApp bloqueou este número." });
      // número bloqueado: tentar sem parar só piora
      const pausa = cod === DisconnectReason.restartRequired ? 0 : cod === DisconnectReason.forbidden ? 6 * 36e5 : Math.min(3e5, 3000 * 2 ** tentativas++);
      if (!saindo) setTimeout(() => liga().catch(falhou), pausa);
    }
  });
  s.ev.on("messages.upsert", ({ messages, type }) => { for (const m of messages) chegou(m, type).catch((e) => log("mensagem:", e.message)); });
  s.ev.on("groups.upsert", () => pronto && contaEstado()); s.ev.on("groups.update", () => pronto && contaEstado());
}
const falhou = (e) => { log("não ligou:", e.message); setTimeout(() => liga().catch(falhou), 30000); };

const NOMES = { imageMessage: "[imagem]", audioMessage: "[áudio]", videoMessage: "[vídeo]", documentMessage: "[documento]", stickerMessage: "[figurinha]", locationMessage: "[localização]", contactMessage: "[contato]" };
function le(m) {
  const c = normalizeMessageContent(m.message); if (!c) return null;
  const tipo = Object.keys(NOMES).find((k) => c[k]), corpo = c[tipo ?? "extendedTextMessage"] ?? {}, texto = c.conversation || c.extendedTextMessage?.text || corpo.caption || "";
  if (!tipo && !texto) return null; return { texto: [tipo && NOMES[tipo], texto].filter(Boolean).join(" "), ctx: corpo.contextInfo };
}
const juntas = new Map(); // quem escreve em pedaços recebe uma resposta só
async function chegou(m, tipo) {
  const k = m.key, jid = k.remoteJid; if (!jid || nossas.has(k.id) || /@(broadcast|newsletter)$/.test(jid)) return;
  if (tipo !== "notify" && !k.fromMe) return; if (Date.now() / 1000 - Number(m.messageTimestamp) > (k.fromMe ? 600 : 6 * 3600)) return;
  const l = le(m); if (!l) return; const grupo = jid.endsWith("@g.us"), eu = [sock.user?.id, sock.user?.lid].filter(Boolean);
  if (grupo) { // no grupo, só quando chamam o robô
    if (k.fromMe) return; const alvo = [...(l.ctx?.mentionedJid ?? []), ...(l.ctx?.quotedMessage ? [l.ctx.participant] : [])];
    if (!alvo.some((a) => a && eu.some((e) => areJidsSameUser(a, e)))) return;
    for (const e of eu) l.texto = l.texto.replaceAll("@" + e.split(/[:@]/)[0], "").trim(); l.texto ||= "Oi";
  }
  const quem = jid.endsWith("@lid") && k.remoteJidAlt ? jidNormalizedUser(k.remoteJidAlt) : grupo ? jid : jidNormalizedUser(jid);
  const x = { p_jid: quem, p_fone: quem.endsWith("@s.whatsapp.net") ? quem.split("@")[0] : null, p_nome: k.fromMe ? null : m.pushName ?? null, p_texto: l.texto, p_wa: k.id, p_de_mim: !!k.fromMe };
  // espera um instante: a cópia da mensagem do próprio robô pode chegar antes da confirmação
  if (k.fromMe) { await espera(3000); if (!nossas.has(k.id)) await entrega(x); return; }
  const id = quem + (k.participant ?? ""), a = juntas.get(id); if (a) { clearTimeout(a.t); x.p_texto = (a.x.p_texto + "\n" + x.p_texto).slice(0, 4000); }
  juntas.set(id, { x, t: setTimeout(() => { juntas.delete(id); entrega(x, m, grupo).catch((e) => log("resposta:", e.message)); }, Math.min(5000, PASSO)) });
}
async function entrega(x, original, grupo) {
  let r; for (let i = 0; ; i++) try { r = await chama("/functions/v1/whatsapp", { p_token: TOKEN, ...x }, 90000); break; } catch (e) { if (i >= 2) throw e; await espera(4000); }
  for (const texto of r?.mensagens ?? []) if (grupo) await emOrdem(async () => lembra(await sock.sendMessage(x.p_jid, { text: texto }, { quoted: original }))); else await envia(x.p_jid, texto);
}

async function manda(m) {
  let jid = m.para;
  try {
    if (!jid.includes("@")) { const [a] = (await sock.onWhatsApp(jid)) ?? []; if (!a?.exists) return insiste("robo_feito", { p_id: m.id, p_erro: "Este número não tem WhatsApp.", p_final: true }); jid = jidNormalizedUser(a.jid); }
    const r = await envia(jid, m.texto); await insiste("robo_feito", { p_id: m.id, p_wa: r.key.id, p_jid: jid });
  } catch (e) { log("envio:", e.message); await insiste("robo_feito", { p_id: m.id, p_erro: String(e.message) }); }
}
async function ronda() {
  let desde = Date.now();
  for (;;) {
    try {
      const r = await rpc("robo_puxar");
      if (r?.comando === "sair") { log("desconectar pedido no CRM"); if (pronto) await sock.logout().catch(() => {}); else { rmSync(PASTA, { recursive: true, force: true }); } }
      if (pronto) for (const m of r?.mensagens ?? []) await manda(m);
      if (pronto && Date.now() - desde > 36e5) { desde = Date.now(); await contaEstado(); }
    } catch (e) { log("CRM:", e.message); await espera(/token/i.test(e.message) ? 60000 : 10000); }
    await espera(PASSO);
  }
}
for (const s of ["SIGTERM", "SIGINT"]) process.on(s, () => { saindo = true; sock?.end?.(undefined); setTimeout(() => process.exit(0), 500); });
process.on("unhandledRejection", (e) => log("erro:", e?.message ?? e));
liga().catch(falhou); ronda();
