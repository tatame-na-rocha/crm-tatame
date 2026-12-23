-- Robô do WhatsApp na nuvem do próprio CRM: sem servidor nem aparelho ligado.
-- O banco acorda a função "robo", que fica conectada por cerca de 2 minutos e passa a vez. Cada rodada recebe um token novo, então a anterior não consegue mais escrever.
alter table private.robo add column nuvem boolean not null default false, add column trava_ate timestamptz, add column pareando_ate timestamptz, add column pareando_fone text, add column grupos_em timestamptz,
  add column dia date, add column rodadas int not null default 0;
create table private.robo_sessao (chave text primary key, valor text not null, em timestamptz not null default now());
alter table private.robo_sessao enable row level security; revoke all on private.robo_sessao from public, anon, authenticated;

create or replace function private.robo_ok(p_token text) returns void language plpgsql security definer set search_path = '' as $$
begin update private.robo set visto_em = now(), trava_ate = case when nuvem then now() + interval '60 seconds' end where token_hash = encode(sha256(coalesce(p_token,'')::bytea),'hex'); if not found then raise exception 'Token inválido.' using errcode='42501'; end if; end $$;

-- teto do dia: 800 rodadas e 5 mil mensagens recebidas. No pior caso, cerca de um terço do que o plano gratuito do Supabase dá por mês; o resto fica para o CRM
create or replace function private.robo_cheio() returns boolean language sql stable security definer set search_path = '' as $$
  select (dia = private.today() and rodadas >= 800) or (select count(*) from public.zap_messages where autor = 'contato' and created_at > now() - interval '1 day') >= 5000 from private.robo $$;
-- de madrugada (23h às 6h) o robô confere a cada 10 minutos, a não ser que haja conversa em andamento
create or replace function private.robo_dorme() returns boolean language sql stable security definer set search_path = '' as $$
  select extract(hour from now() at time zone 'America/Sao_Paulo') not between 6 and 22 and coalesce(pareando_ate, '-infinity') < now()
    and not exists (select 1 from public.zap_chats where last_at > now() - interval '5 minutes') from private.robo $$;
create or replace function private.robo_deve() returns boolean language sql stable security definer set search_path = '' as $$
  select nuvem and (status = 'conectado' or coalesce(pareando_ate, '-infinity') > now()) and coalesce(trava_ate, '-infinity') < now() and not private.robo_cheio()
    and (not private.robo_dorme() or coalesce(visto_em, '-infinity') < now() - interval '10 minutes') from private.robo $$;
create or replace function private.robo_acorda() returns void language plpgsql security definer set search_path = '' as $$
begin
  if to_regnamespace('net') is null or not private.robo_deve() then return; end if; -- o Postgres local dos testes não tem pg_net
  perform net.http_post(url := (select value from private.secrets where key = 'url') || '/functions/v1/robo', headers := jsonb_build_object('Content-Type','application/json','x-cron-secret', (select value from private.secrets where key = 'cron')), body := '{}'::jsonb, timeout_milliseconds := 10000); end $$;

create or replace function public.robo_abre(p_secret text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare t text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); r private.robo; begin
  if not exists (select 1 from private.secrets where key = 'cron' and value = p_secret) then raise exception 'Acesso negado.' using errcode='42501'; end if;
  select * into r from private.robo for update; if not private.robo_deve() then return null; end if;
  update private.robo set token_hash = encode(sha256(t::bytea),'hex'), visto_em = now(), trava_ate = now() + interval '60 seconds', dia = private.today(), rodadas = case when dia = private.today() then rodadas + 1 else 1 end where id;
  delete from private.robo_sessao where chave like 'enviada-%' and em < now() - interval '2 days';
  return jsonb_build_object('token', t, 'vida', case when private.robo_dorme() then 25 else 110 end, 'grupos', r.status <> 'conectado' or coalesce(r.grupos_em, '-infinity') < now() - interval '1 hour', 'fone', case when r.status <> 'conectado' then r.pareando_fone end); end $$;
