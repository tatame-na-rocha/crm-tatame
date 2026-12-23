import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import type { Session } from "@supabase/supabase-js";
import { Eye, EyeOff } from "lucide-react";
import { sb, run, call, errMsg, loginEmail, today, useQ, type Row } from "./lib";
import { Belt, Field, Graus, In, Ponteira, Q, Sel, Tel, useAct } from "./ui";
import { checkTel } from "./tel";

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
  if (user.must_complete) return <Completar onDone={load} />;
  return <C.Provider value={{ user, academy, staff: !["aluno", "responsavel"].includes(user.role), can: (a, x) => can(user, a, x), refresh: load }}>{children}</C.Provider>;
}

function Login() {
  const [mode, setMode] = useState<"in" | "up">("in"); const [f, set] = useState<Row>({ tipo: "aluno" }); const { busy, act } = useAct(); const [help, setHelp] = useState(false); const [ver, setVer] = useState(false);
  const go = (e: React.FormEvent) => { e.preventDefault(); act(async () => {
    if (mode === "in") { const { error } = await sb.auth.signInWithPassword({ email: loginEmail(f.email), password: f.pw }); if (error) throw error; }
    else { if ((f.pw ?? "").length < 8) throw new Error("A senha precisa ter pelo menos 8 caracteres."); await call("usuarios", { action: "cadastro", email: f.email.trim(), password: f.pw, name: f.nome?.trim(), phone: f.tel, tipo: f.tipo }); const { error } = await sb.auth.signInWithPassword({ email: f.email.trim(), password: f.pw }); if (error) throw error; }
  }); };
  const swap = (m: "in" | "up") => { setMode(m); setHelp(false); };
  return <div className="auth"><section className="art"><img src="./logo.svg" alt="" width={224} height={189} /><h1>Tatame <i>na Rocha</i></h1><p>Jiu-Jitsu no tatame. Cristo no centro.</p></section>
    <section className="in"><form onSubmit={go}>
      <div className="modo" role="group" aria-label="Entrar ou criar conta"><button type="button" aria-pressed={mode === "in"} onClick={() => swap("in")}>Entrar</button><button type="button" aria-pressed={mode === "up"} onClick={() => swap("up")}>Criar conta</button></div>
      {mode === "up" && <><div className="pick"><button type="button" className={f.tipo === "aluno" ? "on" : ""} aria-pressed={f.tipo === "aluno"} onClick={() => set({ ...f, tipo: "aluno" })}><b>Sou aluno</b><small>Tenho 18 anos ou mais</small></button><button type="button" className={f.tipo === "responsavel" ? "on" : ""} aria-pressed={f.tipo === "responsavel"} onClick={() => set({ ...f, tipo: "responsavel" })}><b>Sou responsável por aluno</b><small>Cuido da conta de um ou mais alunos menores de idade</small></button></div>
        <Field label="Seu nome completo"><input required minLength={3} autoComplete="name" value={f.nome ?? ""} onChange={(e) => set({ ...f, nome: e.target.value })} /></Field><Tel o={f} set={set} k="tel" label="Celular com DDD" required autoComplete="tel-national" /></>}
      <Field label={mode === "in" ? "E-mail ou usuário" : "E-mail"}><input type={mode === "in" ? "text" : "email"} inputMode="email" autoCapitalize="none" autoCorrect="off" spellCheck={false} required autoComplete={mode === "in" ? "username" : "email"} value={f.email ?? ""} onChange={(e) => set({ ...f, email: e.target.value })} /></Field>
      <div className="pw"><Field label="Senha" hint={mode === "up" ? "Pelo menos 8 caracteres" : undefined}><input type={ver ? "text" : "password"} required autoComplete={mode === "in" ? "current-password" : "new-password"} value={f.pw ?? ""} onChange={(e) => set({ ...f, pw: e.target.value })} /></Field><button type="button" aria-label={ver ? "Esconder" : "Mostrar"} aria-pressed={ver} onClick={() => setVer(!ver)}>{ver ? <EyeOff size={20} /> : <Eye size={20} />}</button></div>
      <button className="btn pri" type="submit" disabled={busy}>{busy ? "Aguarde…" : mode === "in" ? "Entrar" : "Criar minha conta"}</button>
      {mode === "in" && <button type="button" className="lk" aria-expanded={help} onClick={() => setHelp(!help)}>Esqueci a senha</button>}
      {help && <p className="note">Peça à academia para criar uma nova senha para você. Depois de entrar, você pode trocar em "Minha conta".</p>}
    </form></section></div>;
}

