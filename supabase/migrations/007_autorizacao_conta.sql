-- A conta do aluno ou do responsável só abre depois que um professor (ou professor sênior) autoriza.
-- Sem autorização, private.my_students() volta vazio e todas as regras de acesso do aluno negam.
alter table public.student_users add column approved_at timestamptz, add column approved_by uuid;
create index on public.student_users(student_id) where approved_at is null;

create or replace function private.my_students() returns setof uuid language sql stable security definer set search_path = '' as $$
  select su.student_id from public.student_users su join public.profiles p on p.id = su.user_id where su.user_id = auth.uid() and p.active and su.approved_at is not null $$;

create or replace function private.can_authorize() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and role in ('senior','professor')) $$;

-- eventos gerais do calendário também esperam a autorização
drop policy meu on public.events;
create policy meu on public.events for select to authenticated using
  ((class_id is null and exists (select 1 from private.my_students())) or class_id in (select private.my_classes()));

-- o que a pessoa vê enquanto espera: só o primeiro nome e a situação
create or replace function public.my_access() returns table (student_id uuid, nome text, liberado boolean, recusado boolean) language sql stable security definer set search_path = '' as $$
  select su.student_id, split_part(s.full_name, ' ', 1), su.approved_at is not null, su.approved_at is null and s.status = 'inativo'
  from public.student_users su join public.students s on s.id = su.student_id join public.profiles p on p.id = su.user_id
  where su.user_id = auth.uid() and p.active order by s.created_at $$;

create or replace function public.authorize_account(p_student uuid, p_user uuid, p_ok boolean) returns void language plpgsql security definer set search_path = '' as $$
declare st text; nm text; begin
  if not private.can_authorize() then raise exception 'Só professores podem autorizar contas.' using errcode = '42501'; end if;
  select status, split_part(full_name, ' ', 1) into st, nm from public.students where id = p_student;
  if p_ok and st = 'pendente' then raise exception 'Aprove a matrícula para liberar a conta.'; end if;
  update public.student_users set approved_at = case when p_ok then now() end, approved_by = auth.uid()
    where student_id = p_student and user_id = p_user and (approved_at is not null) <> p_ok;
  if not found then return; end if;
  perform private.log(case when p_ok then 'autorizou' else 'bloqueou' end, 'student_users', p_student::text, jsonb_build_object('conta', p_user));
  if p_ok then insert into public.notifications(user_id, title, body, kind) values (p_user, 'Acesso liberado', 'Um professor autorizou sua conta para ver os dados de ' || nm || '.', 'cadastro'); end if;
end $$;

-- aprovar a matrícula libera junto a conta que fez o cadastro, quando quem aprova é professor
create or replace function private.on_student() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'ativo' and (tg_op = 'INSERT' or old.status <> 'ativo') then
    if tg_op = 'UPDATE' and old.status = 'pendente' and private.can_authorize() then
      update public.student_users set approved_at = now(), approved_by = auth.uid() where student_id = new.id and approved_at is null; end if;
    perform private.send_required_docs(new.id);
    if tg_op = 'UPDATE' and old.status = 'pendente' then
      perform private.notify(new.id, 'Matrícula aprovada', 'Bem-vindo(a), ' || split_part(new.full_name,' ',1) || '! Sua matrícula foi aprovada. Confira na sua conta os documentos para assinar.', 'cadastro', '{app,email,whatsapp}', 'avisos', 'aprovado:' || new.id); end if;
  end if;
  if tg_op = 'UPDATE' and new.status = 'inativo' and old.status <> 'inativo' then update public.subscriptions set active = false where student_id = new.id; end if;
  return null; end $$;

-- o código da academia liga a conta ao aluno, mas ela também espera um professor
create or replace function private.on_account_link() returns trigger language plpgsql security definer set search_path = '' as $$
declare s public.students; begin
  select * into s from public.students where id = new.student_id;
  if new.approved_at is null and s.status <> 'pendente' then
    perform private.notify_staff('alunos', 'Conta para autorizar', coalesce((select full_name from public.profiles where id = new.user_id), 'Uma pessoa') || ' pediu acesso à conta de ' || s.full_name || '.', 'cadastro'); end if;
  return null; end $$;
create trigger pedido_acesso after insert on public.student_users for each row execute function private.on_account_link();

revoke execute on function private.can_authorize(), private.on_account_link(), public.my_access(), public.authorize_account(uuid,uuid,boolean) from public, anon, authenticated;
grant execute on function public.my_access(), public.authorize_account(uuid,uuid,boolean) to authenticated;
