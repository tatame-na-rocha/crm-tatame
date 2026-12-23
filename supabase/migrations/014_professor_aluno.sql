-- Professor que não é sênior também é aluno do professor sênior: tem ficha, tempo e graduação.
-- Só o professor sênior muda a faixa de outro professor. Na faixa preta, guarda também a ponteira fechada.
alter table public.students add column closed_tip boolean not null default false;
alter table public.bjj_history add column closed_tip boolean not null default false;
alter table public.staff add column degree int not null default 0 check (degree between 0 and 10), add column closed_tip boolean not null default false,
  add column student_id uuid unique references public.students(id) on delete set null;
grant insert (degree, closed_tip), update (degree, closed_tip) on public.staff to authenticated;

-- ficha que pertence a um professor (o proprietário é um aluno comum para a equipe)
create or replace function private.is_teacher(p_student uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.student_users su join public.profiles p on p.id = su.user_id where su.student_id = p_student and su.relation = 'proprio' and p.role = 'professor' and not p.is_owner) $$;

create or replace function private.guard_teacher_belt() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and private.is_teacher(coalesce(new.student_id, old.student_id))
    and not exists (select 1 from public.profiles where id = auth.uid() and role = 'senior' and active and not must_complete) then
    raise exception 'Só o professor sênior muda a graduação de um professor.' using errcode = '42501'; end if;
  return coalesce(new, old); end $$;
create trigger professor before insert or update or delete on public.graduations for each row execute function private.guard_teacher_belt();

create or replace view public.v_graduation with (security_invoker = true) as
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
      and b.months_degree >= b.months_per_degree and b.classes_degree >= b.classes_per_degree) as ready_belt,
    (select x.closed_tip from public.students x where x.id = b.id) as closed_tip
  from b left join public.belt_rules n on n.id = b.next_belt;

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
        from public.students s left join public.attendance a on a.student_id=s.id where s.status='ativo' and not private.is_teacher(s.id) group by s.id having t - greatest(max(a.date), private.system_since(s)) >= risk order by 5 desc limit 12) x),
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

-- quem é da equipe e tem ficha de aluno aparece uma vez só nos aniversariantes
create or replace function private.birthdays(p_days int) returns table(id uuid, tipo text, nome text, photo_path text, phone text, dia date, faz int, dias int)
language sql stable security definer set search_path = '' as $$
  select * from (
    select x.id, x.tipo, x.nome, x.photo_path, x.phone, n.d, extract(year from n.d)::int - extract(year from x.b)::int, n.d - private.today()
    from (select s.id, 'aluno' tipo, s.full_name nome, s.photo_path, coalesce(nullif(s.phone,''), s.guardian_phone) phone, s.birth_date b from public.students s where s.status='ativo' and s.birth_date is not null
          union all select s.id, 'equipe', s.full_name, null, s.phone, s.birth_date from public.staff s where s.active and s.birth_date is not null
            and not exists (select 1 from public.students f where f.id = s.student_id and f.status = 'ativo' and f.birth_date is not null)) x
    -- somar anos a 29/02 cai em 28/02 nos anos comuns
    cross join lateral (select (x.b + make_interval(years => extract(year from private.today())::int - extract(year from x.b)::int))::date c) y
    cross join lateral (select case when y.c >= private.today() then y.c else (x.b + make_interval(years => extract(year from private.today())::int + 1 - extract(year from x.b)::int))::date end d) n) q(id,tipo,nome,photo_path,phone,dia,faz,dias)
  where q.dias <= p_days order by q.dias, q.nome $$;

create or replace function private.on_student() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'ativo' and (tg_op = 'INSERT' or old.status <> 'ativo') then
    if tg_op = 'UPDATE' and old.status = 'pendente' and private.can_authorize() then
      update public.student_users set approved_at = now(), approved_by = auth.uid() where student_id = new.id and approved_at is null; end if;
    if coalesce(current_setting('crm.ficha_professor', true), '') <> '1' then perform private.send_required_docs(new.id); end if;
    if tg_op = 'UPDATE' and old.status = 'pendente' then
      perform private.notify(new.id, 'Matrícula aprovada', 'Bem-vindo(a), ' || split_part(new.full_name,' ',1) || '! Sua matrícula foi aprovada. Confira na sua conta os documentos para assinar.', 'cadastro', '{app,email,whatsapp}', 'avisos', 'aprovado:' || new.id); end if;
  end if;
  if tg_op = 'UPDATE' and new.status = 'inativo' and old.status <> 'inativo' then update public.subscriptions set active = false where student_id = new.id; end if;
  return null; end $$;

