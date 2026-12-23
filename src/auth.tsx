import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import type { Session } from "@supabase/supabase-js";
import { Eye, EyeOff } from "lucide-react";
import { sb, run, call, errMsg, type Row } from "./lib";
import { Field, useAct } from "./ui";

type Ctx = { user: Row; can: (area: string, act?: "view" | "edit") => boolean; staff: boolean; academy: Row; refresh: () => Promise<void> };
const C = createContext<Ctx>(null!); export const useAuth = () => useContext(C);
export const AREAS: [string, string][] = [["alunos", "Alunos"], ["presenca", "Presença"], ["turmas", "Turmas"], ["graduacao", "Graduação"], ["calendario", "Calendário"], ["avisos", "Avisos e aniversários"], ["documentos", "Documentos"], ["site", "Site e contatos"], ["financeiro", "Financeiro"], ["salarios", "Salários"], ["config", "Configurações"]];
// espelho de private.role_can (a regra que vale é a do banco)
const can = (u: Row, a: string, act = "view") => { if (!u.active) return false; if (u.role === "senior") return true; if (["aluno", "responsavel"].includes(u.role)) return false; if (a !== "acessos" && u.grants.includes(a)) return true;
  if (u.role === "professor") return ["alunos", "presenca", "turmas", "graduacao", "calendario", "avisos", "documentos", "site"].includes(a);
  if (u.role === "funcionario") return ["alunos", "presenca", "calendario", "avisos", "documentos", "site"].includes(a) || (act === "view" && ["turmas", "graduacao"].includes(a));
  return act === "view" || ["financeiro", "salarios"].includes(a); };

export function AuthGate({ children }: { children: ReactNode }) {
  const [ses, setSes] = useState<Session | null | undefined>(undefined); const [user, setUser] = useState<Row | null>(null); const [academy, setAc] = useState<Row>({}); const [err, setErr] = useState("");
  useEffect(() => { sb.auth.getSession().then(({ data }) => setSes(data.session)); const { data } = sb.auth.onAuthStateChange((_, s) => setSes((p) => (p?.user.id === s?.user.id ? p : s))); return () => data.subscription.unsubscribe(); }, []);
  const load = async () => { if (!ses) return; try { const [p, s] = await Promise.all([run(sb.from("profiles").select("*").eq("id", ses.user.id).single()), run(sb.from("settings").select("value").eq("key", "academia").maybeSingle())]); setUser(p); setAc((s as Row)?.value ?? {}); setErr(""); } catch (e) { setErr(errMsg(e)); } };
  useEffect(() => { setUser(null); load(); }, [ses?.user.id]); // eslint-disable-line
  if (ses === undefined) return null; if (!ses) return <Login />;
  if (err) return <main><div className="note warn row sp">{err}<button className="btn sm" onClick={load}>Tentar de novo</button><button className="btn sm" onClick={() => sb.auth.signOut()}>Sair</button></div></main>;
  if (!user) return <main><p className="load">Carregando…</p></main>;
  if (!user.active) return <main><div className="note warn">Esta conta está bloqueada. Fale com a academia.<div style={{ marginTop: 10 }}><button className="btn sm" onClick={() => sb.auth.signOut()}>Sair</button></div></div></main>;
  return <C.Provider value={{ user, academy, staff: !["aluno", "responsavel"].includes(user.role), can: (a, x) => can(user, a, x), refresh: load }}>{children}</C.Provider>;
}

