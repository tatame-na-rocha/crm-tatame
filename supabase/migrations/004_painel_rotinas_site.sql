-- ───────── painel ─────────
create or replace function public.dashboard() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t date := private.today(); j jsonb; risk int := coalesce((private.setting('presenca')->>'dias_risco')::int, 10); begin
  if not private.is_staff() then raise exception 'Acesso restrito à equipe.' using errcode = '42501'; end if;
  j := jsonb_build_object('hoje', t,
    'ativos', (select count(*) from public.students where status='ativo'),
    'pendentes', (select count(*) from public.students where status='pendente'),
    'novos_mes', (select count(*) from public.students where status='ativo' and enrolled_at >= date_trunc('month', t)),
    'sem_rosto', (select count(*) from public.students s where status='ativo' and not exists (select 1 from public.faces f where f.student_id = s.id)),
    'aulas_hoje', (select coalesce(jsonb_agg(jsonb_build_object('class_id', c.id, 'nome', c.name, 'cor', c.color, 'inicio', to_char(sc.start_time,'HH24:MI'), 'fim', to_char(sc.end_time,'HH24:MI'),
        'cancelada', private.cancelled(c.id, t), 'alunos', (select count(*) from public.enrollments e join public.students s on s.id=e.student_id where e.class_id=c.id and s.status='ativo'),
        'presentes', (select count(*) from public.attendance a where a.class_id=c.id and a.date=t)) order by sc.start_time), '[]')
      from public.schedules sc join public.classes c on c.id=sc.class_id where c.active and sc.weekday = extract(dow from t)),
    'sumidos', (select coalesce(jsonb_agg(x), '[]') from (select s.id, s.full_name, s.photo_path, coalesce(nullif(s.phone,''), s.guardian_phone) phone, t - greatest(coalesce(max(a.date), s.enrolled_at), s.enrolled_at) dias
        from public.students s left join public.attendance a on a.student_id=s.id where s.status='ativo' group by s.id having t - greatest(coalesce(max(a.date), s.enrolled_at), s.enrolled_at) >= risk order by 5 desc limit 12) x),
    'aniversarios', (select coalesce(jsonb_agg(x order by dias), '[]') from (select * from private.birthdays(7)) x),
    'docs_pendentes', (select count(*) from public.doc_requests where status='pendente'),
    'leads_novos', (select count(*) from public.leads where status='novo'),
    'experimentais_hoje', (select count(*) from public.leads where status='agendado' and trial_date = t),
    'presencas_semana', (select coalesce(jsonb_agg(jsonb_build_object('semana', to_char(w,'DD/MM'), 'n', (select count(*) from public.attendance where date >= w::date and date < w::date + 7)) order by w), '[]')
      from generate_series(date_trunc('week', t::timestamp) - interval '11 weeks', date_trunc('week', t::timestamp), '1 week') w),
    'proximos_eventos', (select coalesce(jsonb_agg(x), '[]') from (select id, kind, title, start_date, end_date from public.events where end_date >= t order by start_date limit 5) x));
  if public.can('financeiro') then j := j || jsonb_build_object('financeiro', (select jsonb_build_object(
      'recebido_mes', coalesce((select sum(paid_amount) from public.charges where status='pago' and paid_at >= date_trunc('month', t)),0),
      'a_receber_mes', coalesce((select sum(private.total_due(c)) from public.charges c where status in ('aberto','informado') and due_date >= date_trunc('month', t) and due_date < date_trunc('month', t) + interval '1 month'),0),
      'atrasado', coalesce((select sum(private.total_due(c)) from public.charges c where status='aberto' and due_date < t),0),
      'atrasados_n', (select count(distinct student_id) from public.charges where status='aberto' and due_date < t),
      'informados', (select count(*) from public.charges where status='informado')))); end if;
  return j; end $$;

