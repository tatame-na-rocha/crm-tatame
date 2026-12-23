import { useEffect, useState } from "react";
import { ImageUp } from "lucide-react";
import { age, fdate, photoUrl, pl, run, sb, today, uploadPhoto, useQ, type Row } from "../lib";
import { Belt, Field, Head, In, Sel, useAct } from "../ui";

const ATIV: [string, string][] = [["", "Escolha"], ["Treinando atualmente", "Estou treinando"], ["Parado há menos de 6 meses", "Parei há menos de 6 meses"], ["Parado de 6 meses a 1 ano", "Parei de 6 meses a 1 ano"], ["Parado de 1 a 2 anos", "Parei de 1 a 2 anos"], ["Parado há mais de 2 anos", "Parei há mais de 2 anos"]];
const STYLE: [string, string][] = [["", "Escolha"], ["Com kimono", "Com kimono"], ["Sem kimono (No-Gi)", "Sem kimono (No-Gi)"], ["Com e sem kimono", "Com e sem kimono"]];

/** depois do cadastro: já treinou? qual faixa e de qual academia? */
export function Historico({ acc, resp, embed, onDone }: { acc: Row; resp: boolean; embed?: boolean; onDone: () => Promise<void> }) {
  const h = (acc.historico ?? {}) as Row; const a = age(acc.nascimento) ?? 18; const { busy, act } = useAct();
  const belts = useQ(() => run(sb.from("belt_rules").select("*").order("ord")) as Promise<Row[]>);
  const [t, setT] = useState<boolean | null>(h.trained ?? null), [f, set] = useState<Row>({ belt: "", degree: 0, ...h }), [file, setFile] = useState<File | null>(null);
  const opts = (belts.data ?? []).filter((b) => (a >= 18 ? !b.kids : b.min_age <= a)); const b = belts.data?.find((x) => x.id === f.belt); const p = { o: f, set };
  const q = (eu: string, ele: string) => (resp ? ele : eu);
  const send = (e: React.FormEvent) => { e.preventDefault(); act(async () => { const proof = t && file ? await uploadPhoto(`${acc.student_id}/grad`, file, 1400) : f.proof_path; await run(sb.rpc("save_history", { p_student: acc.student_id, p: { ...f, trained: t, proof_path: proof } })); await onDone(); }, "Respostas enviadas. Um professor vai conferir."); };
  return <>{!embed && <Head title="Experiência no jiu-jitsu" sub={`Última etapa do cadastro de ${acc.nome}. Depois é só esperar a aprovação do professor.`} />}
    <form className={"exp " + (embed ? "col" : "card col")} style={embed ? undefined : { maxWidth: 760 }} onSubmit={send}>
      <h3>{q("Você já treinou jiu-jitsu?", `${acc.nome} já treinou jiu-jitsu?`)}</h3>
      <div className="pick duo"><button type="button" className={t === false ? "on" : ""} aria-pressed={t === false} onClick={() => setT(false)}><b>{q("Nunca treinei", "Nunca treinou")}</b><small>Vai começar na faixa branca</small></button><button type="button" className={t ? "on" : ""} aria-pressed={!!t} onClick={() => setT(true)}><b>{q("Já treinei", "Já treinou")}</b><small>Aqui ou em outra academia</small></button></div>
      {t && <><h3>Última faixa</h3>{b && <Belt lg color={b.color} stripe={b.stripe} degree={Number(f.degree)} name={b.name} />}
        <div className="form"><Sel o={f} set={(x) => set({ ...x, degree: x.belt !== f.belt ? 0 : x.degree })} k="belt" label="Faixa atual" required opts={[["", "Escolha a faixa"], ...opts.map((x): [string, string] => [x.id, x.name])]} /><Sel {...p} k="degree" label="Graus" opts={Array.from({ length: (b?.max_degree ?? 4) + 1 }, (_, i): [string, string] => [String(i), i ? pl(i, "grau") : "Sem grau"])} />
          <In {...p} k="belt_date" label="Data da última graduação" type="date" required min={acc.nascimento} max={today()} hint="Se não lembrar o dia, coloque uma data aproximada" /><In {...p} k="professor" label="Professor que graduou" required minLength={3} /></div>
        <h3>Academia da última faixa</h3><div className="form"><In {...p} k="academy" label="Nome da academia ou equipe" w required minLength={2} /><In {...p} k="city" label="Cidade e estado" placeholder="Goiânia, GO" /><In {...p} k="contact" label="Telefone ou Instagram da academia" hint="Ajuda o professor a conferir a faixa" /></div>
        <h3>Treinos</h3><div className="form"><In {...p} k="start_year" label="Ano em que começou" type="number" inputMode="numeric" min={new Date(acc.nascimento).getFullYear()} max={new Date().getFullYear()} /><Sel {...p} k="activity" label="Situação hoje" opts={ATIV} /><Sel {...p} k="style" label="Como treinava" opts={STYLE} /><label className="f w">Campeonatos e resultados<textarea value={f.competitions ?? ""} onChange={(e) => set({ ...f, competitions: e.target.value })} placeholder="Deixe em branco se nunca competiu" /></label></div>
        <h3>Comprovante</h3><p className="sub">Foto do certificado, da faixa ou do dia da graduação. É opcional, mas agiliza a aprovação.</p><div className="row"><label className="btn"><ImageUp size={18} />{file || f.proof_path ? "Trocar foto" : "Escolher foto"}<input type="file" accept="image/*" className="vh" onChange={(e) => setFile(e.target.files?.[0] ?? null)} /></label>{(file || f.proof_path) && <span className="sub">{file?.name ?? "Foto já enviada"}</span>}</div></>}
      {t !== null && <><h3>Para conhecer melhor</h3><div className="form"><In {...p} k="other_arts" label="Outras lutas que já praticou" placeholder="Judô, muay thai, wrestling" w /><Field label={q("O que você busca no jiu-jitsu?", "O que buscam no jiu-jitsu?")} w><textarea value={f.goal ?? ""} onChange={(e) => set({ ...f, goal: e.target.value })} /></Field></div>
        <div className="row"><button className="btn pri" disabled={busy}>{busy ? "Enviando…" : "Enviar para aprovação"}</button></div></>}
    </form></>;
}

