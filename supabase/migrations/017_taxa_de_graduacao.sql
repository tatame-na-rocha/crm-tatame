-- Taxa de graduação: valor por faixa e por grau, cobrada como a mensalidade, com isenção que o aluno não vê.
create table public.grad_fee_values (belt text primary key references public.belt_rules(id) on delete cascade, fee numeric(10,2) not null default 0 check (fee >= 0), degree_fee numeric(10,2) not null default 0 check (degree_fee >= 0));
insert into public.grad_fee_values(belt) select id from public.belt_rules;
alter table public.grad_fee_values enable row level security;
revoke all on public.grad_fee_values from anon, authenticated; grant select, update on public.grad_fee_values to authenticated; grant select, insert, update, delete on public.grad_fee_values to service_role;
create policy equipe_ver on public.grad_fee_values for select to authenticated using ((select public.can('financeiro')));
create policy equipe_mudar on public.grad_fee_values for update to authenticated using ((select public.can('financeiro','edit'))) with check ((select public.can('financeiro','edit')));

-- decisão de cada graduação. Só as funções abaixo leem e gravam: o aluno não pode descobrir uma surpresa por aqui.
create table public.grad_fees (id uuid primary key default gen_random_uuid(), student_id uuid not null references public.students(id) on delete cascade, belt text not null references public.belt_rules(id), degree int not null default 0 check (degree >= 0),
  kind text not null check (kind in ('pendente','isento','cobrado')), charge_id uuid references public.charges(id) on delete set null, by_user uuid default auth.uid(), updated_at timestamptz not null default now(), unique (student_id, belt, degree));
create index on public.grad_fees(charge_id);
alter table public.grad_fees enable row level security; revoke all on public.grad_fees from anon, authenticated; grant select, insert, update, delete on public.grad_fees to service_role;
create trigger auditoria after insert or update or delete on public.grad_fees for each row execute function private.audit();

update public.settings set value = '{"taxa_auto":false,"taxa_prazo":5}'::jsonb || value where key = 'cobranca';

create or replace function private.grad_label(p_belt text, p_degree int) returns text language sql stable security definer set search_path = '' as $$
  select case when p_degree > 0 then p_degree || 'º grau, faixa ' else 'faixa ' end || lower(name) from public.belt_rules where id = p_belt $$;
create or replace function private.grad_value(p_belt text, p_degree int) returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select case when p_degree > 0 then degree_fee else fee end from public.grad_fee_values where belt = p_belt), 0) $$;

-- próximo passo de cada aluno ativo. "perto": falta até 1 mês e já fez pelo menos 3 de cada 4 aulas pedidas
create or replace function private.grad_next() returns table(student_id uuid, belt text, degree int, perto boolean, apto boolean) language sql stable security definer set search_path = '' as $$
  select g.id, case when g.degree < g.max_degree then g.belt else g.next_belt end, case when g.degree < g.max_degree then g.degree + 1 else 0 end,
    g.months_degree >= g.months_per_degree - 1 and g.classes_degree >= g.classes_per_degree * 0.75 and (g.degree < g.max_degree or (g.months_belt >= g.min_months - 1 and coalesce(g.age,0) >= g.next_min_age)),
    g.ready_degree or g.ready_belt
  from public.v_graduation g where g.status = 'ativo' and (g.degree < g.max_degree or g.next_belt is not null) $$;

