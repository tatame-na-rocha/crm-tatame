import { useEffect, useRef, useState } from "react";
import { Camera, Check } from "lucide-react";
import { detect, dist, loadFaces } from "./face";
import { run, sb, uploadPhoto, errMsg, type Row } from "./lib";
import { useAct } from "./ui";
import { useAuth } from "./auth";

export function useCamera(on: boolean, facing: "user" | "environment" = "user") {
  const ref = useRef<HTMLVideoElement>(null); const [err, setErr] = useState(""); const [ready, setReady] = useState(false);
  useEffect(() => {
    if (!on) return; let st: MediaStream | undefined, dead = false; setErr(""); setReady(false);
    (async () => { try {
      if (!navigator.mediaDevices) throw new Error("https");
      st = await navigator.mediaDevices.getUserMedia({ video: { facingMode: facing, width: { ideal: 1280 }, height: { ideal: 960 } }, audio: false });
      if (dead) return st.getTracks().forEach((t) => t.stop()); const v = ref.current!; v.srcObject = st; await v.play(); setReady(true);
    } catch (e) { const n = (e as Error).name; if (!dead) setErr(n === "NotAllowedError" ? "Permita o uso da câmera no navegador e tente de novo." : n === "NotFoundError" ? "Nenhuma câmera encontrada neste aparelho." : "Não foi possível abrir a câmera. O endereço precisa ser https."); } })();
    return () => { dead = true; st?.getTracks().forEach((t) => t.stop()); };
  }, [on, facing]);
  return { ref, err, ready };
}

const STEPS = [{ t: "Olhe de frente para a câmera", ok: (y: number) => Math.abs(y) < 0.22 }, { t: "Vire o rosto um pouco para um lado", ok: (y: number) => Math.abs(y) > 0.2 && Math.abs(y) < 0.75 }, { t: "Agora vire para o outro lado", ok: (y: number, y1: number) => Math.abs(y) > 0.2 && Math.abs(y) < 0.75 && Math.sign(y) !== Math.sign(y1) }];

export default function FaceEnroll({ student, consentName, onDone }: { student: Row; consentName: string; onDone: () => void }) {
  const [name, setName] = useState(consentName); const [agree, setAgree] = useState(false); const [on, setOn] = useState(false);
  const [msg, setMsg] = useState("Preparando o reconhecimento…"); const [n, setN] = useState(0); const { ref, err, ready } = useCamera(on); const { act } = useAct(); const { staff } = useAuth();
  useEffect(() => {
    if (!ready) return; let stop = false; const ds: number[][] = []; let first = 0, front: Blob | null = null, hold = 0;
    (async () => { try {
      await loadFaces();
      while (!stop && ds.length < STEPS.length) {
        const f = await detect(ref.current!, 0.6); if (stop) return; const s = STEPS[ds.length], vw = ref.current!.videoWidth;
        if (!f.length) setMsg("Não estou vendo nenhum rosto. Procure um lugar claro."); else if (f.length > 1 && f[1].box.width > f[0].box.width * 0.5) setMsg("Deixe só uma pessoa na frente da câmera."); else if (f[0].box.width < vw * 0.14) setMsg("Chegue mais perto da câmera.");
        else if (ds.length && dist(f[0].d, ds[0]) > 0.6) { setMsg("As três fotos precisam ser da mesma pessoa."); hold = 0; }
        else if (!s.ok(f[0].yaw, first)) { setMsg(s.t); hold = 0; } else if (++hold < 2 && ds.length === 0) setMsg("Isso, fique parado…");
        else { if (ds.length === 0) { const c = document.createElement("canvas"), b = f[0].box, z = Math.max(b.width, b.height) * 1.7; c.width = c.height = 480; c.getContext("2d")!.drawImage(ref.current!, b.x + b.width / 2 - z / 2, b.y + b.height / 2 - z / 2, z, z, 0, 0, 480, 480); front = await new Promise((r) => c.toBlob(r, "image/jpeg", 0.88)); }
          if (ds.length === 1) first = f[0].yaw; ds.push(f[0].d); hold = 0; setN(ds.length); }
        await new Promise((r) => setTimeout(r, 120));
      }
      if (stop) return; setMsg("Salvando…");
      if (await act(async () => { await run(sb.rpc("save_face", { p_student: student.id, p_descriptors: ds, p_consent_by: name })); if (!student.photo_path && front) { const p = await uploadPhoto(student.id, front); await (!staff ? run(sb.rpc("update_my_student", { p_student: student.id, p: { photo_path: p } })) : run(sb.from("students").update({ photo_path: p }).eq("id", student.id))); } }, "Rosto cadastrado!")) onDone(); else setOn(false);
    } catch (e) { if (!stop) setMsg("Erro no reconhecimento: " + errMsg(e)); } })();
    return () => { stop = true; };
  }, [ready]); // eslint-disable-line
  if (!on) return <div className="col">
    <p>O sistema guarda apenas as medidas do rosto de <b>{student.full_name}</b>, usadas só para marcar presença. É opcional e pode ser apagado quando quiser.</p>
    <label className="f">Quem está autorizando (aluno ou responsável)<input value={name} onChange={(e) => setName(e.target.value)} /></label>
    <label className="ck"><input type="checkbox" checked={agree} onChange={(e) => setAgree(e.target.checked)} />Autorizo o uso do reconhecimento facial para marcar presença nas aulas.</label>
    <button className="btn pri" disabled={!agree || name.trim().length < 3} onClick={() => { setN(0); setOn(true); }}><Camera size={18} />Abrir câmera</button></div>;
  return <div className="col"><div className="cam"><video ref={ref} playsInline muted className="mir" /><div className="msg">{err || msg}</div></div>
    <div className="row">{STEPS.map((_, i) => <span key={i} className={"tag " + (i < n ? "good" : "mut")}>{i < n && <Check size={14} />}Foto {i + 1}</span>)}<button className="btn sm" style={{ marginLeft: "auto" }} onClick={() => setOn(false)}>Cancelar</button></div></div>;
}
