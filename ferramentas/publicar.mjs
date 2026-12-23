// Publica a pasta dist na Cloudflare Pages só com o token da API (sem o envio de arquivos do wrangler).
// Os arquivos vão dentro do próprio programa que responde pelo site; os modelos do reconhecimento facial,
// grandes demais para isso, vêm do mesmo pacote público usado na compilação, com a versão fixada. Eles são comparados com a pasta dist antes do envio.
import { readFileSync, readdirSync, statSync } from "node:fs";
import { createHash } from "node:crypto";
import { join, relative } from "node:path";
import { gzipSync } from "node:zlib";
const CONTA = "bae553236e8d0451bba4dad3706536c5", PROJETO = "tatame-crm", D = "dist";
const VER = JSON.parse(readFileSync("node_modules/@vladmandic/face-api/package.json")).version;
const TIPOS = { html: "text/html; charset=utf-8", js: "text/javascript; charset=utf-8", css: "text/css; charset=utf-8", mjs: "text/javascript; charset=utf-8", sh: "text/plain; charset=utf-8", json: "application/json", webmanifest: "application/manifest+json", png: "image/png", svg: "image/svg+xml", webp: "image/webp", woff2: "font/woff2", bin: "application/octet-stream" };
const lista = (d) => readdirSync(d).flatMap((n) => { const p = join(d, n); return statSync(p).isDirectory() ? lista(p) : [p]; });
const mods = [], rotas = {}, modelos = {}; let gz = 0;
for (const p of lista(D)) {
  const u = "/" + relative(D, p).replaceAll("\\", "/"), b = readFileSync(p), h = createHash("sha256").update(b).digest("hex");
  if (u.startsWith("/models/")) { if (!readFileSync(join("node_modules/@vladmandic/face-api/model", u.slice(8))).equals(b)) throw new Error("Modelo diferente do pacote: " + u); modelos[u] = 1; continue; }
  mods.push({ n: `a${mods.length}.bin`, u, b, tipo: TIPOS[u.split(".").pop()] ?? "application/octet-stream", h: h.slice(0, 20) }); gz += gzipSync(b).length;
}
const main = mods.map((m, i) => `import a${i} from "./${m.n}";`).join("\n") + `
const A = {${mods.map((m, i) => `${JSON.stringify(m.u)}:{c:a${i},t:${JSON.stringify(m.tipo)},h:"${m.h}"}`).join(",")}};
const M = ${JSON.stringify(modelos)}, BASE = "https://cdn.jsdelivr.net/npm/@vladmandic/face-api@${VER}/model/";
const SEG = { "X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY", "Referrer-Policy": "strict-origin-when-cross-origin", "Permissions-Policy": "camera=(self), microphone=(), geolocation=()", "Strict-Transport-Security": "max-age=31536000" };
export default { async fetch(req) {
  if (req.method !== "GET" && req.method !== "HEAD") return new Response("", { status: 405 });
  let p = new URL(req.url).pathname; if (p === "/") p = "/index.html";
  if (M[p]) {
    const r = await fetch(BASE + p.slice(8), { cf: { cacheEverything: true, cacheTtl: 31536000 } });
    if (!r.ok) return new Response("modelo indisponivel", { status: 502, headers: SEG });
    return new Response(r.body, { headers: { ...SEG, "Content-Type": p.endsWith(".json") ? "application/json" : "application/octet-stream", "Cache-Control": "public, max-age=2592000" } });
  }
  const a = A[p]; if (!a) return new Response("Pagina nao encontrada", { status: 404, headers: SEG });
  const e = '"' + a.h + '"', h = { ...SEG, "Content-Type": a.t, ETag: e, "Cache-Control": p.startsWith("/assets/") || p.startsWith("/fonts/") ? "public, max-age=31536000, immutable" : "no-cache" };
  if ((req.headers.get("If-None-Match") ?? "").includes(a.h)) return new Response(null, { status: 304, headers: h });
  return new Response(req.method === "HEAD" ? null : a.c, { headers: h });
} };`;
console.log(`${mods.length} arquivos, ${(gz / 1048576).toFixed(2)} MB compactados, ${Object.keys(modelos).length} modelos`);
if (process.argv.includes("--ver")) { console.log(main.slice(0, 600)); process.exit(); }
const w = new FormData();
w.set("metadata", JSON.stringify({ main_module: "index.js", compatibility_date: "2026-11-01" }));
w.set("index.js", new File([main], "index.js", { type: "application/javascript+module" }));
for (const m of mods) w.set(m.n, new File([m.b], m.n, { type: "application/octet-stream" }));
const r = new Response(w), pacote = new File([await r.arrayBuffer()], "_worker.bundle", { type: r.headers.get("content-type") });
const f = new FormData(); f.set("manifest", "{}"); f.set("branch", "main"); f.set("_worker.bundle", pacote);
const x = await fetch(`https://api.cloudflare.com/client/v4/accounts/${CONTA}/pages/projects/${PROJETO}/deployments`, { method: "POST", headers: { Authorization: `Bearer ${process.env.CLOUDFLARE_API_TOKEN ?? "proxy-injected"}` }, body: f });
const j = await x.json(); console.log(x.status, JSON.stringify(j.errors ?? []), j.result?.url ?? "", JSON.stringify(j.result?.latest_stage ?? "")); process.exit(j.success ? 0 : 1);