create or replace function private.make_grad_fee(p_student uuid, p_belt text, p_degree int, p_amount numeric, p_due date, p_channels text[]) returns uuid language plpgsql security definer set search_path = '' as $$
declare cid uuid; st text; mx int; begin
  perform pg_advisory_xact_lock(hashtext('taxa' || p_student || p_belt || p_degree));
  select max_degree into mx from public.belt_rules where id = p_belt; if mx is null or p_degree < 0 or p_degree > mx then raise exception 'Confira a faixa e o grau.'; end if;
  if not exists (select 1 from public.students where id = p_student and status in ('ativo','trancado')) then raise exception 'Aluno não encontrado ou inativo.'; end if;
  if coalesce(p_amount,0) <= 0 or p_amount > 100000 then raise exception 'Informe o valor da taxa.'; end if;
  if p_due is null or p_due < private.today() then raise exception 'O vencimento não pode ser no passado.'; end if;
  select c.status into st from public.grad_fees f join public.charges c on c.id = f.charge_id where f.student_id = p_student and f.belt = p_belt and f.degree = p_degree;
  if st = 'pago' then raise exception 'Esta taxa já foi paga.'; elsif st in ('aberto','informado') then raise exception 'Esta taxa já foi cobrada e está em aberto.'; end if;
  insert into public.charges(student_id, category, description, amount, due_date) values (p_student, 'Taxa de graduação', 'Taxa de graduação (' || private.grad_label(p_belt, p_degree) || ')', round(p_amount,2), p_due) returning id into cid;
  insert into public.grad_fees(student_id, belt, degree, kind, charge_id) values (p_student, p_belt, p_degree, 'cobrado', cid)
    on conflict (student_id, belt, degree) do update set kind = 'cobrado', charge_id = cid, by_user = auth.uid(), updated_at = now();
  perform private.notify(p_student, 'Taxa de graduação', private.charge_message(cid), 'cobranca', p_channels, 'financeiro', 'cob:' || cid || ':nova');
  return cid; end $$;

create or replace function public.charge_grad_fee(p_student uuid, p_belt text, p_degree int, p_amount numeric, p_due date) returns uuid language plpgsql security definer set search_path = '' as $$
begin perform private.need('financeiro'); return private.make_grad_fee(p_student, p_belt, p_degree, p_amount, p_due, array(select jsonb_array_elements_text(private.setting('cobranca')->'canais'))); end $$;

-- isentar: cancela a cobrança em aberto, se houver. O aluno não recebe nenhum aviso.
create or replace function public.waive_grad_fee(p_student uuid, p_belt text, p_degree int) returns void language plpgsql security definer set search_path = '' as $$
declare c public.charges; begin
  perform private.need('financeiro'); perform pg_advisory_xact_lock(hashtext('taxa' || p_student || p_belt || p_degree));
  if not exists (select 1 from public.belt_rules where id = p_belt and p_degree between 0 and max_degree) then raise exception 'Confira a faixa e o grau.'; end if;
  select x.* into c from public.grad_fees f join public.charges x on x.id = f.charge_id where f.student_id = p_student and f.belt = p_belt and f.degree = p_degree for update of x;
  if c.status = 'pago' then raise exception 'Esta taxa já foi paga.'; elsif c.status = 'informado' then raise exception 'O aluno avisou que pagou. Confira o pagamento antes de isentar.'; end if;
  if c.status = 'aberto' then update public.charges set status = 'cancelado' where id = c.id;
    update public.outbox set status = 'cancelado' where status = 'pendente' and dedupe like 'cob:' || c.id || ':%'; end if;
  insert into public.grad_fees(student_id, belt, degree, kind) values (p_student, p_belt, p_degree, 'isento')
    on conflict (student_id, belt, degree) do update set kind = 'isento', charge_id = null, by_user = auth.uid(), updated_at = now(); end $$;

-- quem graduou não decidiu a taxa: fica pendente para o financeiro
create or replace function public.grad_fee_pending(p_student uuid, p_belt text, p_degree int) returns void language plpgsql security definer set search_path = '' as $$
declare v numeric := private.grad_value(p_belt, p_degree); begin
  perform private.need('graduacao'); if v <= 0 or not exists (select 1 from public.graduations where student_id = p_student and belt = p_belt and degree = p_degree) then return; end if;
  insert into public.grad_fees(student_id, belt, degree, kind) values (p_student, p_belt, p_degree, 'pendente') on conflict (student_id, belt, degree) do nothing;
  if found then perform private.notify_staff('financeiro', 'Graduação sem taxa cobrada', (select full_name from public.students where id = p_student) || ' recebeu ' || private.grad_label(p_belt, p_degree) || ' e a taxa de ' || private.brl(v) || ' ainda não foi cobrada. Cobre ou isente em Financeiro, Taxa de faixa.', 'pagamento', 'taxa:' || p_student || ':' || p_belt || ':' || p_degree); end if; end $$;

