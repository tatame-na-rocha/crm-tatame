-- Conta da equipe criada por outra pessoa: enquanto o cadastro não for completado, ela não enxerga nem altera nada.
alter table public.profiles add column must_complete boolean not null default false;

create or replace function public.can(p_area text, p_act text default 'view') returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select private.role_can(role, grants, p_area, p_act) from public.profiles where id = auth.uid() and active and not must_complete), false) $$;
create or replace function private.is_staff() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and not must_complete and role not in ('aluno','responsavel')) $$;
create or replace function private.my_students() returns setof uuid language sql stable security definer set search_path = '' as $$
  select su.student_id from public.student_users su join public.profiles p on p.id = su.user_id where su.user_id = auth.uid() and p.active and not p.must_complete and su.approved_at is not null $$;
create or replace function private.my_staff_id() returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.staff s join public.profiles p on p.id = s.user_id where s.user_id = auth.uid() and p.active and not p.must_complete $$;
create or replace function private.can_authorize() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and not must_complete and role in ('senior','professor')) $$;

-- o que a tela de primeiro acesso precisa saber
create or replace function public.my_first_access() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('name', p.full_name, 'role', p.role, 'phone', p.phone, 'birth_date', s.birth_date, 'belt', s.belt, 'teaches', coalesce(s.teaches, false),
    'belts', (select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.ord) from public.belt_rules b where not b.kids))
  from public.profiles p left join public.staff s on s.user_id = p.id where p.id = auth.uid() and p.active and p.must_complete $$;
revoke execute on function public.my_first_access() from public, anon;
grant execute on function public.my_first_access() to authenticated, service_role;
