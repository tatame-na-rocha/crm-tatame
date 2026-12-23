-- Quem pode o quê. Fonte única da verdade; a tela só reflete isto.
create or replace function private.role_can(p_role text, p_grants text[], p_area text, p_act text) returns boolean
language sql immutable set search_path = '' as $$
  select case
    when p_role = 'senior' then true
    when p_role in ('aluno','responsavel') then false
    when p_area <> 'acessos' and p_area = any(p_grants) then true
    when p_role = 'professor' then p_area = any('{alunos,presenca,turmas,graduacao,calendario,avisos,documentos,site}'::text[])
    when p_role = 'funcionario' then p_area = any('{alunos,presenca,calendario,avisos,documentos,site}'::text[])
         or (p_act = 'view' and p_area = any('{turmas,graduacao}'::text[]))
    when p_role = 'financeiro' then p_act = 'view' or p_area = any('{financeiro,salarios}'::text[])
    else false end $$;

create or replace function public.can(p_area text, p_act text default 'view') returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select private.role_can(role, grants, p_area, p_act) from public.profiles where id = auth.uid() and active), false) $$;

create or replace function private.is_staff() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and role not in ('aluno','responsavel')) $$;

create or replace function private.my_students() returns setof uuid language sql stable security definer set search_path = '' as $$
  select su.student_id from public.student_users su join public.profiles p on p.id = su.user_id where su.user_id = auth.uid() and p.active $$;

create or replace function private.my_classes() returns setof uuid language sql stable security definer set search_path = '' as $$
  select e.class_id from public.enrollments e where e.student_id in (select private.my_students()) $$;

create or replace function private.my_staff_id() returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s join public.profiles p on p.id = s.user_id where s.user_id = auth.uid() and p.active $$;

-- liga RLS em tudo e zera privilégios padrão
do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
  end loop;
end $$;
grant usage, select on all sequences in schema public to service_role;
grant select, insert, update, delete on all tables in schema private to service_role;

-- tabelas comuns: equipe vê com "view", mexe com "edit"
do $$ declare r record; begin
  for r in select * from (values
    ('staff','turmas'),('schedules','turmas'),('schedule_teachers','turmas'),('classes','turmas'),
    ('belt_rules','graduacao'),('graduations','graduacao'),
    ('students','alunos'),('student_notes','alunos'),('student_users','alunos'),('enrollments','alunos'),
    ('attendance','presenca'),('faces','presenca'),
    ('events','calendario'),('notices','avisos'),
    ('plans','financeiro'),('subscriptions','financeiro'),('charges','financeiro'),('fin_entries','financeiro'),
    ('staff_pay','salarios'),('payroll','salarios'),
    ('doc_templates','documentos'),('leads','site')) v(t, area)
  loop
    execute format('grant select, insert, update, delete on public.%I to authenticated', r.t);
    execute format('create policy equipe_ver on public.%I for select to authenticated using ((select public.can(%L)))', r.t, r.area);
    execute format('create policy equipe_criar on public.%I for insert to authenticated with check ((select public.can(%L,''edit'')))', r.t, r.area);
    execute format('create policy equipe_mudar on public.%I for update to authenticated using ((select public.can(%L,''edit''))) with check ((select public.can(%L,''edit'')))', r.t, r.area, r.area);
    execute format('create policy equipe_apagar on public.%I for delete to authenticated using ((select public.can(%L,''edit'')))', r.t, r.area);
  end loop;
end $$;
-- vínculo de conta com aluno só pelas funções (código) ou por quem gerencia acessos
revoke insert, update on public.student_users from authenticated;
-- a conta vinculada a um funcionário decide quem vê o salário: só quem gerencia acessos muda
revoke insert, update on public.staff from authenticated;
grant insert (full_name,title,belt,birth_date,email,phone,teaches,active), update (full_name,title,belt,birth_date,email,phone,teaches,active) on public.staff to authenticated;

