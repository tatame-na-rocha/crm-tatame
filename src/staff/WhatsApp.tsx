import { useEffect, useRef, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { ArrowLeft, ArrowUp, Copy } from "lucide-react";
import QR from "qrcode";
import { useAuth } from "../auth";
import { fdt, pl, run, sb, useQ, type Row } from "../lib";
import { Confirm, Empty, Field, Head, In, Q, Seg, Tabs, useAct } from "../ui";

const pausada = (c: Row) => !c.ia || (c.ia_volta_em && new Date(c.ia_volta_em) > new Date());
/** repete a consulta enquanto a tela está aberta e visível */
const useRitmo = (fn: () => void, ms: number) => useEffect(() => { const i = setInterval(() => { if (!document.hidden) fn(); }, ms); return () => clearInterval(i); }, [fn, ms]);

export default function WhatsApp() {
  const { can } = useAuth(); const cfg = can("config", "edit"); const [sp] = useSearchParams(); const [tab, setTab] = useState(sp.get("a") ?? "conv");
  const st = useQ(() => run(sb.rpc("robo_status")) as Promise<Row>); useRitmo(st.reload, tab === "conexao" ? 4000 : 30000); const s = st.data;
  const tag = !s ? null : !s.instalado ? <span className="tag mut">Não instalado</span> : !s.vivo ? <span className="tag bad">Robô parado</span> : s.status === "conectado" ? <span className="tag good">Conectado</span> : s.status === "aguardando_qr" ? <span className="tag warn">Falta ler o código</span> : <span className="tag bad">Desconectado</span>;
  return <><Head title="WhatsApp" sub="O chip da academia manda os avisos no grupo e no privado, e a IA responde quem escreve.">{tag}</Head>
    {s && tab !== "conexao" && (!s.vivo || s.status !== "conectado") && <div className="note warn row sp" style={{ marginBottom: 16 }}><span>{s.instalado ? "O WhatsApp está fora do ar. As mensagens esperam na fila por até 2 dias." : "O chip ainda não foi ligado ao CRM."}</span>{cfg && <button className="btn sm" onClick={() => setTab("conexao")}>{s.instalado ? "Ver conexão" : "Ligar o chip"}</button>}</div>}
    <Tabs value={tab} onChange={setTab} opts={[["conv", "Conversas"], ["grupos", "Grupos"], ...(cfg ? [["conexao", "Conexão"], ["ajustes", "IA e horários"]] as [string, string][] : [])]} />
    {tab === "conv" ? <Conversas /> : tab === "grupos" ? <Grupos /> : tab === "ajustes" && cfg ? <Ajustes /> : cfg ? <Q q={st}>{(d) => <Conexao s={d} reload={st.reload} />}</Q> : null}</>;
}

function Conversas() {
  const [id, setId] = useState(""); const q = useQ(() => run(sb.from("zap_chats").select("*").order("humano", { ascending: false }).order("last_at", { ascending: false }).limit(100)) as Promise<Row[]>); useRitmo(q.reload, 10000);
  return <Q q={q}>{(d) => { const c = d.find((x) => x.id === id); if (c) return <Conversa key={c.id} c={c} onBack={() => { setId(""); q.reload(); }} reload={q.reload} />;
    return d.length ? <div className="list">{d.map((x) => <button className="li pg" key={x.id} onClick={() => setId(x.id)} style={{ cursor: "pointer", font: "inherit", color: "inherit" }}><div className="grow"><b>{x.name}</b><small>{x.ultima ?? "Só mensagens de pagamento"}</small><small>{fdt(x.last_at)}{x.is_group ? " · grupo" : x.student_id ? " · aluno ou responsável" : ""}</small></div>{x.nao_lidas > 0 && <span className="badge">{x.nao_lidas}</span>}{x.humano ? <span className="tag bad">Responder</span> : x.parou ? <span className="tag mut">Não quer avisos</span> : pausada(x) ? <span className="tag warn">IA pausada</span> : null}</button>)}</div>
      : <Empty>Nenhuma conversa ainda. Quando alguém escrever para o chip da academia, aparece aqui.</Empty>; }}</Q>;
}

function Conversa({ c, onBack, reload }: { c: Row; onBack: () => void; reload: () => void }) {
  const { can } = useAuth(); const ed = can("avisos", "edit"); const [t, setT] = useState(""); const { busy, act } = useAct(); const fim = useRef<HTMLDivElement>(null);
  const q = useQ(() => (run(sb.from("zap_messages").select("*").eq("chat_id", c.id).order("created_at", { ascending: false }).limit(80)) as Promise<Row[]>).then((x) => x.reverse()), [c.id]); useRitmo(q.reload, 6000); const n = q.data?.length;
  useEffect(() => { fim.current?.scrollIntoView({ block: "nearest" }); }, [n]);
  useEffect(() => { if (ed && c.nao_lidas) sb.from("zap_chats").update({ nao_lidas: 0 }).eq("id", c.id).then(() => {}); }, [ed, c.id, c.nao_lidas]);
  const muda = (x: Row, ok: string) => act(async () => { await run(sb.from("zap_chats").update(x).eq("id", c.id)); await reload(); }, ok);
  const autor = (m: Row) => (m.autor === "contato" ? (c.is_group ? m.nome ?? "Alguém" : c.name) : m.autor === "ia" ? "IA" : m.autor === "sistema" ? "Aviso automático" : m.nome ?? "Equipe");
  return <><div className="row sp" style={{ marginBottom: 16 }}><div className="row"><button className="btn sm ico" onClick={onBack} aria-label="Voltar para as conversas"><ArrowLeft size={18} /></button><div><h2>{c.name}</h2>{c.phone && <small className="sub">+{c.phone}</small>}</div></div>
    <div className="row">{c.student_id && can("alunos") && <Link className="btn sm" to={`/alunos/${c.student_id}`}>Ver aluno</Link>}{ed && c.humano && <button className="btn sm" disabled={busy} onClick={() => muda({ humano: false }, "Marcado como resolvido.")}>Resolvido</button>}{ed && (pausada(c) ? <button className="btn sm" disabled={busy} onClick={() => muda({ ia: true, ia_volta_em: null }, "A IA voltou a responder aqui.")}>Ligar IA</button> : <button className="btn sm" disabled={busy} onClick={() => muda({ ia: false }, "A IA não responde mais aqui.")}>Desligar IA</button>)}</div></div>
    {c.ia && pausada(c) && <p className="sub" style={{ marginBottom: 12 }}>A equipe assumiu esta conversa. A IA volta em {fdt(c.ia_volta_em)}.</p>}
    <Q q={q}>{(d) => <div className="chat">{d.map((m) => <div key={m.id} className={"msg" + (m.autor === "contato" ? "" : " me")}><small className="sub" style={{ display: "block", marginBottom: 4 }}>{autor(m)} · {fdt(m.created_at)}{m.status === "pendente" ? " · enviando" : m.status === "erro" ? " · não foi enviada" : ""}</small>{m.body}</div>)}<div ref={fim} /></div>}</Q>
    {ed && <form className="row" style={{ position: "sticky", bottom: 12, marginTop: 18, flexWrap: "nowrap", background: "var(--bg)" }} onSubmit={async (e) => { e.preventDefault(); if (await act(() => run(sb.rpc("zap_enviar", { p_chat: c.id, p_texto: t })))) { setT(""); q.reload(); reload(); } }}><input className="grow" aria-label="Mensagem" placeholder="Responder pela academia" maxLength={4000} value={t} onChange={(e) => setT(e.target.value)} /><button className="btn pri ico" disabled={busy || !t.trim()} aria-label="Enviar"><ArrowUp size={20} /></button></form>}</>;
}

const AUTO: [string, string][] = [["aniversario", "Aniversariantes do dia"], ["sem_aula", "Amanhã não haverá aula"], ["graduacao", "Parabéns pela graduação"], ["aula", "Aulas de hoje"]];
function Grupos() {
  const { can } = useAuth(); const ed = can("avisos", "edit"); const { busy, act } = useAct();
  const q = useQ(async () => { const [g, c] = await Promise.all([run(sb.from("zap_groups").select("*").eq("present", true).order("active", { ascending: false }).order("name")) as Promise<Row[]>, run(sb.from("classes").select("id,name").eq("active", true).order("min_age")) as Promise<Row[]>]); return { g, c }; });
  const muda = (g: Row, x: Row, ok = "Salvo.") => act(async () => { await run(sb.from("zap_groups").update(x).eq("jid", g.jid)); await q.reload(); }, ok);
  return <Q q={q}>{(d) => d.g.length ? <><p className="sub" style={{ marginBottom: 14 }}>Ligue os grupos da academia. O robô ignora os outros e nunca manda cobrança em grupo.</p><div className="grid g2">{d.g.map((g) => <section className="card col" key={g.jid}><div className="row sp"><div><h2>{g.name}</h2><small className="sub">{pl(g.members, "pessoa")}</small></div>{ed && <button className={"btn sm" + (g.active ? "" : " pri")} disabled={busy} onClick={() => muda(g, { active: !g.active }, g.active ? "Grupo desligado." : "Grupo ligado.")}>{g.active ? "Desligar" : "Ligar grupo"}</button>}</div>
    {!g.can_send && <div className="note warn">Só administradores escrevem neste grupo. Coloque o chip como administrador.</div>}
    {g.active && <fieldset disabled={!ed || busy} className="col" style={{ border: 0, padding: 0, margin: 0, minWidth: 0 }}><Field label="Turma deste grupo"><select value={g.class_id ?? ""} onChange={(e) => muda(g, { class_id: e.target.value || null })}><option value="">Todas as turmas</option>{d.c.map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}</select></Field>
      <b>Mandar sozinho</b>{AUTO.map(([k, l]) => <label className="ck" key={k}><input type="checkbox" checked={g.kinds.includes(k)} onChange={(e) => muda(g, { kinds: e.target.checked ? [...g.kinds, k] : g.kinds.filter((x: string) => x !== k) })} />{l}</label>)}
      <b>Quando marcarem o chip no grupo</b><label className="ck"><input type="checkbox" checked={g.ia} onChange={(e) => muda(g, { ia: e.target.checked })} />A IA responde</label></fieldset>}</section>)}</div>
    <p className="sub" style={{ marginTop: 16 }}>Para mandar um aviso na hora, use <Link to="/avisos">Avisos e mensagens</Link> e marque "Grupo do WhatsApp".</p></> : <Empty>Nenhum grupo encontrado. Coloque o chip nos grupos da academia. Eles aparecem aqui em até 1 hora.</Empty>}</Q>;
}

function Conexao({ s, reload }: { s: Row; reload: () => void }) {
  const [img, setImg] = useState(""); const [tk, setTk] = useState(""); const [onde, setOnde] = useState("cel"); const cmd = tk && (onde === "cel" ? `curl -fsSL https://tatame-crm.pages.dev/robo/celular.sh | bash -s -- ${tk}` : `curl -fsSL https://tatame-crm.pages.dev/robo/instalar.sh | sudo bash -s -- ${tk}`); const [ask, setAsk] = useState(""); const { busy, act } = useAct();
  useEffect(() => { if (s.qr) QR.toDataURL(s.qr, { margin: 2, width: 300 }).then(setImg); else setImg(""); }, [s.qr]);
  const gera = async () => { setTk((await run(sb.rpc("robo_token"))) as string); reload(); };
  return <div className="grid g2"><section className="card col"><h2>{s.status === "conectado" && s.vivo ? "Chip ligado" : s.vivo ? "Ler o código" : s.instalado ? "Robô parado" : "Esperando a instalação"}</h2>
    {s.erro && <div className="note warn">{s.erro}</div>}
    {s.status === "conectado" && s.vivo ? <><p><b>{s.nome || "Chip da academia"}</b><br />+{s.numero}</p><p className="sub">Hoje: {pl(s.hoje, "mensagem enviada", "mensagens enviadas")}. Na fila: {s.fila}.</p><button className="btn" style={{ alignSelf: "start" }} onClick={() => setAsk("sair")}>Desconectar o chip</button></>
      : s.vivo ? (img ? <><img src={img} alt="Código para ligar o WhatsApp" width={300} height={300} style={{ background: "#fff", maxWidth: "100%" }} /><ol style={{ paddingLeft: 20 }}><li>No celular do chip, abra o WhatsApp.</li><li>Toque em Configurações e depois em Dispositivos conectados.</li><li>Toque em Conectar dispositivo e aponte para este código.</li></ol></> : <p className="sub">Preparando o código. Leva alguns segundos.</p>)
      : <p className="sub">{s.instalado ? `O aparelho não responde desde ${fdt(s.visto_em)}. Confira se está ligado e com internet. No celular, abra o Termux para religar.` : "Depois que a instalação terminar, o código para ler com o WhatsApp do chip aparece aqui sozinho."}</p>}</section>
    <section className="card col"><h2>Instalar o robô</h2><Seg value={onde} onChange={setOnde} opts={[["cel", "Celular Android (grátis)"], ["srv", "Servidor"]]} />
      {onde === "cel" ? <ol style={{ paddingLeft: 20, margin: 0 }}><li>Use o próprio celular do chip, na tomada e no Wi-Fi.</li><li>Instale o Termux pelo site <a href="https://f-droid.org/packages/com.termux/" target="_blank" rel="noreferrer">f-droid.org</a>. O da Play Store é outra versão.</li><li>Nas configurações do Android, em Apps, Termux, Bateria, escolha "Sem restrições".</li><li>Abra o CRM neste celular, gere o comando, copie, cole no Termux e aperte Enter.</li><li>Abra esta tela em outro aparelho para ler o código com o WhatsApp do chip.</li></ol> : <p className="sub">Use um servidor pequeno (VPS) ou um computador ligado o dia todo, com Ubuntu 24.04. Abra o terminal, cole o comando e aperte Enter.</p>}
      {cmd ? <><code style={{ wordBreak: "break-all", background: "var(--s3)", padding: 12, fontSize: 14 }}>{cmd}</code><button className="btn pri" style={{ alignSelf: "start" }} onClick={() => act(() => navigator.clipboard.writeText(cmd), "Comando copiado.")}><Copy size={17} />Copiar comando</button><p className="sub">O comando tem a senha do robô. Não mostre para ninguém. Ele aparece só agora; se perder, gere outro.</p></>
        : <button className="btn pri" style={{ alignSelf: "start" }} disabled={busy} onClick={() => (s.instalado ? setAsk("token") : act(gera))}>Gerar comando</button>}</section>
    {ask === "sair" && <Confirm title="Desconectar o chip?" text="Os avisos param até você ler o código de novo." action="Desconectar" onClose={() => setAsk("")} onYes={async () => { await run(sb.rpc("robo_desconectar")); reload(); }} />}
    {ask === "token" && <Confirm title="Gerar outro comando?" text="O robô instalado para de funcionar até você rodar o comando novo no aparelho." action="Gerar comando" onClose={() => setAsk("")} onYes={gera} />}</div>;
}

function Ajustes() {
  const [f, set] = useState<Row | null>(null); const { busy, act } = useAct(); const q = useQ(async () => { const v = ((await run(sb.from("settings").select("value").eq("key", "whatsapp").single())) as Row).value; set(v); return v as Row; });
  return <Q q={q}>{() => f && <form className="grid g2" onSubmit={(e) => { e.preventDefault(); act(async () => { const n = { ...f, inicio: Number(f.inicio), fim: Number(f.fim), por_dia: Number(f.por_dia) } as Row; if (!(n.inicio >= 0 && n.fim <= 24 && n.inicio < n.fim)) throw new Error("O horário final precisa ser depois do inicial."); if (!(n.por_dia >= 1 && n.por_dia <= 1000)) throw new Error("O limite por dia vai de 1 a 1000."); await run(sb.from("settings").update({ value: n }).eq("key", "whatsapp")); }, "Salvo."); }}>
    <section className="card col"><h2>Assistente de IA</h2><label className="ck"><input type="checkbox" checked={!!f.ia_privado} onChange={(e) => set({ ...f, ia_privado: e.target.checked })} />Responder no privado</label><label className="ck"><input type="checkbox" checked={!!f.ia_grupo} onChange={(e) => set({ ...f, ia_grupo: e.target.checked })} />Responder no grupo quando marcarem o chip</label><In o={f} set={set} k="apelido" label="Nome do assistente" required maxLength={40} />
      <Field label="O que a IA precisa saber" hint="Escreva o que não está no CRM. Ex.: aula experimental é gratuita, tem kimono para emprestar, tem estacionamento."><textarea rows={8} maxLength={4000} value={f.instrucoes ?? ""} onChange={(e) => set({ ...f, instrucoes: e.target.value })} /></Field><p className="sub">Ela já sabe turmas, horários, planos, endereço e calendário. Quando não souber, chama a equipe.</p></section>
    <section className="card col" style={{ alignSelf: "start" }}><h2>Horário dos avisos</h2><div className="form"><In o={f} set={set} k="inicio" label="Começa às (hora)" type="number" min={0} max={23} required /><In o={f} set={set} k="fim" label="Termina às (hora)" type="number" min={1} max={24} required /><In o={f} set={set} k="por_dia" label="Máximo de avisos por dia" type="number" min={1} max={1000} required w /></div><p className="sub">Os avisos saem um a um, com cerca de 1 minuto entre eles. Chip novo deve mandar até 50 por dia no começo; aumente aos poucos: isso diminui o risco de bloqueio. As respostas nas conversas saem a qualquer hora.</p><button className="btn pri" style={{ alignSelf: "start" }} disabled={busy}>Salvar</button></section></form>}</Q>;
}
