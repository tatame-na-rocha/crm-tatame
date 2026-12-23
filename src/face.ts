// Reconhecimento facial no próprio aparelho: a imagem da câmera não sai daqui.
// O banco guarda só 128 medidas por captura, nunca o vídeo.
import type * as FaceApi from "@vladmandic/face-api";
let api: typeof FaceApi | null = null, loading: Promise<typeof FaceApi> | null = null;
export function loadFaces() {
  return (loading ??= (async () => {
    const f = await import("@vladmandic/face-api"); const base = new URL("./models", document.baseURI).href;
    await Promise.all([f.nets.ssdMobilenetv1.loadFromUri(base), f.nets.faceLandmark68Net.loadFromUri(base), f.nets.faceRecognitionNet.loadFromUri(base)]);
    return (api = f);
  })().catch((e) => { loading = null; throw e; }));
}
export type Face = { d: number[]; box: { x: number; y: number; width: number; height: number }; score: number; yaw: number };
export async function detect(src: HTMLVideoElement | HTMLCanvasElement, min = 0.5): Promise<Face[]> {
  const f = api ?? (await loadFaces());
  // congela o quadro: o cálculo tem várias etapas e o vídeo não pode andar entre elas
  if (src instanceof HTMLVideoElement) { const c = document.createElement("canvas"); c.width = src.videoWidth; c.height = src.videoHeight; c.getContext("2d")!.drawImage(src, 0, 0); src = c; }
  const r = await f.detectAllFaces(src, new f.SsdMobilenetv1Options({ minConfidence: min, maxResults: 40 })).withFaceLandmarks().withFaceDescriptors();
  return r.map((x) => {
    // rotação aproximada: posição do nariz entre as laterais do rosto (0 = de frente)
    const p = x.landmarks.positions, l = p[0].x, rr = p[16].x, n = p[30].x;
    return { d: Array.from(x.descriptor), box: x.detection.box, score: x.detection.score, yaw: ((n - l) / Math.max(1, rr - l) - 0.5) * 2 };
  }).sort((a, b) => b.box.width - a.box.width);
}
export type Known = { id: string; ds: number[][] };
export type Match = { id: string | null; dist: number; sure: boolean };
export const dist = (a: number[], b: number[]) => { let s = 0; for (let i = 0; i < 128; i++) { const d = a[i] - b[i]; s += d * d; } return Math.sqrt(s); };
/** compara com todos; só confirma se for parecido o bastante E claramente mais parecido que o segundo colocado */
export function match(d: number[], known: Known[], limit: number): Match {
  let best: string | null = null, b = 9, second = 9;
  for (const k of known) { const v = Math.min(...k.ds.map((x) => dist(d, x))); if (v < b) { second = b; b = v; best = k.id; } else if (v < second) second = v; }
  if (b > limit + 0.1) return { id: null, dist: b, sure: false };
  return { id: best, dist: b, sure: b <= limit && second - b >= 0.05 };
}
