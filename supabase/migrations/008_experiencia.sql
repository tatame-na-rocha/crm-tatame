-- Experiência anterior: o aluno (ou responsável) informa se já treinou, a faixa e a academia de origem.
-- A faixa informada só passa a valer quando um professor confere.
create table public.bjj_history (
  student_id uuid primary key references public.students(id) on delete cascade,
  trained boolean not null,
  belt text references public.belt_rules(id), degree int check (degree between 0 and 10), belt_date date,
  academy text, city text, professor text, contact text,
  start_year int, activity text, style text, competitions text, other_arts text, goal text, proof_path text,
  filled_at timestamptz not null default now(), reviewed_at timestamptz, reviewed_by uuid
);
alter table public.bjj_history enable row level security;
revoke all on public.bjj_history from anon, authenticated;
grant select on public.bjj_history to authenticated;
grant select, insert, update, delete on public.bjj_history to service_role;
create policy equipe_ver on public.bjj_history for select to authenticated using ((select public.can('alunos')));
create policy meu on public.bjj_history for select to authenticated using (student_id in (select private.my_students()));

-- cadastros que a própria pessoa enviou e ainda esperam aprovação
create or replace function private.my_pending() returns setof uuid language sql stable security definer set search_path = '' as $$
  select su.student_id from public.student_users su join public.students s on s.id = su.student_id join public.profiles p on p.id = su.user_id
  where su.user_id = auth.uid() and p.active and su.approved_at is null and s.status = 'pendente' $$;

create or replace function public.save_history(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; tr boolean := (p->>'trained')::boolean; b public.belt_rules; dg int := coalesce(nullif(p->>'degree','')::int, 0);
  dt date := nullif(p->>'belt_date','')::date; yr int := nullif(p->>'start_year','')::int; novo boolean;
begin
  if not exists (select 1 from private.my_pending() m where m = p_student) then raise exception 'Este cadastro já foi avaliado pela academia.' using errcode = '42501'; end if;
  select * into s from public.students where id = p_student;
  if tr is null then raise exception 'Informe se já treinou jiu-jitsu.'; end if;
  if tr then
    select * into b from public.belt_rules where id = p->>'belt';
    if b.id is null then raise exception 'Escolha a faixa.'; end if;
    if dg < 0 or dg > b.max_degree then raise exception 'Confira a quantidade de graus.'; end if;
    if dt is null or dt > private.today() or dt < s.birth_date then raise exception 'Confira a data da última graduação.'; end if;
    if coalesce(length(trim(p->>'academy')),0) < 2 then raise exception 'Informe a academia da última graduação.'; end if;
    if coalesce(length(trim(p->>'professor')),0) < 3 then raise exception 'Informe o professor que graduou.'; end if;
    if yr is not null and (yr < extract(year from s.birth_date) or yr > extract(year from private.today())) then raise exception 'Confira o ano em que começou a treinar.'; end if;
  end if;
  novo := not exists (select 1 from public.bjj_history where student_id = p_student);
  delete from public.bjj_history where student_id = p_student;
  insert into public.bjj_history(student_id, trained, belt, degree, belt_date, academy, city, professor, contact, start_year, activity, style, competitions, other_arts, goal, proof_path)
  values (p_student, tr, case when tr then b.id end, case when tr then dg end, case when tr then dt end,
    case when tr then left(trim(p->>'academy'),120) end, case when tr then left(trim(p->>'city'),120) end, case when tr then left(trim(p->>'professor'),120) end, case when tr then left(trim(p->>'contact'),160) end,
    case when tr then yr end, case when tr then left(p->>'activity',60) end, case when tr then left(p->>'style',60) end, case when tr then left(p->>'competitions',1000) end,
    left(p->>'other_arts',500), left(p->>'goal',500), case when tr and p->>'proof_path' like p_student::text || '/grad/%' then p->>'proof_path' end);
  if tr and novo then perform private.notify_staff('alunos', 'Faixa para conferir', s.full_name || ' informou faixa ' || lower(b.name) || ', da academia ' || left(trim(p->>'academy'),120) || '.', 'cadastro'); end if;
end $$;

-- o professor confere (e corrige, se precisar): a faixa do cadastro passa a ser a confirmada
create or replace function public.review_belt(p_student uuid, p_belt text, p_degree int, p_date date, p_professor text) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; b public.belt_rules; h public.bjj_history; begin
  perform private.need('graduacao');
  select * into s from public.students where id = p_student; select * into h from public.bjj_history where student_id = p_student; select * into b from public.belt_rules where id = p_belt;
  if s.id is null or h.student_id is null then raise exception 'Este aluno não informou experiência anterior.'; end if;
  if b.id is null or coalesce(p_degree,-1) < 0 or p_degree > b.max_degree then raise exception 'Confira a faixa e os graus.'; end if;
  if p_date is null or p_date > private.today() or p_date < s.birth_date then raise exception 'Confira a data da graduação.'; end if;
  update public.graduations set belt = b.id, degree = p_degree, date = p_date, professor = left(trim(p_professor),200), notes = 'Faixa conferida na matrícula'
    where id = (select id from public.graduations where student_id = p_student order by created_at limit 1);
  update public.bjj_history set reviewed_at = now(), reviewed_by = auth.uid() where student_id = p_student;
  perform private.log('conferiu', 'bjj_history', p_student::text, jsonb_build_object('informada', h.belt || ' ' || h.degree, 'confirmada', b.id || ' ' || p_degree));
end $$;

drop function public.my_access();
create function public.my_access() returns table (student_id uuid, nome text, liberado boolean, recusado boolean, pendente boolean, nascimento date, historico jsonb) language sql stable security definer set search_path = '' as $$
  select su.student_id, split_part(s.full_name, ' ', 1), su.approved_at is not null, su.approved_at is null and s.status = 'inativo', x.p, case when x.p then s.birth_date end, case when x.p then to_jsonb(h) end
  from public.student_users su join public.students s on s.id = su.student_id join public.profiles p on p.id = su.user_id
    cross join lateral (select su.approved_at is null and s.status = 'pendente' as p) x left join public.bjj_history h on h.student_id = s.id
  where su.user_id = auth.uid() and p.active order by s.created_at $$;

-- foto do certificado ou da faixa: até 5 por cadastro, enquanto espera a aprovação
create or replace function private.can_send_proof(p_name text) returns boolean language sql stable security definer set search_path = '' as $$
  select split_part(p_name,'/',2) = 'grad' and split_part(p_name,'/',1) in (select m::text from private.my_pending() m)
    and (select count(*) from storage.objects where bucket_id = 'fotos' and name like split_part(p_name,'/',1) || '/grad/%') < 5 $$;
create policy fotos_certificado on storage.objects for insert to authenticated with check (bucket_id = 'fotos' and private.can_send_proof(name));

revoke execute on function private.my_pending(), private.can_send_proof(text), public.my_access(), public.save_history(uuid,jsonb), public.review_belt(uuid,text,int,date,text) from public, anon, authenticated;
grant execute on function private.can_send_proof(text), public.my_access(), public.save_history(uuid,jsonb), public.review_belt(uuid,text,int,date,text) to authenticated;