-- leitura do aluno / responsável
create policy meu on public.students for select to authenticated using (id in (select private.my_students()));
create policy meu on public.student_users for select to authenticated using (user_id = (select auth.uid()));
create policy meu on public.enrollments for select to authenticated using (student_id in (select private.my_students()));
create policy meu on public.graduations for select to authenticated using (student_id in (select private.my_students()));
create policy meu on public.attendance for select to authenticated using (student_id in (select private.my_students()));
create policy meu on public.faces for select to authenticated using (student_id in (select private.my_students()));
create policy meu on public.charges for select to authenticated using (student_id in (select private.my_students()));
create policy meu on public.subscriptions for select to authenticated using (student_id in (select private.my_students()));
create policy meu on public.plans for select to authenticated using (active or id in (select plan_id from public.subscriptions where student_id in (select private.my_students())));
drop policy meu on public.plans;
create policy meu on public.plans for select to authenticated using (id in (select plan_id from public.subscriptions where student_id in (select private.my_students())));
create policy todos on public.classes for select to authenticated using (true);
create policy todos on public.schedules for select to authenticated using (true);
create policy todos on public.schedule_teachers for select to authenticated using (true);
create policy todos on public.belt_rules for select to authenticated using (true);
create policy meu on public.events for select to authenticated using (class_id is null or class_id in (select private.my_classes()));
create policy meu on public.staff_pay for select to authenticated using (staff_id = (select private.my_staff_id()));
create policy meu on public.payroll for select to authenticated using (staff_id = (select private.my_staff_id()));

grant select on public.profiles to authenticated;
create policy ver on public.profiles for select to authenticated using (id = (select auth.uid()) or (select private.is_staff()));

grant select, update on public.settings to authenticated;
create policy ver on public.settings for select to authenticated using (public or (select private.is_staff()) and public.can(area));
create policy mudar on public.settings for update to authenticated using (public.can(area,'edit')) with check (public.can(area,'edit'));
revoke update on public.settings from authenticated;
grant update (value, updated_at) on public.settings to authenticated;

grant select on public.notifications to authenticated;
create policy ver on public.notifications for select to authenticated using (user_id = (select auth.uid()) or student_id in (select private.my_students()));

grant select, update on public.outbox to authenticated;
create policy ver on public.outbox for select to authenticated using (public.can(area));
create policy mudar on public.outbox for update to authenticated using (public.can(area,'edit')) with check (public.can(area,'edit'));
revoke update on public.outbox from authenticated;
grant update (status, sent_at, error) on public.outbox to authenticated;

grant select, update on public.doc_requests to authenticated;
revoke update on public.doc_requests from authenticated;
grant update (status) on public.doc_requests to authenticated;
create policy equipe_ver on public.doc_requests for select to authenticated using ((select public.can('documentos')));
create policy equipe_cancelar on public.doc_requests for update to authenticated
  using ((select public.can('documentos','edit')) and status = 'pendente') with check (status = 'cancelado');
create policy meu on public.doc_requests for select to authenticated using (student_id in (select private.my_students()) and status <> 'cancelado');

grant select on public.site_visits to authenticated;
create policy ver on public.site_visits for select to authenticated using ((select public.can('site')));
grant select on public.audit_log to authenticated;
create policy ver on public.audit_log for select to authenticated using ((select public.can('auditoria')));

-- arquivos
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('fotos','fotos',false,5242880,'{image/jpeg,image/png,image/webp}'),
  ('comprovantes','comprovantes',false,8388608,'{image/jpeg,image/png,image/webp,application/pdf}') on conflict do nothing;
create policy fotos_ver on storage.objects for select to authenticated using (bucket_id = 'fotos' and
  ((select public.can('alunos')) or (storage.foldername(name))[1] in (select s::text from private.my_students() s)));
create policy fotos_criar on storage.objects for insert to authenticated with check (bucket_id = 'fotos' and
  ((select public.can('alunos','edit')) or (storage.foldername(name))[1] in (select s::text from private.my_students() s)));
create policy fotos_apagar on storage.objects for delete to authenticated using (bucket_id = 'fotos' and
  ((select public.can('alunos','edit')) or (storage.foldername(name))[1] in (select s::text from private.my_students() s)));
create policy comp_ver on storage.objects for select to authenticated using (bucket_id = 'comprovantes' and
  ((select public.can('financeiro')) or (storage.foldername(name))[1] in (select s::text from private.my_students() s)));
create policy comp_criar on storage.objects for insert to authenticated with check (bucket_id = 'comprovantes' and
  ((select public.can('financeiro','edit')) or (storage.foldername(name))[1] in (select s::text from private.my_students() s)));