/** o que a pessoa informou, para o professor conferir */
export function ExperienciaCard({ h, belts, children }: { h: Row; belts: Row[]; children?: React.ReactNode }) {
  const b = belts.find((x) => x.id === h.belt); const [url, setUrl] = useState<string | null>(null);
  useEffect(() => { let on = true; setUrl(null); if (h.proof_path) photoUrl(h.proof_path).then((u) => on && setUrl(u)); return () => { on = false; }; }, [h.proof_path]);
  const rows: [string, unknown][] = h.trained ? [["Academia", [h.academy, h.city].filter(Boolean).join(", ")], ["Professor", h.professor], ["Última graduação", fdate(h.belt_date)], ["Contato da academia", h.contact], ["Começou em", h.start_year], ["Situação", h.activity], ["Como treinava", h.style], ["Campeonatos", h.competitions], ["Outras lutas", h.other_arts], ["Objetivo", h.goal]] : [["Outras lutas", h.other_arts], ["Objetivo", h.goal]];
  return <section className="card"><div className="row sp" style={{ marginBottom: 12 }}><h2>Experiência informada</h2>{h.trained && <span className={"tag " + (h.reviewed_at ? "good" : "warn")}>{h.reviewed_at ? "Faixa conferida" : "Faixa para conferir"}</span>}</div>
    {h.trained ? b && <div className="row" style={{ marginBottom: 14 }}><Belt color={b.color} stripe={b.stripe} degree={h.degree} name={b.name} /><b>{b.name}, {h.degree ? pl(h.degree, "grau") : "sem grau"}</b></div> : <p style={{ marginBottom: 10 }}>Nunca treinou jiu-jitsu.</p>}
    <dl className="kv">{rows.filter((r) => r[1]).map(([k, v]) => <div key={k} style={{ display: "contents" }}><dt>{k}</dt><dd style={{ whiteSpace: "pre-line" }}>{String(v)}</dd></div>)}</dl>
    {url && <a href={url} target="_blank" rel="noreferrer" style={{ display: "inline-block", marginTop: 14 }}><img src={url} alt="Comprovante da graduação" style={{ maxHeight: 220, maxWidth: "100%", display: "block" }} /></a>}{children}</section>;
}
