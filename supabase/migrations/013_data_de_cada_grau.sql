-- Quem já treina informa a data de cada grau da faixa atual e quando começou. As datas entram no histórico de graduações.
alter table public.students add column started_on date;
alter table public.bjj_history add column degree_dates date[], add column start_date date;

-- confere as datas dos graus: uma para cada grau, em ordem, depois da faixa. O último grau é sempre obrigatório.
create or replace function private.degree_dates(p jsonb, p_degree int, p_belt_date date, p_all boolean) returns date[] language plpgsql stable set search_path = '' as $$
declare r date[] := '{}'; d date; prev date := p_belt_date; begin
  for i in 1..p_degree loop
    d := nullif(p->'degree_dates'->>(i - 1), '')::date;
    if i = p_degree then d := coalesce(d, nullif(p->>'degree_date','')::date); end if;
    if d is null and (p_all or i = p_degree) then raise exception 'Informe a data do %º grau.', i; end if;
    if d < prev or d > private.today() then raise exception 'Confira a data do %º grau: as datas vêm em ordem, depois da data da faixa.', i; end if;
    r := r || d; prev := coalesce(d, prev);
  end loop; return r; end $$;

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
  insert into public.bjj_history(student_id, trained, belt, degree, belt_date, academy, city, professor, contact, start_year, activity, style, competitions, other_arts, goal, proof_path, member, member_since, weekly, degree_date, degree_dates, start_date)
  values (p_student, tr, case when tr then b.id end, case when tr then dg end, case when tr then dt end,
    case when tr then left(trim(p->>'academy'),120) end, case when tr then left(trim(p->>'city'),120) end, case when tr then left(trim(p->>'professor'),120) end, case when tr then left(trim(p->>'contact'),160) end,
    case when tr then yr end, case when tr then left(p->>'activity',60) end, case when tr then left(p->>'style',60) end, case when tr then left(p->>'competitions',1000) end,
    left(p->>'other_arts',500), left(p->>'goal',500), case when tr and p->>'proof_path' like p_student::text || '/grad/%' then p->>'proof_path' end,
    tr and mb, case when tr and mb then ms end, case when tr and mb then wk end, case when tr then dd end, case when tr then ds end, case when tr then st end);
  if tr and novo then perform private.notify_staff('alunos', 'Faixa para conferir', s.full_name || case when mb then ' já é aluno da casa e informou faixa ' else ' informou faixa ' end || lower(b.name) || ', da academia ' || left(trim(p->>'academy'),120) || '.', 'cadastro'); end if;
end $$;

create or replace function public.set_progress(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; b public.belt_rules; g public.graduations; f public.graduations; dg int := coalesce(nullif(p->>'degree','')::int, 0);
  bd date := nullif(p->>'belt_date','')::date; dd date := nullif(p->>'degree_date','')::date; en date := nullif(p->>'enrolled_at','')::date; wk numeric := coalesce(nullif(p->>'weekly','')::numeric, 0); prof text := nullif(left(trim(p->>'professor'),200),''); t date := private.today();
  st date := nullif(p->>'started_on','')::date; ds date[]; di date; manter uuid[];
begin
  perform private.need('graduacao');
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
  update public.students set enrolled_at = en, prior_weekly = wk, started_on = st where id = p_student;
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

revoke execute on function private.degree_dates(jsonb, int, date, boolean) from public, anon, authenticated;
