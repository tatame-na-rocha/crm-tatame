#!/bin/bash
# Instala o robô do WhatsApp num servidor Ubuntu ou Debian. O comando completo, com o token, está em WhatsApp, Conexão, no CRM.
# Rodar de novo atualiza e troca o token, sem perder a conexão do chip.
{ # as chaves fazem o bash ler o arquivo inteiro antes de começar
set -euo pipefail
ORIGEM="${ORIGEM:-https://tatame-crm.pages.dev/robo}"; PASTA=/opt/robo-tatame; TOKEN="${1:-}"; NODE=v22.24.0
[ "$(id -u)" = 0 ] || { echo "Entre como root ou ponha sudo na frente do comando."; exit 1; }
[[ "$TOKEN" =~ ^[0-9a-f]{64}$ ]] || { echo "Token inválido. Copie o comando de novo no CRM."; exit 1; }
command -v systemctl >/dev/null || { echo "Este servidor não serve: precisa ser Ubuntu ou Debian."; exit 1; }
echo "Preparando o servidor..."
command -v curl >/dev/null && command -v xz >/dev/null || { apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl ca-certificates xz-utils >/dev/null; }
case "$(uname -m)" in x86_64) A=x64;; aarch64) A=arm64;; *) echo "Processador não suportado."; exit 1;; esac
id robo >/dev/null 2>&1 || useradd --system --home-dir $PASTA --shell /usr/sbin/nologin robo
mkdir -p $PASTA/app $PASTA/sessao
if [ "$($PASTA/node/bin/node -v 2>/dev/null || true)" != "$NODE" ]; then
  T=$(mktemp -d); F=node-$NODE-linux-$A.tar.xz
  curl -fsSL "https://nodejs.org/dist/$NODE/$F" -o "$T/$F"; curl -fsSL "https://nodejs.org/dist/$NODE/SHASUMS256.txt" -o "$T/S"
  (cd "$T" && grep " $F\$" S | sha256sum -c --quiet -) || { echo "O download veio com defeito. Rode de novo."; exit 1; }
  rm -rf $PASTA/node; mkdir $PASTA/node; tar -xJf "$T/$F" -C $PASTA/node --strip-components=1; rm -rf "$T"
fi
cat > $PASTA/atualizar.sh <<A
#!/bin/bash
# baixa a versão publicada no CRM; se algo falhar, a atual continua rodando
set -euo pipefail; export PATH=$PASTA/node/bin:\$PATH; N=$PASTA/novo; rm -rf \$N; mkdir \$N; cd \$N
for f in robo.mjs nucleo.mjs package.json package-lock.json; do curl -fsSL "$ORIGEM/\$f" -o \$f; done
if [ -d $PASTA/app/node_modules ] && cat robo.mjs nucleo.mjs package-lock.json | cmp -s - <(cat $PASTA/app/robo.mjs $PASTA/app/nucleo.mjs $PASTA/app/package-lock.json); then rm -rf \$N; exit 0; fi
npm ci --omit=dev --ignore-scripts --no-audit --no-fund --silent; node --check robo.mjs
rm -rf $PASTA/antigo; mv $PASTA/app $PASTA/antigo; mv \$N $PASTA/app; systemctl try-restart robo-tatame
A
chmod 700 $PASTA/atualizar.sh; echo "Baixando o robô..."; $PASTA/atualizar.sh
(umask 077; printf 'ROBO_TOKEN=%s\nROBO_SESSAO=%s/sessao\n' "$TOKEN" "$PASTA" > $PASTA/robo.env)
chown -R robo: $PASTA/sessao; chmod 700 $PASTA/sessao
cat > /etc/systemd/system/robo-tatame.service <<U
[Unit]
Description=Robo do WhatsApp do CRM
After=network-online.target
Wants=network-online.target
[Service]
User=robo
WorkingDirectory=$PASTA/app
EnvironmentFile=$PASTA/robo.env
ExecStart=$PASTA/node/bin/node robo.mjs
Restart=always
RestartSec=10
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadWritePaths=$PASTA/sessao
[Install]
WantedBy=multi-user.target
U
cat > /etc/systemd/system/robo-tatame-atualizar.service <<U
[Unit]
Description=Atualiza o robo do WhatsApp
[Service]
Type=oneshot
ExecStart=$PASTA/atualizar.sh
U
cat > /etc/systemd/system/robo-tatame-atualizar.timer <<U
[Unit]
Description=Procura atualizacao do robo todo dia de madrugada
[Timer]
OnCalendar=*-*-* 07:00:00 UTC
RandomizedDelaySec=1h
Persistent=true
[Install]
WantedBy=timers.target
U
systemctl daemon-reload; systemctl enable -q --now robo-tatame-atualizar.timer; systemctl enable -q robo-tatame; systemctl restart robo-tatame
echo; echo "Pronto! Volte ao CRM, em WhatsApp, Conexão, e leia o código com o celular do chip."
exit 0
}
