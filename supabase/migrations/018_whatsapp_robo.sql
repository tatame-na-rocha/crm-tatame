-- WhatsApp da academia: um robô ligado a um chip separado busca as mensagens aqui, entrega e devolve o que chega.
-- O robô só tem um token próprio: não recebe chave do banco nem da IA.
create table private.robo (id boolean primary key default true check (id), token_hash text, status text not null default 'desligado' check (status in ('desligado','aguardando_qr','conectado')),
  qr text, qr_em timestamptz, numero text, nome text, visto_em timestamptz, erro text, comando text, ultimo_envio timestamptz);
insert into private.robo(id) values (true);
insert into public.settings(key, value, public, area) values ('whatsapp', '{"ia_privado":true,"ia_grupo":true,"inicio":8,"fim":20,"por_dia":50,"apelido":"Assistente do Tatame","instrucoes":""}', false, 'config') on conflict (key) do nothing;

create table public.zap_groups (jid text primary key, name text not null, members int not null default 0, can_send boolean not null default true, present boolean not null default true, active boolean not null default false,
  ia boolean not null default true, class_id uuid references public.classes(id) on delete set null, kinds text[] not null default '{aniversario,sem_aula}' check (kinds <@ '{aniversario,sem_aula,graduacao,aula}'::text[]), created_at timestamptz not null default now());
create table public.zap_chats (id uuid primary key default gen_random_uuid(), jid text not null unique, phone text, name text not null default '', is_group boolean not null default false, student_id uuid references public.students(id) on delete set null,
  ia boolean not null default true, ia_volta_em timestamptz, humano boolean not null default false, parou boolean not null default false, nao_lidas int not null default 0, ultima text, last_at timestamptz not null default now());
create index on public.zap_chats(last_at desc); create index on public.zap_chats(student_id); create index on public.zap_groups(class_id);
-- area = financeiro esconde valores e cobranças de quem não tem acesso ao financeiro
create table public.zap_messages (id uuid primary key default gen_random_uuid(), chat_id uuid not null references public.zap_chats(id) on delete cascade, wa_id text unique, autor text not null check (autor in ('contato','ia','equipe','sistema')),
  nome text, body text not null, area text not null default 'avisos', outbox_id uuid unique references public.outbox(id) on delete set null, status text not null default 'enviado', by_user uuid, created_at timestamptz not null default now());
create index on public.zap_messages(chat_id, created_at desc);
alter table public.zap_groups enable row level security; alter table public.zap_chats enable row level security; alter table public.zap_messages enable row level security;
revoke all on public.zap_groups, public.zap_chats, public.zap_messages from anon, authenticated; grant all on public.zap_groups, public.zap_chats, public.zap_messages to service_role;
grant select on public.zap_groups, public.zap_chats, public.zap_messages to authenticated; grant update (active, ia, class_id, kinds) on public.zap_groups to authenticated; grant update (ia, ia_volta_em, humano, nao_lidas) on public.zap_chats to authenticated;
create policy equipe_ver on public.zap_groups for select to authenticated using ((select public.can('avisos'))); create policy equipe_mudar on public.zap_groups for update to authenticated using ((select public.can('avisos','edit'))) with check ((select public.can('avisos','edit')));
create policy equipe_ver on public.zap_chats for select to authenticated using ((select public.can('avisos'))); create policy equipe_mudar on public.zap_chats for update to authenticated using ((select public.can('avisos','edit'))) with check ((select public.can('avisos','edit')));
create policy equipe_ver on public.zap_messages for select to authenticated using ((select public.can('avisos')) and public.can(area));

alter table public.outbox drop constraint outbox_channel_check;
alter table public.outbox add constraint outbox_channel_check check (channel in ('email','whatsapp','grupo'));
-- dinheiro e documento nunca vão para grupo, venha de onde vier
alter table public.outbox add constraint grupo_sem_cobranca check (channel <> 'grupo' or (area = 'avisos' and student_id is null and kind in ('aviso','sem_aula','aula_extra','evento','aniversario','graduacao','aula')));

-- compara telefones por DDD + 8 últimos dígitos: contas antigas do WhatsApp não têm o 9
create or replace function private.fone8(t text) returns text language sql immutable set search_path = '' as $$
  select case when length(d) between 10 and 11 then left(d,2) || right(d,8) end from (select regexp_replace(regexp_replace(coalesce(t,''), '\D', '', 'g'), '^55(?=\d{10,11}$)', '') d) x $$;
