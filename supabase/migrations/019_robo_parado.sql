-- avisa a gestão uma vez quando o aparelho do robô para de responder
create or replace function private.robo_vigia() returns void language plpgsql security definer set search_path = '' as $$
declare r private.robo; begin
  select * into r from private.robo; if r.token_hash is null or r.status <> 'conectado' or r.visto_em is null or r.visto_em > now() - interval '30 minutes' then return; end if;
  perform private.notify_staff('config', 'WhatsApp parado', 'O aparelho do robô não responde desde ' || to_char(r.visto_em at time zone 'America/Sao_Paulo','DD/MM "às" HH24:MI') || '. Confira se está ligado e com internet.', 'aviso', 'robo-parado:' || extract(epoch from r.visto_em)::bigint); end $$;
revoke execute on function private.robo_vigia() from public, anon, authenticated;
-- o Postgres local dos testes não tem agendador
do $$ begin if exists (select 1 from pg_extension where extname = 'pg_cron') then perform cron.schedule('tatame-robo', '*/15 * * * *', 'select private.robo_vigia()'); end if; end $$;