create or replace function public.grad_fee_list() returns table(student_id uuid, full_name text, photo_path text, belt text, degree int, label text, valor numeric, proximo boolean, perto boolean, apto boolean, professor boolean, situacao text, charge_id uuid, due_date date, amount numeric) language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.can('financeiro') then raise exception 'Sua conta não tem permissão para isso.' using errcode = '42501'; end if;
  return query with n as (select * from private.grad_next()), k as (
    select n.student_id sid, n.belt b, n.degree d, true prox, n.perto pt, n.apto ap from n
    union all select f.student_id, f.belt, f.degree, false, false, false from public.grad_fees f where not exists (select 1 from n where n.student_id = f.student_id and n.belt = f.belt and n.degree = f.degree))
  select s.id, s.full_name, s.photo_path, k.b, k.d, private.grad_label(k.b, k.d), private.grad_value(k.b, k.d), k.prox, k.pt, k.ap, exists (select 1 from public.staff t where t.student_id = s.id),
    case when f.kind = 'cobrado' then coalesce(nullif(c.status,'cancelado'),'cancelado') else f.kind end, c.id, c.due_date, c.amount
  from k join public.students s on s.id = k.sid left join public.grad_fees f on f.student_id = k.sid and f.belt = k.b and f.degree = k.d left join public.charges c on c.id = f.charge_id
  order by k.ap desc, k.pt desc, s.full_name, k.d; end $$;

create or replace function private.auto_grad_fees() returns int language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0; cfg jsonb := private.setting('cobranca'); begin
  for r in select x.*, private.grad_value(x.belt, x.degree) v from private.grad_next() x where x.perto and private.grad_value(x.belt, x.degree) > 0
    and not exists (select 1 from public.grad_fees f where f.student_id = x.student_id and f.belt = x.belt and f.degree = x.degree) and not exists (select 1 from public.staff t where t.student_id = x.student_id) loop
    perform private.make_grad_fee(r.student_id, r.belt, r.degree, r.v, private.today() + coalesce((cfg->>'taxa_prazo')::int, 5), array(select jsonb_array_elements_text(cfg->'canais'))); n := n + 1; end loop; return n; end $$;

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
  delete from public.site_visits where at < now() - interval '400 days'; delete from private.link_attempts where at < now() - interval '1 day';
  if exists (select 1 from public.charges where status='informado' and informed_at < now() - interval '20 hours') then
    perform private.notify_staff('financeiro', 'Pagamentos esperando conferência', 'Há ' || (select count(*) from public.charges where status='informado' and informed_at < now() - interval '20 hours') || ' pagamento(s) que alunos informaram e ainda não foram conferidos. O prazo prometido é de 1 dia.', 'pagamento', 'conf:' || p_day); end if;
  return jsonb_build_object('cobrancas_geradas', n_ger, 'lembretes', n_cob, 'aniversarios', n_ani, 'avisos_aula', n_aul); end $function$;

CREATE OR REPLACE FUNCTION public.remind_charge(p_charge uuid, p_channels text[])
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.charges; msg text; begin
  perform private.need('financeiro');
  select * into c from public.charges where id = p_charge; if c.id is null or c.status not in ('aberto') then raise exception 'Cobrança não está em aberto.'; end if;
  msg := private.charge_message(p_charge);
  perform private.notify(c.student_id, case when c.due_date < private.today() then case when c.category = 'Mensalidade' then 'Mensalidade em atraso' else c.category || ': pagamento em atraso' end else 'Lembrete de pagamento' end, msg, 'cobranca', p_channels, 'financeiro');
  return msg; end $function$;

revoke execute on function private.grad_label(text,int), private.grad_value(text,int), private.grad_next(), private.make_grad_fee(uuid,text,int,numeric,date,text[]), private.auto_grad_fees(), private.daily_jobs(date), public.remind_charge(uuid,text[]), public.charge_grad_fee(uuid,text,int,numeric,date), public.waive_grad_fee(uuid,text,int), public.grad_fee_pending(uuid,text,int), public.grad_fee_list() from public, anon, authenticated;
grant execute on function public.remind_charge(uuid,text[]), public.charge_grad_fee(uuid,text,int,numeric,date), public.waive_grad_fee(uuid,text,int), public.grad_fee_pending(uuid,text,int), public.grad_fee_list() to authenticated;