-- cria a ficha de quem é professor e liga ao cadastro da equipe
create or replace function private.teacher_student(p_user uuid) returns uuid language plpgsql security definer set search_path = '' as $$
declare pr public.profiles; st public.staff; sid uuid; begin
  select * into pr from public.profiles where id = p_user; select * into st from public.staff where user_id = p_user;
  if pr.id is null or pr.role <> 'professor' or pr.is_owner or st.id is null then return null; end if;
  select student_id into sid from public.student_users where user_id = p_user and relation = 'proprio' limit 1;
  if sid is null then
    perform set_config('crm.ficha_professor', '1', true);
    insert into public.students(full_name, birth_date, phone, email, status, belt, degree, closed_tip) values (st.full_name, st.birth_date, st.phone, st.email, 'ativo', coalesce(st.belt, 'branca'), st.degree, st.closed_tip) returning id into sid;
    perform set_config('crm.ficha_professor', '', true);
    insert into public.student_users(student_id, user_id, relation) values (sid, p_user, 'proprio');
    update public.student_users set approved_at = now(), approved_by = auth.uid() where student_id = sid and user_id = p_user;
  end if;
  update public.staff set student_id = sid where id = st.id and student_id is distinct from sid;
  return sid; end $$;
create or replace function private.on_teacher() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'staff' then if new.user_id is not null then perform private.teacher_student(new.user_id); end if;
  else perform private.teacher_student(new.id); end if;
  return null; end $$;
create trigger ficha after insert or update of user_id on public.staff for each row execute function private.on_teacher();
create trigger ficha after update of role on public.profiles for each row when (new.role = 'professor') execute function private.on_teacher();

-- a faixa que aparece na equipe é sempre a da ficha
create or replace function private.belt_to_staff() returns trigger language plpgsql security definer set search_path = '' as $$
begin update public.staff set belt = new.belt, degree = new.degree, closed_tip = new.closed_tip where student_id = new.id; return null; end $$;
create trigger faixa_equipe after update of belt, degree, closed_tip on public.students for each row execute function private.belt_to_staff();
create or replace function private.staff_belt() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.student_id is not null then select s.belt, s.degree, s.closed_tip into new.belt, new.degree, new.closed_tip from public.students s where s.id = new.student_id; end if;
  if new.belt is null then new.degree := 0; end if; if new.belt is distinct from 'preta' then new.closed_tip := false; end if;
  return new; end $$;
create trigger faixa_da_ficha before insert or update on public.staff for each row execute function private.staff_belt();