-- alunos cujo contato (o mesmo que recebe os avisos) é este telefone
create or replace function private.zap_alunos(p_fone text) returns setof public.students language sql stable security definer set search_path = '' as $$
  select s.* from public.students s where private.fone8(p_fone) is not null and s.status in ('ativo','trancado') and
    private.fone8(case when s.birth_date is not null and private.age(s.birth_date) < 18 then nullif(s.guardian_phone,'') else coalesce(nullif(s.phone,''), s.guardian_phone) end) = private.fone8(p_fone) order by s.full_name limit 6 $$;
-- no grupo, criança aparece só pelo primeiro nome
create or replace function private.nome_grupo(s public.students) returns text language sql stable set search_path = '' as $$
  select split_part(trim(s.full_name),' ',1) || case when s.birth_date is not null and private.age(s.birth_date) >= 18 and position(' ' in trim(s.full_name)) > 0 then ' ' || regexp_replace(trim(s.full_name), '^.* ', '') else '' end $$;

create or replace function private.notify_group(p_title text, p_body text, p_kind text, p_class uuid, p_dedupe text default null, p_student uuid default null) returns int language plpgsql security definer set search_path = '' as $$
declare n int; t text := private.fill(p_body, jsonb_build_object('nome', case when p_body like '{nome}%' then 'Pessoal' else 'pessoal' end, 'academia', private.setting('academia')->>'nome')); begin
  insert into public.outbox(channel, area, to_name, to_address, subject, body, kind, dedupe)
  select 'grupo', 'avisos', g.name, g.jid, p_title, t, p_kind, p_dedupe || ':grupo:' || g.jid from public.zap_groups g
  where g.active and g.present and g.can_send and (p_class is null or g.class_id is null or g.class_id = p_class)
    and (p_student is null or (p_kind = any(g.kinds) and (g.class_id is null or exists (select 1 from public.enrollments e where e.student_id = p_student and e.class_id = g.class_id))))
  on conflict (dedupe) do nothing; get diagnostics n = row_count; return n; end $$;

-- avisos automáticos do dia: uma mensagem por assunto em cada grupo
create or replace function private.group_daily(p_day date) returns void language plpgsql security definer set search_path = '' as $$
declare g public.zap_groups; t text; begin
  for g in select * from public.zap_groups where active and present and can_send loop
    if 'aniversario' = any(g.kinds) then
      select string_agg(x.n, ', ' order by x.n) into t from (select private.nome_grupo(s) n from private.birthdays(0) b join public.students s on s.id = b.id where b.tipo = 'aluno' and (g.class_id is null or exists (select 1 from public.enrollments e where e.student_id = s.id and e.class_id = g.class_id))
        union all select b.nome from private.birthdays(0) b where b.tipo = 'equipe') x;
      if t is not null then insert into public.outbox(channel, area, to_name, to_address, subject, body, kind, dedupe) values ('grupo','avisos',g.name,g.jid,'Aniversário no tatame','Hoje é dia de ' || regexp_replace(t, ', ([^,]*)$', ' e \1') || '! Que Deus abençoe sua vida. Feliz aniversário! Oss!','aniversario','ganiv:' || p_day || ':' || g.jid) on conflict (dedupe) do nothing; end if; end if;
    if 'sem_aula' = any(g.kinds) then
      select string_agg(x.l, E'\n' order by x.l) into t from (select distinct '- ' || c.name || coalesce(' (' || (select title from public.events where kind='sem_aula' and p_day+1 between start_date and end_date and (class_id is null or class_id=c.id) limit 1) || ')','') l
        from public.schedules sc join public.classes c on c.id = sc.class_id where c.active and sc.weekday = extract(dow from p_day+1) and private.cancelled(c.id, p_day+1) and (g.class_id is null or g.class_id = c.id)) x;
      if t is not null then insert into public.outbox(channel, area, to_name, to_address, subject, body, kind, dedupe) values ('grupo','avisos',g.name,g.jid,'Amanhã não haverá aula','Pessoal, amanhã (' || to_char(p_day+1,'DD/MM') || E') não teremos aula de:\n' || t,'sem_aula','gsem:' || p_day || ':' || g.jid) on conflict (dedupe) do nothing; end if; end if;
    if 'aula' = any(g.kinds) then
      select string_agg('- ' || to_char(sc.start_time,'HH24:MI') || ' ' || c.name, E'\n' order by sc.start_time, c.name) into t from public.schedules sc join public.classes c on c.id = sc.class_id where c.active and sc.weekday = extract(dow from p_day) and not private.cancelled(c.id, p_day) and (g.class_id is null or g.class_id = c.id);
      if t is not null then insert into public.outbox(channel, area, to_name, to_address, subject, body, kind, dedupe) values ('grupo','avisos',g.name,g.jid,'Hoje tem aula',t || E'\nEsperamos vocês no tatame!','aula','gaula:' || p_day || ':' || g.jid) on conflict (dedupe) do nothing; end if; end if;
  end loop; end $$;