function Login() {
  const [mode, setMode] = useState<"in" | "up">("in"); const [f, set] = useState<Row>({ tipo: "aluno" }); const { busy, act } = useAct(); const [help, setHelp] = useState(false); const [ver, setVer] = useState(false);
  const go = (e: React.FormEvent) => { e.preventDefault(); act(async () => {
    if (mode === "in") { const { error } = await sb.auth.signInWithPassword({ email: f.email.trim(), password: f.pw }); if (error) throw error; }
    else { if ((f.pw ?? "").length < 8) throw new Error("A senha precisa ter pelo menos 8 caracteres."); await call("usuarios", { action: "cadastro", email: f.email.trim(), password: f.pw, name: f.nome?.trim(), phone: f.tel, tipo: f.tipo }); const { error } = await sb.auth.signInWithPassword({ email: f.email.trim(), password: f.pw }); if (error) throw error; }
  }); };
  const swap = (m: "in" | "up") => { setMode(m); setHelp(false); };
  return <div className="auth"><section className="art"><img src="./logo.svg" alt="" width={224} height={189} /><h1>Tatame <i>na Rocha</i></h1><p>Jiu-Jitsu no tatame. Cristo no centro.</p></section>
    <section className="in"><form onSubmit={go}>
      <div className="modo" role="group" aria-label="Entrar ou criar conta"><button type="button" aria-pressed={mode === "in"} onClick={() => swap("in")}>Entrar</button><button type="button" aria-pressed={mode === "up"} onClick={() => swap("up")}>Criar conta</button></div>
      {mode === "up" && <><div className="pick"><button type="button" className={f.tipo === "aluno" ? "on" : ""} aria-pressed={f.tipo === "aluno"} onClick={() => set({ ...f, tipo: "aluno" })}><b>Sou aluno</b><small>Tenho 18 anos ou mais</small></button><button type="button" className={f.tipo === "responsavel" ? "on" : ""} aria-pressed={f.tipo === "responsavel"} onClick={() => set({ ...f, tipo: "responsavel" })}><b>Sou responsável por aluno</b><small>Cuido da conta de um ou mais alunos menores de idade</small></button></div>
        <Field label="Seu nome completo"><input required minLength={3} autoComplete="name" value={f.nome ?? ""} onChange={(e) => set({ ...f, nome: e.target.value })} /></Field><Field label="Celular com DDD"><input required inputMode="tel" autoComplete="tel" value={f.tel ?? ""} onChange={(e) => set({ ...f, tel: e.target.value })} /></Field></>}
      <Field label="E-mail"><input type="email" required autoComplete="email" value={f.email ?? ""} onChange={(e) => set({ ...f, email: e.target.value })} /></Field>
      <div className="pw"><Field label="Senha" hint={mode === "up" ? "Pelo menos 8 caracteres" : undefined}><input type={ver ? "text" : "password"} required autoComplete={mode === "in" ? "current-password" : "new-password"} value={f.pw ?? ""} onChange={(e) => set({ ...f, pw: e.target.value })} /></Field><button type="button" aria-label={ver ? "Esconder" : "Mostrar"} aria-pressed={ver} onClick={() => setVer(!ver)}>{ver ? <EyeOff size={20} /> : <Eye size={20} />}</button></div>
      <button className="btn pri" type="submit" disabled={busy}>{busy ? "Aguarde…" : mode === "in" ? "Entrar" : "Criar minha conta"}</button>
      {mode === "in" && <button type="button" className="lk" aria-expanded={help} onClick={() => setHelp(!help)}>Esqueci a senha</button>}
      {help && <p className="note">Peça à academia para criar uma nova senha para você. Depois de entrar, você pode trocar em "Minha conta".</p>}
    </form></section></div>;
}

export function MyAccount({ onClose }: { onClose?: () => void }) {
  const { user, refresh } = useAuth(); const [f, set] = useState<Row>({ n: user.full_name, p: user.phone ?? "", pw: "", code: "" }); const { busy, act } = useAct(); const [free, setFree] = useState(false);
  useEffect(() => { sb.rpc("owner_exists").then(({ data }) => setFree(data === false)); }, []);
  return <><div className="form"><Field label="Nome"><input value={f.n} onChange={(e) => set({ ...f, n: e.target.value })} /></Field><Field label="Celular"><input value={f.p} onChange={(e) => set({ ...f, p: e.target.value })} /></Field><Field label="E-mail de acesso"><input value={user.email} disabled /></Field><Field label="Nova senha" hint="Deixe vazio para manter"><input type="password" autoComplete="new-password" value={f.pw} onChange={(e) => set({ ...f, pw: e.target.value })} /></Field></div>
    <div className="row end"><button className="btn pri" disabled={busy} onClick={() => act(async () => { if (f.pw && f.pw.length < 8) throw new Error("A senha precisa ter pelo menos 8 caracteres."); await run(sb.rpc("update_me", { p_name: f.n, p_phone: f.p })); if (f.pw) { const { error } = await sb.auth.updateUser({ password: f.pw }); if (error) throw error; } await refresh(); onClose?.(); }, "Conta atualizada.")}>Salvar</button></div>
    {free && <div className="card"><h3>Ativar como dono da academia</h3><div className="row"><input className="grow" placeholder="Código de ativação" value={f.code} onChange={(e) => set({ ...f, code: e.target.value })} /><button className="btn pri" disabled={busy || !f.code} onClick={() => act(async () => { await run(sb.rpc("claim_owner", { code: f.code })); await refresh(); location.hash = "#/"; onClose?.(); }, "Pronto! Você é o professor sênior e dono do sistema.")}>Ativar</button></div></div>}</>;
}
