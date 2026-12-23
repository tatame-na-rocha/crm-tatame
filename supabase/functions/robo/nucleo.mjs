// Miolo do robô do WhatsApp: conecta o chip, entrega as mensagens do CRM e devolve o que chega.
// Usado na nuvem (supabase/functions/robo) e num aparelho próprio (public/robo/robo.mjs). Quem decide o que mandar e responder é o CRM.
const espera = (ms) => new Promise((r) => setTimeout(r, ms));
const NOMES = { imageMessage: "[imagem]", audioMessage: "[áudio]", videoMessage: "[vídeo]", documentMessage: "[documento]", stickerMessage: "[figurinha]", locationMessage: "[localização]", contactMessage: "[contato]" };

/** B: biblioteca do WhatsApp. rpc e ia: chamadas ao CRM. abre/apaga: sessão guardada. nuvem: roda por alguns instantes e passa a vez, em vez de reconectar sozinho. */
export function criaRobo({ B, logger, rpc, ia, abre, apaga, versao, guardaMsg, buscaMsg, log, passo = 6000, nuvem = false, comGrupos = true, fone = null }) {
  const { Browsers, DisconnectReason, areJidsSameUser, jidNormalizedUser, normalizeMessageContent } = B, makeWASocket = B.makeWASocket ?? B.default;
  /** repete quando a internet falha: a confirmação de envio não pode se perder */
  async function insiste(nome, dados) { for (let i = 0; ; i++) try { return await rpc(nome, dados); } catch (e) { if (i >= (nuvem ? 2 : 5)) { log("CRM não recebeu", nome, e.message); return null; } await espera(2000 * 2 ** i); } }

  let sock, pronto = false, tentativas = 0, saindo = false, ativos = 0, codigo = "", acaba; const fim = new Promise((r) => (acaba = r));
  const nossas = new Map(); // mensagens que o robô mandou: não são da equipe, e o WhatsApp pode pedir de novo
  const lembra = async (m) => { nossas.set(m.key.id, m.message); if (nossas.size > 500) nossas.delete(nossas.keys().next().value); await guardaMsg?.(m.key.id, m.message)?.catch?.(() => {}); };
  let fila = Promise.resolve(); const emOrdem = (f) => (fila = fila.then(f, f));
  const envia = (jid, text, extra) => emOrdem(async () => { if (!pronto) throw new Error("WhatsApp desconectado."); const m = await sock.sendMessage(jid, { text }, extra); await lembra(m); return m; });

  async function grupos() {
    const eu = [sock.user?.id, sock.user?.lid].filter(Boolean), todos = Object.values(await sock.groupFetchAllParticipating());
    return todos.filter((g) => !g.isCommunity).map((g) => { const s = g.participants.find((p) => [p.id, p.lid, p.phoneNumber].some((x) => x && eu.some((e) => areJidsSameUser(x, e)))); return { jid: g.id, nome: g.subject, pessoas: g.participants.length, pode: !g.announce || !!s?.admin }; });
  }
  async function contaEstado(lista = true) {
    const g = lista ? await grupos().catch((e) => { log("grupos:", e.message); return null; }) : null;
    await insiste("robo_estado", { p_status: "conectado", p_numero: jidNormalizedUser(sock.user.id).split("@")[0], p_nome: sock.user.name ?? null, p_grupos: g });
  }

  async function liga() {
    const { state, saveCreds } = await abre(), version = await versao?.().catch(() => null);
    const s = (sock = makeWASocket({ auth: state, ...(version && { version }), logger, browser: Browsers.ubuntu("Chrome"), markOnlineOnConnect: false, syncFullHistory: false, ...(nuvem && { shouldSyncHistoryMessage: () => false }),
      shouldIgnoreJid: (j) => /@(broadcast|newsletter)$/.test(j ?? ""), getMessage: async (k) => nossas.get(k.id) ?? (await buscaMsg?.(k.id)) ?? undefined }));
    s.ev.on("creds.update", saveCreds);
    s.ev.on("connection.update", async ({ connection, lastDisconnect, qr }) => {
      if (s !== sock) return;
      if (qr) try { // com o número informado, o código é de 8 letras e se digita no próprio celular do chip
        if (fone && !codigo) codigo = await s.requestPairingCode(fone); log("código novo para ler no CRM"); await insiste("robo_estado", { p_status: "aguardando_qr", p_qr: fone ? codigo : qr });
      } catch (e) { log("código:", e.message); await insiste("robo_estado", { p_status: "aguardando_qr", p_erro: "O WhatsApp não aceitou este número. Confira e tente de novo." }); }
      if (connection === "open") { pronto = true; tentativas = 0; log("conectado"); await contaEstado(comGrupos); }
      if (connection === "close") {
        pronto = false; const cod = lastDisconnect?.error?.output?.statusCode; log("conexão fechada", cod ?? ""); if (saindo) return;
        if (cod === DisconnectReason.loggedOut) { await apaga(); await insiste("robo_estado", { p_status: "aguardando_qr", p_erro: "O WhatsApp desconectou o chip. Leia o código de novo." }); }
        else if (cod === DisconnectReason.connectionReplaced) await insiste("robo_estado", { p_status: "desligado", p_erro: "O robô foi aberto em outro lugar." });
        else if (cod === DisconnectReason.forbidden) await insiste("robo_estado", { p_status: "desligado", p_erro: "O WhatsApp bloqueou este número." });
        if (nuvem && cod !== DisconnectReason.restartRequired) return acaba();
        // número bloqueado: tentar sem parar só piora
        const pausa = cod === DisconnectReason.restartRequired ? 0 : cod === DisconnectReason.forbidden ? 6 * 36e5 : Math.min(3e5, 3000 * 2 ** tentativas++);
        setTimeout(() => !saindo && liga().catch(falhou), pausa);
      }
    });
    s.ev.on("messages.upsert", ({ messages }) => { for (const m of messages) conta(chegou(m)).catch((e) => log("mensagem:", e.message)); });
    s.ev.on("groups.upsert", () => pronto && contaEstado()); s.ev.on("groups.update", () => pronto && !nuvem && contaEstado());
  }
  const falhou = (e) => { log("não ligou:", e.message); if (nuvem) acaba(); else setTimeout(() => liga().catch(falhou), 30000); };
  const conta = async (p) => { ativos++; try { return await p; } finally { ativos--; } };

  function le(m) {
    const c = normalizeMessageContent(m.message); if (!c) return null;
    const tipo = Object.keys(NOMES).find((k) => c[k]), corpo = c[tipo ?? "extendedTextMessage"] ?? {}, texto = c.conversation || c.extendedTextMessage?.text || corpo.caption || "";
    if (!tipo && !texto) return null; return { texto: [tipo && NOMES[tipo], texto].filter(Boolean).join(" "), ctx: corpo.contextInfo };
  }
  const juntas = new Map(); // quem escreve em pedaços recebe uma resposta só
  async function chegou(m) {
    const k = m.key, jid = k.remoteJid; if (!jid || nossas.has(k.id) || /@(broadcast|newsletter)$/.test(jid)) return;
    // o que chegou com o robô fora do ar também é atendido, desde que recente
    if (Date.now() / 1000 - Number(m.messageTimestamp) > (k.fromMe ? 600 : 6 * 3600)) return;
    const l = le(m); if (!l) return; const grupo = jid.endsWith("@g.us"), eu = [sock.user?.id, sock.user?.lid].filter(Boolean);
    if (grupo) { // no grupo, só quando chamam o robô
      if (k.fromMe) return; const alvo = [...(l.ctx?.mentionedJid ?? []), ...(l.ctx?.quotedMessage ? [l.ctx.participant] : [])];
      if (!alvo.some((a) => a && eu.some((e) => areJidsSameUser(a, e)))) return;
      for (const e of eu) l.texto = l.texto.replaceAll("@" + e.split(/[:@]/)[0], "").trim(); l.texto ||= "Oi";
    }
    const quem = jid.endsWith("@lid") && k.remoteJidAlt ? jidNormalizedUser(k.remoteJidAlt) : grupo ? jid : jidNormalizedUser(jid);
    const x = { p_jid: quem, p_fone: quem.endsWith("@s.whatsapp.net") ? quem.split("@")[0] : null, p_nome: k.fromMe ? null : m.pushName ?? null, p_texto: l.texto, p_wa: k.id, p_de_mim: !!k.fromMe };
    // espera um instante: a cópia da mensagem do próprio robô pode chegar antes da confirmação
    if (k.fromMe) { await espera(3000); if (!nossas.has(k.id) && !(await buscaMsg?.(k.id))) await entrega(x); return; }
    const id = quem + (k.participant ?? ""), a = juntas.get(id); if (a) { clearTimeout(a.t); x.p_texto = (a.x.p_texto + "\n" + x.p_texto).slice(0, 4000); }
    juntas.set(id, { x, t: setTimeout(() => { juntas.delete(id); conta(entrega(x, m, grupo)).catch((e) => log("resposta:", e.message)); }, Math.min(5000, passo)) });
  }
  async function entrega(x, original, grupo) {
    let r; for (let i = 0; ; i++) try { r = await ia(x); break; } catch (e) { if (i >= 2) throw e; await espera(4000); }
    for (const texto of r?.mensagens ?? []) await envia(x.p_jid, texto, grupo ? { quoted: original } : undefined);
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
    while (!saindo) {
      try {
        const r = await rpc("robo_puxar");
        if (r?.comando === "sair") { log("desconectar pedido no CRM"); if (pronto) await sock.logout().catch(() => {}); else await apaga(); }
        if (pronto) for (const m of r?.mensagens ?? []) await conta(manda(m));
        if (pronto && Date.now() - desde > 36e5) { desde = Date.now(); await contaEstado(); }
      } catch (e) { log("CRM:", e.message); if (/token/i.test(e.message)) { if (nuvem) return acaba(); await espera(60000); } else await espera(nuvem ? 3000 : 10000); }
      await espera(passo);
    }
  }
  return {
    fim, inicia() { liga().catch(falhou); ronda(); },
    /** para de buscar, termina as respostas em andamento (até o prazo) e desliga */
    async para(prazo = 0) { saindo = true; for (const ate = Date.now() + prazo; Date.now() < ate && pronto && (ativos || juntas.size); ) await espera(200); sock?.end?.(undefined); },
  };
}
