import { useEffect, useState, type ComponentType } from "react";
import { NavLink, Navigate, Route, Routes, useLocation, Link } from "react-router-dom";
import { Bell, Bot, Cake, CalendarDays, ChartColumn, FileSignature, Globe, House, KeyRound, LogOut, Medal, Menu, MessageCircle, MessageSquare, ScanFace, Settings, UserRound, Users, UsersRound, Wallet, Banknote, CreditCard } from "lucide-react";
import { useAuth, MyAccount } from "./auth";
import { sb, fdt, run, useQ, ROLES } from "./lib";
import { Avatar, Empty, Modal, Q } from "./ui";
import Painel from "./staff/Painel"; import Alunos from "./staff/Alunos"; import Aluno from "./staff/Aluno"; import Presenca from "./staff/Presenca"; import Turmas from "./staff/Turmas"; import Graduacao from "./staff/Graduacao"; import Calendario from "./staff/Calendario";
import Avisos from "./staff/Avisos"; import WhatsApp from "./staff/WhatsApp"; import Aniversarios from "./staff/Aniversarios"; import Documentos from "./staff/Documentos"; import Site from "./staff/Site"; import Financeiro from "./staff/Financeiro"; import Relatorio from "./staff/Relatorio"; import Salarios from "./staff/Salarios"; import Acessos from "./staff/Acessos"; import IA from "./staff/IA"; import Config from "./staff/Config";
import { Inicio, Pagamentos, MeusDocs, Perfil, Agenda, AlunoCtx } from "./aluno/Aluno";

type N = [string, string, ComponentType<{ size?: number }>, string?];
const STAFF: (N | null)[] = [["/", "Painel", House], ["/presenca", "Presença", ScanFace, "presenca"], ["/alunos", "Alunos", Users, "alunos"], ["/graduacao", "Graduação", Medal, "graduacao"], ["/turmas", "Turmas", UsersRound, "turmas"], ["/calendario", "Calendário", CalendarDays, "calendario"], null,
  ["/avisos", "Avisos e mensagens", MessageSquare, "avisos"], ["/whatsapp", "WhatsApp", MessageCircle, "avisos"], ["/aniversarios", "Aniversariantes", Cake, "alunos"], ["/documentos", "Documentos", FileSignature, "documentos"], ["/site", "Site e contatos", Globe, "site"], null,
  ["/financeiro", "Financeiro", Wallet, "financeiro"], ["/relatorio", "Relatório financeiro", ChartColumn, "financeiro"], ["/salarios", "Salários", Banknote], null, ["/ia", "Assistente IA", Bot], ["/acessos", "Acessos", KeyRound, "acessos"], ["/config", "Configurações", Settings, "config"]];
const ALUNO: (N | null)[] = [["/", "Início", House], ["/meu/pagamentos", "Pagamentos", CreditCard], ["/meu/documentos", "Documentos", FileSignature], ["/meu/agenda", "Aulas e avisos", CalendarDays], ["/meu/perfil", "Perfil e rosto", UserRound]];