CREATE OR REPLACE FUNCTION private.daily_jobs(p_day date DEFAULT private.today())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cob jsonb := private.setting('cobranca'); ani jsonb := private.setting('aniversario'); aul jsonb := private.setting('aulas');
  r record; n_cob int := 0; n_ger int := 0; n_ani int := 0; n_aul int := 0; ch text[]; begin
  if coalesce((cob->>'auto_gerar')::boolean, false) then n_ger := private.make_charges(p_day) + private.make_charges((p_day + 7)::date); end if;
  if coalesce((cob->>'taxa_auto')::boolean, false) then n_ger := n_ger + private.auto_grad_fees(); end if;
  if coalesce((cob->>'auto_lembrar')::boolean, false) then
    ch := array(select jsonb_array_elements_text(cob->'canais'));
    for r in select c.id, c.student_id, c.due_date, c.category, p_day - c.due_date as off from public.charges c join public.students s on s.id = c.student_id
      where c.status='aberto' and s.status <> 'inativo' and (to_jsonb(p_day - c.due_date) <@ (cob->'dias') or (coalesce((cob->>'repetir')::int,0) > 0 and p_day - c.due_date > (select max(x::int) from jsonb_array_elements_text(cob->'dias') x) and p_day > c.due_date and (p_day - c.due_date - (select max(x::int) from jsonb_array_elements_text(cob->'dias') x)) % (cob->>'repetir')::int = 0)) loop
      perform private.notify(r.student_id, case when r.category = 'Mensalidade' then case when r.off > 0 then 'Mensalidade em atraso' when r.off = 0 then 'Sua mensalidade vence hoje' else 'Sua mensalidade vence em breve' end
          else r.category || case when r.off > 0 then ': pagamento em atraso' when r.off = 0 then ': vence hoje' else ': vence em breve' end end,
        private.charge_message(r.id), 'cobranca', ch, 'financeiro', 'cob:' || r.id || ':' || r.off); n_cob := n_cob + 1; end loop; end if;
  for r in select * from private.birthdays(0) loop
    perform private.notify_staff('alunos', 'Aniversariante de hoje', r.nome || ' faz ' || r.faz || ' anos hoje. Não esqueça de dar os parabéns!', 'aniversario', 'aniv-eq:' || r.id || ':' || p_day);
    if r.tipo = 'aluno' and coalesce((ani->>'ativo')::boolean, false) then
      perform private.notify(r.id, 'Feliz aniversário!', private.fill(ani->>'mensagem', jsonb_build_object('nome', split_part(r.nome,' ',1), 'idade', r.faz, 'academia', private.setting('academia')->>'nome', 'remetente', ani->>'remetente')),
        'aniversario', array(select jsonb_array_elements_text(ani->'canais')), 'avisos', 'aniv:' || r.id || ':' || extract(year from p_day)); end if; n_ani := n_ani + 1; end loop;
  if coalesce((aul->>'lembrar_aula')::boolean, false) then
    ch := array(select jsonb_array_elements_text(aul->'canais_aula'));
    for r in select sc.id sid, c.id cid, c.name, sc.start_time from public.schedules sc join public.classes c on c.id=sc.class_id where c.active and sc.weekday = extract(dow from p_day) and not private.cancelled(c.id, p_day) loop
      n_aul := n_aul + private.fanout('Hoje tem aula', private.fill(aul->>'msg_aula', jsonb_build_object('turma', r.name, 'hora', to_char(r.start_time,'HH24:MI'))), 'aula', ch, r.cid, null, 'aula:' || r.sid || ':' || p_day); end loop; end if;
  if coalesce((aul->>'lembrar_sem_aula')::boolean, false) then
    ch := array(select jsonb_array_elements_text(aul->'canais_sem_aula'));
    for r in select sc.id sid, c.id cid, c.name, (select title from public.events where kind='sem_aula' and p_day+1 between start_date and end_date and (class_id is null or class_id=c.id) limit 1) motivo
      from public.schedules sc join public.classes c on c.id=sc.class_id where c.active and sc.weekday = extract(dow from p_day+1) and private.cancelled(c.id, p_day+1) loop
      n_aul := n_aul + private.fanout('Amanhã não haverá aula', private.fill(aul->>'msg_sem_aula', jsonb_build_object('turma', r.name, 'motivo', r.motivo, 'data', to_char(p_day+1,'DD/MM'))), 'sem_aula', ch, r.cid, null, 'semaula:' || r.sid || ':' || p_day); end loop; end if;
  perform private.group_daily(p_day); delete from public.zap_messages where created_at < now() - interval '180 days';
  delete from public.site_visits where at < now() - interval '400 days'; delete from private.link_attempts where at < now() - interval '1 day';
  if exists (select 1 from public.charges where status='informado' and informed_at < now() - interval '20 hours') then
    perform private.notify_staff('financeiro', 'Pagamentos esperando conferência', 'Há ' || (select count(*) from public.charges where status='informado' and informed_at < now() - interval '20 hours') || ' pagamento(s) que alunos informaram e ainda não foram conferidos. O prazo prometido é de 1 dia.', 'pagamento', 'conf:' || p_day); end if;
  return jsonb_build_object('cobrancas_geradas', n_ger, 'lembretes', n_cob, 'aniversarios', n_ani, 'avisos_aula', n_aul); end $function$;

