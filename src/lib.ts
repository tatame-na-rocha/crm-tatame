import { createClient } from "@supabase/supabase-js";
import { useCallback, useEffect, useRef, useState } from "react";
import { SUPABASE_KEY, SUPABASE_URL } from "./config";

export const sb = createClient(SUPABASE_URL, SUPABASE_KEY);
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type Row = Record<string, any>;

export const brl = (v: unknown) => Number(v ?? 0).toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
export const today = () => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo" }).format(new Date());
export const toDate = (s: string) => new Date(s.length === 10 ? s + "T12:00:00" : s);
export const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
export const addDays = (s: string, n: number) => { const d = toDate(s); d.setDate(d.getDate() + n); return iso(d); };
export const fdate = (s?: string | null) => (s ? toDate(s).toLocaleDateString("pt-BR") : "–");
export const fday = (s: string) => toDate(s).toLocaleDateString("pt-BR", { day: "2-digit", month: "short" }).replace(".", "");
export const fdt = (s?: string | null) => (s ? new Date(s).toLocaleString("pt-BR", { dateStyle: "short", timeStyle: "short" }) : "–");
export const fmonth = (s: string) => { const t = toDate(s.length === 7 ? s + "-01" : s).toLocaleDateString("pt-BR", { month: "long", year: "numeric" }); return t[0].toUpperCase() + t.slice(1); };
export const hm = (t?: string | null) => (t ? t.slice(0, 5) : "");
export const age = (b?: string | null) => { if (!b) return null; const n = toDate(today()), d = toDate(b); let a = n.getFullYear() - d.getFullYear(); if (n.getMonth() < d.getMonth() || (n.getMonth() === d.getMonth() && n.getDate() < d.getDate())) a--; return a; };
export const span = (m: number) => { const y = Math.floor(m / 12), r = m % 12; return [y && `${y} ano${y > 1 ? "s" : ""}`, (r || !y) && `${r} ${r === 1 ? "mês" : "meses"}`].filter(Boolean).join(" e "); };
export const pl = (n: number, um: string, varios = um + "s") => `${n} ${n === 1 ? um : varios}`;
export const WD = ["Domingo", "Segunda", "Terça", "Quarta", "Quinta", "Sexta", "Sábado"];
export const norm = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
export const wa = (phone: string, text = "") => { let p = phone.replace(/\D/g, ""); if (p.length <= 11) p = "55" + p; return `https://wa.me/${p}${text ? "?text=" + encodeURIComponent(text) : ""}`; };
// quem ainda não informou e-mail entra com um usuário simples, como "marcos"
export const LOGIN_DOM = "equipe.tatamenarocha.online";
export const loginEmail = (v: string) => { v = v.trim(); return v.includes("@") ? v : `${v.normalize("NFD").replace(/[^\w.-]/g, "").toLowerCase()}@${LOGIN_DOM}`; };
export const loginName = (e: string) => (e.endsWith("@" + LOGIN_DOM) ? `usuário: ${e.split("@")[0]}` : e);
export const ROLES: Record<string, string> = { senior: "Professor sênior", professor: "Professor", funcionario: "Funcionário", financeiro: "Administrativo", aluno: "Aluno", responsavel: "Responsável" };
export const METHODS = ["Pix", "Dinheiro", "Cartão de débito", "Cartão de crédito", "Transferência", "Boleto"];

