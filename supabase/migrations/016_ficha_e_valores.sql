-- Ficha cadastral da academia: profissão, restrição médica (sim ou não), valores por idade e o termo da própria academia.
alter table public.students add column profession text, add column has_health boolean;
update public.students set has_health = true where coalesce(trim(health),'') <> '';
alter table public.plans add column min_age int check (min_age between 0 and 120), add column max_age int check (max_age between 0 and 120), add constraint plans_idade check (min_age <= max_age);
update public.settings set value = '{"auto_plano":true,"vencimento":10}'::jsonb || value where key = 'cobranca';

-- valores que o aluno vê ao se cadastrar
create or replace function public.plan_prices() returns table(name text, amount numeric, months int, min_age int, max_age int, due_day int) language sql stable security definer set search_path = '' as $$
  select p.name, p.amount, p.months, p.min_age, p.max_age, coalesce((private.setting('cobranca')->>'vencimento')::int, 10) from public.plans p
  where p.active and (p.min_age is not null or p.max_age is not null) and coalesce((private.setting('cobranca')->>'auto_plano')::boolean, false) order by coalesce(p.min_age,0) $$;

-- aluno ativo e sem plano entra no plano da idade dele. Se nenhum ou mais de um servir, o financeiro escolhe.
create or replace function private.auto_plan(p_student uuid) returns void language plpgsql security definer set search_path = '' as $$
declare s public.students; p public.plans; a int; n int; dia int := coalesce((private.setting('cobranca')->>'vencimento')::int, 10); ini date := date_trunc('month', private.today())::date; begin
  if not coalesce((private.setting('cobranca')->>'auto_plano')::boolean, false) then return; end if;
  select * into s from public.students where id = p_student; if s.birth_date is null or s.status <> 'ativo' then return; end if;
  if exists (select 1 from public.subscriptions where student_id = s.id and active) or exists (select 1 from public.staff where student_id = s.id) then return; end if;
  a := private.age(s.birth_date);
  select count(*) into n from public.plans x where x.active and (x.min_age is not null or x.max_age is not null) and a between coalesce(x.min_age,0) and coalesce(x.max_age,200);
  if n <> 1 then return; end if;
  select * into p from public.plans x where x.active and (x.min_age is not null or x.max_age is not null) and a between coalesce(x.min_age,0) and coalesce(x.max_age,200);
  if dia < extract(day from private.today()) then ini := (ini + interval '1 month')::date; end if; -- a primeira não nasce vencida
  insert into public.subscriptions(student_id, plan_id, due_day, start_month) values (s.id, p.id, dia, ini);
  perform private.notify_staff('financeiro', 'Plano definido pela idade', s.full_name || ' entrou em ' || p.name || ', R$ ' || replace(to_char(p.amount,'FM999990.00'),'.',',') || ', com vencimento dia ' || dia || '. Se for bolsista ou tiver desconto, ajuste na ficha do aluno.', 'pagamento', 'autoplano:' || s.id || ':' || p.id); end $$;

CREATE OR REPLACE FUNCTION private.apply_student(p_id uuid, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    profession = case when p ? 'profession' then left(p->>'profession',80) else s.profession end,
    has_health = case when p ? 'has_health' then nullif(p->>'has_health','')::boolean else s.has_health end,
    photo_path = case when p->>'photo_path' like p_id::text || '/%' then p->>'photo_path' else s.photo_path end,
    notify_email = coalesce((p->>'notify_email')::boolean, s.notify_email),
    notify_whatsapp = coalesce((p->>'notify_whatsapp')::boolean, s.notify_whatsapp)
  where s.id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION private.on_student()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.status = 'ativo' and (tg_op = 'INSERT' or old.status <> 'ativo') then
    if tg_op = 'UPDATE' and old.status = 'pendente' and private.can_authorize() then
      update public.student_users set approved_at = now(), approved_by = auth.uid() where student_id = new.id and approved_at is null; end if;
    if coalesce(current_setting('crm.ficha_professor', true), '') <> '1' then perform private.send_required_docs(new.id); perform private.auto_plan(new.id); end if;
    if tg_op = 'UPDATE' and old.status = 'pendente' then
      perform private.notify(new.id, 'Matrícula aprovada', 'Bem-vindo(a), ' || split_part(new.full_name,' ',1) || '! Sua matrícula foi aprovada. Confira na sua conta os documentos para assinar.', 'cadastro', '{app,email,whatsapp}', 'avisos', 'aprovado:' || new.id); end if;
  end if;
  if tg_op = 'UPDATE' and new.status = 'inativo' and old.status <> 'inativo' then update public.subscriptions set active = false where student_id = new.id; end if;
  return null; end $function$;

revoke execute on function private.auto_plan(uuid), private.apply_student(uuid,jsonb), private.on_student(), public.plan_prices() from public, anon;
grant execute on function public.plan_prices() to authenticated;

update public.doc_templates set updated_at = now(), body = $termo$TERMO DE RESPONSABILIDADE

Aluno(a): {aluno}
Nascimento: {nascimento}    CPF: {cpf}
Endereço: {endereco}
Responsável legal: {responsavel}    CPF: {cpf_responsavel}
Turma: {turma}

Quando o aluno é menor de idade, este termo é assinado pelo responsável legal em nome dele.

1. Estou ciente de que a prática de Jiu-Jitsu é uma atividade física de contato e, portanto, envolve riscos inerentes à modalidade, incluindo lesões leves, moderadas ou graves.

2. Assumo total responsabilidade por minha participação nos treinos, aulas, campeonatos, eventos do Projeto de Jiu-Jitsu e demais atividades promovidas pelo Projeto de Jiu-Jitsu, isentando a coordenação, professores, organizadores e parceiros de qualquer responsabilidade por danos físicos, materiais ou morais decorrentes da prática normal da modalidade.

3. Comprometo-me a seguir todas as orientações técnicas e de conduta estabelecidas pela equipe, mantendo respeito aos professores, colegas e demais envolvidos.

4. Declaro estar em plenas condições físicas e de saúde para participar das atividades, comprometendo-me a informar imediatamente qualquer alteração que possa comprometer minha integridade ou a de terceiros.

5. Concordo em utilizar vestuário adequado e higienizado, seguindo o padrão de personalização adotado pelo projeto.

6. Autorizo, de forma gratuita e por prazo indeterminado, o uso de minha imagem (fotografias e vídeos) captada durante as atividades do projeto, para fins institucionais, publicitários e promocionais, em redes sociais, sites, cartazes e demais meios de comunicação.

7. Estou ciente de que devo manter minhas mensalidades e demais obrigações financeiras em dia, de acordo com os valores estabelecidos para minha categoria.

{academia}
{endereco_academia}
Data: {data}$termo$ where title = 'Termo de responsabilidade';
-- quem ainda não assinou passa a assinar o texto novo; o que já foi assinado não muda
update public.doc_requests d set body = private.render_doc(t.body, s) from public.doc_templates t, public.students s where t.id = d.template_id and s.id = d.student_id and d.status = 'pendente' and t.title = 'Termo de responsabilidade';