CREATE OR REPLACE FUNCTION public.publish_notice(p_title text, p_body text, p_channels text[], p_class uuid DEFAULT NULL::uuid, p_student uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int; begin
  perform private.need('avisos');
  if length(trim(p_title)) < 2 or length(trim(p_body)) < 2 then raise exception 'Preencha título e mensagem.'; end if;
  if 'grupo' = any(p_channels) then
    if p_student is not null then raise exception 'Aviso para um aluno só não vai no grupo.'; end if;
    n := private.notify_group(p_title, p_body, 'aviso', p_class); if n = 0 then raise exception 'Nenhum grupo ligado para receber. Ligue em WhatsApp, Grupos.'; end if; end if;
  if p_channels <> '{grupo}' then n := private.fanout(p_title, p_body, 'aviso', p_channels, p_class, p_student); end if;
  insert into public.notices(title, body, channels, class_id, student_id, sent_to) values (p_title, p_body, p_channels, p_class, p_student, n);
  return n; end $function$;

CREATE OR REPLACE FUNCTION private.on_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if cardinality(new.notify) > 0 then
    perform private.fanout(case new.kind when 'sem_aula' then 'Não haverá aula' when 'aula_extra' then 'Aula extra' else new.title end,
      private.event_text(new), new.kind, new.notify, new.class_id, null, 'evento:' || new.id);
    if 'grupo' = any(new.notify) then perform private.notify_group(case new.kind when 'sem_aula' then 'Não haverá aula' when 'aula_extra' then 'Aula extra' else new.title end, private.event_text(new), new.kind, new.class_id, 'evento:' || new.id); end if; end if;
  return null; end $function$;

CREATE OR REPLACE FUNCTION private.on_graduation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare sid uuid := coalesce(new.student_id, old.student_id); g public.graduations; s public.students; nm text;
begin
  select * into s from public.students where id = sid; if s.id is null then return null; end if;
  select * into g from public.graduations where student_id = sid order by date desc, created_at desc limit 1;
  if g.id is null then return null; end if;
  update public.students set belt = g.belt, degree = g.degree, degree_since = g.date,
    belt_since = (select min(x.date) from public.graduations x where x.student_id = sid and x.belt = g.belt) where id = sid;
  if tg_op = 'INSERT' and new.id = g.id and s.created_at < now() - interval '1 minute' and new.date > private.today() - 30 then
    select name into nm from public.belt_rules where id = g.belt;
    perform private.notify(sid, 'Parabéns pela graduação!', split_part(s.full_name,' ',1) || ', você agora é faixa ' || lower(nm) ||
      case when g.degree > 0 then ', ' || g.degree || 'º grau' else '' end || '. Oss!', 'graduacao', '{app,email,whatsapp}', 'avisos', 'grad:' || g.id);
    perform private.notify_group('Graduação no tatame', 'Parabéns, ' || private.nome_grupo(s) || '! Agora é faixa ' || lower(nm) || case when g.degree > 0 then ', ' || g.degree || 'º grau' else '' end || '. Oss!', 'graduacao', null, 'grad:' || g.id, sid);
  end if; return null; end $function$;

-- ---------- equipe ----------
create or replace function public.robo_status() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r private.robo; begin
  if not public.can('avisos') then raise exception 'Acesso restrito.' using errcode='42501'; end if; select * into r from private.robo;
  return jsonb_build_object('instalado', r.token_hash is not null and r.visto_em is not null, 'vivo', coalesce(r.visto_em > now() - interval '2 minutes', false), 'status', r.status, 'numero', r.numero, 'nome', r.nome, 'visto_em', r.visto_em, 'erro', r.erro,
    'hoje', (select count(*) from public.outbox where channel in ('whatsapp','grupo') and status = 'enviado' and sent_at >= private.today()::timestamp at time zone 'America/Sao_Paulo'),
    'fila', (select count(*) from public.outbox where channel in ('whatsapp','grupo') and status = 'pendente'),
    'qr', case when public.can('config','edit') and r.status = 'aguardando_qr' and r.qr_em > now() - interval '90 seconds' then r.qr end); end $$;
create or replace function public.robo_token() returns text language plpgsql security definer set search_path = '' as $$
declare t text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); begin
  perform private.need('config'); update private.robo set token_hash = encode(sha256(t::bytea),'hex'), status = 'desligado', qr = null, visto_em = null, erro = null, comando = null where id; return t; end $$;
