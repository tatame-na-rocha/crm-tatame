-- Quem já treinava aqui antes do sistema: tempo de casa e frequência contam para a graduação.
-- As aulas de antes são estimadas (semanas x aulas por semana) e somadas às presenças registradas.
alter table public.students add column prior_weekly numeric(3,1) check (prior_weekly between 0 and 14);
grant update (prior_weekly) on public.students to authenticated;
alter table public.bjj_history add column member boolean not null default false, add column member_since date, add column weekly numeric(3,1), add column degree_date date;

-- desde quando a presença do aluno é registrada no sistema
create or replace function private.system_since(s public.students) returns date language sql stable set search_path = '' as $$
  select greatest(s.enrolled_at, (s.created_at at time zone 'America/Sao_Paulo')::date) $$;
create or replace function private.prior_classes(s public.students, p_since date) returns int language sql stable set search_path = '' as $$
  select greatest(0, floor((private.system_since(s) - greatest(p_since, s.enrolled_at)) / 7.0 * coalesce(s.prior_weekly, 0)))::int $$;

drop view public.v_graduation;
create view public.v_graduation with (security_invoker = true) as
  with b as (
    select s.id, s.full_name, s.status, s.birth_date, s.photo_path, s.belt, s.degree, s.belt_since, s.degree_since, private.age(s.birth_date) as age,
      r.name as belt_name, r.color, r.stripe, r.ord, r.max_degree, r.min_months, r.months_per_degree, r.classes_per_degree,
      (extract(year from age(private.today(), s.belt_since))*12 + extract(month from age(private.today(), s.belt_since)))::int as months_belt,
      (extract(year from age(private.today(), s.degree_since))*12 + extract(month from age(private.today(), s.degree_since)))::int as months_degree,
      (select count(*) from public.attendance a where a.student_id = s.id and a.date >= s.belt_since)::int + private.prior_classes(s, s.belt_since) as classes_belt,
      (select count(*) from public.attendance a where a.student_id = s.id and a.date >= s.degree_since)::int + private.prior_classes(s, s.degree_since) as classes_degree,
      (select count(*) from public.attendance a where a.student_id = s.id)::int + private.prior_classes(s, s.enrolled_at) as classes_total,
      (select max(a.date) from public.attendance a where a.student_id = s.id) as last_seen,
      private.next_belt(s.belt, private.age(s.birth_date)) as next_belt,
      s.enrolled_at, s.prior_weekly, private.prior_classes(s, s.enrolled_at) as prior_total, private.prior_classes(s, s.belt_since) as prior_belt, private.prior_classes(s, s.degree_since) as prior_degree,
      (extract(year from age(private.today(), s.enrolled_at))*12 + extract(month from age(private.today(), s.enrolled_at)))::int as months_here
    from public.students s join public.belt_rules r on r.id = s.belt)
  select b.*, n.name as next_belt_name, n.min_age as next_min_age,
    (b.degree < b.max_degree and b.months_degree >= b.months_per_degree and b.classes_degree >= b.classes_per_degree) as ready_degree,
    (n.id is not null and b.degree >= b.max_degree and b.months_belt >= b.min_months and coalesce(b.age, 0) >= n.min_age
      and b.months_degree >= b.months_per_degree and b.classes_degree >= b.classes_per_degree) as ready_belt
  from b left join public.belt_rules n on n.id = b.next_belt;
revoke all on public.v_graduation from anon, authenticated;
grant select on public.v_graduation to authenticated, service_role;