export const errMsg = (e: unknown): string => {
  const x = e as { code?: string; message?: string }; const m = x?.message ?? String(e);
  if (/row-level security|permission denied/i.test(m)) return "Sua conta não tem permissão para isso.";
  if (x?.code === "23505") return "Esse registro já existe.";
  if (x?.code === "23503") return "Não dá para apagar: há registros ligados a este item.";
  if (/check constraint|invalid input/i.test(m)) return "Confira os campos preenchidos.";
  if (/Failed to fetch|NetworkError|Load failed/i.test(m)) return "Sem conexão com o sistema. Verifique a internet.";
  if (/Invalid login/i.test(m)) return "E-mail ou senha incorretos."; if (/already registered/i.test(m)) return "Já existe uma conta com este e-mail.";
  if (/rate limit/i.test(m)) return "Muitas tentativas. Aguarde alguns minutos."; if (/password/i.test(m) && /at least|weak|short/i.test(m)) return "Escolha uma senha mais forte, com pelo menos 8 caracteres.";
  return m;
};
/** executa e devolve os dados, ou lança erro legível */
export async function run<T>(q: PromiseLike<{ data: T; error: unknown }>): Promise<T> { const { data, error } = await q; if (error) throw new Error(errMsg(error)); return data; }
/** lê todas as páginas (o servidor devolve no máximo 1000 linhas por vez) */
export async function all(q: (from: number, to: number) => PromiseLike<{ data: Row[] | null; error: unknown }>): Promise<Row[]> { const out: Row[] = []; for (;;) { const d = (await run(q(out.length, out.length + 999))) ?? []; out.push(...d); if (d.length < 1000) return out; } }
export async function call(name: string, body: Row): Promise<Row> {
  const { data, error } = await sb.functions.invoke(name, { body });
  if (!error) return data; const r = (error as { context?: Response }).context; const j = r && typeof r.json === "function" ? await r.json().catch(() => null) : null;
  throw new Error(j?.error ?? "O servidor não respondeu. Tente de novo.");
}

export function useQ<T>(fn: () => Promise<T>, deps: unknown[] = []) {
  const [s, set] = useState<{ data?: T; error?: string; loading: boolean }>({ loading: true }); const n = useRef(0);
  const reload = useCallback(async () => { const id = ++n.current; set((p) => ({ ...p, loading: true })); try { const data = await fn(); if (id === n.current) set({ data, loading: false }); } catch (e) { if (id === n.current) set((p) => ({ ...p, error: errMsg(e), loading: false })); } }, deps); // eslint-disable-line
  useEffect(() => { reload(); return () => { n.current++; }; }, [reload]);
  return { ...s, reload };
}

// fotos privadas: junta os pedidos e gera links temporários de uma vez
const urls = new Map<string, Promise<string | null>>(); let queue: { path: string; ok: (u: string | null) => void }[] = [];
export function photoUrl(path: string) {
  if (!urls.has(path)) urls.set(path, new Promise((ok) => { queue.push({ path, ok }); if (queue.length === 1) setTimeout(async () => { const q = queue; queue = []; const { data } = await sb.storage.from("fotos").createSignedUrls(q.map((x) => x.path), 7200); q.forEach((x) => x.ok(data?.find((d) => d.path === x.path)?.signedUrl ?? null)); }, 30); }));
  return urls.get(path)!;
}
export async function shrink(file: Blob, max = 640): Promise<Blob> { const b = await createImageBitmap(file); const r = Math.min(1, max / Math.max(b.width, b.height)); const c = document.createElement("canvas"); c.width = b.width * r; c.height = b.height * r; c.getContext("2d")!.drawImage(b, 0, 0, c.width, c.height); return new Promise((ok, no) => c.toBlob((x) => (x ? ok(x) : no(new Error("Imagem inválida."))), "image/jpeg", 0.85)); }
export async function uploadPhoto(studentId: string, file: Blob, max?: number) { const path = `${studentId}/${Date.now()}.jpg`; await run(sb.storage.from("fotos").upload(path, await shrink(file, max), { contentType: "image/jpeg" })); return path; }

export function csv(name: string, rows: (string | number)[][]) {
  // aspas simples na frente de fórmulas evita execução ao abrir na planilha
  const cell = (v: string | number) => { let s = typeof v === "number" ? v.toFixed(2).replace(".", ",") : v ?? ""; if (typeof v !== "number" && /^[=+\-@]/.test(s)) s = "'" + s; return `"${s.replace(/"/g, '""')}"`; };
  const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob(["\ufeff" + rows.map((r) => r.map(cell).join(";")).join("\r\n")], { type: "text/csv" })); a.download = name; a.click(); URL.revokeObjectURL(a.href);
}