create or replace function public.robo_desconectar() returns void language plpgsql security definer set search_path = '' as $$
begin perform private.need('config'); update private.robo set comando = 'sair' where id; end $$;
create or replace function public.zap_enviar(p_chat uuid, p_texto text) returns void language plpgsql security definer set search_path = '' as $$
declare c public.zap_chats; o uuid; begin
  perform private.need('avisos'); if length(trim(coalesce(p_texto,''))) = 0 or length(p_texto) > 4000 then raise exception 'Escreva a mensagem.'; end if;
  select * into c from public.zap_chats where id = p_chat; if c.id is null then raise exception 'Conversa não encontrada.'; end if;
  insert into public.outbox(channel, area, to_name, to_address, subject, body, kind) values (case when c.is_group then 'grupo' else 'whatsapp' end, 'avisos', c.name, c.jid, '', trim(p_texto), case when c.is_group then 'aviso' else 'conversa' end) returning id into o;
  insert into public.zap_messages(chat_id, autor, body, outbox_id, status, by_user, nome) values (c.id, 'equipe', trim(p_texto), o, 'pendente', auth.uid(), (select full_name from public.profiles where id = auth.uid()));
  -- a equipe assumiu: a IA espera 4 horas antes de voltar a esta conversa
  update public.zap_chats set humano = false, nao_lidas = 0, ia_volta_em = now() + interval '4 hours', ultima = left(trim(p_texto),120), last_at = now() where id = c.id; end $$;

-- ---------- robô (autorizado só pelo token) ----------
create or replace function private.robo_ok(p_token text) returns void language plpgsql security definer set search_path = '' as $$
begin update private.robo set visto_em = now() where token_hash = encode(sha256(coalesce(p_token,'')::bytea),'hex'); if not found then raise exception 'Token inválido.' using errcode='42501'; end if; end $$;
create or replace function public.robo_estado(p_token text, p_status text, p_qr text default null, p_numero text default null, p_nome text default null, p_erro text default null, p_grupos jsonb default null) returns void language plpgsql security definer set search_path = '' as $$
declare antes text; begin
  perform private.robo_ok(p_token); select status into antes from private.robo;
  update private.robo set status = p_status, qr = left(p_qr,1000), qr_em = case when p_qr is not null then now() end, numero = coalesce(left(p_numero,20), numero), nome = coalesce(left(p_nome,80), nome), erro = left(p_erro,300) where id;
  if antes = 'conectado' and p_status = 'aguardando_qr' then perform private.notify_staff('config', 'WhatsApp desconectado', 'O chip da academia saiu do ar. Abra WhatsApp, Conexão, e leia o código de novo.', 'aviso', 'robo:' || private.today()); end if;
  if jsonb_typeof(p_grupos) = 'array' then
    insert into public.zap_groups(jid, name, members, can_send) select left(g->>'jid',100), left(coalesce(nullif(g->>'nome',''),'Grupo sem nome'),120), coalesce((g->>'pessoas')::int,0), coalesce((g->>'pode')::boolean,true) from jsonb_array_elements(p_grupos) g where g->>'jid' like '%@g.us'
      on conflict (jid) do update set name = excluded.name, members = excluded.members, can_send = excluded.can_send, present = true;
    update public.zap_groups set present = false where not exists (select 1 from jsonb_array_elements(p_grupos) g where g->>'jid' = zap_groups.jid); end if; end $$;

