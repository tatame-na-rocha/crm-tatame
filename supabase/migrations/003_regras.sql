-- faixa e código de vínculo não mudam por edição direta do cadastro
revoke update on public.students from authenticated;
grant update (full_name,birth_date,sex,cpf,phone,email,address,guardian_name,guardian_cpf,guardian_phone,guardian_email,
  emergency_name,emergency_phone,health,photo_path,status,enrolled_at,left_at,left_reason,notify_email,notify_whatsapp) on public.students to authenticated;

create or replace function private.setting(k text) returns jsonb language sql stable security definer set search_path = '' as
$$ select coalesce((select value from public.settings where key = k), '{}'::jsonb) $$;

create or replace function private.age(b date, d date default private.today()) returns int language sql immutable set search_path = '' as
$$ select extract(year from pg_catalog.age(d, b))::int $$;

create or replace function private.brl(v numeric) returns text language sql immutable set search_path = '' as
$$ select 'R$ ' || translate(to_char(v, 'FM999,999,990.00'), ',.', '.,') $$;

create or replace function private.need(p_area text) returns void language plpgsql stable set search_path = '' as $$
begin if not public.can(p_area, 'edit') then raise exception 'Sua conta não tem permissão para isso.' using errcode = '42501'; end if; end $$;

create or replace function private.log(p_action text, p_entity text, p_id text, p_detail jsonb) returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_log(user_id, user_name, action, entity, entity_id, detail)
  values (auth.uid(), coalesce((select full_name from public.profiles where id = auth.uid()), 'Sistema'), p_action, p_entity, p_id, p_detail) $$;

create or replace function private.audit() returns trigger language plpgsql security definer set search_path = '' as $$
declare o jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end; n jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end; d jsonb;
begin
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(k, jsonb_build_array(o->k, n->k)) into d from jsonb_object_keys(n) k where o->k is distinct from n->k and k not in ('updated_at','health');
    if d is null then return null; end if;
  else d := coalesce(n, o) - 'health'; end if;
  perform private.log(case tg_op when 'INSERT' then 'criou' when 'UPDATE' then 'alterou' else 'apagou' end, tg_table_name, coalesce(n->>'id', o->>'id', n->>'key', n->>'staff_id'), d);
  return null;
end $$;
do $$ declare t text; begin
  foreach t in array '{students,charges,fin_entries,payroll,staff_pay,profiles,plans,subscriptions,settings}'::text[] loop
    execute format('create trigger auditoria after insert or update or delete on public.%I for each row execute function private.audit()', t);
  end loop; end $$;

-- ───────── contas ─────────
create or replace function private.new_user() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- o tipo vem do formulário público: só aluno ou responsável. Equipe é promovida depois, por quem tem acesso.
  insert into public.profiles(id, role, full_name, email, phone) values (new.id,
    case when new.raw_user_meta_data->>'tipo' = 'responsavel' then 'responsavel' else 'aluno' end,
    left(coalesce(new.raw_user_meta_data->>'nome', ''), 120), new.email, left(new.raw_user_meta_data->>'telefone', 30));
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function private.new_user();

create or replace function public.claim_owner(code text) returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Entre na sua conta primeiro.'; end if;
  if exists (select 1 from public.profiles where is_owner) then raise exception 'O sistema já tem um dono ativado.'; end if;
  insert into private.link_attempts values (auth.uid());
  if (select count(*) from private.link_attempts where at > now() - interval '1 hour') > 200 then return; end if;
  update private.secrets set used_at = now() where key = 'owner_hash' and used_at is null
    and value = encode(sha256(convert_to(upper(trim(code)), 'UTF8')), 'hex');
  if not found then raise exception 'Código de ativação inválido.'; end if;
  update public.profiles set role = 'senior', is_owner = true where id = auth.uid();
end $$;

create or replace function public.owner_exists() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.profiles where is_owner) $$;

create or replace function public.update_me(p_name text, p_phone text) returns void language sql security definer set search_path = '' as
$$ update public.profiles set full_name = left(trim(p_name), 120), phone = left(p_phone, 30) where id = auth.uid() and length(trim(p_name)) > 1 $$;

