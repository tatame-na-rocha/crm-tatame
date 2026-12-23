# CRM Tatame na Rocha

Sistema da academia: alunos, presença com reconhecimento facial, graduação, financeiro, salários, documentos, calendário, avisos, aniversários, contatos do site e assistente com IA.

O aplicativo é um site estático (pasta `dist`). Os dados ficam no Supabase, projeto `tatame-na-rocha-crm`.

## 1. Publicar

O CRM está em https://tatame-crm.pages.dev (Cloudflare Pages, projeto `tatame-crm`).

Para publicar uma mudança: `npm ci`, `npm run build` e `node ferramentas/publicar.mjs`, com a variável `CLOUDFLARE_API_TOKEN` (permissão Páginas > Editar). Também dá para arrastar o conteúdo da pasta `dist` no painel da Cloudflare. O endereço precisa ser `https://`, senão o navegador não libera a câmera.

## 2. Ativar a conta do dono

1. Abra o CRM e crie uma conta comum (tipo aluno).
2. No menu, toque no seu nome (no celular: **Mais** e depois o seu nome). Em "Ativar como dono da academia", digite o código de ativação que você recebeu.
3. O código vale uma única vez. A conta passa a ser de professor sênior e ninguém consegue rebaixá-la.

## 3. Configurar antes de usar

- **Financeiro > Pix e lembretes:** chave Pix, nome do recebedor e mensagens de cobrança.
- **Configurações:** dados da academia e lembretes de aula.
- **Financeiro:** planos e preços. Nada é cobrado antes de você criar os planos.
- **Turmas:** confira professores e horários (vieram do seu site).
- **Graduação:** os critérios de tempo e aulas são sugestões iniciais. Ajuste conforme a academia.
- **Documentos:** os três modelos são rascunhos. Peça a um advogado para revisar antes de usar.
- **Acessos:** crie as contas da equipe.

## 4. Mensagens e IA (opcionais)

No painel do Supabase, em Edge Functions > Secrets, cadastre:

| Nome | Para quê | Custo |
|---|---|---|
| `GMAIL_USER`, `GMAIL_APP_PASSWORD` | enviar e-mails pelo Gmail da academia (senha de app do Google) | grátis, cerca de 500 por dia |
| `ANTHROPIC_API_KEY` | conversar com a IA | pago por uso |
| `WHATSAPP_TOKEN`, `WHATSAPP_PHONE_ID`, `WHATSAPP_TEMPLATE` | WhatsApp automático pela API oficial da Meta | pago por mensagem |

Sem o WhatsApp oficial, as mensagens ficam na fila e a equipe envia uma a uma por um botão. Sem a chave da IA, a página de IA continua mostrando a análise automática.

## 5. Ligar o site

A pasta `site-ligado` é uma cópia do site atual com uma linha a mais no fim do `index.html` e o arquivo `assets/site.js`. Ela conta acessos e cliques no WhatsApp e registra no CRM quem preenche o formulário. Não usa cookies.

## Quem pode o quê

| Conta | Acesso |
|---|---|
| Professor sênior | tudo, inclusive conceder acessos |
| Professor | tudo, menos financeiro e salários |
| Financeiro | vê tudo, altera só financeiro e salários |
| Funcionário | alunos, presença, calendário, avisos, documentos e site |
| Aluno adulto | só os próprios dados |
| Responsável | só os alunos vinculados a ele |

## Para quem for mexer no código

`npm install`, `npm run dev`, `npm run build`. `npm test` confere as permissões num Postgres local. O banco está em `supabase/migrations` e as funções em `supabase/functions` (publicar com `verify_jwt` desligado: elas conferem o acesso por dentro). Em `private.secrets` ficam `url` (endereço do projeto) e `owner_hash` (SHA-256 do código do dono).