create or replace function public.robo_puxar(p_token text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare cfg jsonb := private.setting('whatsapp'); r private.robo; h int := extract(hour from now() at time zone 'America/Sao_Paulo'); ids uuid[]; b uuid; begin
  perform private.robo_ok(p_token); select * into r from private.robo for update;
  if r.comando is not null then update private.robo set comando = null where id; return jsonb_build_object('comando', r.comando, 'mensagens', '[]'::jsonb); end if;
  if r.status <> 'conectado' then return '{"mensagens":[]}'; end if;
  -- sem confirmação não reenvia: melhor faltar uma do que o aluno receber duas
  update public.outbox set status = 'erro', error = 'O robô não confirmou o envio.' where channel in ('whatsapp','grupo') and status = 'enviando' and claimed_at < now() - interval '15 minutes';
  -- aviso do dia não sai no dia seguinte; os outros valem 2 dias
  update public.outbox set status = 'cancelado', error = 'Passou da hora de enviar.' where channel in ('whatsapp','grupo') and status = 'pendente' and (created_at < now() - interval '2 days' or (kind in ('aula','sem_aula','aniversario') and dedupe is not null and dedupe not like 'evento:%' and (created_at at time zone 'America/Sao_Paulo')::date < private.today()));
  update public.outbox o set status = 'cancelado', error = 'A pessoa pediu para não receber.' where o.channel = 'whatsapp' and o.status = 'pendente' and o.kind <> 'conversa' and exists (select 1 from public.zap_chats c where c.parou and private.fone8(c.phone) = private.fone8(o.to_address));
  -- conversa sai na hora
  ids := array(select o.id from public.outbox o where o.channel in ('whatsapp','grupo') and o.status = 'pendente' and exists (select 1 from public.zap_messages m where m.outbox_id = o.id) order by o.created_at limit 5 for update skip locked);
  -- avisos: dentro do horário, espaçados e até o limite do dia
  if h >= coalesce((cfg->>'inicio')::int,8) and h < coalesce((cfg->>'fim')::int,20) and coalesce(r.ultimo_envio, '-infinity') < now() - make_interval(secs => 30 + floor(random()*30)::int)
    and (select count(*) from public.outbox where channel in ('whatsapp','grupo') and status in ('enviado','enviando') and claimed_at >= private.today()::timestamp at time zone 'America/Sao_Paulo') < coalesce((cfg->>'por_dia')::int,50) then
    select o.id into b from public.outbox o where o.channel in ('whatsapp','grupo') and o.status = 'pendente' and o.id <> all(ids) order by o.channel = 'grupo' desc, o.created_at limit 1 for update skip locked;
    if b is not null then ids := ids || b; update private.robo set ultimo_envio = now() where id; end if; end if;
  update public.outbox set status = 'enviando', attempts = attempts + 1, claimed_at = now() where id = any(ids);
  return jsonb_build_object('mensagens', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'para', o.to_address, 'texto', case when o.subject <> '' and (o.channel = 'grupo' or o.kind in ('aviso','evento')) then '*' || o.subject || E'*\n\n' else '' end || o.body) order by o.created_at) from public.outbox o where o.id = any(ids)), '[]'::jsonb)); end $$;

create or replace function private.zap_chat(p_jid text, p_fone text, p_nome text) returns public.zap_chats language plpgsql security definer set search_path = '' as $$
declare c public.zap_chats; s uuid := (select id from private.zap_alunos(p_fone) limit 1); begin
  insert into public.zap_chats(jid, phone, name, is_group, student_id) values (left(p_jid,100), nullif(regexp_replace(coalesce(p_fone,''),'\D','','g'),''), left(coalesce(nullif(trim(p_nome),''), p_fone, 'Sem nome'),120), p_jid like '%@g.us', s)
    on conflict (jid) do update set name = case when nullif(trim(p_nome),'') is not null then left(trim(p_nome),120) else zap_chats.name end, phone = coalesce(zap_chats.phone, excluded.phone), student_id = excluded.student_id returning * into c; return c; end $$;

create or replace function public.robo_feito(p_token text, p_id uuid, p_erro text default null, p_wa text default null, p_jid text default null, p_final boolean default false) returns void language plpgsql security definer set search_path = '' as $$
declare o public.outbox; c public.zap_chats; begin
  perform private.robo_ok(p_token); select * into o from public.outbox where id = p_id and channel in ('whatsapp','grupo') and status = 'enviando' for update; if o.id is null then return; end if;
  if p_erro is not null then
    update public.outbox set status = case when p_final or attempts >= 3 then 'erro' else 'pendente' end, error = left(p_erro,300) where id = o.id; update public.zap_messages set status = 'erro' where outbox_id = o.id and (p_final or o.attempts >= 3); return; end if;
  update public.outbox set status = 'enviado', sent_at = now(), error = null where id = o.id;
  update public.zap_messages set status = 'enviado', wa_id = p_wa where outbox_id = o.id;
  if not found and o.channel = 'whatsapp' and p_jid is not null then
    c := private.zap_chat(p_jid, case when p_jid like '%@s.whatsapp.net' then split_part(split_part(p_jid,'@',1),':',1) else o.to_address end, null);
    insert into public.zap_messages(chat_id, wa_id, autor, body, area, outbox_id) values (c.id, p_wa, 'sistema', o.body, o.area, o.id) on conflict do nothing;
    update public.zap_chats set name = case when name ~ '^\d+$' then o.to_name else name end, ultima = case when o.area = 'avisos' then left(o.body,120) else ultima end, last_at = now() where id = c.id; end if; end $$;

