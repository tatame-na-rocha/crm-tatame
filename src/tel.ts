const DDD = new Set("11 12 13 14 15 16 17 18 19 21 22 24 27 28 31 32 33 34 35 37 38 41 42 43 44 45 46 47 48 49 51 53 54 55 61 62 63 64 65 66 67 68 69 71 73 74 75 77 79 81 82 83 84 85 86 87 88 89 91 92 93 94 95 96 97 98 99".split(" "));
const dig = (v?: string | null) => (v ?? "").replace(/\D/g, "");

/** escreve o telefone no formato (62) 99999-9999. Aceita colar com +55, espaços e traços. */
export function maskTel(raw?: string | null, prev = ""): string {
  if (/^\s*\+5?5?$/.test(raw ?? "")) return raw!.trim();
  let d = dig(raw).replace(/^0+/, "");
  // tira o 55 do Brasil sem confundir com o DDD 55 (RS) de quem digita um número a mais
  if (d.startsWith("55") && (/^\s*\+/.test(raw ?? "") || (d.length > 11 && dig(prev).length < 11))) d = d.slice(2);
  d = d.slice(0, 11); const c = d.length > 10 ? 7 : 6;
  return d.length < 3 ? (d ? `(${d}` : "") : `(${d.slice(0, 2)}) ${d.slice(2, c)}${d.length > c ? "-" + d.slice(c) : ""}`;
}
/** vazio quando está certo; senão, o que corrigir */
export function telErr(v?: string | null, fixo = false): string {
  const d = dig(maskTel(v)); if (!d && !v?.trim()) return "";
  if (d.length < 10) return "Número incompleto. Use o DDD e o número.";
  if (!DDD.has(d.slice(0, 2))) return `O DDD ${d.slice(0, 2)} não existe.`;
  if (/^(\d)\1+$/.test(d.slice(2))) return "Confira o número.";
  if (d.length === 11 ? d[2] === "9" : fixo && /[2-5]/.test(d[2])) return "";
  return fixo ? "Confira o número." : "O celular tem 9 números depois do DDD e começa com 9.";
}
/** para botões de salvar fora de um formulário */
export const checkTel = (v?: string | null, fixo = false) => { const e = telErr(v, fixo); if (e) throw new Error(e); };
