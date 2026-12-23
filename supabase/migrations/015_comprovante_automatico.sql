-- Comprovante lido por IA e baixa automática. A IA só transcreve; quem decide são as regras daqui.
alter table public.charges add column auto_paid boolean not null default false, add column manual boolean not null default false,
  add column proof_result text check (proof_result in ('aprovado','conferir','agendado','ilegivel')), add column proof_note text;

create table public.payment_proofs (
  id uuid primary key default gen_random_uuid(),
  charge_id uuid not null references public.charges(id) on delete cascade,
  path text not null, file_hash text not null,
  result text not null default 'analisando' check (result in ('analisando','aprovado','conferir','agendado','ilegivel','erro')),
  reasons text[] not null default '{}', data jsonb not null default '{}', e2e text,
  created_by uuid references public.profiles(id) on delete set null, created_at timestamptz not null default now()
);
create index on public.payment_proofs(charge_id); create index on public.payment_proofs(upper(e2e)); create index on public.payment_proofs(file_hash);
create index on public.payment_proofs(created_by);
alter table public.payment_proofs enable row level security;
revoke all on public.payment_proofs from anon, authenticated;
grant select on public.payment_proofs to authenticated; grant select, insert, update, delete on public.payment_proofs to service_role;
create policy equipe_ver on public.payment_proofs for select to authenticated using ((select public.can('financeiro')));

drop view public.v_charges;
create view public.v_charges with (security_invoker = true) as
  select c.*, s.full_name as student_name, s.photo_path, private.total_due(c) as total_due,
    case when c.status = 'aberto' and c.due_date < private.today() then 'atrasado' else c.status end as situation,
    greatest(private.today() - c.due_date, 0) as days_late
  from public.charges c join public.students s on s.id = c.student_id;
revoke all on public.v_charges from anon, authenticated; grant select on public.v_charges to authenticated, service_role;

-- valor devido se o pagamento foi feito no dia d
create or replace function private.due_on(c public.charges, d date) returns numeric language sql stable security definer set search_path = '' as $$
  select case when d <= c.due_date then c.amount - c.discount
    else round((c.amount - c.discount) * (1 + coalesce((x->>'multa_pct')::numeric,0)/100 + coalesce((x->>'juros_mes_pct')::numeric,0)/100/30 * (d - c.due_date)), 2) end
  from (select private.setting('cobranca') x) q $$;

create or replace function private.plain(t text) returns text language sql immutable set search_path = '' as $$
  select trim(regexp_replace(translate(upper(coalesce(t,'')), 'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ', 'AAAAAEEEEIIIIOOOOOUUUUCN'), '[^A-Z0-9]+', ' ', 'g')) $$;

-- o recebedor do comprovante é a academia? Confere o nome (todas as palavras) ou a chave Pix
create or replace function private.payee_ok(px jsonb, nome text, chave text) returns boolean language plpgsql immutable set search_path = '' as $$
declare a text[]; b text[]; k text := regexp_replace(lower(coalesce(px->>'chave','')), '[^a-z0-9@._-]', '', 'g'); c text := regexp_replace(lower(coalesce(chave,'')), '[^a-z0-9@._-]', '', 'g'); begin
  if k <> '' and (c = k or (k !~ '[a-z]' and length(regexp_replace(k,'\D','','g')) >= 10
     and regexp_replace(regexp_replace(c,'\D','','g'),'^55(\d{10,11})$','\1') = regexp_replace(regexp_replace(k,'\D','','g'),'^55(\d{10,11})$','\1'))) then return true; end if;
  a := array(select w from regexp_split_to_table(private.plain(px->>'nome'), ' ') w where length(w) > 2);
  b := array(select w from regexp_split_to_table(private.plain(nome), ' ') w where length(w) > 2);
  if coalesce(cardinality(a),0) = 0 or coalesce(cardinality(b),0) = 0 then return false; end if;
  return not exists (select 1 from unnest(a) x where not exists (select 1 from unnest(b) y where y = x or (length(x) > 3 and y like x || '%'))); end $$;

-- mesmo ID com até 3 caracteres lidos errado (ou sem ID em um dos dois)
create or replace function private.same_id(a text, b text) returns boolean language sql immutable set search_path = '' as $$
  select length(coalesce(a,'')) <> 32 or length(coalesce(b,'')) <> 32 or (select count(*) from generate_series(1,32) i where substr(upper(a),i,1) <> substr(upper(b),i,1)) <= 3 $$;