-- mensagem que chegou (ou que alguém escreveu direto no celular do chip). Devolve o que a IA precisa, ou nada se não for para responder
create or replace function public.robo_entrou(p_token text, p_jid text, p_fone text, p_nome text, p_texto text, p_wa text, p_de_mim boolean default false, p_grupo_nome text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.zap_chats; cfg jsonb := private.setting('whatsapp'); g public.zap_groups; grupo boolean := p_jid like '%@g.us'; fixa text; begin
  perform private.robo_ok(p_token); if coalesce(p_wa,'') = '' or length(trim(coalesce(p_texto,''))) = 0 then return null; end if;
  if grupo then select * into g from public.zap_groups where jid = p_jid; if g.jid is null or not g.active or p_de_mim then return null; end if; end if;
  c := private.zap_chat(p_jid, case when not grupo then p_fone end, case when grupo then g.name when not p_de_mim then p_nome end);
  insert into public.zap_messages(chat_id, wa_id, autor, nome, body) values (c.id, p_wa, case when p_de_mim then 'equipe' else 'contato' end, case when p_de_mim then 'Pelo celular' else left(p_nome,80) end, left(p_texto,4000)) on conflict (wa_id) do nothing; if not found then return null; end if;
  update public.zap_chats set ultima = left(p_texto,120), last_at = now(), nao_lidas = case when p_de_mim or grupo then nao_lidas else nao_lidas + 1 end, ia_volta_em = case when p_de_mim then now() + interval '4 hours' else ia_volta_em end, humano = humano and not p_de_mim where id = c.id;
  if p_de_mim then return null; end if;
  if not grupo then
    if p_texto ~* '^\s*(parar|pare|sair|stop)[\s.!]*$' then update public.zap_chats set parou = true where id = c.id; fixa := 'Pronto, não envio mais avisos por aqui. Os avisos continuam na sua conta do aplicativo. Para voltar a receber, escreva VOLTAR.';
    elsif c.parou and p_texto ~* '^\s*voltar[\s.!]*$' then update public.zap_chats set parou = false where id = c.id; fixa := 'Combinado, você volta a receber os avisos por aqui. Oss!'; end if;
    if fixa is not null then insert into public.zap_messages(chat_id, autor, body) values (c.id, 'sistema', fixa); return jsonb_build_object('fixa', fixa); end if; end if;
  if not c.ia or coalesce(c.ia_volta_em > now(), false) or not coalesce((cfg->>case when grupo then 'ia_grupo' else 'ia_privado' end)::boolean, false) or (grupo and not g.ia) then return null; end if;
  -- trava de custo e de conversa sem fim com outro robô
  if (select count(*) from public.zap_messages where chat_id = c.id and autor = 'ia' and created_at > now() - interval '1 day') >= 25 or (select count(*) from public.zap_messages where autor = 'ia' and created_at > now() - interval '1 day') >= 400 then
    update public.zap_chats set humano = true where id = c.id; return null; end if;
  return jsonb_build_object('chat', c.id, 'grupo', grupo, 'apelido', cfg->>'apelido', 'instrucoes', cfg->>'instrucoes', 'academia', private.setting('academia') - 'chave', 'app', split_part(private.setting('cobranca')->>'link','/#/',1),
    'alunos', case when grupo then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('nome', split_part(s.full_name,' ',1), 'turmas', (select string_agg(k.name, ', ') from public.enrollments e join public.classes k on k.id = e.class_id where e.student_id = s.id))) from private.zap_alunos(c.phone) s), '[]'::jsonb) end,
    'turmas', (select jsonb_agg(jsonb_build_object('nome', k.name, 'idade_min', k.min_age, 'idade_max', k.max_age, 'horarios', (select string_agg((array['domingo','segunda','terça','quarta','quinta','sexta','sábado'])[z.weekday+1] || ' ' || to_char(z.start_time,'HH24:MI') || coalesce('-' || to_char(z.end_time,'HH24:MI'),''), ', ' order by z.weekday, z.start_time) from public.schedules z where z.class_id = k.id)) order by k.min_age) from public.classes k where k.active),
    'planos', (select jsonb_agg(jsonb_build_object('nome', p.name, 'valor', private.brl(p.amount), 'meses', p.months, 'idade_min', p.min_age, 'idade_max', p.max_age)) from public.plans p where p.active),
    'calendario', (select jsonb_agg(jsonb_build_object('tipo', e.kind, 'titulo', e.title, 'de', e.start_date, 'ate', e.end_date, 'hora', e.start_time, 'turma', (select name from public.classes where id = e.class_id)) order by e.start_date) from public.events e where e.end_date >= private.today() and e.start_date <= private.today() + 45),
    'historico', (select jsonb_agg(jsonb_build_object('autor', x.autor, 'nome', x.nome, 'texto', left(x.body,1500)) order by x.created_at) from (select * from public.zap_messages m where m.chat_id = c.id and m.area = 'avisos' and m.created_at > now() - interval '3 days' order by m.created_at desc limit 16) x)); end $$;

