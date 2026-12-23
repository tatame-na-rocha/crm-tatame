-- CRM Tatame na Rocha: tabelas
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated, service_role;

create or replace function private.today() returns date language sql stable set search_path = '' as
$$ select (now() at time zone 'America/Sao_Paulo')::date $$;

-- ───────── contas ─────────
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'aluno' check (role in ('senior','professor','funcionario','financeiro','aluno','responsavel')),
  grants text[] not null default '{}',
  is_owner boolean not null default false,
  full_name text not null default '',
  email text, phone text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.settings (
  key text primary key,
  area text not null,
  public boolean not null default false,
  value jsonb not null default '{}',
  updated_at timestamptz not null default now()
);

create table private.secrets (key text primary key, value text not null, used_at timestamptz);

-- ───────── equipe ─────────
create table public.staff (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references public.profiles(id) on delete set null,
  full_name text not null, title text not null default 'Professor(a)',
  belt text, birth_date date, email text, phone text,
  teaches boolean not null default true, active boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.staff_pay (
  staff_id uuid primary key references public.staff(id) on delete cascade,
  pay_type text not null default 'fixo' check (pay_type in ('fixo','por_aula','misto','voluntario')),
  base numeric(10,2) not null default 0 check (base >= 0),
  per_class numeric(10,2) not null default 0 check (per_class >= 0),
  pay_day int not null default 5 check (pay_day between 1 and 28),
  pix_key text
);
create table public.payroll (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references public.staff(id) on delete restrict,
  month date not null check (extract(day from month) = 1),
  base numeric(10,2) not null default 0, classes int not null default 0, per_class numeric(10,2) not null default 0,
  bonus numeric(10,2) not null default 0, discount numeric(10,2) not null default 0,
  total numeric(10,2) generated always as (base + classes * per_class + bonus - discount) stored,
  status text not null default 'aberto' check (status in ('aberto','pago')),
  due_date date, paid_at date, method text, notes text,
  created_at timestamptz not null default now(),
  unique (staff_id, month)
);

-- ───────── turmas ─────────
create table public.classes (
  id uuid primary key default gen_random_uuid(),
  name text not null, min_age int, max_age int, capacity int, color text not null default '#E4A93C',
  description text, active boolean not null default true, created_at timestamptz not null default now()
);
create table public.schedules (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  weekday int not null check (weekday between 0 and 6),
  start_time time not null, end_time time not null, check (end_time > start_time)
);
create index on public.schedules(class_id);
create table public.schedule_teachers (
  schedule_id uuid references public.schedules(id) on delete cascade,
  staff_id uuid references public.staff(id) on delete cascade,
  primary key (schedule_id, staff_id)
);
create index on public.schedule_teachers(staff_id);

-- ───────── graduação: regras ─────────
create table public.belt_rules (
  id text primary key, name text not null, ord int not null unique,
  kids boolean not null default false,
  min_age int not null default 0,
  min_months int not null default 0,
  max_degree int not null default 4,
  months_per_degree int not null default 4,
  classes_per_degree int not null default 30,
  color text not null, stripe text
);

-- ───────── alunos ─────────
create table public.students (
  id uuid primary key default gen_random_uuid(),
  full_name text not null check (length(trim(full_name)) > 1),
  birth_date date, sex text, cpf text, phone text, email text, address text,
  guardian_name text, guardian_cpf text, guardian_phone text, guardian_email text,
  emergency_name text, emergency_phone text, health text,
  photo_path text,
  status text not null default 'pendente' check (status in ('pendente','ativo','trancado','inativo')),
  belt text not null default 'branca' references public.belt_rules(id),
  degree int not null default 0 check (degree between 0 and 10),
  belt_since date not null default private.today(), degree_since date not null default private.today(),
  enrolled_at date not null default private.today(), left_at date, left_reason text,
  notify_email boolean not null default true, notify_whatsapp boolean not null default true,
  link_code text not null unique default upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),
  created_at timestamptz not null default now()
);
create index on public.students(status);
create table public.student_notes (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  body text not null, author text, created_by uuid default auth.uid(), created_at timestamptz not null default now()
);
create index on public.student_notes(student_id);
create table public.student_users (
  student_id uuid references public.students(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  relation text not null check (relation in ('proprio','responsavel')),
  primary key (student_id, user_id)
);
create index on public.student_users(user_id);
create table public.enrollments (
  student_id uuid references public.students(id) on delete cascade,
  class_id uuid references public.classes(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (student_id, class_id)
);
create index on public.enrollments(class_id);
create table public.graduations (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  belt text not null references public.belt_rules(id), degree int not null default 0 check (degree between 0 and 10),
  date date not null default private.today(), professor text, notes text,
  created_by uuid default auth.uid(), created_at timestamptz not null default now()
);
create index on public.graduations(student_id, date);

-- ───────── presença e rosto ─────────
create table public.attendance (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  class_id uuid not null references public.classes(id) on delete cascade,
  date date not null default private.today(),
  method text not null default 'manual' check (method in ('facial','foto','manual')),
  confidence numeric(4,3), recorded_by uuid default auth.uid(), created_at timestamptz not null default now(),
  unique (student_id, class_id, date)
);
create index on public.attendance(date);
create index on public.attendance(class_id, date);
create table public.faces (
  student_id uuid primary key references public.students(id) on delete cascade,
  descriptors jsonb not null, consent_by text not null, consent_user uuid, consent_at timestamptz not null default now()
);

-- ───────── calendário e avisos ─────────
create table public.events (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('sem_aula','aula_extra','evento','graduacao')),
  title text not null, description text,
  start_date date not null, end_date date not null, start_time time, end_time time,
  class_id uuid references public.classes(id) on delete cascade,
  notify text[] not null default '{}',
  created_by uuid default auth.uid(), created_at timestamptz not null default now(),
  check (end_date >= start_date)
);
create index on public.events(start_date, end_date);
create table public.notices (
  id uuid primary key default gen_random_uuid(),
  title text not null, body text not null,
  class_id uuid references public.classes(id) on delete set null,
  student_id uuid references public.students(id) on delete cascade,
  channels text[] not null default '{app}', sent_to int not null default 0,
  created_by uuid default auth.uid(), created_at timestamptz not null default now()
);
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  student_id uuid references public.students(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  title text not null, body text not null, kind text not null default 'aviso',
  read_at timestamptz, created_at timestamptz not null default now(),
  dedupe text unique, check (student_id is not null or user_id is not null)
);
create index on public.notifications(student_id, created_at desc);
create index on public.notifications(user_id, created_at desc);
create table public.outbox (
  id uuid primary key default gen_random_uuid(),
  student_id uuid references public.students(id) on delete cascade,
  channel text not null check (channel in ('email','whatsapp')), area text not null default 'avisos',
  to_name text, to_address text not null, subject text, body text not null, kind text not null default 'aviso',
  status text not null default 'pendente' check (status in ('pendente','enviando','enviado','erro','cancelado')),
  error text, attempts int not null default 0, claimed_at timestamptz, sent_at timestamptz, created_at timestamptz not null default now(),
  dedupe text unique
);
create index on public.outbox(status, channel, created_at);

-- ───────── financeiro ─────────
create table public.plans (
  id uuid primary key default gen_random_uuid(), name text not null,
  amount numeric(10,2) not null check (amount >= 0), months int not null default 1 check (months between 1 and 12),
  description text, active boolean not null default true
);
create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  plan_id uuid not null references public.plans(id) on delete restrict,
  discount numeric(10,2) not null default 0 check (discount >= 0), due_day int not null default 10 check (due_day between 1 and 28),
  start_month date not null default date_trunc('month', private.today())::date, active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index one_active_sub on public.subscriptions(student_id) where active;
create table public.charges (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete restrict,
  subscription_id uuid references public.subscriptions(id) on delete set null, ref_month date,
  category text not null default 'Mensalidade', description text not null,
  amount numeric(10,2) not null check (amount >= 0), discount numeric(10,2) not null default 0 check (discount >= 0 and discount <= amount),
  due_date date not null,
  status text not null default 'aberto' check (status in ('aberto','informado','pago','cancelado')),
  paid_at date, paid_amount numeric(10,2), method text, proof_path text, informed_at timestamptz, notes text,
  created_at timestamptz not null default now(),
  unique (subscription_id, ref_month), check (status <> 'pago' or (paid_at is not null and paid_amount is not null))
);
create index on public.charges(student_id);
create index on public.charges(status, due_date);
create table public.fin_entries (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('receita','despesa')), category text not null, description text not null,
  amount numeric(10,2) not null check (amount > 0), due_date date not null, paid_at date, method text, notes text,
  created_at timestamptz not null default now()
);
create index on public.fin_entries(due_date);

