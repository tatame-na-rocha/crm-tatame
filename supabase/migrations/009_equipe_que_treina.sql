-- Dono, professores e funcionários também podem ter ficha de aluno na mesma conta.
-- A ficha passa pela mesma aprovação e aparece na lista como a de qualquer aluno.
create or replace function public.register_student(p jsonb) returns uuid language plpgsql security definer set search_path = '' as $$
declare pr public.profiles; sid uuid; b date := nullif(p->>'birth_date','')::date; rel text; cls uuid := nullif(p->>'class_id','')::uuid;
begin
  select * into pr from public.profiles where id = auth.uid() and active;
  if pr.role is null then raise exception 'Sua conta está bloqueada.'; end if;
  if b is null or b > private.today() or b < date '1920-01-01' then raise exception 'Informe uma data de nascimento válida.'; end if;
  if coalesce(length(trim(p->>'full_name')),0) < 3 then raise exception 'Informe o nome completo.'; end if;
  rel := case when pr.role = 'responsavel' then 'responsavel' else 'proprio' end;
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
  if pr.role is null then raise exception 'Sua conta está bloqueada.'; end if;
  if (select count(*) from private.link_attempts where user_id = pr.id and at > now() - interval '1 hour') >= 10 then
    return 'Muitas tentativas. Tente de novo em uma hora.'; end if;
  insert into private.link_attempts values (pr.id);
  select * into s from public.students where link_code = upper(trim(p_code));
  -- devolve texto em vez de erro para a tentativa ficar registrada
  if s.id is null then return 'Código não encontrado. Confira com a academia.'; end if;
  if pr.role <> 'responsavel' and (s.birth_date is null or private.age(s.birth_date) < 18) then return 'Este aluno é menor de idade: use uma conta de responsável.'; end if;
  if pr.role <> 'responsavel' and exists (select 1 from public.student_users where user_id = pr.id) then return 'Sua conta já está ligada a um aluno.'; end if;
  insert into public.student_users values (s.id, pr.id, case when pr.role = 'responsavel' then 'responsavel' else 'proprio' end) on conflict do nothing;
  update public.students set link_code = upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)) where id = s.id;
  return 'ok';
end $$;