export default function App() {
  const { user, staff, can } = useAuth(); const [open, setOpen] = useState(false); const [me, setMe] = useState(false); const [bell, setBell] = useState(false); const [aberta, setAberta] = useState(false); const [modo, setModo] = useState(localStorage.getItem("modo") ?? ""); const team = staff && modo !== "aluno"; const loc = useLocation();
  const nots = useQ(() => run(sb.from("notifications").select("*").order("created_at", { ascending: false }).limit(40)), [user.id]); const unread = nots.data?.filter((n) => !n.read_at).length ?? 0;
  useEffect(() => { setOpen(false); window.scrollTo(0, 0); }, [loc.pathname]);
  useEffect(() => { const i = setInterval(nots.reload, 120000); return () => clearInterval(i); }, [nots.reload]);
  const items = (team ? STAFF : aberta ? ALUNO : []).filter((x, i, a) => !x || ((!x[3] || can(x[3])) && (x[0] !== "/salarios" || staff) && a[i]));
  const quick = (items.filter(Boolean) as N[]).slice(0, 4);
  const guard = (area: string | null, el: React.ReactNode) => (staff && (!area || can(area)) ? el : <Navigate to="/" replace />);
  const trocar = () => { const m = team ? "aluno" : ""; localStorage.setItem("modo", m); setModo(m); setOpen(false); location.hash = "#/"; };
  const body = team ? <Routes>
    <Route path="/" element={<Painel />} /><Route path="/presenca" element={guard("presenca", <Presenca />)} /><Route path="/alunos" element={guard("alunos", <Alunos />)} /><Route path="/alunos/:id" element={guard("alunos", <Aluno />)} /><Route path="/graduacao" element={guard("graduacao", <Graduacao />)} /><Route path="/turmas" element={guard("turmas", <Turmas />)} /><Route path="/calendario" element={guard("calendario", <Calendario />)} />
    <Route path="/avisos" element={guard("avisos", <Avisos />)} /><Route path="/whatsapp" element={guard("avisos", <WhatsApp />)} /><Route path="/aniversarios" element={guard("alunos", <Aniversarios />)} /><Route path="/documentos" element={guard("documentos", <Documentos />)} /><Route path="/site" element={guard("site", <Site />)} /><Route path="/financeiro" element={guard("financeiro", <Financeiro />)} /><Route path="/relatorio" element={guard("financeiro", <Relatorio />)} /><Route path="/salarios" element={guard(null, <Salarios />)} />
    <Route path="/ia" element={guard(null, <IA />)} /><Route path="/acessos" element={guard("acessos", <Acessos />)} /><Route path="/config" element={guard("config", <Config />)} /><Route path="*" element={<Navigate to="/" replace />} /></Routes>
    : <AlunoCtx onOpen={setAberta}><Routes><Route path="/" element={<Inicio />} /><Route path="/meu/pagamentos" element={<Pagamentos />} /><Route path="/meu/documentos" element={<MeusDocs />} /><Route path="/meu/agenda" element={<Agenda />} /><Route path="/meu/perfil" element={<Perfil />} /><Route path="*" element={<Navigate to="/" replace />} /></Routes></AlunoCtx>;
  return <div className="app">
    <nav className={"side" + (open ? " open" : "")} aria-label="Menu principal"><Link to="/" className="brand"><img src="./logo.svg" alt="" /><b>Tatame<br /><i>na Rocha</i></b></Link>
      {staff && <div className="modo" role="group" aria-label="Área"><button type="button" aria-pressed={team} onClick={() => team ? setOpen(false) : trocar()}>Gestão</button><button type="button" aria-pressed={!team} onClick={() => team ? trocar() : setOpen(false)}>Sou aluno</button></div>}
      {items.map((x, i) => (x ? <NavLink key={x[0]} to={x[0]} end={x[0] === "/"} className={({ isActive }) => "nav" + (isActive ? " on" : "")}>{(() => { const I = x[2]; return <I size={18} />; })()}{x[1]}</NavLink> : i > 0 && items[i - 1] && items[i + 1] ? <hr key={i} /> : null))}
      <div style={{ flex: 1, minHeight: 18 }} /><a href="#" className="nav" onClick={(e) => { e.preventDefault(); setBell(true); }}><Bell size={18} />Notificações{unread > 0 && <span className="badge">{unread}</span>}</a>
      <a href="#" className="nav" onClick={(e) => { e.preventDefault(); setMe(true); }}><Avatar name={user.full_name || user.email} size={24} /><span className="grow" style={{ overflow: "hidden", textOverflow: "ellipsis", lineHeight: 1.25 }}>{user.full_name || user.email}<small className="sub">{user.is_owner ? "Proprietário" : ROLES[user.role]}</small></span></a>
      <a href="#" className="nav" onClick={(e) => { e.preventDefault(); sb.auth.signOut(); }}><LogOut size={18} />Sair</a></nav>
    <main key={team ? loc.pathname : "aluno"}>{body}</main>
    <nav className="bar" aria-label="Atalhos">{quick.map(([to, l, I]) => <NavLink key={to} to={to} end={to === "/"} className={({ isActive }) => (isActive && !open ? "on" : "")}><I size={21} />{l.split(" ")[0]}</NavLink>)}<button className={open ? "on" : ""} onClick={() => setOpen(!open)} aria-expanded={open}><span style={{ position: "relative" }}><Menu size={21} />{unread > 0 && <i style={{ position: "absolute", right: -3, top: -2, width: 9, height: 9, borderRadius: 9, background: "var(--gold)" }} />}</span>Mais</button></nav>
    {me && <Modal title="Minha conta" onClose={() => setMe(false)}><MyAccount onClose={() => { setMe(false); setOpen(false); }} /></Modal>}
    {bell && <Modal title="Notificações" onClose={() => { setBell(false); if (unread) sb.rpc("read_notifications").then(nots.reload); }}><Q q={nots}>{(d) => d?.length ? <div className="list">{d.map((n) => <div className="li" key={n.id}><div className="grow"><b>{!n.read_at && <i className="lg-d" style={{ background: "var(--gold)", borderRadius: 9 }} />}{n.title}</b><small style={{ whiteSpace: "pre-line" }}>{n.body}</small><small style={{ color: "var(--dim)" }}>{fdt(n.created_at)}</small></div></div>)}</div> : <Empty>Nenhuma notificação por enquanto.</Empty>}</Q></Modal>}
  </div>;
}