create or replace function public.robo_fecha(p_token text) returns void language plpgsql security definer set search_path = '' as $$
begin perform private.robo_ok(p_token); update private.robo set trava_ate = null where id; perform private.robo_acorda(); end $$;
create or replace function public.robo_sessao_le(p_token text, p_chaves text[]) returns jsonb language plpgsql security definer set search_path = '' as $$
begin perform private.robo_ok(p_token); return coalesce((select jsonb_object_agg(chave, valor) from private.robo_sessao where chave = any(p_chaves)), '{}'::jsonb); end $$;
create or replace function public.robo_sessao_grava(p_token text, p_dados jsonb) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.robo_ok(p_token);
  delete from private.robo_sessao where chave in (select key from jsonb_each_text(p_dados) where value is null);
  insert into private.robo_sessao(chave, valor) select key, value from jsonb_each_text(p_dados) where value is not null on conflict (chave) do update set valor = excluded.valor, em = now(); end $$;
create or replace function public.robo_sessao_apaga(p_token text) returns void language plpgsql security definer set search_path = '' as $$
begin perform private.robo_ok(p_token); delete from private.robo_sessao where chave <> 'versao'; end $$;

-- botão "Conectar o chip". Com o número, o WhatsApp dá um código de 8 letras para digitar no celular do chip; sem ele, um código para a câmera
create or replace function public.robo_conectar(p_fone text default null) returns void language plpgsql security definer set search_path = '' as $$
declare f text := nullif(regexp_replace(coalesce(p_fone,''), '\D', '', 'g'), ''); r private.robo; begin
  perform private.need('config'); select * into r from private.robo for update; if r.nuvem and r.status = 'conectado' then return; end if;
  if f is not null then if length(f) in (10,11) then f := '55' || f; end if; if f !~ '^55\d{10,11}$' then raise exception 'Confira o número do chip, com DDD.'; end if; end if;
  delete from private.robo_sessao where chave <> 'versao';
  update private.robo set nuvem = true, token_hash = case when nuvem then token_hash end, status = 'desligado', qr = null, erro = null, comando = null, pareando_fone = f, pareando_ate = now() + interval '5 minutes', trava_ate = case when nuvem then trava_ate end where id;
  perform private.robo_acorda(); end $$;
create or replace function public.robo_token() returns text language plpgsql security definer set search_path = '' as $$
declare t text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); begin
  perform private.need('config'); delete from private.robo_sessao where chave <> 'versao';
  update private.robo set nuvem = false, trava_ate = null, pareando_ate = null, token_hash = encode(sha256(t::bytea),'hex'), status = 'desligado', qr = null, visto_em = null, erro = null, comando = null where id; return t; end $$;

create or replace function public.robo_estado(p_token text, p_status text, p_qr text default null, p_numero text default null, p_nome text default null, p_erro text default null, p_grupos jsonb default null) returns void language plpgsql security definer set search_path = '' as $$
declare antes text; begin
  perform private.robo_ok(p_token); select status into antes from private.robo;
  update private.robo set status = p_status, qr = left(p_qr,1000), qr_em = case when p_qr is not null then now() end, numero = coalesce(left(p_numero,20), numero), nome = coalesce(left(p_nome,80), nome), erro = left(p_erro,300),
    pareando_ate = case when p_status = 'conectado' then null else pareando_ate end, grupos_em = case when jsonb_typeof(p_grupos) = 'array' then now() else grupos_em end where id;
  if antes = 'conectado' and p_status <> 'conectado' then perform private.notify_staff('config', 'WhatsApp desconectado', 'O chip da academia saiu do ar. Abra WhatsApp, Conexão, e conecte de novo.', 'aviso', 'robo:' || private.today()); end if;
  if jsonb_typeof(p_grupos) = 'array' then
    insert into public.zap_groups(jid, name, members, can_send) select left(g->>'jid',100), left(coalesce(nullif(g->>'nome',''),'Grupo sem nome'),120), coalesce((g->>'pessoas')::int,0), coalesce((g->>'pode')::boolean,true) from jsonb_array_elements(p_grupos) g where g->>'jid' like '%@g.us'
      on conflict (jid) do update set name = excluded.name, members = excluded.members, can_send = excluded.can_send, present = true;
    update public.zap_groups set present = false where not exists (select 1 from jsonb_array_elements(p_grupos) g where g->>'jid' = zap_groups.jid); end if; end $$;
