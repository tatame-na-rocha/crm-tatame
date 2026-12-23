// Robô do WhatsApp na nuvem: o banco acorda esta função, ela liga o chip por cerca de 2 minutos e passa a vez para a próxima.
// A sessão do WhatsApp fica no banco, numa área que só o servidor lê. O teto de uso por dia é decidido no banco (robo_abre).
import * as B from "npm:baileys@7.3.0";
import pino from "npm:pino@9.14.0";
import { createClient } from "npm:@supabase/supabase-js@2.120.1";
import { criaRobo } from "./nucleo.mjs";

const nasceu = Date.now(), VIDA_MAX = 148_000, FIM = 32_000; // o plano gratuito encerra a função aos 150 s
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const j = Deno.env.get("SUPABASE_SECRET_KEYS"), SECRET = j ? JSON.parse(j).default as string : Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, URL_ = Deno.env.get("SUPABASE_URL")!;
const espera = (ms: number) => new Promise((r) => setTimeout(r, ms)), log = (...a: unknown[]) => console.log(...a);
let ocupado = false;

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Método não aceito." }, 405);
  // uma função já velha seria encerrada no meio do trabalho: deixa para a próxima
  if (ocupado || Date.now() - nasceu > VIDA_MAX - FIM - 20_000) return json({ ligado: false, motivo: "ocupado" });
  const db = createClient(URL_, SECRET, { auth: { persistSession: false } });
  const { data: c, error } = await db.rpc("robo_abre", { p_secret: req.headers.get("x-cron-secret") ?? "" });
  if (error) return json({ error: "Acesso negado." }, 403); if (!c) return json({ ligado: false });
  ocupado = true; const p = roda(db, c).catch((e) => console.error("robô:", (e as Error).message)).finally(() => { ocupado = false; });
  (globalThis as any).EdgeRuntime?.waitUntil(p); return json({ ligado: true }, 202);
});

async function roda(db: any, c: { token: string; vida: number; grupos: boolean; fone: string | null }) {
  const rpc = async (nome: string, dados: Record<string, unknown> = {}) => { const { data, error } = await db.rpc(nome, { p_token: c.token, ...dados }); if (error) throw new Error(error.message); return data; };
  // sessão no banco: junta as leituras do mesmo instante numa só e grava sempre na ordem
  const cache = new Map<string, string | null>(); let pedidos: string[] = [], leitura: Promise<void> | null = null, escrita: Promise<unknown> = Promise.resolve();
  const le = async (ks: string[]) => {
    const faltam = ks.filter((k) => !cache.has(k)); if (!faltam.length) return; pedidos.push(...faltam);
    await (leitura ??= espera(3).then(async () => { const q = [...new Set(pedidos)]; pedidos = []; leitura = null; const r = await rpc("robo_sessao_le", { p_chaves: q }) ?? {}; for (const k of q) if (!cache.has(k)) cache.set(k, r[k] ?? null); }));
  };
  const grava = (d: Record<string, string | null>) => { for (const k in d) cache.set(k, d[k]); const p = escrita.then(async () => { for (let i = 0; ; i++) try { return await rpc("robo_sessao_grava", { p_dados: d }); } catch (e) { if (i >= 2) throw e; await espera(500 * 2 ** i); } }); escrita = p.catch((e) => { console.error("sessão:", e.message); }); return p; };
  const { BufferJSON, initAuthCreds, proto } = B as any, sai = (v: unknown) => JSON.stringify(v, BufferJSON.replacer), entra = (v: string | null | undefined) => v == null ? null : JSON.parse(v, BufferJSON.reviver);
  let creds: any;
  const abre = async () => {
    if (!creds) { await le(["creds"]); creds = entra(cache.get("creds")) ?? initAuthCreds(); }
    return { saveCreds: () => grava({ creds: sai(creds) }).catch(() => {}), state: { creds, keys: {
      get: async (tipo: string, ids: string[]) => { await le(ids.map((i) => `${tipo}-${i}`)); return Object.fromEntries(ids.map((i) => { const v = entra(cache.get(`${tipo}-${i}`)); return [i, v && tipo === "app-state-sync-key" ? proto.Message.AppStateSyncKeyData.fromObject(v) : v]; })); },
      set: async (d: Record<string, Record<string, unknown>>) => { const o: Record<string, string | null> = {}; for (const t in d) for (const i in d[t]) o[`${t}-${i}`] = d[t][i] ? sai(d[t][i]) : null; await grava(o); } } } };
  };
  const apaga = async () => { creds = null; cache.clear(); await escrita; await rpc("robo_sessao_apaga"); };
  // a versão do WhatsApp Web muda de vez em quando: confere uma vez por dia
  const versao = async () => { await le(["versao"]); const v = entra(cache.get("versao")); if (v && Date.now() - v.em < 864e5) return v.v; const n = await (B as any).fetchLatestWaWebVersion({}); if (!n.isLatest) return v?.v ?? null; await grava({ versao: sai({ v: n.version, em: Date.now() }) }); return n.version; };
  const ia = async (x: Record<string, unknown>) => { const r = await fetch(URL_ + "/functions/v1/whatsapp", { method: "POST", headers: { apikey: SECRET, "Content-Type": "application/json" }, body: JSON.stringify({ p_token: c.token, ...x }), signal: AbortSignal.timeout(60_000) }); if (!r.ok) throw new Error(`HTTP ${r.status}`); return r.json(); };

  const robo = criaRobo({ B, logger: pino({ level: "silent" }), rpc, ia, abre, apaga, versao, log, nuvem: true, comGrupos: c.grupos, fone: c.fone, passo: Number(Deno.env.get("ROBO_PASSO_MS")) || 9000,
    guardaMsg: (id: string, m: unknown) => grava({ [`enviada-${id}`]: sai(m) }), buscaMsg: async (id: string) => { await le([`enviada-${id}`]); return entra(cache.get(`enviada-${id}`)) ?? undefined; } });
  robo.inicia();
  const resta = () => VIDA_MAX - (Date.now() - nasceu);
  await Promise.race([robo.fim, espera(Math.min(c.vida * 1000, resta() - FIM))]);
  await robo.para(Math.max(0, resta() - 6000)); await Promise.race([escrita, espera(4000)]);
  await rpc("robo_fecha").catch((e) => log("passagem:", e.message));
}