create or replace function private.birthdays(p_days int) returns table(id uuid, tipo text, nome text, photo_path text, phone text, dia date, faz int, dias int)
language sql stable security definer set search_path = '' as $$
  select * from (
    select x.id, x.tipo, x.nome, x.photo_path, x.phone, n.d, extract(year from n.d)::int - extract(year from x.b)::int, n.d - private.today()
    from (select s.id, 'aluno' tipo, s.full_name nome, s.photo_path, coalesce(nullif(s.phone,''), s.guardian_phone) phone, s.birth_date b from public.students s where s.status='ativo' and s.birth_date is not null
          union all select s.id, 'equipe', s.full_name, null, s.phone, s.birth_date from public.staff s where s.active and s.birth_date is not null) x
    -- somar anos a 29/02 cai em 28/02 nos anos comuns
    cross join lateral (select (x.b + make_interval(years => extract(year from private.today())::int - extract(year from x.b)::int))::date c) y
    cross join lateral (select case when y.c >= private.today() then y.c else (x.b + make_interval(years => extract(year from private.today())::int + 1 - extract(year from x.b)::int))::date end d) n) q(id,tipo,nome,photo_path,phone,dia,faz,dias)
  where q.dias <= p_days order by q.dias, q.nome $$;
create or replace function public.birthdays(p_days int default 60) returns table(id uuid, tipo text, nome text, photo_path text, phone text, dia date, faz int, dias int)
language plpgsql stable security definer set search_path = '' as $$
begin if not public.can('alunos') then raise exception 'Acesso restrito.' using errcode='42501'; end if; return query select * from private.birthdays(least(p_days, 366)); end $$;

-- ───────── relatório financeiro ─────────
create or replace function public.finance_report(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t date := private.today(); begin
  if not public.can('financeiro') then raise exception 'Acesso restrito ao financeiro.' using errcode = '42501'; end if;
  return (with rec as (
      select paid_at d, category cat, paid_amount v, coalesce(method,'Não informado') m from public.charges where status='pago' and paid_at between p_from and p_to
      union all select paid_at, category, amount, coalesce(method,'Não informado') from public.fin_entries where kind='receita' and paid_at between p_from and p_to),
    des as (select paid_at d, category cat, amount v from public.fin_entries where kind='despesa' and paid_at between p_from and p_to
      union all select paid_at, 'Salários', total from public.payroll where status='pago' and paid_at between p_from and p_to)
    select jsonb_build_object(
      'receitas', coalesce((select sum(v) from rec),0), 'despesas', coalesce((select sum(v) from des),0),
      'receitas_cat', (select coalesce(jsonb_agg(x),'[]') from (select cat, sum(v) v from rec group by 1 order by 2 desc) x),
      'despesas_cat', (select coalesce(jsonb_agg(x),'[]') from (select cat, sum(v) v from des group by 1 order by 2 desc) x),
      'formas', (select coalesce(jsonb_agg(x),'[]') from (select m, sum(v) v, count(*) n from rec group by 1 order by 2 desc) x),
      'meses', (select coalesce(jsonb_agg(jsonb_build_object('mes', to_char(m,'YYYY-MM'),
          'receitas', coalesce((select sum(paid_amount) from public.charges where status='pago' and date_trunc('month',paid_at)=m),0) + coalesce((select sum(amount) from public.fin_entries where kind='receita' and date_trunc('month',paid_at)=m),0),
          'despesas', coalesce((select sum(amount) from public.fin_entries where kind='despesa' and date_trunc('month',paid_at)=m),0) + coalesce((select sum(total) from public.payroll where status='pago' and date_trunc('month',paid_at)=m),0)) order by m),'[]')
        from generate_series(date_trunc('month', p_to::timestamp) - interval '11 months', date_trunc('month', p_to::timestamp), '1 month') m),
      'faturado', coalesce((select sum(amount-discount) from public.charges where status<>'cancelado' and due_date between p_from and p_to),0),
      'em_atraso', coalesce((select sum(private.total_due(c)) from public.charges c where status='aberto' and due_date < t),0),
      'inadimplentes', (select coalesce(jsonb_agg(x),'[]') from (select s.id, s.full_name, count(*) n, sum(private.total_due(c)) v, max(t - c.due_date) dias from public.charges c join public.students s on s.id=c.student_id
          where c.status='aberto' and c.due_date < t group by s.id order by 4 desc) x),
      'contas_a_pagar', coalesce((select sum(amount) from public.fin_entries where kind='despesa' and paid_at is null),0) + coalesce((select sum(total) from public.payroll where status='aberto'),0),
      'previsto_mensal', coalesce((select sum(greatest(p.amount - s.discount,0)/p.months) from public.subscriptions s join public.plans p on p.id=s.plan_id join public.students st on st.id=s.student_id where s.active and st.status='ativo'),0),
      'alunos_pagantes', (select count(*) from public.subscriptions s join public.students st on st.id=s.student_id where s.active and st.status='ativo'))); end $$;

-- ───────── site ─────────
create or replace function public.site_track(p jsonb) returns void language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.site_visits where at > now() - interval '1 minute') > 120 then return; end if;
  if coalesce(p->>'session','') !~ '^[a-z0-9]{8,40}$' then return; end if;
  insert into public.site_visits(session, event, path, referrer, source, device) values (p->>'session',
    case when p->>'event' in ('visita','whatsapp','formulario') then p->>'event' else 'visita' end,
    left(p->>'path',200), left(p->>'referrer',200), left(p->>'source',60), case when p->>'device' = 'celular' then 'celular' else 'computador' end); end $$;

