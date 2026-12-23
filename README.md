# CRM Tatame na Rocha

Sistema da academia: alunos, presença com reconhecimento facial, graduação, financeiro, salários, documentos, calendário, avisos, aniversários, contatos do site e assistente com IA.

O aplicativo é um site estático (pasta `dist`). Os dados ficam no Supabase, projeto `tatame-na-rocha-crm`.

## 1. Publicar

O CRM está em https://tatame-crm.pages.dev (Cloudflare Pages, projeto `tatame-crm`).

Para publicar uma mudança: `npm ci`, `npm run build` e `node ferramentas/publicar.mjs`, com a variável `CLOUDFLARE_API_TOKEN` (permissão Páginas > Editar). Também dá para arrastar o conteúdo da pasta `dist` no painel da Cloudflare. O endereço precisa ser `https://`, senão o navegador não libera a câmera.

## 2. Ativar a conta do dono

1. Abra o CRM e crie uma conta comum (tipo aluno).
2. No menu, toque no seu nome (no celular: **Mais** e depois o seu nome). Em "Ativar como dono da academia", digite o código de ativação que você recebeu.
3. O código vale uma única vez. A conta passa a ser do proprietário, com acesso a tudo, e ninguém consegue rebaixá-la.

### Dono, professor ou funcionário que também treina

A mesma conta serve para as duas coisas. No topo do menu, **Sou aluno** abre a ficha de aluno (na primeira vez, o cadastro e a pergunta sobre a faixa) e **Gestão** volta para a administração. A ficha passa por aprovação e aparece na lista, na presença, na graduação e nas cobranças como a de qualquer aluno.

## Autorização das contas dos alunos

A conta de aluno ou responsável só abre depois que um professor autoriza. Até lá, a pessoa vê apenas a tela "Aguardando autorização". Os pedidos ficam em **Alunos > Para aprovar**: aprovar a matrícula já libera a conta, e quem entrou com o código da academia aparece como "Conta para autorizar". Para tirar o acesso depois, abra o aluno, aba **Dados e acesso**, e toque em **Bloquear acesso**. Só professor e professor sênior autorizam.

Logo depois do cadastro, a pessoa responde se já treinou jiu-jitsu: faixa, graus, data da última graduação, professor, academia de origem e, se quiser, a foto do certificado. Ao aprovar, o professor confirma ou corrige a faixa. Só a faixa conferida vai para a ficha e para o histórico.

### Professor sênior, professores e administrativo

Em **Acessos > Nova conta da equipe**, o proprietário cria o professor sênior. O professor sênior cria as contas de professor e de administrativo (quem cuida do financeiro). Para promover um aluno, abra a ficha dele, aba **Dados e acesso**, e toque em **Promover a professor**: ele continua com a ficha de aluno.

Para a equipe, o proprietário aparece nas telas como um aluno comum. Só ele vê a marca de proprietário. O que ele altera nos dados da academia continua no registro de alterações com o nome dele.

A pessoa pode entrar com um usuário simples e a senha provisória. No primeiro acesso ela é obrigada a informar nome completo, celular, nascimento, faixa, e-mail e uma senha nova. Até lá, o banco não mostra nada para essa conta.

Todo professor que não é sênior também tem ficha de aluno, criada junto com a conta. A equipe marca a presença dele como a de qualquer aluno, mas só o professor sênior muda a faixa. Na faixa preta dá para informar os graus e a ponteira fechada.

### Quem já treinava aqui antes do sistema

No cadastro, a pessoa escolhe **Já sou aluno da academia** e informa faixa, graus, datas, desde quando treina e quantas aulas faz por semana. Na ficha do aluno, **Editar faixa, tempo e frequência** corrige tudo isso a qualquer momento. As aulas de antes do sistema são estimadas (semanas x aulas por semana), aparecem marcadas como estimadas e entram na conta da próxima graduação junto com as presenças registradas.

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
| `OPENAI_API_KEY` | conversar com a IA (modelo `gpt-5.4-mini`; troque com `OPENAI_MODEL`) | pago por uso |
| `WHATSAPP_TOKEN`, `WHATSAPP_PHONE_ID`, `WHATSAPP_TEMPLATE` | WhatsApp automático pela API oficial da Meta | pago por mensagem |

### Planos por idade

Cada plano pode ter idade mínima e máxima. O aluno vê o valor ao se cadastrar e, quando é aprovado, entra sozinho no plano da idade dele, com o vencimento definido em Financeiro > Pix e lembretes. O financeiro recebe um aviso para ajustar bolsa ou desconto. Quem faz aniversário e sai da faixa aparece no Financeiro para trocar de plano: a troca nunca é automática.

### WhatsApp da academia

