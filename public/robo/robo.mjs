// Robô do WhatsApp num aparelho próprio (servidor ou celular Android). O normal é ele rodar na nuvem do CRM; este fica como reserva.
import { mkdirSync, rmSync } from "node:fs";
import * as B from "baileys";
import pino from "pino";
import { criaRobo } from "./nucleo.mjs";

process.umask(0o077);
const TOKEN = (process.env.ROBO_TOKEN ?? "").trim(), PASTA = process.env.ROBO_SESSAO || "./sessao";
const URL_CRM = process.env.CRM_URL || "https://dihxegmlmmrztqclrrpr.supabase.co", CHAVE = process.env.CRM_KEY || "sb_publishable_oM6s6GtKrq_28gJJ7Ww4gA_DNQXOGfb"; // chave pública, a mesma do site
if (!TOKEN) { console.error("Falta o ROBO_TOKEN. Gere em WhatsApp, Conexão, no CRM."); process.exit(1); }

const log = (...a) => console.log(new Date().toISOString(), ...a);
async function chama(caminho, corpo, prazo = 20000) {
  const r = await fetch(URL_CRM + caminho, { method: "POST", headers: { apikey: CHAVE, "Content-Type": "application/json" }, body: JSON.stringify({ p_token: TOKEN, ...corpo }), signal: AbortSignal.timeout(prazo) });
  const j = await r.json().catch(() => null); if (!r.ok) throw new Error(j?.message ?? j?.error ?? `HTTP ${r.status}`); return j;
}
const robo = criaRobo({ B, log, logger: pino({ level: "silent" }), passo: Number(process.env.ROBO_PASSO_MS) || 6000,
  rpc: (nome, dados) => chama(`/rest/v1/rpc/${nome}`, dados), ia: (x) => chama("/functions/v1/whatsapp", x, 90000),
  abre: () => { mkdirSync(PASTA, { recursive: true, mode: 0o700 }); return B.useMultiFileAuthState(PASTA); }, apaga: () => rmSync(PASTA, { recursive: true, force: true }),
  versao: async () => (await B.fetchLatestWaWebVersion({})).version });
for (const s of ["SIGTERM", "SIGINT"]) process.on(s, () => { robo.para(); setTimeout(() => process.exit(0), 500); });
process.on("unhandledRejection", (e) => log("erro:", e?.message ?? e));
robo.inicia();
