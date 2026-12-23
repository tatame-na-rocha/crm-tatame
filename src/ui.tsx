import { createContext, useCallback, useContext, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { X, Inbox } from "lucide-react";
import { errMsg, photoUrl, today, type Row } from "./lib";
import { maskTel, telErr } from "./tel";

const ToastCtx = createContext<(m: string, bad?: boolean) => void>(() => {});
export const useToast = () => useContext(ToastCtx);
export function ToastBox({ children }: { children: ReactNode }) {
  const [t, set] = useState<{ m: string; bad?: boolean; k: number }>(); const push = useCallback((m: string, bad?: boolean) => set({ m, bad, k: Date.now() }), []);
  useEffect(() => { if (!t) return; const i = setTimeout(() => set(undefined), t.bad ? 6000 : 3200); return () => clearTimeout(i); }, [t]);
  return <ToastCtx.Provider value={push}>{children}{t && <div className={"toast" + (t.bad ? " bad" : "")} role="status">{t.m}</div>}</ToastCtx.Provider>;
}
/** ação com carregando + aviso de erro */
export function useAct() {
  const toast = useToast(); const [busy, setBusy] = useState(false);
  const act = useCallback(async (fn: () => Promise<unknown>, ok?: string) => { setBusy(true); try { await fn(); if (ok) toast(ok); return true; } catch (e) { toast(errMsg(e), true); return false; } finally { setBusy(false); } }, [toast]);
  return { busy, act };
}

export function Modal({ title, onClose, children, wide }: { title: string; onClose: () => void; children: ReactNode; wide?: boolean }) {
  const r = useRef<HTMLDialogElement>(null); useEffect(() => { const d = r.current!; if (!d.open) d.showModal(); }, []);
  return <dialog ref={r} className={wide ? "wide" : ""} onCancel={(e) => { e.preventDefault(); onClose(); }} aria-label={title}><div className="dh"><h2>{title}</h2><button className="btn sm ico ghost" onClick={onClose} aria-label="Fechar"><X size={20} /></button></div><div className="db">{children}</div></dialog>;
}
export function Confirm({ title, text, action, onYes, onClose }: { title: string; text: string; action: string; onYes: () => Promise<unknown>; onClose: () => void }) {
  const { busy, act } = useAct();
  return <Modal title={title} onClose={onClose}><p>{text}</p><div className="row end"><button className="btn" onClick={onClose}>Voltar</button><button className="btn bad" disabled={busy} onClick={async () => { if (await act(onYes)) onClose(); }}>{action}</button></div></Modal>;
}

export const Field = ({ label, hint, children, w }: { label: string; hint?: string; children: ReactNode; w?: boolean }) => <label className={"f" + (w ? " w" : "")}>{label}{children}{hint && <small>{hint}</small>}</label>;
/** campo ligado a um objeto de formulário */
export function In({ o, set, k, label, type = "text", hint, w, ...p }: { o: Row; set: (r: Row) => void; k: string; label: string; type?: string; hint?: string; w?: boolean } & Omit<React.InputHTMLAttributes<HTMLInputElement>, "onChange" | "value">) {
  return <Field label={label} hint={hint} w={w}><input type={type} value={o[k] ?? ""} onChange={(e) => set({ ...o, [k]: e.target.value })} {...p} /></Field>;
}
/** telefone com máscara e conferência do DDD. "fixo" aceita também telefone fixo. */
export function Tel({ o, set, k, label, hint, w, fixo, ...p }: { o: Row; set: (r: Row) => void; k: string; label: string; hint?: string; w?: boolean; fixo?: boolean } & Omit<React.InputHTMLAttributes<HTMLInputElement>, "onChange" | "value">) {
  const el = useRef<HTMLInputElement>(null), pos = useRef<number | null>(null); const [saiu, setSaiu] = useState(false); const v = maskTel(o[k]), err = telErr(v, fixo);
  useEffect(() => { el.current?.setCustomValidity(err); }, [err]);
  useLayoutEffect(() => { if (pos.current === null || !el.current) return; let i = 0, n = pos.current; pos.current = null; while (n > 0 && i < v.length) if (/\d/.test(v[i++])) n--; el.current.setSelectionRange(i, i); });
  const muda = (e: React.ChangeEvent<HTMLInputElement>) => { let r = e.target.value; const c = e.target.selectionStart ?? r.length; let n = r.slice(0, c).replace(/\D/g, "").length; const d = r.replace(/\D/g, "");
    if (r.length < v.length && d && d === v.replace(/\D/g, "") && n > 0) { r = d.slice(0, n - 1) + d.slice(n); n--; } // apagou só o parêntese ou o traço: apaga o número ao lado
    if (c < e.target.value.length) pos.current = n; set({ ...o, [k]: maskTel(r, v) }); };
  return <Field label={label} hint={saiu && err ? undefined : hint} w={w}><input ref={el} type="tel" inputMode="tel" placeholder="(62) 99999-9999" value={v} onChange={muda} onBlur={() => setSaiu(true)} aria-invalid={saiu && !!err} {...p} />{saiu && err && <small className="err">{err}</small>}</Field>;
}
export function Sel({ o, set, k, label, opts, w, hint, ...p }: { o: Row; set: (r: Row) => void; k: string; label: string; opts: [string, string][]; w?: boolean; hint?: string } & Omit<React.SelectHTMLAttributes<HTMLSelectElement>, "onChange" | "value">) {
  return <Field label={label} w={w} hint={hint}><select value={o[k] ?? ""} onChange={(e) => set({ ...o, [k]: e.target.value })} {...p}>{opts.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select></Field>;
}
export const Channels = ({ value, onChange, grupo }: { value: string[]; onChange: (v: string[]) => void; grupo?: boolean }) => <div className="row" role="group" aria-label="Canais de envio">{[["app", "Conta do aluno"], ["email", "E-mail"], ["whatsapp", "WhatsApp"], ...(grupo ? [["grupo", "Grupo do WhatsApp"]] : [])].map(([k, l]) => <label className="ck" key={k}><input type="checkbox" checked={value.includes(k)} onChange={(e) => onChange(e.target.checked ? [...value, k] : value.filter((x) => x !== k))} />{l}</label>)}</div>;
export const Seg = ({ value, onChange, opts }: { value: string; onChange: (v: string) => void; opts: [string, string][] }) => <div className="seg">{opts.map(([v, l]) => <button key={v} type="button" className={v === value ? "on" : ""} aria-pressed={v === value} onClick={() => onChange(v)}>{l}</button>)}</div>;
export const Tabs = ({ value, onChange, opts }: { value: string; onChange: (v: string) => void; opts: [string, string][] }) => <div className="tabs" role="tablist">{opts.map(([v, l]) => <button key={v} role="tab" aria-selected={v === value} className={v === value ? "on" : ""} onClick={() => onChange(v)}>{l}</button>)}</div>;
export const Head = ({ title, sub, children }: { title: string; sub?: string; children?: ReactNode }) => <header className="head"><div><h1>{title}</h1>{sub && <p>{sub}</p>}</div>{children && <div className="row">{children}</div>}</header>;
export const Empty = ({ children }: { children: ReactNode }) => <div className="empty"><Inbox size={26} strokeWidth={1.5} /><div>{children}</div></div>;
/** carregando / erro / conteúdo */
export function Q<T>({ q, children }: { q: { data?: T; error?: string; loading: boolean; reload: () => void }; children: (d: T) => ReactNode }) {
  if (q.data !== undefined) return <>{children(q.data)}</>; if (q.loading) return <p className="load">Carregando…</p>;
  return <div className="note warn row sp"><span>{q.error}</span><button className="btn sm" onClick={q.reload}>Tentar de novo</button></div>;
}
export function Avatar({ name, path, size = 40 }: { name: string; path?: string | null; size?: number }) {
  const [u, set] = useState<string | null>(null); useEffect(() => { let on = true; set(null); if (path) photoUrl(path).then((x) => on && set(x)); return () => { on = false; }; }, [path]);
  const st = { width: size, height: size, fontSize: size * 0.36 };
  return u ? <img className="av" src={u} alt="" style={st} /> : <span className="av" style={st} aria-hidden>{name.split(" ").filter(Boolean).map((p) => p[0]).filter((_, i, a) => i === 0 || i === a.length - 1).join("").toUpperCase()}</span>;
}
/** a faixa desenhada: cor, listra central (infantil) e os graus na ponteira */
export const Belt = ({ color, stripe, degree = 0, lg, name, tip }: { color: string; stripe?: string | null; degree?: number; lg?: boolean; name?: string; tip?: boolean }) => {
  const black = color.toLowerCase() === "#1a1a1a", fec = black && !!tip, t = `${degree} grau${degree === 1 ? "" : "s"}${fec ? ", ponteira fechada" : ""}`;
  return <span className={"belt" + (lg ? " lg" : "")} role="img" aria-label={`Faixa ${name ?? ""}, ${t}`} title={`${name ?? ""} · ${t}`}><i style={{ background: color }}>{stripe && !black && <s style={{ background: stripe }} />}</i><u className={fec ? "fec" : ""} style={black ? { background: stripe ?? "#c22a2a" } : undefined}>{Array.from({ length: degree }, (_, i) => <b key={i} />)}</u></span>;
};
/** uma data para cada grau da faixa atual, em ordem */
export function Graus({ o, set, all }: { o: Row; set: (r: Row) => void; all?: boolean }) {
  const n = Number(o.degree) || 0, ds: string[] = Array.from({ length: n }, (_, i) => o.degree_dates?.[i] ?? "");
  return <>{ds.map((d, i) => <Field key={i} label={`Quando recebeu o ${i + 1}º grau`} hint={!all && i < n - 1 ? "Se souber" : undefined}><input type="date" value={d} required={all || i === n - 1} min={ds.slice(0, i).filter(Boolean).pop() || o.belt_date || undefined} max={today()} onChange={(e) => set({ ...o, degree_dates: ds.map((x, k) => (k === i ? e.target.value : x)) })} /></Field>)}</>;
}

/** só existe na faixa preta */
export const Ponteira = ({ o, set }: { o: Row; set: (r: Row) => void }) => (o.belt === "preta" ? <label className="ck"><input type="checkbox" checked={!!o.closed_tip} onChange={(e) => set({ ...o, closed_tip: e.target.checked })} />Ponteira fechada</label> : null);
export const Status = ({ s }: { s: string }) => { const m: Record<string, [string, string]> = { pago: ["good", "Pago"], aberto: ["mut", "Em aberto"], atrasado: ["bad", "Atrasado"], informado: ["warn", "Conferir"], cancelado: ["mut", "Cancelado"], ativo: ["good", "Ativo"], pendente: ["warn", "Pendente"], trancado: ["mut", "Trancado"], inativo: ["mut", "Inativo"], assinado: ["good", "Assinado"], enviado: ["good", "Enviado"], enviando: ["info", "Enviando"], erro: ["bad", "Falhou"], novo: ["warn", "Novo"], contatado: ["info", "Em conversa"], agendado: ["info", "Aula marcada"], compareceu: ["info", "Compareceu"], matriculado: ["good", "Matriculado"], perdido: ["mut", "Não seguiu"] }; const [c, l] = m[s] ?? ["mut", s]; return <span className={"tag " + c}>{l}</span>; };

/** colunas com uma ou duas séries, dica ao passar o mouse e tabela para leitor de tela */
export function Bars({ rows, series, fmt = String, height = 190 }: { rows: { label: string; v: number[] }[]; series: { name: string; color: string }[]; fmt?: (n: number) => string; height?: number }) {
  const [hov, setHov] = useState<number | null>(null); const box = useRef<HTMLDivElement>(null); const [W, setW] = useState(600);
  useEffect(() => { const ro = new ResizeObserver(([e]) => setW(e.contentRect.width)); ro.observe(box.current!); return () => ro.disconnect(); }, []);
  const raw = Math.max(1, ...rows.flatMap((r) => r.v)), mag = 10 ** Math.floor(Math.log10(raw)), max = [1, 2, 2.5, 5, 10].map((x) => x * mag).find((x) => x >= raw)!; const H = height, B = 24, T = 10, h = H - B - T, slot = W / Math.max(1, rows.length), bw = Math.min(26, (slot - 6) / series.length - 2), step = Math.ceil(rows.length / Math.max(1, Math.floor(W / 58)));
  return <div>{series.length > 1 && <div className="row" style={{ marginBottom: 10, fontSize: 14, color: "var(--mut)" }}>{series.map((s) => <span key={s.name}><i className="lg-d" style={{ background: s.color }} />{s.name}</span>)}</div>}
    <div ref={box} style={{ position: "relative" }} onMouseLeave={() => setHov(null)}>
      <svg className="chart" width={W} height={H} aria-hidden>{[0.5, 1].map((g) => <g key={g}><line x1={0} x2={W} y1={T + h - h * g} y2={T + h - h * g} stroke="rgba(241,238,232,.1)" /><text x={0} y={T + h - h * g - 4}>{fmt(max * g)}</text></g>)}<line x1={0} x2={W} y1={T + h} y2={T + h} stroke="rgba(241,238,232,.3)" />
        {rows.map((r, i) => { const cx = slot * i + slot / 2, x0 = cx - (series.length * (bw + 2) - 2) / 2; return <g key={i} opacity={hov === null || hov === i ? 1 : 0.5}>{r.v.map((v, j) => { const bh = Math.max(v > 0 ? 2 : 0, (v / max) * h), x = x0 + j * (bw + 2), y = T + h - bh, rr = Math.min(4, bh, bw / 2); return bh > 0 && <path key={j} fill={series[j].color} d={`M${x},${T + h}V${y + rr}Q${x},${y} ${x + rr},${y}H${x + bw - rr}Q${x + bw},${y} ${x + bw},${y + rr}V${T + h}Z`} />; })}{i % step === 0 && <text x={cx} y={H - 6} textAnchor="middle">{r.label}</text>}<rect x={slot * i} y={0} width={slot} height={H} fill="transparent" onMouseEnter={() => setHov(i)} onClick={() => setHov(i)} /></g>; })}</svg>
      {hov !== null && rows[hov] && <div className="tip" style={{ left: Math.min(Math.max(slot * hov + slot / 2, 70), W - 70), top: T + h - (Math.max(...rows[hov].v) / max) * h - 6 }}><b>{rows[hov].label}</b> {rows[hov].v.map((v, j) => `${series.length > 1 ? series[j].name + " " : ""}${fmt(v)}`).join(" · ")}</div>}
    </div>
    <table style={{ position: "absolute", width: 1, height: 1, overflow: "hidden", clipPath: "inset(50%)" }}><tbody>{rows.map((r, i) => <tr key={i}><th>{r.label}</th>{r.v.map((v, j) => <td key={j}>{series[j].name}: {fmt(v)}</td>)}</tr>)}</tbody></table></div>;
}
/** ranking horizontal */
export const Rank = ({ rows, fmt }: { rows: { label: string; v: number }[]; fmt: (n: number) => string }) => { const m = Math.max(1, ...rows.map((r) => r.v)); return rows.length ? <div className="col">{rows.map((r) => <div key={r.label}><div className="row sp" style={{ fontSize: 15 }}><span>{r.label}</span><span style={{ fontVariantNumeric: "tabular-nums" }}>{fmt(r.v)}</span></div><div className="meter"><i style={{ width: `${(r.v / m) * 100}%` }} /></div></div>)}</div> : <p className="sub">Nada no período.</p>; };