-- ───────── documentos ─────────
create table public.doc_templates (
  id uuid primary key default gen_random_uuid(),
  title text not null, body text not null, audience text not null default 'todos' check (audience in ('todos','adulto','menor')),
  required boolean not null default true, active boolean not null default true, updated_at timestamptz not null default now()
);
create table public.doc_requests (
  id uuid primary key default gen_random_uuid(),
  template_id uuid references public.doc_templates(id) on delete set null,
  student_id uuid not null references public.students(id) on delete restrict,
  title text not null, body text not null,
  status text not null default 'pendente' check (status in ('pendente','assinado','cancelado')),
  created_at timestamptz not null default now(),
  signed_at timestamptz, signer_name text, signer_cpf text, signer_relation text, signer_user uuid,
  signature text, signer_ip text, signer_agent text, hash text
);
create index on public.doc_requests(student_id);

-- ───────── site ─────────
create table public.leads (
  id uuid primary key default gen_random_uuid(),
  name text not null, age int, guardian text, phone text, email text, interest text, class_name text, day text, message text,
  source text not null default 'manual', status text not null default 'novo'
    check (status in ('novo','contatado','agendado','compareceu','matriculado','perdido')),
  trial_date date, notes text, student_id uuid references public.students(id) on delete set null,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table public.site_visits (
  id bigint generated always as identity primary key, at timestamptz not null default now(),
  session text not null, event text not null default 'visita', path text, referrer text, source text, device text
);
create index on public.site_visits(at);

create table public.audit_log (
  id bigint generated always as identity primary key, at timestamptz not null default now(),
  user_id uuid, user_name text, action text not null, entity text not null, entity_id text, detail jsonb
);
create index on public.audit_log(at desc);
create table private.link_attempts (user_id uuid, at timestamptz default now());
