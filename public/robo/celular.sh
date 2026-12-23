#!/bin/bash
# Instala o robô do WhatsApp num celular Android, dentro do aplicativo Termux. O comando completo, com o token, está em WhatsApp, Conexão, no CRM.
# Rodar de novo atualiza e troca o token, sem perder a conexão do chip.
{ # as chaves fazem o bash ler o arquivo inteiro antes de começar
set -euo pipefail
ORIGEM="${ORIGEM:-https://tatame-crm.pages.dev/robo}"; PASTA="$HOME/robo-tatame"; TOKEN="${1:-}"
case "${PREFIX:-}" in *com.termux*) ;; *) echo "Este comando é para o aplicativo Termux, no celular Android."; exit 1;; esac
[[ "$TOKEN" =~ ^[0-9a-f]{64}$ ]] || { echo "Token inválido. Copie o comando de novo no CRM."; exit 1; }
command -v termux-wake-lock >/dev/null && termux-wake-lock || true
if ! command -v node >/dev/null || ! command -v npm >/dev/null; then
  echo "Preparando o celular. Leva alguns minutos, deixe esta tela aberta..."
  { pkg update -y && pkg upgrade -y -o Dpkg::Options::=--force-confnew && pkg install -y nodejs-lts; } </dev/null >"$HOME/robo-instalacao.txt" 2>&1 || { tail -5 "$HOME/robo-instalacao.txt"; echo "Não deu certo. Confira a internet e cole o comando de novo."; exit 1; }
fi
mkdir -p "$PASTA/app" "$PASTA/sessao"; chmod 700 "$PASTA" "$PASTA/sessao"
cat > "$PASTA/atualizar.sh" <<A
# baixa a versão publicada no CRM; se algo falhar, a atual continua rodando
set -euo pipefail; N="$PASTA/novo"; rm -rf "\$N"; mkdir "\$N"; cd "\$N"
for f in robo.mjs package.json package-lock.json; do curl -fsSL "$ORIGEM/\$f" -o \$f; done
if [ -d "$PASTA/app/node_modules" ] && [ "\$(cat robo.mjs package-lock.json | sha256sum)" = "\$(cat "$PASTA/app/robo.mjs" "$PASTA/app/package-lock.json" | sha256sum)" ]; then rm -rf "\$N"; exit 0; fi
npm ci --omit=dev --ignore-scripts --no-audit --no-fund --silent </dev/null; node --check robo.mjs
rm -rf "$PASTA/antigo"; mv "$PASTA/app" "$PASTA/antigo"; mv "\$N" "$PASTA/app"
A
cat > "$PASTA/vigia.sh" <<V
# mantém o robô ligado, religa se cair e procura atualização uma vez por dia
echo \$\$ > "$PASTA/vigia.pid"; trap 'kill \$F 2>/dev/null; exit 0' TERM INT; F=
command -v termux-wake-lock >/dev/null && termux-wake-lock
while true; do
  bash "$PASTA/atualizar.sh" >/dev/null 2>&1 || true
  set -a; . "$PASTA/robo.env"; set +a; cd "$PASTA/app"
  timeout 86400 node robo.mjs > "$PASTA/robo.log" 2>&1 & F=\$!; wait \$F; sleep 10
done
V
cat > "$PASTA/ligar.sh" <<L
# liga o robô, se ainda não estiver ligado
P=\$(cat "$PASTA/vigia.pid" 2>/dev/null || true)
if [ -n "\$P" ] && kill -0 "\$P" 2>/dev/null && grep -q vigia.sh "/proc/\$P/cmdline" 2>/dev/null; then echo "O robô do WhatsApp já está ligado."; exit 0; fi
setsid nohup bash "$PASTA/vigia.sh" >/dev/null 2>&1 </dev/null & 
echo "Robô do WhatsApp ligado."
L
echo "Baixando o robô..."; bash "$PASTA/atualizar.sh"
(umask 077; printf 'ROBO_TOKEN=%s\nROBO_SESSAO="%s/sessao"\n' "$TOKEN" "$PASTA" > "$PASTA/robo.env")
# abrir o Termux liga o robô; com o Termux:Boot instalado, liga sozinho quando o celular reinicia
touch "$HOME/.bashrc"; grep -q robo-tatame/ligar.sh "$HOME/.bashrc" || echo 'bash "$HOME/robo-tatame/ligar.sh"' >> "$HOME/.bashrc"
mkdir -p "$HOME/.termux/boot"; printf '#!%s/bin/sh\nbash "$HOME/robo-tatame/ligar.sh"\n' "$PREFIX" > "$HOME/.termux/boot/robo"; chmod 700 "$HOME/.termux/boot/robo"
P=$(cat "$PASTA/vigia.pid" 2>/dev/null || true); if [ -n "$P" ] && grep -q vigia.sh "/proc/$P/cmdline" 2>/dev/null; then kill "$P"; sleep 2; fi
bash "$PASTA/ligar.sh"
echo; echo "Pronto! Volte ao CRM, em WhatsApp, Conexão, e leia o código com o WhatsApp do chip."
echo "Deixe o celular na tomada e não feche o Termux."
exit 0
}