-- a frequência e o "sentindo falta" só cobram aulas a partir do dia em que o aluno entrou no sistema
create or replace function public.student_stats(p_student uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare j jsonb; begin
  if not public.can('presenca') then perform private.need_mine(p_student); end if;
  with s as (select * from public.students where id = p_student),
  d as (select g::date d from s, generate_series(greatest(private.today() - 89, private.system_since(s)), private.today(), '1 day') g),
  prev as (select d.d from d join public.schedules sc on sc.weekday = extract(dow from d.d) join public.enrollments e on e.class_id = sc.class_id and e.student_id = p_student
    where not private.cancelled(sc.class_id, d.d) and (d.d < private.today() or exists (select 1 from public.attendance a where a.student_id = p_student and a.date = d.d))),
  a as (select date from public.attendance where student_id = p_student)
  select jsonb_build_object('previstas_90', (select count(*) from prev), 'presencas_90', (select count(*) from a where date > private.today() - 90),
    'previstas_30', (select count(*) from prev where d > private.today() - 30), 'presencas_30', (select count(*) from a where date > private.today() - 30),
    'total', (select count(*) from a), 'ultima', (select max(date) from a),
    'por_mes', (select coalesce(jsonb_agg(jsonb_build_object('mes', to_char(m,'YYYY-MM'), 'n', (select count(*) from a where date_trunc('month', date) = m)) order by m), '[]')
       from generate_series(date_trunc('month', private.today()::timestamp) - interval '11 months', date_trunc('month', private.today()::timestamp), '1 month') m)) into j;
  return j; end $$;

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
    'sumidos', (select coalesce(jsonb_agg(x), '[]') from (select s.id, s.full_name, s.photo_path, coalesce(nullif(s.phone,''), s.guardian_phone) phone, t - greatest(max(a.date), private.system_since(s)) dias
        from public.students s left join public.attendance a on a.student_id=s.id where s.status='ativo' group by s.id having t - greatest(max(a.date), private.system_since(s)) >= risk order by 5 desc limit 12) x),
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

-- cadastro feito pela equipe com graus: guarda a data da faixa e a do último grau
create or replace function private.first_belt() returns trigger language plpgsql security definer set search_path = '' as $$
declare dois boolean := new.degree > 0 and new.degree_since > new.belt_since; begin
  if dois then insert into public.graduations(student_id, belt, degree, date, notes, created_at) values (new.id, new.belt, 0, new.belt_since, 'Faixa no cadastro', now() - interval '2 seconds'); end if;
  insert into public.graduations(student_id, belt, degree, date, notes, created_at) values (new.id, new.belt, new.degree, case when dois then new.degree_since else new.belt_since end, 'Faixa no cadastro', now() - interval '1 second');
  return null; end $$;

create or replace function public.save_history(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; tr boolean := (p->>'trained')::boolean; b public.belt_rules; dg int := coalesce(nullif(p->>'degree','')::int, 0);
  dt date := nullif(p->>'belt_date','')::date; yr int := nullif(p->>'start_year','')::int; novo boolean; mb boolean := coalesce((p->>'member')::boolean, false);
  dd date := nullif(p->>'degree_date','')::date; ms date := nullif(p->>'member_since','')::date; wk numeric := nullif(p->>'weekly','')::numeric; casa text := coalesce(private.setting('academia')->>'nome','Tatame na Rocha');
begin
  if not exists (select 1 from private.my_pending() m where m = p_student) then raise exception 'Este cadastro já foi avaliado pela academia.' using errcode = '42501'; end if;
  select * into s from public.students where id = p_student;
  if tr is null then raise exception 'Informe se já treinou jiu-jitsu.'; end if;
  if tr then
    select * into b from public.belt_rules where id = p->>'belt';
    if b.id is null then raise exception 'Escolha a faixa.'; end if;
    if dg < 0 or dg > b.max_degree then raise exception 'Confira a quantidade de graus.'; end if;
    if dt is null or dt > private.today() or dt < s.birth_date then raise exception 'Confira a data em que recebeu a faixa.'; end if;
    if dg = 0 then dd := dt; elsif dd is null or dd < dt or dd > private.today() then raise exception 'Confira a data do último grau: ela vem depois da data da faixa.'; end if;
    if mb and (ms is null or ms > private.today() or ms < s.birth_date) then raise exception 'Confira desde quando treina aqui.'; end if;
    if mb and (wk is null or wk < 0 or wk > 14) then raise exception 'Informe quantas aulas faz por semana.'; end if;
    if mb and coalesce(length(trim(p->>'academy')),0) < 2 then p := p || jsonb_build_object('academy', casa); end if;
    if coalesce(length(trim(p->>'academy')),0) < 2 then raise exception 'Informe a academia da última graduação.'; end if;
    if not mb and coalesce(length(trim(p->>'professor')),0) < 3 then raise exception 'Informe o professor que graduou.'; end if;
    if yr is not null and (yr < extract(year from s.birth_date) or yr > extract(year from private.today())) then raise exception 'Confira o ano em que começou a treinar.'; end if;
  end if;
  novo := not exists (select 1 from public.bjj_history where student_id = p_student);
  delete from public.bjj_history where student_id = p_student;
  insert into public.bjj_history(student_id, trained, belt, degree, belt_date, academy, city, professor, contact, start_year, activity, style, competitions, other_arts, goal, proof_path, member, member_since, weekly, degree_date)
  values (p_student, tr, case when tr then b.id end, case when tr then dg end, case when tr then dt end,
    case when tr then left(trim(p->>'academy'),120) end, case when tr then left(trim(p->>'city'),120) end, case when tr then left(trim(p->>'professor'),120) end, case when tr then left(trim(p->>'contact'),160) end,
    case when tr then yr end, case when tr then left(p->>'activity',60) end, case when tr then left(p->>'style',60) end, case when tr then left(p->>'competitions',1000) end,
    left(p->>'other_arts',500), left(p->>'goal',500), case when tr and p->>'proof_path' like p_student::text || '/grad/%' then p->>'proof_path' end,
    tr and mb, case when tr and mb then ms end, case when tr and mb then wk end, case when tr then dd end);
  if tr and novo then perform private.notify_staff('alunos', 'Faixa para conferir', s.full_name || case when mb then ' já é aluno da casa e informou faixa ' else ' informou faixa ' end || lower(b.name) || ', da academia ' || left(trim(p->>'academy'),120) || '.', 'cadastro'); end if;
end $$;

-- ajuste feito pelo professor: faixa, graus, datas, tempo de casa e frequência de antes do sistema
drop function public.review_belt(uuid, text, int, date, text);
create or replace function public.set_progress(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; b public.belt_rules; g public.graduations; f public.graduations; dg int := coalesce(nullif(p->>'degree','')::int, 0);
  bd date := nullif(p->>'belt_date','')::date; dd date := nullif(p->>'degree_date','')::date; en date := nullif(p->>'enrolled_at','')::date; wk numeric := coalesce(nullif(p->>'weekly','')::numeric, 0); prof text := nullif(left(trim(p->>'professor'),200),''); t date := private.today();
begin
  perform private.need('graduacao');
  select * into s from public.students where id = p_student for update; select * into b from public.belt_rules where id = p->>'belt';
  if s.id is null then raise exception 'Aluno não encontrado.'; end if;
  if b.id is null or dg < 0 or dg > b.max_degree then raise exception 'Confira a faixa e os graus.'; end if;
  if bd is null or bd > t or bd < s.birth_date then raise exception 'Confira a data em que recebeu a faixa.'; end if;
  if dg = 0 then dd := bd; elsif dd is null or dd < bd or dd > t then raise exception 'Confira a data do último grau: ela vem depois da data da faixa.'; end if;
  if en is null or en > t or en < s.birth_date then raise exception 'Confira desde quando treina na academia.'; end if;
  if wk < 0 or wk > 14 then raise exception 'Confira as aulas por semana.'; end if;
  update public.students set enrolled_at = en, prior_weekly = wk where id = p_student;
  -- a graduação atual recebe a faixa, os graus e a data do último grau
  select * into g from public.graduations where student_id = p_student order by date desc, created_at desc limit 1;
  if g.id is null then insert into public.graduations(student_id, belt, degree, date) values (p_student, b.id, dg, dd) returning * into g; end if;
  update public.graduations set belt = b.id, degree = dg, date = dd, professor = coalesce(prof, professor) where id = g.id;
  -- a primeira graduação desta faixa guarda a data da faixa
  select * into f from public.graduations where student_id = p_student and belt = b.id and id <> g.id order by date, created_at limit 1;
  if f.id is not null and dg > 0 then update public.graduations set date = bd where id = f.id;
  elsif f.id is not null then delete from public.graduations where student_id = p_student and belt = b.id and id <> g.id;
  elsif dg > 0 and bd < dd then insert into public.graduations(student_id, belt, degree, date, professor, created_at) values (p_student, b.id, 0, bd, prof, g.created_at - interval '1 second'); end if;
  if exists (select 1 from public.students where id = p_student and (belt <> b.id or degree <> dg or belt_since <> bd or degree_since <> dd)) then
    raise exception 'O histórico tem uma graduação que não combina com essas datas. Corrija ou apague na aba Histórico.'; end if;
  update public.bjj_history set reviewed_at = now(), reviewed_by = auth.uid() where student_id = p_student;
  perform private.log('ajustou', 'progresso', p_student::text, p);
end $$;

revoke execute on function private.system_since(public.students), private.prior_classes(public.students, date), public.set_progress(uuid, jsonb) from public, anon, authenticated;
grant execute on function private.system_since(public.students), private.prior_classes(public.students, date), public.set_progress(uuid, jsonb) to authenticated;