-- grava a resposta da IA. Valores e Pix saem do banco, nunca do texto da IA. Devolve as mensagens para o robô mandar
create or replace function public.robo_resposta(p_token text, p_chat uuid, p_texto text, p_equipe boolean, p_resumo text, p_cobranca boolean, p_interessado jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.zap_chats; r record; out jsonb := '[]'; t text; n int := 0; begin
  perform private.robo_ok(p_token); select * into c from public.zap_chats where id = p_chat; if c.id is null then return out; end if;
  if length(trim(coalesce(p_texto,''))) > 0 then insert into public.zap_messages(chat_id, autor, body) values (c.id, 'ia', left(trim(p_texto),3000)); out := out || to_jsonb(left(trim(p_texto),3000)); end if;
  if p_cobranca and not c.is_group then
    for r in select h.id, h.status, h.description from public.charges h join private.zap_alunos(c.phone) s on s.id = h.student_id where h.status in ('aberto','informado') order by h.due_date limit 4 loop
      t := case when r.status = 'informado' then 'Já recebemos o aviso de pagamento de ' || r.description || '. Estamos conferindo.' else private.charge_message(r.id) end; n := n + 1;
      insert into public.zap_messages(chat_id, autor, body, area) values (c.id, 'sistema', t, 'financeiro'); out := out || to_jsonb(t); end loop;
    if n = 0 and exists (select 1 from private.zap_alunos(c.phone)) then t := 'Não encontrei nenhum pagamento em aberto neste número. Oss!'; insert into public.zap_messages(chat_id, autor, body, area) values (c.id, 'sistema', t, 'financeiro'); out := out || to_jsonb(t);
    elsif n = 0 then p_equipe := true; end if; end if;
  if jsonb_typeof(p_interessado) = 'object' and not c.is_group and c.student_id is null and length(coalesce(p_interessado->>'nome','')) > 1 and private.fone8(c.phone) is not null
    and not exists (select 1 from public.leads l where private.fone8(l.phone) = private.fone8(c.phone) and l.created_at > now() - interval '60 days') then
    insert into public.leads(name, age, phone, interest, class_name, source) values (left(p_interessado->>'nome',120), nullif(left(substring(p_interessado->>'idade' from '\d{1,2}'),2),'')::int, c.phone, 'Aula experimental', left(p_interessado->>'turma',80), 'WhatsApp');
    perform private.notify_staff('site', 'Novo contato pelo WhatsApp', left(p_interessado->>'nome',120) || ' quer conhecer a academia.', 'cadastro', 'zaplead:' || c.id); end if;
  update public.zap_chats set ultima = coalesce(left(nullif(trim(p_texto),''),120), ultima), last_at = now(), humano = humano or p_equipe, nao_lidas = case when p_equipe then nao_lidas else 0 end where id = c.id;
  if p_equipe then perform private.notify_staff('avisos', 'WhatsApp: ' || c.name || ' precisa de alguém da equipe', coalesce(nullif(left(trim(p_resumo),300),''), 'Abra WhatsApp, Conversas, para responder.'), 'aviso', 'zap:' || c.id || ':' || to_char(now(),'YYYYMMDDHH24')); end if;
  return out; end $$;

revoke execute on function private.fone8(text), private.zap_alunos(text), private.nome_grupo(public.students), private.notify_group(text,text,text,uuid,text,uuid), private.group_daily(date), private.robo_ok(text), private.zap_chat(text,text,text), private.daily_jobs(date),
  public.publish_notice(text,text,text[],uuid,uuid), public.robo_status(), public.robo_token(), public.robo_desconectar(), public.zap_enviar(uuid,text), public.robo_estado(text,text,text,text,text,text,jsonb), public.robo_puxar(text), public.robo_feito(text,uuid,text,text,text,boolean),
  public.robo_entrou(text,text,text,text,text,text,boolean,text), public.robo_resposta(text,uuid,text,boolean,text,boolean,jsonb) from public, anon, authenticated;
grant execute on function public.publish_notice(text,text,text[],uuid,uuid), public.robo_status(), public.robo_token(), public.robo_desconectar(), public.zap_enviar(uuid,text) to authenticated;
grant execute on function public.robo_estado(text,text,text,text,text,text,jsonb), public.robo_puxar(text), public.robo_feito(text,uuid,text,text,text,boolean) to anon, service_role;
grant execute on function public.robo_entrou(text,text,text,text,text,text,boolean,text), public.robo_resposta(text,uuid,text,boolean,text,boolean,jsonb) to service_role;