create or replace function public.set_access(p_user uuid, p_role text, p_grants text[], p_active boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.need('acessos');
  if exists (select 1 from public.profiles where id = p_user and is_owner) then raise exception 'A conta do dono não pode ser alterada.'; end if;
  if p_user = auth.uid() then raise exception 'Você não pode alterar o próprio acesso.'; end if;
  if p_role in ('aluno','responsavel') then p_grants := '{}'; end if;
  if not p_grants <@ '{alunos,presenca,turmas,graduacao,calendario,avisos,documentos,site,financeiro,salarios,config}'::text[] then raise exception 'Permissão desconhecida.'; end if;
  update public.profiles set role = p_role, grants = p_grants, active = p_active where id = p_user;
end $$;

create or replace function public.link_staff_user(p_staff uuid, p_user uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.need('acessos');
  if p_user is not null and not exists (select 1 from public.profiles where id = p_user and role not in ('aluno','responsavel')) then raise exception 'Essa conta não é da equipe.'; end if;
  update public.staff set user_id = null where user_id = p_user;
  update public.staff set user_id = p_user where id = p_staff;
end $$;

-- ───────── aluno: cadastro próprio ─────────
create or replace function private.apply_student(p_id uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.students s set
    full_name = coalesce(nullif(left(trim(p->>'full_name'),120),''), s.full_name),
    birth_date = coalesce(nullif(p->>'birth_date','')::date, s.birth_date),
    sex = case when p ? 'sex' then nullif(p->>'sex','') else s.sex end,
    cpf = case when p ? 'cpf' then left(p->>'cpf',20) else s.cpf end,
    phone = case when p ? 'phone' then left(p->>'phone',30) else s.phone end,
    email = case when p ? 'email' then left(p->>'email',120) else s.email end,
    address = case when p ? 'address' then left(p->>'address',300) else s.address end,
    guardian_name = case when p ? 'guardian_name' then left(p->>'guardian_name',120) else s.guardian_name end,
    guardian_cpf = case when p ? 'guardian_cpf' then left(p->>'guardian_cpf',20) else s.guardian_cpf end,
    guardian_phone = case when p ? 'guardian_phone' then left(p->>'guardian_phone',30) else s.guardian_phone end,
    guardian_email = case when p ? 'guardian_email' then left(p->>'guardian_email',120) else s.guardian_email end,
    emergency_name = case when p ? 'emergency_name' then left(p->>'emergency_name',120) else s.emergency_name end,
    emergency_phone = case when p ? 'emergency_phone' then left(p->>'emergency_phone',30) else s.emergency_phone end,
    health = case when p ? 'health' then left(p->>'health',1000) else s.health end,
    photo_path = case when p->>'photo_path' like p_id::text || '/%' then p->>'photo_path' else s.photo_path end,
    notify_email = coalesce((p->>'notify_email')::boolean, s.notify_email),
    notify_whatsapp = coalesce((p->>'notify_whatsapp')::boolean, s.notify_whatsapp)
  where s.id = p_id;
end $$;

create or replace function public.register_student(p jsonb) returns uuid language plpgsql security definer set search_path = '' as $$
declare pr public.profiles; sid uuid; b date := nullif(p->>'birth_date','')::date; rel text; cls uuid := nullif(p->>'class_id','')::uuid;
begin
  select * into pr from public.profiles where id = auth.uid() and active;
  if pr.role is null or pr.role not in ('aluno','responsavel') then raise exception 'Use uma conta de aluno ou responsável.'; end if;
  if b is null or b > private.today() or b < date '1920-01-01' then raise exception 'Informe uma data de nascimento válida.'; end if;
  if coalesce(length(trim(p->>'full_name')),0) < 3 then raise exception 'Informe o nome completo.'; end if;
  rel := case when pr.role = 'aluno' then 'proprio' else 'responsavel' end;
  if rel = 'proprio' and private.age(b) < 18 then raise exception 'Menores de 18 anos precisam de uma conta de responsável.'; end if;
  if rel = 'proprio' and exists (select 1 from public.student_users where user_id = pr.id) then raise exception 'Sua conta já tem um cadastro de aluno.'; end if;
  if (select count(*) from public.student_users where user_id = pr.id) >= 8 then raise exception 'Limite de alunos por conta atingido.'; end if;
  insert into public.students(full_name, birth_date, status) values (trim(p->>'full_name'), b, 'pendente') returning id into sid;
  perform private.apply_student(sid, p - 'photo_path');
  insert into public.student_users values (sid, pr.id, rel);
  if cls is not null and exists (select 1 from public.classes where id = cls and active) then insert into public.enrollments values (sid, cls); end if;
  perform private.send_required_docs(sid);
  perform private.notify_staff('alunos', 'Novo cadastro para aprovar', trim(p->>'full_name') || ' se cadastrou pelo aplicativo.', 'cadastro');
  return sid;
end $$;

create or replace function public.link_student(p_code text) returns text language plpgsql security definer set search_path = '' as $$
declare s public.students; pr public.profiles;
begin
  select * into pr from public.profiles where id = auth.uid() and active;
  if pr.role is null or pr.role not in ('aluno','responsavel') then raise exception 'Use uma conta de aluno ou responsável.'; end if;
  if (select count(*) from private.link_attempts where user_id = pr.id and at > now() - interval '1 hour') >= 10 then
    return 'Muitas tentativas. Tente de novo em uma hora.'; end if;
  insert into private.link_attempts values (pr.id);
  select * into s from public.students where link_code = upper(trim(p_code));
  -- devolve texto em vez de erro para a tentativa ficar registrada
  if s.id is null then return 'Código não encontrado. Confira com a academia.'; end if;
  if pr.role = 'aluno' and (s.birth_date is null or private.age(s.birth_date) < 18) then return 'Este aluno é menor de idade: use uma conta de responsável.'; end if;
  if pr.role = 'aluno' and exists (select 1 from public.student_users where user_id = pr.id) then return 'Sua conta já está ligada a um aluno.'; end if;
  insert into public.student_users values (s.id, pr.id, case when pr.role = 'aluno' then 'proprio' else 'responsavel' end) on conflict do nothing;
  update public.students set link_code = upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)) where id = s.id;
  return 'ok';
end $$;

create or replace function private.need_mine(p_student uuid) returns void language plpgsql stable security definer set search_path = '' as $$
begin if not exists (select 1 from private.my_students() m where m = p_student) then raise exception 'Este aluno não está na sua conta.' using errcode='42501'; end if; end $$;

create or replace function public.update_my_student(p_student uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.need_mine(p_student);
  -- data de nascimento define se é menor; depois de preenchida, só a academia corrige
  if (select birth_date from public.students where id = p_student) is not null then p := p - 'birth_date'; end if;
  perform private.apply_student(p_student, p);
end $$;

create or replace function public.save_face(p_student uuid, p_descriptors jsonb, p_consent_by text) returns void language plpgsql security definer set search_path = '' as $$
declare d jsonb; s public.students;
begin
  if not public.can('presenca','edit') then perform private.need_mine(p_student); end if;
  select * into s from public.students where id = p_student;
  if not public.can('presenca','edit') and private.age(s.birth_date) < 18
     and not exists (select 1 from public.student_users where user_id = auth.uid() and student_id = p_student and relation = 'responsavel') then raise exception 'O responsável precisa autorizar.'; end if;
  if coalesce(length(trim(p_consent_by)),0) < 3 then raise exception 'Informe quem autorizou o uso do rosto.'; end if;
  if jsonb_typeof(p_descriptors) <> 'array' or jsonb_array_length(p_descriptors) not between 1 and 8 then raise exception 'Cadastro facial inválido.'; end if;
  for d in select * from jsonb_array_elements(p_descriptors) loop
    if jsonb_typeof(d) <> 'array' or jsonb_array_length(d) <> 128 then raise exception 'Cadastro facial inválido.'; end if;
  end loop;
  insert into public.faces(student_id, descriptors, consent_by, consent_user) values (p_student, p_descriptors, left(trim(p_consent_by),120), auth.uid())
  on conflict (student_id) do update set descriptors = excluded.descriptors, consent_by = excluded.consent_by, consent_user = excluded.consent_user, consent_at = now();
end $$;

create or replace function public.delete_face(p_student uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.can('presenca','edit') then perform private.need_mine(p_student); end if;
  delete from public.faces where student_id = p_student;
end $$;

create or replace function public.inform_payment(p_charge uuid, p_proof text) returns void language plpgsql security definer set search_path = '' as $$
declare c public.charges; n text;
begin
  select * into c from public.charges where id = p_charge;
  if c.id is null then raise exception 'Cobrança não encontrada.'; end if;
  perform private.need_mine(c.student_id);
  if c.status not in ('aberto','informado') then raise exception 'Esta cobrança já foi encerrada.'; end if;
  update public.charges set status = 'informado', informed_at = now(),
    proof_path = case when p_proof like c.student_id::text || '/%' then p_proof else proof_path end where id = p_charge;
  select full_name into n from public.students where id = c.student_id;
  perform private.notify_staff('financeiro', 'Pagamento informado', n || ' informou o pagamento de ' || private.brl(c.amount - c.discount) || '. Confira e dê baixa.', 'pagamento');
end $$;

create or replace function public.read_notifications() returns void language sql security definer set search_path = '' as $$
  update public.notifications set read_at = now() where read_at is null and (user_id = auth.uid() or student_id in (select private.my_students())) $$;

-- ───────── envio de mensagens ─────────
create or replace function private.fill(t text, v jsonb) returns text language plpgsql immutable set search_path = '' as $$
declare k text; begin
  for k in select jsonb_object_keys(v) loop t := replace(t, '{' || k || '}', coalesce(v->>k, '')); end loop; return t; end $$;

create or replace function private.notify_staff(p_area text, p_title text, p_body text, p_kind text, p_dedupe text default null) returns void
language sql security definer set search_path = '' as $$
  insert into public.notifications(user_id, title, body, kind, dedupe)
  select id, p_title, p_body, p_kind, p_dedupe || ':' || id from public.profiles
  where active and role not in ('aluno','responsavel') and private.role_can(role, grants, p_area, 'edit') on conflict (dedupe) do nothing $$;

-- menor de idade: a mensagem vai para o responsável
create or replace function private.notify(p_student uuid, p_title text, p_body text, p_kind text, p_channels text[], p_area text default 'avisos', p_dedupe text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; minor boolean; nm text; em text; ph text;
begin
  select * into s from public.students where id = p_student; if s.id is null then return; end if;
  minor := s.birth_date is not null and private.age(s.birth_date) < 18;
  nm := case when minor then coalesce(nullif(s.guardian_name,''), s.full_name) else s.full_name end;
  em := case when minor then nullif(trim(s.guardian_email),'') else coalesce(nullif(trim(s.email),''), nullif(trim(s.guardian_email),'')) end;
  ph := regexp_replace(coalesce(case when minor then nullif(s.guardian_phone,'') else coalesce(nullif(s.phone,''), s.guardian_phone) end, ''), '\D', '', 'g');
  if length(ph) in (10,11) then ph := '55' || ph; end if;
  if 'app' = any(p_channels) then
    insert into public.notifications(student_id, title, body, kind, dedupe) values (p_student, p_title, p_body, p_kind, p_dedupe) on conflict (dedupe) do nothing; end if;
  if 'email' = any(p_channels) and s.notify_email and em ~ '^[^@\s,;<>]+@[^@\s,;<>]+\.[^@\s,;<>]+$' then
    insert into public.outbox(student_id, channel, area, to_name, to_address, subject, body, kind, dedupe)
    values (p_student, 'email', p_area, nm, em, p_title, p_body, p_kind, p_dedupe || ':email') on conflict (dedupe) do nothing; end if;
  if 'whatsapp' = any(p_channels) and s.notify_whatsapp and length(ph) between 12 and 13 then
    insert into public.outbox(student_id, channel, area, to_name, to_address, subject, body, kind, dedupe)
    values (p_student, 'whatsapp', p_area, nm, ph, p_title, p_body, p_kind, p_dedupe || ':whatsapp') on conflict (dedupe) do nothing; end if;
end $$;

create or replace function private.fanout(p_title text, p_body text, p_kind text, p_channels text[], p_class uuid, p_student uuid, p_dedupe text default null) returns int
language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0; begin
  for r in select s.id, s.full_name from public.students s where
    case when p_student is not null then s.id = p_student else s.status = 'ativo' and
      (p_class is null or exists (select 1 from public.enrollments e where e.student_id = s.id and e.class_id = p_class)) end loop
    perform private.notify(r.id, p_title, private.fill(p_body, jsonb_build_object('nome', split_part(r.full_name,' ',1), 'academia', private.setting('academia')->>'nome')),
      p_kind, p_channels, 'avisos', p_dedupe || ':' || r.id); n := n + 1;
  end loop; return n; end $$;

create or replace function public.publish_notice(p_title text, p_body text, p_channels text[], p_class uuid default null, p_student uuid default null) returns int
language plpgsql security definer set search_path = '' as $$
declare n int; begin
  perform private.need('avisos');
  if length(trim(p_title)) < 2 or length(trim(p_body)) < 2 then raise exception 'Preencha título e mensagem.'; end if;
  n := private.fanout(p_title, p_body, 'aviso', p_channels, p_class, p_student);
  insert into public.notices(title, body, channels, class_id, student_id, sent_to) values (p_title, p_body, p_channels, p_class, p_student, n);
  return n; end $$;

create or replace function private.event_text(e public.events) returns text language sql stable security definer set search_path = '' as $$
  select 'Olá, {nome}! ' || case e.kind when 'sem_aula' then 'Não teremos aula' when 'aula_extra' then 'Teremos aula extra' else e.title end
    || coalesce(' da turma ' || (select name from public.classes where id = e.class_id), '')
    || case when e.end_date > e.start_date then ' de ' || to_char(e.start_date,'DD/MM') || ' a ' || to_char(e.end_date,'DD/MM/YYYY') else ' no dia ' || to_char(e.start_date,'DD/MM/YYYY') end
    || coalesce(' às ' || to_char(e.start_time,'HH24:MI'), '') || '.'
    || case when e.kind in ('sem_aula','aula_extra') then ' Motivo: ' || e.title || '.' else '' end
    || coalesce(' ' || nullif(trim(e.description),''), '') $$;

create or replace function private.on_event() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if cardinality(new.notify) > 0 then
    perform private.fanout(case new.kind when 'sem_aula' then 'Não haverá aula' when 'aula_extra' then 'Aula extra' else new.title end,
      private.event_text(new), new.kind, new.notify, new.class_id, null, 'evento:' || new.id); end if;
  return null; end $$;
create trigger avisar after insert on public.events for each row execute function private.on_event();

create or replace function private.cancelled(p_class uuid, p_date date) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.events where kind = 'sem_aula' and p_date between start_date and end_date and (class_id is null or class_id = p_class)) $$;

create or replace function private.check_attendance() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.date > private.today() then raise exception 'Não é possível marcar presença em data futura.'; end if;
  if private.cancelled(new.class_id, new.date) then raise exception 'Este dia está bloqueado no calendário: não há aula.'; end if;
  if not exists (select 1 from public.students where id = new.student_id and status = 'ativo') then raise exception 'Aluno não está ativo.'; end if;
  new.recorded_by := auth.uid(); return new; end $$;
create trigger conferir before insert on public.attendance for each row execute function private.check_attendance();

-- ───────── graduação ─────────
create or replace function private.on_graduation() returns trigger language plpgsql security definer set search_path = '' as $$
declare sid uuid := coalesce(new.student_id, old.student_id); g public.graduations; s public.students; nm text;
begin
  select * into s from public.students where id = sid; if s.id is null then return null; end if;
  select * into g from public.graduations where student_id = sid order by date desc, created_at desc limit 1;
  if g.id is null then return null; end if;
  update public.students set belt = g.belt, degree = g.degree, degree_since = g.date,
    belt_since = (select min(x.date) from public.graduations x where x.student_id = sid and x.belt = g.belt) where id = sid;
  if tg_op = 'INSERT' and new.id = g.id and s.created_at < now() - interval '1 minute' and new.date > private.today() - 30 then
    select name into nm from public.belt_rules where id = g.belt;
    perform private.notify(sid, 'Parabéns pela graduação!', split_part(s.full_name,' ',1) || ', você agora é faixa ' || lower(nm) ||
      case when g.degree > 0 then ', ' || g.degree || 'º grau' else '' end || '. Oss!', 'graduacao', '{app,email,whatsapp}', 'avisos', 'grad:' || g.id);
  end if; return null; end $$;
create trigger aplicar after insert or update or delete on public.graduations for each row execute function private.on_graduation();

create or replace function private.first_belt() returns trigger language plpgsql security definer set search_path = '' as $$
begin insert into public.graduations(student_id, belt, degree, date, notes, created_at) values (new.id, new.belt, new.degree, new.belt_since, 'Faixa no cadastro', now() - interval '1 second'); return null; end $$;
create trigger faixa_inicial after insert on public.students for each row execute function private.first_belt();

create or replace function private.next_belt(p_belt text, p_age int) returns text language sql stable security definer set search_path = '' as $$
  select case when coalesce(p_age, 18) < 16 then coalesce((select id from public.belt_rules where kids and ord > c.ord order by ord limit 1), 'azul')
    when c.kids or c.id = 'branca' then 'azul'
    else (select id from public.belt_rules where not kids and ord > c.ord order by ord limit 1) end
  from public.belt_rules c where c.id = p_belt $$;

create view public.v_graduation with (security_invoker = true) as
  with b as (
    select s.id, s.full_name, s.status, s.birth_date, s.photo_path, s.belt, s.degree, s.belt_since, s.degree_since, private.age(s.birth_date) as age,
      r.name as belt_name, r.color, r.stripe, r.ord, r.max_degree, r.min_months, r.months_per_degree, r.classes_per_degree,
      (extract(year from age(private.today(), s.belt_since))*12 + extract(month from age(private.today(), s.belt_since)))::int as months_belt,
      (extract(year from age(private.today(), s.degree_since))*12 + extract(month from age(private.today(), s.degree_since)))::int as months_degree,
      (select count(*) from public.attendance a where a.student_id = s.id and a.date >= s.belt_since)::int as classes_belt,
      (select count(*) from public.attendance a where a.student_id = s.id and a.date >= s.degree_since)::int as classes_degree,
      (select count(*) from public.attendance a where a.student_id = s.id)::int as classes_total,
      (select max(a.date) from public.attendance a where a.student_id = s.id) as last_seen,
      private.next_belt(s.belt, private.age(s.birth_date)) as next_belt
    from public.students s join public.belt_rules r on r.id = s.belt)
  select b.*, n.name as next_belt_name, n.min_age as next_min_age,
    (b.degree < b.max_degree and b.months_degree >= b.months_per_degree and b.classes_degree >= b.classes_per_degree) as ready_degree,
    (n.id is not null and b.degree >= b.max_degree and b.months_belt >= b.min_months and coalesce(b.age, 0) >= n.min_age
      and b.months_degree >= b.months_per_degree and b.classes_degree >= b.classes_per_degree) as ready_belt
  from b left join public.belt_rules n on n.id = b.next_belt;

-- frequência: aulas previstas pela grade (menos dias bloqueados) x presenças
create or replace function public.student_stats(p_student uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare j jsonb; begin
  if not public.can('presenca') then perform private.need_mine(p_student); end if;
  with s as (select * from public.students where id = p_student),
  d as (select g::date d from s, generate_series(greatest(private.today() - 89, s.enrolled_at), private.today(), '1 day') g),
  prev as (select d.d from d join public.schedules sc on sc.weekday = extract(dow from d.d) join public.enrollments e on e.class_id = sc.class_id and e.student_id = p_student
    where not private.cancelled(sc.class_id, d.d) and (d.d < private.today() or exists (select 1 from public.attendance a where a.student_id = p_student and a.date = d.d))),
  a as (select date from public.attendance where student_id = p_student)
  select jsonb_build_object('previstas_90', (select count(*) from prev), 'presencas_90', (select count(*) from a where date > private.today() - 90),
    'previstas_30', (select count(*) from prev where d > private.today() - 30), 'presencas_30', (select count(*) from a where date > private.today() - 30),
    'total', (select count(*) from a), 'ultima', (select max(date) from a),
    'por_mes', (select coalesce(jsonb_agg(jsonb_build_object('mes', to_char(m,'YYYY-MM'), 'n', (select count(*) from a where date_trunc('month', date) = m)) order by m), '[]')
       from generate_series(date_trunc('month', private.today()::timestamp) - interval '11 months', date_trunc('month', private.today()::timestamp), '1 month') m)) into j;
  return j; end $$;

-- ───────── cobranças ─────────
create or replace function private.total_due(p public.charges) returns numeric language sql stable security definer set search_path = '' as $$
  select case when p.status in ('pago','cancelado') then coalesce(p.paid_amount, 0)
    when p.due_date >= coalesce(p.informed_at::date, private.today()) then p.amount - p.discount
    else round((p.amount - p.discount) * (1 + coalesce((c->>'multa_pct')::numeric,0)/100 + coalesce((c->>'juros_mes_pct')::numeric,0)/100/30 * (coalesce(p.informed_at::date, private.today()) - p.due_date)), 2) end
  from (select private.setting('cobranca') c) x $$;

create view public.v_charges with (security_invoker = true) as
  select c.*, s.full_name as student_name, s.photo_path, private.total_due(c) as total_due,
    case when c.status = 'aberto' and c.due_date < private.today() then 'atrasado' else c.status end as situation,
    greatest(private.today() - c.due_date, 0) as days_late
  from public.charges c join public.students s on s.id = c.student_id;

create or replace function private.make_charges(p_month date) returns int language plpgsql security definer set search_path = '' as $$
declare n int; m date := date_trunc('month', p_month)::date; begin
  insert into public.charges(student_id, subscription_id, ref_month, description, amount, discount, due_date)
  select s.student_id, s.id, m, p.name || ' · ' || to_char(m,'MM/YYYY'), p.amount, least(s.discount, p.amount), m + (s.due_day - 1)
  from public.subscriptions s join public.plans p on p.id = s.plan_id join public.students st on st.id = s.student_id
  where s.active and st.status = 'ativo' and m >= s.start_month and p.amount > 0
    and ((extract(year from m) - extract(year from s.start_month))*12 + extract(month from m) - extract(month from s.start_month))::int % p.months = 0
  on conflict (subscription_id, ref_month) do nothing;
  get diagnostics n = row_count; return n; end $$;
create or replace function public.generate_charges(p_month date) returns int language plpgsql security definer set search_path = '' as $$
begin perform private.need('financeiro'); return private.make_charges(p_month); end $$;

create or replace function private.charge_message(p_charge uuid) returns text language plpgsql stable security definer set search_path = '' as $$
declare c public.charges; s public.students; cfg jsonb := private.setting('cobranca'); px jsonb := private.setting('pix'); t text;
begin
  select * into c from public.charges where id = p_charge; select * into s from public.students where id = c.student_id;
  t := case when c.due_date > private.today() then cfg->>'msg_antes' when c.due_date = private.today() then cfg->>'msg_dia' else cfg->>'msg_atraso' end;
  return private.fill(t, jsonb_build_object('nome', split_part(case when s.birth_date is not null and private.age(s.birth_date) < 18 then coalesce(nullif(s.guardian_name,''), s.full_name) else s.full_name end,' ',1),
    'aluno', s.full_name, 'descricao', c.description, 'valor', private.brl(private.total_due(c)), 'vencimento', to_char(c.due_date,'DD/MM/YYYY'),
    'pix', coalesce(nullif(px->>'chave',''), 'consulte a academia'), 'academia', private.setting('academia')->>'nome'));
end $$;

create or replace function public.remind_charge(p_charge uuid, p_channels text[]) returns text language plpgsql security definer set search_path = '' as $$
declare c public.charges; msg text; begin
  perform private.need('financeiro');
  select * into c from public.charges where id = p_charge; if c.id is null or c.status not in ('aberto') then raise exception 'Cobrança não está em aberto.'; end if;
  msg := private.charge_message(p_charge);
  perform private.notify(c.student_id, case when c.due_date < private.today() then 'Mensalidade em atraso' else 'Lembrete de pagamento' end, msg, 'cobranca', p_channels, 'financeiro');
  return msg; end $$;

create or replace function private.on_paid() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'pago' and old.status <> 'pago' then
    perform private.notify(new.student_id, 'Pagamento confirmado', 'Recebemos ' || private.brl(new.paid_amount) || ' referente a ' || new.description || '. Obrigado!', 'pagamento', '{app,email}', 'financeiro', 'pago:' || new.id || ':' || new.paid_at);
    update public.outbox set status = 'cancelado' where student_id = new.student_id and kind = 'cobranca' and status = 'pendente';
  end if; return null; end $$;
create trigger confirmar after update on public.charges for each row execute function private.on_paid();

-- ───────── folha ─────────
create or replace function public.generate_payroll(p_month date) returns int language plpgsql security definer set search_path = '' as $$
declare n int; m date := date_trunc('month', p_month)::date; begin
  perform private.need('salarios');
  insert into public.payroll(staff_id, month, base, classes, per_class, due_date)
  select s.id, m, case when p.pay_type in ('fixo','misto') then p.base else 0 end,
    (select count(*) from generate_series(m, m + interval '1 month' - interval '1 day', '1 day') d
      join public.schedules sc on sc.weekday = extract(dow from d) join public.schedule_teachers t on t.schedule_id = sc.id and t.staff_id = s.id
      where not private.cancelled(sc.class_id, d::date))::int,
    case when p.pay_type in ('por_aula','misto') then p.per_class else 0 end, (m + interval '1 month')::date + (p.pay_day - 1)
  from public.staff s join public.staff_pay p on p.staff_id = s.id where s.active and p.pay_type <> 'voluntario'
  on conflict (staff_id, month) do nothing;
  get diagnostics n = row_count; return n; end $$;

-- ───────── documentos ─────────
create or replace function private.render_doc(p_body text, s public.students) returns text language sql stable security definer set search_path = '' as $$
  select private.fill(p_body, jsonb_build_object('aluno', s.full_name, 'nascimento', to_char(s.birth_date,'DD/MM/YYYY'), 'cpf', coalesce(nullif(s.cpf,''),'não informado'),
    'endereco', coalesce(nullif(s.address,''),'não informado'), 'telefone', coalesce(nullif(s.phone,''), nullif(s.guardian_phone,''), 'não informado'),
    'responsavel', coalesce(nullif(s.guardian_name,''),'o próprio aluno'), 'cpf_responsavel', coalesce(nullif(s.guardian_cpf,''),'não informado'),
    'turma', coalesce((select string_agg(c.name, ', ') from public.enrollments e join public.classes c on c.id = e.class_id where e.student_id = s.id),'a definir'),
    'academia', private.setting('academia')->>'nome', 'endereco_academia', private.setting('academia')->>'endereco', 'data', to_char(private.today(),'DD/MM/YYYY'))) $$;

create or replace function private.issue_doc(p_template uuid, p_student uuid) returns int language plpgsql security definer set search_path = '' as $$
declare t public.doc_templates; s public.students; minor boolean; begin
  select * into t from public.doc_templates where id = p_template; select * into s from public.students where id = p_student;
  minor := s.birth_date is not null and private.age(s.birth_date) < 18;
  if (t.audience = 'adulto' and minor) or (t.audience = 'menor' and not minor) then return 0; end if;
  if exists (select 1 from public.doc_requests where template_id = p_template and student_id = p_student and status = 'pendente') then return 0; end if;
  insert into public.doc_requests(template_id, student_id, title, body) values (t.id, s.id, t.title, private.render_doc(t.body, s));
  return 1; end $$;

create or replace function private.send_required_docs(p_student uuid) returns void language plpgsql security definer set search_path = '' as $$
declare r record; begin
  for r in select t.id from public.doc_templates t where t.required and t.active
    and not exists (select 1 from public.doc_requests d where d.template_id = t.id and d.student_id = p_student and d.status <> 'cancelado') loop
    perform private.issue_doc(r.id, p_student); end loop; end $$;

create or replace function public.send_document(p_template uuid, p_students uuid[], p_channels text[]) returns int language plpgsql security definer set search_path = '' as $$
declare s uuid; n int := 0; k int; t text; begin
  perform private.need('documentos'); select title into t from public.doc_templates where id = p_template;
  foreach s in array p_students loop k := private.issue_doc(p_template, s); n := n + k;
    if k > 0 then perform private.notify(s, 'Documento para assinar', 'O documento "' || t || '" está esperando a sua assinatura na sua conta.', 'documento', p_channels); end if; end loop;
  return n; end $$;

create or replace function public.sign_document(p_request uuid, p_name text, p_cpf text, p_signature text) returns void language plpgsql security definer set search_path = '' as $$
declare d public.doc_requests; s public.students; rel text; h jsonb := coalesce(nullif(current_setting('request.headers', true),''),'{}')::jsonb; ts timestamptz := now(); begin
  select * into d from public.doc_requests where id = p_request for update;
  if d.id is null then raise exception 'Documento não encontrado.'; end if;
  perform private.need_mine(d.student_id);
  if d.status <> 'pendente' then raise exception 'Este documento já foi encerrado.'; end if;
  select * into s from public.students where id = d.student_id;
  select relation into rel from public.student_users where student_id = d.student_id and user_id = auth.uid();
  if s.birth_date is not null and private.age(s.birth_date) < 18 and rel <> 'responsavel' then raise exception 'O responsável precisa assinar.'; end if;
  if length(trim(p_name)) < 5 then raise exception 'Escreva o nome completo.'; end if;
  if length(regexp_replace(coalesce(p_cpf,''),'\D','','g')) <> 11 then raise exception 'CPF inválido.'; end if;
  if p_signature is null or p_signature not like 'data:image/png;base64,%' or length(p_signature) > 400000 then raise exception 'Faça a assinatura no quadro.'; end if;
  update public.doc_requests set status = 'assinado', signed_at = ts, signer_name = trim(p_name), signer_cpf = p_cpf, signer_relation = rel, signer_user = auth.uid(), signature = p_signature,
    signer_ip = split_part(coalesce(h->>'x-forwarded-for',''),',',1), signer_agent = left(h->>'user-agent', 300),
    hash = encode(sha256(convert_to(d.body || '|' || trim(p_name) || '|' || p_cpf || '|' || ts::text || '|' || p_signature,'UTF8')),'hex') where id = p_request;
  perform private.notify_staff('documentos', 'Documento assinado', trim(p_name) || ' assinou "' || d.title || '" (' || s.full_name || ').', 'documento');
end $$;
create or replace function private.lock_signed() returns trigger language plpgsql set search_path = '' as $$
begin raise exception 'Documento assinado não pode ser alterado.'; end $$;
create trigger travar before update on public.doc_requests for each row when (old.status = 'assinado') execute function private.lock_signed();

-- aluno criado pela equipe também recebe os obrigatórios ao ficar ativo
create or replace function private.on_student() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'ativo' and (tg_op = 'INSERT' or old.status <> 'ativo') then
    perform private.send_required_docs(new.id);
    if tg_op = 'UPDATE' and old.status = 'pendente' then
      perform private.notify(new.id, 'Matrícula aprovada', 'Bem-vindo(a), ' || split_part(new.full_name,' ',1) || '! Sua matrícula foi aprovada. Confira na sua conta os documentos para assinar.', 'cadastro', '{app,email,whatsapp}', 'avisos', 'aprovado:' || new.id); end if;
  end if;
  if tg_op = 'UPDATE' and new.status = 'inativo' and old.status <> 'inativo' then update public.subscriptions set active = false where student_id = new.id; end if;
  return null; end $$;
create trigger zz_status after insert or update of status on public.students for each row execute function private.on_student();