create or replace function public.proof_access(p_charge uuid) returns uuid language plpgsql stable security definer set search_path = '' as $$
declare s uuid; begin
  select student_id into s from public.charges where id = p_charge;
  if s is null then raise exception 'Cobrança não encontrada.'; end if;
  if not public.can('financeiro','edit') then perform private.need_mine(s); end if; return s; end $$;

-- começa a análise. Limites evitam gasto indevido com a IA.
create or replace function public.proof_start(p_charge uuid, p_user uuid, p_path text, p_hash text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.charges; i uuid; begin
  select * into c from public.charges where id = p_charge for update;
  if c.status not in ('aberto','informado') then return jsonb_build_object('erro', 'Esta cobrança já foi encerrada.'); end if;
  if p_path not like c.student_id::text || '/%' then return jsonb_build_object('erro', 'Arquivo inválido.'); end if;
  update public.charges set proof_path = p_path where id = p_charge;
  insert into public.payment_proofs(charge_id, path, file_hash, created_by) values (p_charge, p_path, p_hash, p_user) returning id into i;
  return jsonb_build_object('id', i, 'limite', (select count(*) from public.payment_proofs where charge_id = p_charge and created_at > now() - interval '1 day') > 6
    or (select count(*) from public.payment_proofs where created_at > now() - interval '1 day') > 300); end $$;

create or replace function public.proof_apply(p_proof uuid, d jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare p public.payment_proofs; c public.charges; m text[] := '{}'; px jsonb := private.setting('pix'); cfg jsonb := private.setting('cobranca');
  v numeric; dt date; hr time; e text; ts timestamp; r text; note text; nm text; due numeric;
begin
  perform pg_advisory_xact_lock(815015);
  select * into p from public.payment_proofs where id = p_proof for update;
  select * into c from public.charges where id = p.charge_id for update;
  if p.id is null or p.result <> 'analisando' or c.status not in ('aberto','informado') then return jsonb_build_object('resultado','conferir','mensagem','Esta cobrança já foi encerrada.'); end if;
  select full_name into nm from public.students where id = c.student_id;
  begin v := (d->>'valor')::numeric; exception when others then v := null; end;
  begin dt := (d->>'data')::date; exception when others then dt := null; end;
  begin hr := (d->>'hora')::time; exception when others then hr := null; end;
  e := regexp_replace(coalesce(d->>'id_transacao',''), '[^A-Za-z0-9]', '', 'g');

  if d ? 'falha' then m := array['A leitura automática não funcionou agora']; r := 'erro';
  elsif not coalesce((d->>'e_comprovante')::boolean, false) or not coalesce((d->>'legivel')::boolean, false) then r := 'ilegivel';
  elsif d->>'situacao' = 'agendado' or dt > private.today() then r := 'agendado';
  else
    if c.manual then m := m || 'A academia já recusou ou desfez um pagamento desta cobrança'::text; end if;
    if not coalesce((cfg->>'auto_baixa')::boolean, true) then m := m || 'A baixa automática está desligada'::text; end if;
    if d->>'tipo' is distinct from 'pix' then m := m || 'Não é um comprovante de Pix'::text; end if;
    if d->>'situacao' is distinct from 'concluido' then m := m || 'O comprovante não mostra o pagamento como concluído'::text; end if;
    if dt is null then m := m || 'Sem a data do pagamento'::text;
    elsif dt < (c.created_at at time zone 'America/Sao_Paulo')::date then m := m || ('O pagamento é de ' || to_char(dt,'DD/MM/YYYY') || ', antes de a cobrança existir'); end if;
    due := private.due_on(c, coalesce(dt, private.today()));
    if v is null then m := m || 'Sem o valor'::text;
    elsif abs(v - due) > 0.01 then m := m || ('O valor é ' || private.brl(v) || ' e o devido é ' || private.brl(due)); end if;
    if coalesce(px->>'nome','') = '' and coalesce(px->>'chave','') = '' then m := m || 'Cadastre o Pix da academia para conferir quem recebeu'::text;
    elsif not private.payee_ok(px, d->>'recebedor_nome', d->>'recebedor_chave') then m := m || ('Quem recebeu foi ' || coalesce(nullif(d->>'recebedor_nome',''), 'alguém não identificado') || ', e não a academia'); end if;
    -- o ID do Pix traz a data e a hora (em UTC) de quando foi feito
    if e !~ '^E\d{8}20\d{2}(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])([01]\d|2[0-3])[0-5]\d[A-Za-z0-9]{11}$' then m := m || 'O ID da transação Pix não aparece ou está fora do padrão'::text;
    else
      begin ts := to_timestamp(substr(e,10,12), 'YYYYMMDDHH24MI')::timestamp at time zone 'UTC' at time zone 'America/Sao_Paulo'; exception when others then ts := null; end;
      if ts is null or dt is null or (case when hr is null then abs(ts::date - dt) > 1 else abs(extract(epoch from ts - (dt + hr))) > 43200 end)
        then m := m || 'A data do comprovante não bate com a data dentro do ID da transação'::text; end if;
    end if;
    if exists (select 1 from public.payment_proofs x where x.charge_id <> c.id and x.result in ('aprovado','conferir') and (x.file_hash = p.file_hash or (length(e) > 10 and upper(x.e2e) = upper(e))
      or (hr is not null and x.data->>'valor' = d->>'valor' and x.data->>'data' = d->>'data' and x.data->>'hora' = d->>'hora' and private.plain(x.data->>'pagador_nome') = private.plain(d->>'pagador_nome')
        and private.same_id(x.e2e, e))))
      then m := m || 'Este comprovante já foi usado em outra cobrança'::text; end if;
    if jsonb_typeof(d->'sinais_de_edicao') = 'array' then m := m || array(select 'Possível edição: ' || left(x,160) from jsonb_array_elements_text(d->'sinais_de_edicao') x limit 4); end if;
    r := case when cardinality(m) = 0 then 'aprovado' else 'conferir' end;
  end if;

  note := case r when 'aprovado' then 'Pagamento confirmado pelo comprovante.'
    when 'agendado' then 'Este comprovante é de um agendamento: o dinheiro ainda não saiu da conta. Envie o comprovante de novo no dia em que o Pix for feito.'
    when 'ilegivel' then 'Não deu para ler um comprovante neste arquivo. Envie o PDF do banco ou um print nítido da tela inteira.'
    else 'Recebemos o comprovante. A academia vai conferir e a confirmação pode levar até 1 dia.' end;
  update public.payment_proofs set result = r, reasons = m, data = d, e2e = nullif(e,'') where id = p.id;
  if r = 'aprovado' then
    update public.charges set status='pago', paid_at = dt, paid_amount = v, method = 'Pix', auto_paid = true, proof_result = r, proof_note = note, informed_at = coalesce(informed_at, now()) where id = c.id;
    perform private.notify_staff('financeiro', 'Baixa automática', nm || ' pagou ' || private.brl(v) || ' (' || c.description || '). O comprovante passou em todas as conferências.', 'pagamento');
  elsif r = 'agendado' then
    update public.charges set status='aberto', informed_at = null, proof_result = r, proof_note = note where id = c.id;
    perform private.notify_staff('financeiro', 'Comprovante de agendamento', nm || ' enviou um agendamento, não um pagamento: ' || c.description || '. A cobrança continua em aberto.', 'pagamento');
  elsif r = 'ilegivel' then
    update public.charges set proof_result = r, proof_note = note where id = c.id;
  else
    update public.charges set status='informado', informed_at = coalesce(informed_at, now()), proof_result = 'conferir', proof_note = note where id = c.id;
    perform private.notify_staff('financeiro', 'Comprovante para conferir', nm || ', ' || c.description || '. ' || array_to_string(m, '. ') || '.', 'pagamento');
  end if;
  return jsonb_build_object('resultado', case when r = 'erro' then 'conferir' else r end, 'mensagem', note, 'motivos', to_jsonb(m)); end $$;

-- quem avisou que pagou não recebe mais lembrete daquela cobrança
create or replace function private.on_informed() returns trigger language plpgsql security definer set search_path = '' as $$
begin update public.outbox set status = 'cancelado' where kind = 'cobranca' and status = 'pendente' and dedupe like 'cob:' || new.id || ':%'; return null; end $$;
create trigger parar_lembrete after update on public.charges for each row when (new.status = 'informado' and old.status = 'aberto') execute function private.on_informed();

-- a baixa cancela só os lembretes da cobrança paga (antes cancelava os de todas as cobranças do aluno)
create or replace function private.on_paid() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'pago' and old.status <> 'pago' then
    perform private.notify(new.student_id, 'Pagamento confirmado', 'Recebemos ' || private.brl(new.paid_amount) || ' referente a ' || new.description || '. Obrigado!', 'pagamento', '{app,email}', 'financeiro', 'pago:' || new.id || ':' || new.paid_at);
    update public.outbox set status = 'cancelado' where student_id = new.student_id and kind = 'cobranca' and status = 'pendente'
      and (dedupe like 'cob:' || new.id || ':%' or not exists (select 1 from public.charges c where c.student_id = new.student_id and c.id <> new.id and c.status = 'aberto'));
  end if; return null; end $$;

create or replace function private.charge_message(p_charge uuid) returns text language plpgsql stable security definer set search_path = '' as $$
declare c public.charges; s public.students; cfg jsonb := private.setting('cobranca'); px jsonb := private.setting('pix'); t text;
begin
  select * into c from public.charges where id = p_charge; select * into s from public.students where id = c.student_id;
  t := case when c.due_date > private.today() then cfg->>'msg_antes' when c.due_date = private.today() then cfg->>'msg_dia' else cfg->>'msg_atraso' end;
  return private.fill(t, jsonb_build_object('nome', split_part(case when s.birth_date is not null and private.age(s.birth_date) < 18 then coalesce(nullif(s.guardian_name,''), s.full_name) else s.full_name end,' ',1),
    'aluno', s.full_name, 'descricao', c.description, 'valor', private.brl(private.total_due(c)), 'vencimento', to_char(c.due_date,'DD/MM/YYYY'),
    'pix', coalesce(nullif(px->>'chave','') || coalesce(' (' || nullif(px->>'nome','') || ')',''), 'consulte a academia'), 'link', coalesce(cfg->>'link',''), 'academia', private.setting('academia')->>'nome'));
end $$;

-- rotina diária: depois do último dia configurado, repete o lembrete a cada N dias até pagar; e lembra a equipe do que está parado
do $$ declare f text := pg_get_functiondef('private.daily_jobs(date)'::regprocedure); a text := 'to_jsonb(p_day - c.due_date) <@ (cob->''dias'')'; b text := 'return jsonb_build_object(''cobrancas_geradas'''; begin
  if position(a in f) = 0 or position(b in f) = 0 then raise exception 'daily_jobs mudou'; end if;
  f := replace(f, a, '(' || a || ' or (coalesce((cob->>''repetir'')::int,0) > 0 and p_day - c.due_date > (select max(x::int) from jsonb_array_elements_text(cob->''dias'') x) and p_day > c.due_date and (p_day - c.due_date - (select max(x::int) from jsonb_array_elements_text(cob->''dias'') x)) % (cob->>''repetir'')::int = 0))');
  f := replace(f, b, 'if exists (select 1 from public.charges where status=''informado'' and informed_at < now() - interval ''20 hours'') then
    perform private.notify_staff(''financeiro'', ''Pagamentos esperando conferência'', ''Há '' || (select count(*) from public.charges where status=''informado'' and informed_at < now() - interval ''20 hours'') || '' pagamento(s) que alunos informaram e ainda não foram conferidos. O prazo prometido é de 1 dia.'', ''pagamento'', ''conf:'' || p_day); end if;
  ' || b);
  execute f; end $$;

update public.settings set value = value || '{"auto_baixa":true,"repetir":7,"link":"https://tatame-crm.pages.dev/#/meu/pagamentos"}'
  || jsonb_build_object('msg_antes', replace(value->>'msg_antes', 'Se já pagou, informe pela sua conta.', 'Pague ou envie o comprovante em {link}'),
     'msg_dia', replace(value->>'msg_dia', 'Se já pagou, é só informar pela sua conta.', 'Pague ou envie o comprovante em {link}'),
     'msg_atraso', replace(value->>'msg_atraso', 'Se precisar conversar,', 'Pague ou envie o comprovante em {link} . Se precisar conversar,')) where key = 'cobranca';

revoke execute on function private.due_on(public.charges,date), private.plain(text), private.payee_ok(jsonb,text,text), private.on_informed(), private.same_id(text,text), public.proof_access(uuid), public.proof_start(uuid,uuid,text,text), public.proof_apply(uuid,jsonb) from public, anon, authenticated;
grant execute on function public.proof_access(uuid) to authenticated, service_role;
grant execute on function public.proof_start(uuid,uuid,text,text), public.proof_apply(uuid,jsonb) to service_role;
