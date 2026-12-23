-- Rotinas automáticas. Só roda no Supabase (precisa de pg_cron e pg_net).
-- O endereço do projeto fica em private.secrets('url'), gravado na instalação.
create extension if not exists pg_cron;
create extension if not exists pg_net;
insert into private.secrets(key, value) values ('cron', replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')) on conflict (key) do nothing;

create or replace function private.push_outbox() returns void language plpgsql security definer set search_path = '' as $$
declare u text := (select value from private.secrets where key = 'url'); s text := (select value from private.secrets where key = 'cron'); begin
  if u is null or not exists (select 1 from public.outbox where status in ('pendente','enviando')) then return; end if;
  perform net.http_post(url := u || '/functions/v1/mensageiro', headers := jsonb_build_object('Content-Type','application/json','x-cron-secret', s), body := '{}'::jsonb, timeout_milliseconds := 60000);
end $$;
revoke all on function private.push_outbox() from public;

select cron.schedule('tatame-diario', '0 11 * * *', 'select private.daily_jobs()');      -- 8h em Brasília
select cron.schedule('tatame-mensagens', '*/10 * * * *', 'select private.push_outbox()');
-- acessos do site com mais de um ano são apagados
select cron.schedule('tatame-limpeza', '30 6 * * 0', $$delete from public.site_visits where at < now() - interval '400 days'$$);
