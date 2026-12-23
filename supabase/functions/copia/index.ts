// Cópia de segurança dos dados: um arquivo compactado, com uma linha por lote de cada tabela, guardado na área privada "copias".
import { createClient } from "npm:@supabase/supabase-js@2.120.1";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });
const chave = (nova: string, antiga: string) => { const j = Deno.env.get(nova); return j ? JSON.parse(j).default as string : Deno.env.get(antiga)!; };
const PUB = chave("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY"), SECRET = chave("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY"), LOTE = 2000;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Método não aceito." }, 405);
  const url = Deno.env.get("SUPABASE_URL")!, db = createClient(url, SECRET, { auth: { persistSession: false } }), segredo = req.headers.get("x-cron-secret");
  let pode = false;
  if (segredo) pode = (await db.rpc("check_cron", { p_secret: segredo })).data === true;
  else { const { data } = await createClient(url, PUB, { auth: { persistSession: false }, global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } }).rpc("copia_status"); pode = Array.isArray(data); }
  if (!pode) return json({ error: "Só professor sênior pode fazer a cópia." }, 403);
  try {
    const { data: tabelas, error } = await db.rpc("copia_tabelas"); if (error) throw error;
    const agora = new Date(), partes = new CompressionStream("gzip"), w = partes.writable.getWriter(), enc = new TextEncoder(), saida = new Response(partes.readable).arrayBuffer(); let linhas = 0;
    await w.write(enc.encode(JSON.stringify({ copia: 1, sistema: "tatame-crm", em: agora.toISOString() }) + "\n"));
    // a resposta do banco vai direto para o arquivo, sem ser montada na memória
    const le = async (tabela: string, pula: number) => { const r = await fetch(url + "/rest/v1/rpc/copia_le", { method: "POST", headers: { apikey: SECRET, ...(SECRET.startsWith("sb_") ? {} : { Authorization: `Bearer ${SECRET}` }), "Content-Type": "application/json" }, body: JSON.stringify({ p_tabela: tabela, p_pula: pula, p_max: LOTE }) }); const t = await r.text(); if (!r.ok) throw new Error(`${tabela}: ${t.slice(0, 200)}`); return t; };
    for (const tabela of tabelas as string[]) for (let pula = 0; ; pula += LOTE) {
      const t = await le(tabela, pula), n = Number(/^\s*\{"n":\s*(\d+)/.exec(t)?.[1] ?? NaN); if (Number.isNaN(n)) throw new Error(`${tabela}: resposta inesperada`);
      await w.write(enc.encode(t + "\n")); linhas += n; if (n < LOTE) break;
    }
    await w.write(enc.encode(JSON.stringify({ fim: true, linhas }) + "\n")); await w.close();
    const bytes = new Uint8Array(await saida), nome = `tatame-${new Date(agora.getTime() - 3 * 36e5).toISOString().slice(0, 16).replace("T", "-").replace(":", "h")}.json.gz`;
    const up = await db.storage.from("copias").upload(nome, bytes, { contentType: "application/gzip", upsert: true }); if (up.error) throw up.error;
    // relê o que ficou guardado: arquivo que não abre não conta como cópia
    const dl = await db.storage.from("copias").download(nome); if (dl.error) throw dl.error;
    const volta = await new Response(dl.data.stream().pipeThrough(new DecompressionStream("gzip"))).text(); if (JSON.parse(volta.slice(volta.lastIndexOf("\n", volta.length - 2) + 1)).linhas !== linhas) throw new Error("o arquivo guardado não confere");
    const { data: sobra, error: e2 } = await db.rpc("copia_registra", { p_arquivo: nome, p_bytes: bytes.length, p_linhas: linhas, p_manual: !segredo }); if (e2) throw e2;
    if (sobra?.length) { const d = await db.storage.from("copias").remove(sobra); if (!d.error) await db.rpc("copia_esquece", { p_arquivos: sobra }); }
    return json({ arquivo: nome, linhas, bytes: bytes.length });
  } catch (e) { console.error("cópia:", (e as Error).message); return json({ error: "Não foi possível fazer a cópia agora. Tente de novo em alguns minutos." }, 500); }
});