// Pix copia e cola (padrão BR Code do Banco Central)
export function pixCode(p: { chave: string; nome: string; cidade: string; valor: number; id: string }) {
  const f = (i: string, v: string) => i + String(v.length).padStart(2, "0") + v; const cl = (s: string, n: number) => s.normalize("NFD").replace(/[^\x20-\x7e]/g, "").slice(0, n).trim();
  const s = f("00", "01") + f("26", f("00", "br.gov.bcb.pix") + f("01", p.chave.trim())) + f("52", "0000") + f("53", "986") + (p.valor > 0 ? f("54", p.valor.toFixed(2)) : "") + f("58", "BR") + f("59", cl(p.nome, 25) || "ACADEMIA") + f("60", cl(p.cidade, 15) || "ANAPOLIS") + f("62", f("05", p.id.replace(/[^a-zA-Z0-9]/g, "").slice(0, 25) || "***")) + "6304";
  let c = 0xffff; for (const ch of s) { c ^= ch.charCodeAt(0) << 8; for (let i = 0; i < 8; i++) c = c & 0x8000 ? ((c << 1) ^ 0x1021) & 0xffff : (c << 1) & 0xffff; }
  return s + c.toString(16).toUpperCase().padStart(4, "0");
}

/** envia o comprovante e devolve o resultado da análise automática */
export async function sendProof(c: Row, file: File): Promise<Row> {
  if (!["image/jpeg", "image/png", "image/webp", "application/pdf"].includes(file.type)) throw new Error("Envie uma foto (JPG ou PNG) ou o PDF do banco.");
  if (file.size > 8e6) throw new Error("O arquivo precisa ter até 8 MB.");
  const path = `${c.student_id}/${c.id}-${Date.now()}.${file.type === "application/pdf" ? "pdf" : file.type.split("/")[1]}`;
  await run(sb.storage.from("comprovantes").upload(path, file, { contentType: file.type }));
  return call("comprovante", { cobranca: c.id, arquivo: path });
}

const dv = (n: string, pesos: number[]) => { const r = [...n].reduce((a, c, i) => a + (c.charCodeAt(0) - 48) * pesos[i], 0) % 11; return r < 2 ? 0 : 11 - r; };
export const cpfValido = (v: string) => { const c = v.replace(/\D/g, ""); return c.length === 11 && !/^(\d)\1+$/.test(c) && dv(c.slice(0, 9), [10, 9, 8, 7, 6, 5, 4, 3, 2]) === +c[9] && dv(c.slice(0, 10), [11, 10, 9, 8, 7, 6, 5, 4, 3, 2]) === +c[10]; };
const cnpjValido = (c: string) => { const p = [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]; return /^[A-Z0-9]{12}\d{2}$/.test(c) && !/^(.)\1+$/.test(c) && dv(c.slice(0, 12), p) === +c[12] && dv(c.slice(0, 13), [6, ...p]) === +c[13]; };
export const PIX_TIPOS: [string, string][] = [["", "Escolha"], ["celular", "Celular"], ["cpf", "CPF"], ["cnpj", "CNPJ"], ["email", "E-mail"], ["aleatoria", "Chave aleatória"]];
/** deixa a chave no formato que o QR Code exige, ou explica o erro */
export function pixKey(tipo: string, v: string): string {
  const t = v.trim(), d = t.replace(/\D/g, "");
  if (tipo === "celular") { const n = d.length > 11 && d.startsWith("55") ? d.slice(2) : d; if (!/^[1-9]\d9\d{8}$/.test(n)) throw new Error("Confira o celular da chave Pix: DDD e 9 dígitos."); return "+55" + n; }
  if (tipo === "cpf") { if (!cpfValido(t)) throw new Error("Este CPF não é válido."); return d; }
  if (tipo === "cnpj") { const c = t.toUpperCase().replace(/[^A-Z0-9]/g, ""); if (!cnpjValido(c)) throw new Error("Este CNPJ não é válido."); return c; }
  if (tipo === "email") { if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(t)) throw new Error("Este e-mail não é válido."); return t.toLowerCase(); }
  if (tipo === "aleatoria") { if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(t)) throw new Error("A chave aleatória tem 36 caracteres, com traços. Copie de novo no app do banco."); return t.toLowerCase(); }
  throw new Error("Escolha o tipo da chave Pix.");
}