/** conta criada pela academia: só abre depois que a pessoa completa tudo */
function Completar({ onDone }: { onDone: () => Promise<void> }) {
  const q = useQ(() => run(sb.rpc("my_first_access")) as Promise<Row>); const [f, set] = useState<Row>({}); const { busy, act } = useAct();
  useEffect(() => { if (q.data) set((x) => ({ name: q.data!.name, phone: q.data!.phone, birth_date: q.data!.birth_date, belt: q.data!.belt ?? "", degree: 0, degree_dates: [], ...x })); }, [q.data]);
  const go = (e: React.FormEvent) => { e.preventDefault(); act(async () => {
    if (f.password !== f.again) throw new Error("As duas senhas estão diferentes.");
    const email = f.email.trim().toLowerCase(); await call("usuarios", { action: "completar", name: f.name, phone: f.phone, birth_date: f.birth_date, belt: f.belt, degree: Number(f.degree), closed_tip: !!f.closed_tip, degree_dates: (f.degree_dates ?? []).slice(0, Number(f.degree)), belt_date: f.belt_date, started_on: f.started_on, enrolled_at: f.enrolled_at, email, password: f.password });
    const { error } = await sb.auth.signInWithPassword({ email, password: f.password }); if (error) throw error; await onDone();
  }, "Cadastro completo. Bom trabalho!"); };
  return <main className="espera"><Q q={q}>{(d) => { const b = d.belts?.find((x: Row) => x.id === f.belt), hoje = today(); return <><h1>Complete seu cadastro</h1><p className="sub">Boas-vindas à equipe, {String(d.name).split(" ")[0]}. Preencha tudo para liberar a sua conta.</p>
    <form className="card col" onSubmit={go}><h2>Seus dados</h2><In o={f} set={set} k="name" label="Nome completo" required autoComplete="name" /><Tel o={f} set={set} k="phone" label="Celular com DDD" required autoComplete="tel-national" /><In o={f} set={set} k="birth_date" label="Data de nascimento" type="date" required />
      {d.teaches && <><h2>Sua faixa</h2>{b && <Belt lg color={b.color} stripe={b.stripe} degree={Number(f.degree)} name={b.name} tip={f.closed_tip} />}<Sel o={f} set={(x) => set({ ...x, degree: x.belt !== f.belt ? 0 : x.degree })} k="belt" label="Faixa atual" required opts={[["", "Escolha"], ...d.belts.map((x: Row): [string, string] => [x.id, x.name])]} />
        {b && <Sel o={f} set={set} k="degree" label="Graus" opts={Array.from({ length: b.max_degree + 1 }, (_, i): [string, string] => [String(i), i ? `${i} grau${i > 1 ? "s" : ""}` : "Sem grau"])} />}<Ponteira o={f} set={set} />
        {d.role === "professor" && b && <><p className="sub">Se não lembrar o dia certo, coloque uma data aproximada.</p><In o={f} set={set} k="started_on" label="Quando começou no jiu-jitsu" type="date" required min={f.birth_date} max={hoje} /><In o={f} set={set} k="enrolled_at" label="Na academia desde" type="date" required min={f.started_on} max={hoje} /><In o={f} set={set} k="belt_date" label={`Quando recebeu a faixa ${b.name.toLowerCase()}`} type="date" required min={f.started_on} max={hoje} /><Graus o={f} set={set} all /></>}</>}
      <h2>Seu acesso</h2><p className="sub">Daqui para frente você entra com este e-mail e esta senha.</p><In o={f} set={set} k="email" label="Seu Gmail ou outro e-mail" type="email" required autoComplete="email" placeholder="nome@gmail.com" /><In o={f} set={set} k="password" label="Crie sua senha" type="password" required minLength={8} autoComplete="new-password" hint="Pelo menos 8 caracteres, diferente da provisória" /><In o={f} set={set} k="again" label="Repita a senha" type="password" required minLength={8} autoComplete="new-password" />
      <button className="btn pri" disabled={busy}>{busy ? "Aguarde…" : "Salvar e entrar"}</button><button type="button" className="btn" onClick={() => sb.auth.signOut()}>Sair</button></form></>; }}</Q></main>;
}

export function MyAccount({ onClose }: { onClose?: () => void }) {
  const { user, refresh } = useAuth(); const [f, set] = useState<Row>({ n: user.full_name, p: user.phone ?? "", pw: "", code: "" }); const { busy, act } = useAct(); const [free, setFree] = useState(false);
  useEffect(() => { sb.rpc("owner_exists").then(({ data }) => setFree(data === false)); }, []);
  return <><div className="form"><Field label="Nome"><input value={f.n} onChange={(e) => set({ ...f, n: e.target.value })} /></Field><Tel o={f} set={set} k="p" label="Celular" /><Field label="E-mail de acesso"><input value={user.email} disabled /></Field><Field label="Nova senha" hint="Deixe vazio para manter"><input type="password" autoComplete="new-password" value={f.pw} onChange={(e) => set({ ...f, pw: e.target.value })} /></Field></div>
    <div className="row end"><button className="btn pri" disabled={busy} onClick={() => act(async () => { if (f.pw && f.pw.length < 8) throw new Error("A senha precisa ter pelo menos 8 caracteres."); checkTel(f.p); await run(sb.rpc("update_me", { p_name: f.n, p_phone: f.p })); if (f.pw) { const { error } = await sb.auth.updateUser({ password: f.pw }); if (error) throw error; } await refresh(); onClose?.(); }, "Conta atualizada.")}>Salvar</button></div>
    {free && <div className="card"><h3>Ativar como dono da academia</h3><div className="row"><input className="grow" placeholder="Código de ativação" value={f.code} onChange={(e) => set({ ...f, code: e.target.value })} /><button className="btn pri" disabled={busy || !f.code} onClick={() => act(async () => { await run(sb.rpc("claim_owner", { code: f.code })); await refresh(); location.hash = "#/"; onClose?.(); }, "Pronto! Você é o proprietário e tem acesso a tudo.")}>Ativar</button></div></div>}</>;
}