create or replace function public.robo_status() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r private.robo; begin
  if not public.can('avisos') then raise exception 'Acesso restrito.' using errcode='42501'; end if; select * into r from private.robo;
  return jsonb_build_object('instalado', (r.token_hash is not null and r.visto_em is not null) or r.nuvem, 'nuvem', r.nuvem, 'pareando', r.nuvem and r.status <> 'conectado' and coalesce(r.pareando_ate, '-infinity') > now(), 'cheio', r.nuvem and private.robo_cheio(),
    'vivo', coalesce(r.visto_em > now() - case when r.nuvem then interval '12 minutes' else interval '2 minutes' end, false), 'status', r.status, 'numero', r.numero, 'nome', r.nome, 'visto_em', r.visto_em, 'erro', r.erro,
    'hoje', (select count(*) from public.outbox where channel in ('whatsapp','grupo') and status = 'enviado' and sent_at >= private.today()::timestamp at time zone 'America/Sao_Paulo'),
    'fila', (select count(*) from public.outbox where channel in ('whatsapp','grupo') and status = 'pendente'),
    'qr', case when public.can('config','edit') and r.status = 'aguardando_qr' and r.qr_em > now() - interval '90 seconds' then r.qr end); end $$;
create or replace function private.robo_vigia() returns void language plpgsql security definer set search_path = '' as $$
declare r private.robo; begin
  select * into r from private.robo; if r.token_hash is null or r.status <> 'conectado' or r.visto_em is null or r.visto_em > now() - interval '30 minutes' then return; end if;
  if r.nuvem and private.robo_cheio() then perform private.notify_staff('config', 'WhatsApp no limite do dia', 'O robô atingiu o limite de uso e volta sozinho depois. O CRM continua funcionando.', 'aviso', 'robo-cheio:' || private.today()); return; end if;
  perform private.notify_staff('config', 'WhatsApp parado', 'O robô não responde desde ' || to_char(r.visto_em at time zone 'America/Sao_Paulo','DD/MM "às" HH24:MI') || '. Abra WhatsApp, Conexão, no CRM.', 'aviso', 'robo-parado:' || extract(epoch from r.visto_em)::bigint); end $$;

revoke execute on function private.robo_ok(text), private.robo_cheio(), private.robo_dorme(), private.robo_deve(), private.robo_acorda(), private.robo_vigia() from public, anon, authenticated;
revoke execute on function public.robo_abre(text), public.robo_fecha(text), public.robo_sessao_le(text,text[]), public.robo_sessao_grava(text,jsonb), public.robo_sessao_apaga(text), public.robo_conectar(text) from public, anon, authenticated;
grant execute on function public.robo_abre(text), public.robo_fecha(text), public.robo_sessao_le(text,text[]), public.robo_sessao_grava(text,jsonb), public.robo_sessao_apaga(text) to service_role;
grant execute on function public.robo_conectar(text) to authenticated;
do $$ begin if exists (select 1 from pg_extension where extname = 'pg_cron') then
  perform cron.schedule('tatame-robo-nuvem', '* * * * *', 'select private.robo_acorda()'); -- garante a volta se uma rodada cair sem passar a vez
  perform cron.schedule('tatame-historico-rotinas', '15 6 * * *', $c$delete from cron.job_run_details where end_time < now() - interval '2 days'$c$); end if; end $$;
