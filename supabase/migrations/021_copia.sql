-- Cópia de segurança: toda madrugada a função "copia" guarda os dados num arquivo, numa área que só professor sênior e dono leem.
-- Não entram: senhas, reconhecimento facial, chaves do sistema, sessão do WhatsApp e visitas do site. Para voltar os dados: ferramentas/restaurar.mjs
insert into storage.buckets (id, name, public, file_size_limit) values ('copias', 'copias', false, 52428800) on conflict (id) do nothing;
create table private.copias (arquivo text primary key, em timestamptz not null default now(), bytes bigint not null, linhas int not null, manual boolean not null default false);
alter table private.copias enable row level security; revoke all on private.copias from public, anon, authenticated;

create or replace function private.pode_copia() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and not must_complete and (role = 'senior' or is_owner)) $$;
revoke execute on function private.pode_copia() from public, anon; grant execute on function private.pode_copia() to authenticated;
create policy copias_ver on storage.objects for select to authenticated using (bucket_id = 'copias' and (select private.pode_copia()));

-- tabela nova entra sozinha na cópia
create or replace function public.copia_tabelas() returns text[] language sql stable security definer set search_path = '' as $$
  select array['auth.users'] || array(select 'public.' || c.relname from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' and c.relname not in ('faces','site_visits') order by c.relname) $$;
create or replace function public.copia_le(p_tabela text, p_pula int default 0, p_max int default 2000) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r jsonb; ordem text; begin
  if p_tabela <> all(public.copia_tabelas()) then raise exception 'Tabela fora da cópia.'; end if;
  select string_agg(quote_ident(a.attname), ',' order by a.attnum) into ordem from pg_catalog.pg_index i join pg_catalog.pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey) where i.indrelid = p_tabela::regclass and i.indisprimary;
  execute format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]'') from (select * from %s order by %s limit %s offset %s) x', p_tabela::regclass, coalesce(ordem, '1'), p_max, p_pula) into r;
  -- das contas vai só o necessário para recriar o acesso, sem senha
  if p_tabela = 'auth.users' then r := (select coalesce(jsonb_agg((select jsonb_object_agg(k.key, k.value) from jsonb_each(u) k where k.key in ('id','email','created_at','email_confirmed_at','raw_user_meta_data','raw_app_meta_data'))), '[]') from jsonb_array_elements(r) u); end if;
  return jsonb_build_object('n', jsonb_array_length(r), 't', p_tabela, 'rows', r); end $$;
-- guarda o registro e diz o que já pode sair: ficam as 14 últimas e a primeira de cada um dos últimos 6 meses
create or replace function public.copia_registra(p_arquivo text, p_bytes bigint, p_linhas int, p_manual boolean) returns text[] language plpgsql security definer set search_path = '' as $$
begin
  insert into private.copias(arquivo, bytes, linhas, manual) values (p_arquivo, p_bytes, p_linhas, p_manual) on conflict (arquivo) do update set bytes = excluded.bytes, linhas = excluded.linhas, em = now();
  return array(select arquivo from private.copias c where arquivo not in (select arquivo from private.copias order by em desc limit 14)
    and not (em > now() - interval '6 months' and em = (select min(em) from private.copias m where date_trunc('month', m.em) = date_trunc('month', c.em)))); end $$;
create or replace function public.copia_esquece(p_arquivos text[]) returns void language sql security definer set search_path = '' as $$ delete from private.copias where arquivo = any(p_arquivos) $$;
create or replace function public.copia_status() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin if not private.pode_copia() then return null; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('arquivo', arquivo, 'em', em, 'bytes', bytes, 'linhas', linhas, 'manual', manual) order by em desc) from private.copias), '[]'::jsonb); end $$;

create or replace function private.copia_vigia() returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from private.copias where em > now() - interval '2 days') then perform private.notify_staff('config', 'Cópia de segurança parada', 'Faz mais de 2 dias que os dados não são copiados. Abra Configurações e toque em Fazer cópia agora.', 'aviso', 'copia-parada:' || private.today()); end if;
  if extract(day from private.today()) = 1 then perform private.notify_staff('config', 'Guarde uma cópia dos dados', 'Uma vez por mês, abra Configurações e baixe a cópia de segurança para guardar fora do sistema.', 'aviso', 'copia-mes:' || to_char(private.today(), 'YYYY-MM')); end if; end $$;
create or replace function private.copia_chama() returns void language plpgsql security definer set search_path = '' as $$
begin perform net.http_post(url := (select value from private.secrets where key = 'url') || '/functions/v1/copia', headers := jsonb_build_object('Content-Type','application/json','x-cron-secret', (select value from private.secrets where key = 'cron')), body := '{}'::jsonb, timeout_milliseconds := 60000); end $$;

revoke execute on function private.copia_vigia(), private.copia_chama() from public, anon, authenticated;
revoke execute on function public.copia_tabelas(), public.copia_le(text,int,int), public.copia_registra(text,bigint,int,boolean), public.copia_esquece(text[]), public.copia_status() from public, anon, authenticated;
grant execute on function public.copia_tabelas(), public.copia_le(text,int,int), public.copia_registra(text,bigint,int,boolean), public.copia_esquece(text[]) to service_role; grant execute on function public.copia_status() to authenticated;
do $$ begin if exists (select 1 from pg_extension where extname = 'pg_cron') then
  perform cron.schedule('tatame-copia', '17 6 * * *', 'select private.copia_chama()'); -- 3h17 em Brasília
  perform cron.schedule('tatame-copia-vigia', '5 12 * * *', 'select private.copia_vigia()'); end if; end $$;