O robô roda na nuvem do próprio Supabase (função `robo`), ligado a um chip separado pelos "Dispositivos conectados". O banco acorda a função (`private.robo_acorda`), ela fica conectada por cerca de 2 minutos, entrega o que está na fila, devolve o que chega e passa a vez. De madrugada confere a cada 10 minutos. A sessão do chip fica em `private.robo_sessao`, e cada rodada recebe um token novo. A função `whatsapp` guarda a conversa e responde com IA. Não é a API oficial: o WhatsApp pode bloquear o número, por isso nunca use o número principal.

Para não gastar o limite gratuito que mantém o CRM no ar, `private.robo_cheio` para o robô em 800 rodadas ou 5 mil mensagens recebidas por dia. Se ele ficar 30 minutos sem responder, a gestão recebe um aviso.

Para conectar: WhatsApp > Conexão > Conectar o chip.

Reserva, caso um dia seja preciso tirar o robô da nuvem: `public/robo/instalar.sh` instala o mesmo robô num servidor Ubuntu, em `/opt/robo-tatame`. O token vem de `robo_token()`, que também desliga o da nuvem. O miolo (`supabase/functions/robo/nucleo.mjs`) é o mesmo nos dois.

Cobrança nunca vai para grupo (regra no banco). A IA não recebe valores devidos nem Pix: quando alguém pergunta, o banco manda a mensagem de cobrança só para o número cadastrado. As mensagens ficam guardadas por 180 dias.

### Taxa de graduação

Em Financeiro > Taxa de faixa ficam os valores por faixa e por grau, quem está perto de graduar, os isentos e as taxas pagas. A cobrança usa o mesmo Pix, lembretes e comprovante da mensalidade. Isentar não avisa o aluno e pode virar cobrança depois. A opção de cobrar sozinho quando o aluno está perto vem desligada, para não estragar surpresa. Só quem tem acesso ao financeiro vê isso; quando um professor sem esse acesso gradua alguém, o financeiro recebe um aviso.

### Comprovantes

O aluno envia o comprovante em Pagamentos e a função `comprovante` o lê com a OpenAI (modelo `gpt-5.4`; troque com `OPENAI_MODEL_COMPROVANTE`). A IA só transcreve. Quem decide são as regras do banco (`proof_apply`): Pix concluído, não agendado, valor igual ao devido, recebedor igual ao cadastrado em Pix, data depois da cobrança, ID do Pix válido e com a mesma data, nunca usado em outra cobrança e sem sinal de edição. Se algo não bate, vai para "Para conferir". Um comprovante forjado com perfeição só se descobre no extrato: confira de vez em quando as baixas marcadas como "Automática".

Sem o WhatsApp oficial, as mensagens ficam na fila e a equipe envia uma a uma por um botão. Sem a chave da IA, a página de IA continua mostrando a análise automática.

### Cópia de segurança
Toda madrugada (3h17) a função `copia` guarda os dados num arquivo compactado na área privada `copias`, e confere se ele abre. Ficam as 14 últimas cópias e a primeira de cada mês, por 6 meses. Professor sênior e dono veem, fazem e baixam em Configurações. Se passar 2 dias sem cópia, a gestão recebe um aviso; no dia 1º, um lembrete para guardar uma fora do sistema.

Não entram: senhas, reconhecimento facial, chaves do sistema, sessão do WhatsApp, visitas do site e os arquivos (fotos e comprovantes). Tabela nova entra sozinha.

Para voltar os dados, `ferramentas/restaurar.mjs` lê o arquivo e escreve o SQL: `--repor` devolve só o que sumiu, sem alterar o que existe; `--tudo` carrega num banco novo, depois das migrações. O arquivo tem dados pessoais: nunca coloque neste repositório.

## 5. Ligar o site

`site-ligado/index.html` é a página publicada em tatamenarocha.online com uma linha a mais no fim, que carrega `https://tatame-crm.pages.dev/site.js` (fonte em `public/site.js`). Para ligar, troque o `index.html` em `public_html` na Hostinger por esse arquivo; o resto do site não muda. O script conta visitas e cliques no WhatsApp e registra em Site quem preenche o formulário. Também acrescenta ao formulário o campo obrigatório de WhatsApp com DDD. Não usa cookies. Mudanças em `public/site.js` valem para o site assim que o CRM é publicado, sem novo envio à Hostinger.

## Quem pode o quê

| Conta | Acesso |
|---|---|
| Professor sênior | tudo, inclusive conceder acessos |
| Professor | tudo, menos financeiro e salários |
| Administrativo | vê tudo, altera só financeiro e salários |
| Funcionário | alunos, presença, calendário, avisos, documentos e site |
| Aluno adulto | só os próprios dados |
| Responsável | só os alunos vinculados a ele |

## Para quem for mexer no código

`npm install`, `npm run dev`, `npm run build`. `npm test` confere as permissões num Postgres local. O banco está em `supabase/migrations` e as funções em `supabase/functions` (publicar com `verify_jwt` desligado: elas conferem o acesso por dentro). Em `private.secrets` ficam `url` (endereço do projeto) e `owner_hash` (SHA-256 do código do dono).