create or replace function public.site_lead(p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare ph text := regexp_replace(coalesce(p->>'phone',''),'\D','','g'); nm text := left(trim(coalesce(p->>'name','')),120); begin
  if coalesce(p->>'empresa','') <> '' then return; end if; -- campo-armadilha para robôs
  if length(nm) < 2 then raise exception 'Informe o nome.'; end if;
  if (select count(*) from public.leads where source='site' and created_at > now() - interval '1 hour') >= 60 then raise exception 'Muitos envios agora. Fale pelo WhatsApp.'; end if;
  if exists (select 1 from public.leads where source='site' and lower(name)=lower(nm) and created_at > now() - interval '10 minutes') then return; end if;
  insert into public.leads(name, age, guardian, phone, email, interest, class_name, day, message, source) values (nm,
    case when p->>'age' ~ '^\d{1,2}$' then (p->>'age')::int end, left(p->>'guardian',120), nullif(left(ph,15),''), left(p->>'email',120),
    left(p->>'interest',40), left(p->>'class_name',40), left(p->>'day',20), left(p->>'message',600), 'site');
  perform private.notify_staff('site', 'Novo contato pelo site', nm || coalesce(' · ' || nullif(left(p->>'interest',40),''),'') || coalesce(' · turma ' || nullif(left(p->>'class_name',40),''),''), 'lead'); end $$;

create or replace function public.site_stats(p_days int default 30) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare d0 date := private.today() - (least(greatest(p_days,1),365) - 1); begin
  if not public.can('site') then raise exception 'Acesso restrito.' using errcode='42501'; end if;
  return (with v as (select *, (at at time zone 'America/Sao_Paulo')::date dia from public.site_visits where at > now() - make_interval(days => least(p_days,365) + 1)), w as (select * from v where dia >= d0)
    select jsonb_build_object('visitas', (select count(*) from w where event='visita'), 'visitantes', (select count(distinct session) from w),
      'whatsapp', (select count(*) from w where event='whatsapp'), 'formularios', (select count(*) from w where event='formulario'),
      'celular', (select count(distinct session) from w where device='celular'),
      'dias', (select coalesce(jsonb_agg(jsonb_build_object('dia', to_char(g,'YYYY-MM-DD'), 'n', (select count(distinct session) from w where dia=g::date)) order by g),'[]') from generate_series(d0::timestamp, private.today()::timestamp,'1 day') g),
      'origens', (select coalesce(jsonb_agg(x),'[]') from (select coalesce(nullif(source,''),'Direto') o, count(distinct session) n from w group by 1 order by 2 desc limit 8) x),
      'leads', (select count(*) from public.leads where created_at >= d0), 'matriculados', (select count(*) from public.leads where status='matriculado' and created_at >= d0))); end $$;

create or replace function public.lead_to_student(p_lead uuid) returns uuid language plpgsql security definer set search_path = '' as $$
declare l public.leads; sid uuid; begin
  perform private.need('alunos'); perform private.need('site'); select * into l from public.leads where id = p_lead for update;
  if l.student_id is not null then return l.student_id; end if;
  insert into public.students(full_name, phone, email, guardian_name, guardian_phone, status) values (l.name, case when l.guardian is null then l.phone end, l.email, l.guardian, case when l.guardian is not null then l.phone end, 'pendente') returning id into sid;
  insert into public.enrollments select sid, id from public.classes where name = l.class_name limit 1;
  update public.leads set status='matriculado', student_id = sid, updated_at = now() where id = p_lead; return sid; end $$;

-- ───────── rotina diária ─────────
create or replace function private.daily_jobs(p_day date default private.today()) returns jsonb language plpgsql security definer set search_path = '' as $$
declare cob jsonb := private.setting('cobranca'); ani jsonb := private.setting('aniversario'); aul jsonb := private.setting('aulas');
  r record; n_cob int := 0; n_ger int := 0; n_ani int := 0; n_aul int := 0; ch text[]; begin
  if coalesce((cob->>'auto_gerar')::boolean, false) then n_ger := private.make_charges(p_day) + private.make_charges((p_day + 7)::date); end if;
  if coalesce((cob->>'auto_lembrar')::boolean, false) then
    ch := array(select jsonb_array_elements_text(cob->'canais'));
    for r in select c.id, c.student_id, c.due_date, p_day - c.due_date as off from public.charges c join public.students s on s.id = c.student_id
      where c.status='aberto' and s.status <> 'inativo' and to_jsonb(p_day - c.due_date) <@ (cob->'dias') loop
      perform private.notify(r.student_id, case when r.off > 0 then 'Mensalidade em atraso' when r.off = 0 then 'Sua mensalidade vence hoje' else 'Sua mensalidade vence em breve' end,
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
  return jsonb_build_object('cobrancas_geradas', n_ger, 'lembretes', n_cob, 'aniversarios', n_ani, 'avisos_aula', n_aul); end $$;

create or replace function public.run_daily_now() returns jsonb language plpgsql security definer set search_path = '' as $$
begin perform private.need('config'); return private.daily_jobs(); end $$;

-- fila usada pela função de envio (só o servidor)
create or replace function public.claim_outbox(p_channel text, p_limit int) returns setof public.outbox language sql security definer set search_path = '' as $$
  update public.outbox set status='enviando', attempts = attempts + 1, claimed_at = now() where id in (
    select id from public.outbox where channel = p_channel and (status='pendente' or (status='enviando' and claimed_at < now() - interval '15 minutes')) and attempts < 4 and created_at > now() - interval '3 days'
    order by created_at limit p_limit for update skip locked) returning * $$;
create or replace function public.check_cron(p_secret text) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from private.secrets where key='cron' and value = p_secret) $$;

-- limite de contas novas por hora (só o servidor chama)
create table private.signups (ip text, at timestamptz not null default now());
create or replace function public.signup_allowed(p_ip text) returns boolean language plpgsql security definer set search_path = '' as $$
begin
  delete from private.signups where at < now() - interval '1 day';
  if (select count(*) from private.signups where at > now() - interval '1 hour') >= 200
     or (select count(*) from private.signups where ip = p_ip and at > now() - interval '1 hour') >= 30 then return false; end if;
  insert into private.signups(ip) values (left(p_ip, 60)); return true; end $$;

-- ───────── quem executa o quê ─────────
revoke execute on all functions in schema public, private from public, anon, authenticated;
grant execute on function private.today(), private.is_staff(), private.my_students(), private.my_classes(), private.my_staff_id(), private.age(date,date),
  private.next_belt(text,int), private.total_due(public.charges), private.cancelled(uuid,date) to authenticated;
grant execute on function public.can(text,text), public.claim_owner(text), public.update_me(text,text), public.set_access(uuid,text,text[],boolean), public.link_staff_user(uuid,uuid),
  public.register_student(jsonb), public.link_student(text), public.update_my_student(uuid,jsonb), public.save_face(uuid,jsonb,text), public.delete_face(uuid), public.inform_payment(uuid,text),
  public.read_notifications(), public.publish_notice(text,text,text[],uuid,uuid), public.student_stats(uuid), public.generate_charges(date), public.remind_charge(uuid,text[]), public.generate_payroll(date),
  public.send_document(uuid,uuid[],text[]), public.sign_document(uuid,text,text,text), public.dashboard(), public.birthdays(int), public.finance_report(date,date), public.site_stats(int),
  public.lead_to_student(uuid), public.run_daily_now() to authenticated;
grant execute on function public.owner_exists(), public.site_track(jsonb), public.site_lead(jsonb) to anon, authenticated;
grant execute on all functions in schema public, private to service_role;
revoke all on public.v_graduation, public.v_charges from anon, authenticated;
grant select on public.v_graduation, public.v_charges to authenticated, service_role;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