create or replace function public.save_history(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; tr boolean := (p->>'trained')::boolean; b public.belt_rules; dg int := coalesce(nullif(p->>'degree','')::int, 0);
  dt date := nullif(p->>'belt_date','')::date; yr int := nullif(p->>'start_year','')::int; novo boolean; mb boolean := coalesce((p->>'member')::boolean, false);
  dd date := nullif(p->>'degree_date','')::date; ms date := nullif(p->>'member_since','')::date; wk numeric := nullif(p->>'weekly','')::numeric; casa text := coalesce(private.setting('academia')->>'nome','Tatame na Rocha');
  st date := nullif(p->>'start_date','')::date; ds date[];
begin
  if not exists (select 1 from private.my_pending() m where m = p_student) then raise exception 'Este cadastro já foi avaliado pela academia.' using errcode = '42501'; end if;
  select * into s from public.students where id = p_student;
  if tr is null then raise exception 'Informe se já treinou jiu-jitsu.'; end if;
  if tr then
    select * into b from public.belt_rules where id = p->>'belt';
    if b.id is null then raise exception 'Escolha a faixa.'; end if;
    if dg < 0 or dg > b.max_degree then raise exception 'Confira a quantidade de graus.'; end if;
    if dt is null or dt > private.today() or dt < s.birth_date then raise exception 'Confira a data em que recebeu a faixa.'; end if;
    ds := private.degree_dates(p, dg, dt, mb); dd := case when dg = 0 then dt else ds[dg] end;
    if mb and st is null then raise exception 'Informe quando começou no jiu-jitsu.'; end if;
    if st is not null and (st < s.birth_date or st > dt or st > ms) then raise exception 'Confira quando começou no jiu-jitsu: vem antes da faixa atual e da entrada na academia.'; end if;
    if mb and (ms is null or ms > private.today() or ms < s.birth_date) then raise exception 'Confira desde quando treina aqui.'; end if;
    if mb and (wk is null or wk < 0 or wk > 14) then raise exception 'Informe quantas aulas faz por semana.'; end if;
    if mb and coalesce(length(trim(p->>'academy')),0) < 2 then p := p || jsonb_build_object('academy', casa); end if;
    if coalesce(length(trim(p->>'academy')),0) < 2 then raise exception 'Informe a academia da última graduação.'; end if;
    if not mb and coalesce(length(trim(p->>'professor')),0) < 3 then raise exception 'Informe o professor que graduou.'; end if;
    yr := coalesce(extract(year from st)::int, yr);
    if yr is not null and (yr < extract(year from s.birth_date) or yr > extract(year from private.today())) then raise exception 'Confira o ano em que começou a treinar.'; end if;
  end if;
  novo := not exists (select 1 from public.bjj_history where student_id = p_student);
  delete from public.bjj_history where student_id = p_student;
  insert into public.bjj_history(student_id, trained, belt, degree, belt_date, academy, city, professor, contact, start_year, activity, style, competitions, other_arts, goal, proof_path, member, member_since, weekly, degree_date, degree_dates, start_date, closed_tip)
  values (p_student, tr, case when tr then b.id end, case when tr then dg end, case when tr then dt end,
    case when tr then left(trim(p->>'academy'),120) end, case when tr then left(trim(p->>'city'),120) end, case when tr then left(trim(p->>'professor'),120) end, case when tr then left(trim(p->>'contact'),160) end,
    case when tr then yr end, case when tr then left(p->>'activity',60) end, case when tr then left(p->>'style',60) end, case when tr then left(p->>'competitions',1000) end,
    left(p->>'other_arts',500), left(p->>'goal',500), case when tr and p->>'proof_path' like p_student::text || '/grad/%' then p->>'proof_path' end,
    tr and mb, case when tr and mb then ms end, case when tr and mb then wk end, case when tr then dd end, case when tr then ds end, case when tr then st end, tr and b.id = 'preta' and coalesce((p->>'closed_tip')::boolean, false));
  if tr and novo then perform private.notify_staff('alunos', 'Faixa para conferir', s.full_name || case when mb then ' já é aluno da casa e informou faixa ' else ' informou faixa ' end || lower(b.name) || ', da academia ' || left(trim(p->>'academy'),120) || '.', 'cadastro'); end if;
end $$;

create or replace function private.apply_progress(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; b public.belt_rules; g public.graduations; f public.graduations; dg int := coalesce(nullif(p->>'degree','')::int, 0);
  bd date := nullif(p->>'belt_date','')::date; dd date := nullif(p->>'degree_date','')::date; en date := nullif(p->>'enrolled_at','')::date; wk numeric := coalesce(nullif(p->>'weekly','')::numeric, 0); prof text := nullif(left(trim(p->>'professor'),200),''); t date := private.today();
  st date := nullif(p->>'started_on','')::date; ds date[]; di date; manter uuid[];
begin
  select * into s from public.students where id = p_student for update; select * into b from public.belt_rules where id = p->>'belt';
  if s.id is null then raise exception 'Aluno não encontrado.'; end if;
  if b.id is null or dg < 0 or dg > b.max_degree then raise exception 'Confira a faixa e os graus.'; end if;
  if bd is null or bd > t or bd < s.birth_date then raise exception 'Confira a data em que recebeu a faixa.'; end if;
  -- sem a lista de graus, as datas que já estão no histórico são mantidas
  if dg > 1 and not p ? 'degree_dates' then p := p || jsonb_build_object('degree_dates', (select jsonb_agg(case when n = dg then dd else (select min(x.date) from public.graduations x where x.student_id = p_student and x.belt = b.id and x.degree = n and x.date between bd and dd) end order by n) from generate_series(1, dg) n)); end if;
  ds := private.degree_dates(p, dg, bd, false); dd := case when dg = 0 then bd else ds[dg] end;
  if not p ? 'started_on' then st := s.started_on; end if;
  if st is not null and (st < s.birth_date or st > bd or st > en) then raise exception 'Confira quando começou no jiu-jitsu: vem antes da faixa atual e da entrada na academia.'; end if;
  if en is null or en > t or en < s.birth_date then raise exception 'Confira desde quando treina na academia.'; end if;
  if wk < 0 or wk > 14 then raise exception 'Confira as aulas por semana.'; end if;
  update public.students set enrolled_at = en, prior_weekly = wk, started_on = st, closed_tip = b.id = 'preta' and coalesce((p->>'closed_tip')::boolean, closed_tip) where id = p_student;
  -- a graduação atual recebe a faixa, os graus e a data do último grau
  select * into g from public.graduations where student_id = p_student order by date desc, created_at desc limit 1;
  if g.id is null then insert into public.graduations(student_id, belt, degree, date) values (p_student, b.id, dg, dd) returning * into g; end if;
  update public.graduations set belt = b.id, degree = dg, date = dd, professor = coalesce(prof, professor) where id = g.id;
  manter := array[g.id];
  -- e cada grau anterior desta faixa fica no histórico com a própria data (0 é o dia da faixa)
  for i in 0..dg - 1 loop
    di := case when i = 0 then bd else ds[i] end;
    continue when di is null or (i = 0 and bd = coalesce((select min(x) from unnest(ds) x), dd));
    select * into f from public.graduations where student_id = p_student and belt = b.id and degree = i and id <> g.id order by date, created_at limit 1;
    if f.id is null then insert into public.graduations(student_id, belt, degree, date, professor, created_at) values (p_student, b.id, i, di, case when i = 0 then prof end, g.created_at - make_interval(secs => dg - i)) returning * into f;
    else update public.graduations set date = di, created_at = g.created_at - make_interval(secs => dg - i) where id = f.id; end if;
    manter := manter || f.id;
  end loop;
  delete from public.graduations where student_id = p_student and belt = b.id and not id = any(manter);
  if exists (select 1 from public.students where id = p_student and (belt <> b.id or degree <> dg or belt_since <> bd or degree_since <> dd)) then
    raise exception 'O histórico tem uma graduação que não combina com essas datas. Corrija ou apague na aba Histórico.'; end if;
  update public.bjj_history set reviewed_at = now(), reviewed_by = auth.uid() where student_id = p_student;
  perform private.log('ajustou', 'progresso', p_student::text, p);
end $$;

create or replace function public.set_progress(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
begin perform private.need('graduacao'); perform private.apply_progress(p_student, p); end $$;

-- primeiro acesso da equipe: guarda os dados e, para o professor, preenche a ficha de aluno
create or replace function public.complete_staff(p_user uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare st public.staff; b public.belt_rules; dg int := coalesce(nullif(p->>'degree','')::int, 0); sid uuid; begin
  select * into st from public.staff where user_id = p_user; if st.id is null then return; end if;
  update public.staff set full_name = p->>'name', phone = p->>'phone', email = p->>'email', birth_date = (p->>'birth_date')::date where id = st.id;
  if not st.teaches then return; end if;
  select * into b from public.belt_rules where id = p->>'belt';
  if b.id is null or dg < 0 or dg > b.max_degree then raise exception 'Confira a faixa e os graus.'; end if;
  sid := private.teacher_student(p_user);
  if sid is null then update public.staff set belt = b.id, degree = dg, closed_tip = coalesce((p->>'closed_tip')::boolean, false) where id = st.id; return; end if;
  perform private.degree_dates(p, dg, nullif(p->>'belt_date','')::date, true); -- todas as datas são obrigatórias
  if nullif(p->>'started_on','') is null then raise exception 'Informe quando começou no jiu-jitsu.'; end if;
  update public.students set full_name = p->>'name', phone = p->>'phone', email = p->>'email', birth_date = (p->>'birth_date')::date where id = sid;
  perform private.apply_progress(sid, p || jsonb_build_object('closed_tip', coalesce((p->>'closed_tip')::boolean, false)));
end $$;
create or replace function public.my_first_access() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('name', p.full_name, 'role', p.role, 'phone', p.phone, 'birth_date', s.birth_date, 'belt', s.belt, 'teaches', coalesce(s.teaches, false),
    'belts', (select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'color', b.color, 'stripe', b.stripe, 'max_degree', b.max_degree) order by b.ord) from public.belt_rules b where not b.kids))
  from public.profiles p left join public.staff s on s.user_id = p.id where p.id = auth.uid() and p.active and p.must_complete $$;

revoke execute on function public.complete_staff(uuid, jsonb), private.is_teacher(uuid), private.guard_teacher_belt(), private.teacher_student(uuid), private.on_teacher(), private.belt_to_staff(), private.staff_belt(), private.apply_progress(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.complete_staff(uuid, jsonb), private.teacher_student(uuid), private.apply_progress(uuid, jsonb), private.is_teacher(uuid) to service_role;

select private.teacher_student(id) from public.profiles where role = 'professor' and not is_owner;
