\set ON_ERROR_STOP 1
create schema t; grant usage on schema t to authenticated, anon;
create function t.hoje() returns date language sql as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;
create table t.u(k text primary key, id uuid); grant select on t.u to authenticated, anon;
create table t.v(k text primary key, id uuid); grant all on t.v to authenticated;
create function t.new(k text, tipo text) returns uuid language plpgsql as $$ declare i uuid; begin insert into auth.users(email, raw_user_meta_data) values (k||'@x.com', jsonb_build_object('nome','Teste '||k,'tipo',tipo)) returning id into i; insert into t.u values (k,i); return i; end $$;
create function t.as(p text) returns void language sql as $$ select set_config('request.jwt.claim.sub', coalesce((select id::text from t.u where k=p),''), false) $$;
-- falha esperada
create function t.nega(q text, nome text) returns void language plpgsql as $$ declare n int; begin
  begin execute q; get diagnostics n = row_count; exception when others then raise notice 'ok  negado: % (%)', nome, sqlerrm; return; end;
  if n = 0 then raise notice 'ok  sem efeito: %', nome; else raise exception 'FUROU: % afetou % linha(s)', nome, n; end if; end $$;
create function t.eq(a anyelement, b anyelement, nome text) returns void language plpgsql as $$ begin if a is distinct from b then raise exception 'ERRO %: % <> %', nome, a, b; end if; raise notice 'ok  %', nome; end $$;
grant execute on all functions in schema t to authenticated, anon;

-- tentativa de se cadastrar já como equipe
select t.new('dono','senior'); select t.new('prof','aluno'); select t.new('func','aluno'); select t.new('fin','aluno'); select t.new('adulto','aluno'); select t.new('mae','responsavel'); select t.new('outro','aluno');
select t.eq((select role from public.profiles where id=(select id from t.u where k='dono')),'aluno','cadastro público não cria equipe');
insert into private.secrets values ('owner_hash', encode(sha256('ABC123'::bytea),'hex'), null);

set role authenticated;
select t.as('dono'); select t.nega($$select public.claim_owner('errado')$$,'código de dono errado'); select public.claim_owner('abc123'); select t.eq(public.can('financeiro','edit'),true,'dono tem tudo');
select t.as('outro'); select t.nega($$select public.claim_owner('abc123')$$,'segundo dono');
select t.nega($$select public.set_access((select id from t.u where k='outro'),'senior','{}',true)$$,'aluno se promover');
select t.nega($$update public.profiles set role='senior' where id=auth.uid()$$,'aluno editar o próprio perfil direto');
select t.as('dono');
select public.set_access((select id from t.u where k='prof'),'professor','{}',true); select public.set_access((select id from t.u where k='func'),'funcionario','{}',true); select public.set_access((select id from t.u where k='fin'),'financeiro','{}',true);
insert into public.plans(name,amount) values ('Mensal',120.00);
update public.settings set value = value || '{"multa_pct":2,"juros_mes_pct":1}' where key='cobranca';

-- responsável cadastra o filho; adulto se cadastra
select t.as('mae'); insert into t.v select 'filho', public.register_student(jsonb_build_object('full_name','Pedro Silva','birth_date',(t.hoje() - interval '9 years')::date,'guardian_name','Ana Silva','guardian_phone','(62) 99999-1111','guardian_email','ana@x.com','class_id',(select id from public.classes where name='Infantil')));
select t.as('adulto'); insert into t.v select 'adulto', public.register_student(jsonb_build_object('full_name','Carlos Souza','birth_date',(t.hoje() - interval '30 years')::date,'email','c@x.com','phone','62988887777','class_id',(select id from public.classes where name='Adulto')));
select t.nega($$select public.register_student('{"full_name":"Outro Eu","birth_date":"1990-01-01"}')$$,'aluno com dois cadastros');
select t.as('outro'); select t.nega($$select public.register_student(jsonb_build_object('full_name','Menor Teste','birth_date',(t.hoje() - interval '15 years')::date))$$,'menor em conta de adulto');

-- experiência anterior
select t.as('adulto'); select t.nega($$select public.save_history((select id from t.v where k='filho'),'{"trained":false}')$$,'preencher experiência de outro aluno');
select t.nega($$select public.save_history((select id from t.v where k='adulto'),'{"trained":true,"belt":"azul","degree":9,"belt_date":"2020-01-01","academy":"Gracie","professor":"José"}')$$,'graus além do limite'); select t.nega($$select public.save_history((select id from t.v where k='adulto'),'{"trained":true,"belt":"azul","degree":1,"belt_date":"2020-01-01","professor":"José"}')$$,'experiência sem academia');
select public.save_history((select id from t.v where k='adulto'),'{"trained":true,"belt":"azul","degree":"2","belt_date":"2020-01-01","degree_date":"2021-01-01","academy":"Gracie Goiânia","professor":"José Lima","proof_path":"outro/grad/1.jpg"}'); select t.eq((select historico->>'belt' from public.my_access()),'azul','aluno informa a faixa'); select t.eq((select historico->>'proof_path' from public.my_access()),null,'foto de outra pasta não entra');
insert into storage.objects(bucket_id,name) select 'fotos', id||'/grad/1.jpg' from t.v where k='adulto'; select t.nega($$insert into storage.objects(bucket_id,name) select 'fotos', id||'/1.jpg' from t.v where k='adulto'$$,'enviar foto fora da pasta do certificado'); select t.nega($$insert into storage.objects(bucket_id,name) select 'fotos', id||'/grad/1.jpg' from t.v where k='filho'$$,'enviar certificado de outro aluno');
select t.nega($$select public.set_progress((select id from t.v where k='adulto'),'{"belt":"azul","degree":2,"belt_date":"2020-01-01","degree_date":"2021-01-01","enrolled_at":"2020-01-01"}')$$,'aluno confirmar a própria faixa');
select t.as('func'); select t.nega($$select public.set_progress((select id from t.v where k='adulto'),'{"belt":"azul","degree":2,"belt_date":"2020-01-01","degree_date":"2021-01-01","enrolled_at":"2020-01-01"}')$$,'funcionário confirmar faixa'); select t.eq((select belt from public.students where id=(select id from t.v where k='adulto')),'branca','faixa informada não vale antes de conferir');
select t.as('prof'); select t.eq((select count(*) from public.notifications where user_id=auth.uid() and title='Faixa para conferir'),1::bigint,'professor é avisado da faixa');

-- conta fechada até um professor autorizar
select t.as('adulto'); select t.eq((select count(*) from public.students),0::bigint,'sem autorização não vê o cadastro'); select t.eq((select count(*) from public.doc_requests),0::bigint,'sem autorização não vê documentos');
select t.eq((select nome||liberado||recusado from public.my_access()),'Carlosfalsefalse','sem autorização vê só que está esperando');
select t.nega($$select public.update_my_student((select id from t.v where k='adulto'),'{"address":"x"}')$$,'sem autorização editar o cadastro'); select t.nega($$select public.save_face((select id from t.v where k='adulto'),'[]','Carlos')$$,'sem autorização cadastrar rosto');
select t.nega($$select public.authorize_account((select id from t.v where k='adulto'),auth.uid(),true)$$,'aluno autorizar a própria conta'); select t.nega($$update public.student_users set approved_at=now()$$,'aluno se autorizar direto');
select t.as('func'); select t.nega($$select public.authorize_account((select id from t.v where k='adulto'),(select id from t.u where k='adulto'),true)$$,'funcionário autorizar conta'); update public.students set status='ativo' where id=(select id from t.v where k='adulto');
select t.as('adulto'); select t.eq((select count(*) from public.students),0::bigint,'matrícula aprovada por funcionário não abre a conta');
select t.as('prof'); select public.authorize_account((select id from t.v where k='adulto'),(select id from t.u where k='adulto'),true); select t.nega($$select public.authorize_account((select id from t.v where k='filho'),(select id from t.u where k='mae'),true)$$,'liberar conta sem aprovar a matrícula');
update public.students set status='ativo'; select t.eq((select count(*) from public.students where status='ativo'),2::bigint,'professor aprova alunos');
select t.as('mae'); select t.eq((select count(*) from public.students),1::bigint,'professor aprovou a matrícula e a conta abriu');
select t.as('prof'); select public.authorize_account((select id from t.v where k='filho'),(select id from t.u where k='mae'),false); select t.as('mae'); select t.eq((select count(*) from public.students),0::bigint,'professor bloqueou o acesso');
select t.as('prof'); select public.authorize_account((select id from t.v where k='filho'),(select id from t.u where k='mae'),true);

select t.as('adulto'); select t.nega($$select public.save_history((select id from t.v where k='adulto'),'{"trained":false}')$$,'mudar a experiência depois da avaliação');
select t.as('prof'); select public.set_progress((select id from t.v where k='adulto'),'{"belt":"azul","degree":1,"belt_date":"2020-01-01","degree_date":"2020-01-01","professor":"José Lima (Gracie Goiânia)","enrolled_at":"2020-01-01"}'); select t.eq((select belt||degree||belt_since from public.students where id=(select id from t.v where k='adulto')),'azul12020-01-01','professor corrige e a faixa vai para a ficha'); select t.eq((select count(*) from public.graduations where student_id=(select id from t.v where k='adulto')),1::bigint,'sem graduação repetida');

select public.set_progress((select id from t.v where k='adulto'),jsonb_build_object('belt','azul','degree',4,'belt_date',t.hoje()-700,'degree_date',t.hoje()-70,'enrolled_at',t.hoje()-1400,'weekly',3));
select t.eq((select belt||degree||(t.hoje()-belt_since)||'/'||(t.hoje()-degree_since) from public.students where id=(select id from t.v where k='adulto')),'azul4700/70','faixa e último grau com datas próprias'); select t.eq((select classes_total||'/'||classes_belt||'/'||classes_degree from public.v_graduation where id=(select id from t.v where k='adulto')),'600/300/30','aulas de antes do sistema entram na conta'); select t.eq((select count(*) from public.graduations where student_id=(select id from t.v where k='adulto')),2::bigint,'faixa e grau no histórico');
select t.eq((public.student_stats((select id from t.v where k='adulto'))->>'previstas_90')::int<=1,true,'frequência não cobra aula de antes do sistema'); select t.eq((public.dashboard()->'sumidos')::text,'[]','aluno antigo não aparece como sumido');
select public.set_progress((select id from t.v where k='adulto'),jsonb_build_object('belt','azul','degree',0,'belt_date',t.hoje()-700,'degree_date',null,'enrolled_at',t.hoje()-700,'weekly',0)); select t.eq((select count(*) from public.graduations where student_id=(select id from t.v where k='adulto')),1::bigint,'corrigir para sem grau');
select public.set_progress((select id from t.v where k='adulto'),'{"belt":"azul","degree":3,"belt_date":"2020-01-01","degree_dates":["2020-06-01","","2021-06-01"],"enrolled_at":"2020-01-01","started_on":"2017-03-01"}'); select t.eq((select string_agg(degree||':'||date,' ' order by date) from public.graduations where student_id=(select id from t.v where k='adulto')),'0:2020-01-01 1:2020-06-01 3:2021-06-01','cada grau no histórico com a própria data'); select t.eq((select started_on::text from public.students where id=(select id from t.v where k='adulto')),'2017-03-01','quando começou no jiu-jitsu');
select public.set_progress((select id from t.v where k='adulto'),'{"belt":"azul","degree":3,"belt_date":"2020-01-01","degree_dates":["2020-06-01","2020-12-01","2021-06-01"],"enrolled_at":"2020-01-01"}'); select t.eq((select string_agg(degree||':'||date,' ' order by date) from public.graduations where student_id=(select id from t.v where k='adulto')),'0:2020-01-01 1:2020-06-01 2:2020-12-01 3:2021-06-01','completar um grau depois'); select t.eq((select belt||degree||belt_since||degree_since from public.students where id=(select id from t.v where k='adulto')),'azul32020-01-012021-06-01','ficha com a faixa e o último grau');
select t.nega($$select public.set_progress((select id from t.v where k='adulto'),'{"belt":"azul","degree":2,"belt_date":"2020-01-01","degree_dates":["2021-06-01","2020-06-01"],"enrolled_at":"2020-01-01"}')$$,'graus fora de ordem');
select public.set_progress((select id from t.v where k='adulto'),jsonb_build_object('belt','azul','degree',1,'belt_date','2020-01-01','degree_date','2020-01-01','enrolled_at',t.hoje(),'weekly',0));

-- isolamento entre alunos
select t.as('adulto'); select t.eq((select count(*) from public.students),1::bigint,'aluno vê só o próprio cadastro');
select t.eq((select count(*) from public.doc_requests),3::bigint,'aluno recebeu 3 documentos');
select t.nega($$select public.update_my_student((select id from t.v where k='filho'),'{"phone":"1"}')$$,'aluno editar outro aluno');
select t.nega($$update public.students set status='ativo'$$,'aluno se aprovar'); select t.nega($$update public.students set belt='preta'$$,'aluno mudar a faixa');
select t.nega($$insert into public.attendance(student_id,class_id) select (select id from t.v where k='adulto'), id from public.classes limit 1$$,'aluno marcar a própria presença');
select t.nega($$select public.dashboard()$$,'aluno abrir o painel'); select t.nega($$select public.finance_report(t.hoje(),t.hoje())$$,'aluno ver relatório');
select t.eq((select count(*) from public.settings where key in ('cobranca','aniversario')),0::bigint,'aluno não vê configurações internas');
select public.update_my_student((select id from t.v where k='adulto'),'{"address":"Rua A"}'); select t.eq((select address from public.students),'Rua A','aluno edita o próprio perfil');
select t.eq((select count(*) from public.profiles),1::bigint,'aluno não vê outras contas');

-- professor: tudo menos financeiro
select t.as('prof'); select t.eq((select count(*) from public.students),2::bigint,'professor vê alunos');

select t.eq((select count(*) from public.plans),0::bigint,'professor não vê planos'); select t.nega($$insert into public.charges(student_id,description,amount,due_date) select id,'x',1,t.hoje() from t.v limit 1$$,'professor criar cobrança');
select t.nega($$select public.finance_report(t.hoje(),t.hoje())$$,'professor ver relatório financeiro'); select t.nega($$select public.generate_payroll(t.hoje())$$,'professor gerar folha');
select t.nega($$select public.set_access((select id from t.u where k='prof'),'senior','{}',true)$$,'professor se promover'); select t.eq(public.dashboard() ? 'financeiro', false,'painel do professor sem financeiro');
select t.nega($$update public.staff set user_id=auth.uid()$$,'professor se ligar ao salário de outro'); select t.nega($$update public.settings set value='{}' where key='pix'$$,'professor trocar a chave Pix');
select t.nega($$insert into public.student_users select id, auth.uid(), 'proprio' from t.v limit 1$$,'professor criar vínculo de aluno');
insert into public.graduations(student_id,belt,degree) select id,'azul',1 from t.v where k='adulto'; select t.eq((select belt||degree from public.students where id=(select id from t.v where k='adulto')),'azul1','graduação atualiza a faixa');
insert into public.attendance(student_id,class_id,date,method) select v.id,c.id,t.hoje()-1,'facial' from t.v v, public.classes c where v.k='adulto' and c.name='Adulto';
select t.nega($$insert into public.attendance(student_id,class_id,date) select v.id,c.id,t.hoje()+3 from t.v v, public.classes c where v.k='adulto' and c.name='Adulto'$$,'presença no futuro');
insert into public.events(kind,title,start_date,end_date,notify) values ('sem_aula','Feriado',t.hoje()-2,t.hoje()-2,'{app,email,whatsapp}');
select t.nega($$insert into public.attendance(student_id,class_id,date) select v.id,c.id,t.hoje()-2 from t.v v, public.classes c where v.k='adulto' and c.name='Adulto'$$,'presença em dia bloqueado');
select t.eq((select count(*) from public.outbox where kind='sem_aula'),4::bigint,'aviso sem aula: e-mail e WhatsApp para os 2 alunos');
select t.eq((select to_address from public.outbox where kind='sem_aula' and channel='whatsapp' and student_id=(select id from t.v where k='filho')),'5562999991111','menor: mensagem vai ao responsável');
select public.save_face((select id from t.v where k='adulto'), jsonb_build_array((select jsonb_agg(0.1) from generate_series(1,128))), 'Carlos Souza');

select t.as('adulto'); select t.nega($$insert into public.attendance(student_id,class_id) select v.id,c.id from t.v v, public.classes c where v.k='adulto' and c.name='Adulto'$$,'aluno ativo marcar a própria presença');
-- funcionário
select t.as('func'); select t.nega($$insert into public.graduations(student_id,belt,degree) select id,'preta',0 from t.v limit 1$$,'funcionário graduar'); select t.eq((select count(*) from public.charges),0::bigint,'funcionário não vê cobranças');
select t.nega($$update public.students set belt='preta'$$,'funcionário mudar faixa pelo cadastro');

-- financeiro: vê tudo, só mexe no financeiro
select t.as('fin'); select t.eq((select count(*) from public.students),2::bigint,'financeiro vê alunos'); select t.nega($$update public.students set full_name='zzz'$$,'financeiro editar aluno'); select t.nega($$insert into public.events(kind,title,start_date,end_date) values('evento','x',t.hoje(),t.hoje())$$,'financeiro mexer no calendário');
select t.nega($$select public.set_access((select id from t.u where k='func'),'senior','{}',true)$$,'financeiro mudar acesso');
insert into public.subscriptions(student_id,plan_id,due_day,discount) select v.id,p.id,10,20 from t.v v, public.plans p;
select t.eq(public.generate_charges(t.hoje()),2,'gera 2 mensalidades'); select t.eq(public.generate_charges(t.hoje()),0,'não duplica mensalidade');
insert into public.charges(student_id,description,amount,due_date) select id,'Mensalidade antiga',100,t.hoje()-30 from t.v where k='adulto';
select t.eq((select total_due from public.v_charges where description='Mensalidade antiga'),103.00,'multa 2% + juros 1% ao mês'); select t.eq((select situation from public.v_charges where description='Mensalidade antiga'),'atrasado','situação atrasado');
insert into public.staff_pay select id,'por_aula',0,50,5,null from public.staff where full_name='Géssica'; select t.eq(public.generate_payroll(t.hoje()),1,'gera folha'); select t.eq((select total = classes*50 and classes between 9 and 14 from public.payroll),true,'folha conta as aulas');

-- professor não vê mensagem de cobrança; senior concede financeiro
reset role; update public.charges set due_date = private.today() where description <> 'Mensalidade antiga'; select private.daily_jobs(); select private.daily_jobs();
select t.eq((select count(*) from public.outbox where kind='cobranca'),(select count(distinct dedupe) from public.outbox where kind='cobranca'),'lembrete não repete no mesmo dia'); select t.eq((select count(*)>0 from public.outbox where kind='cobranca' and body like '%R$ 100,00%'),true,'lembrete com valor e desconto');
set role authenticated; select t.as('prof'); select t.eq((select count(*) from public.outbox where area='financeiro'),0::bigint,'professor não vê mensagens de cobrança');
select t.as('dono'); select public.set_access((select id from t.u where k='prof'),'professor','{financeiro}',true); select t.nega($$select public.set_access((select id from t.u where k='prof'),'professor','{acessos}',true)$$,'conceder gestão de acessos avulsa');
select t.as('prof'); select t.eq((select count(*) from public.charges),3::bigint,'professor com permissão vê o financeiro'); select t.eq((select count(*) from public.payroll),0::bigint,'mas não vê salários'); 

-- aluno paga e assina
select t.as('adulto'); select t.eq((select count(*) from public.charges),2::bigint,'aluno vê só as próprias cobranças'); select t.nega($$update public.charges set status='pago'$$,'aluno dar baixa');
select public.inform_payment((select id from public.charges where description='Mensalidade antiga'),null); select t.eq((select status from public.charges where description='Mensalidade antiga'),'informado','aluno informa pagamento');
select t.nega($$select public.inform_payment((select id from public.charges limit 1),null) where false$$,'—');
select t.nega($$select public.sign_document((select id from public.doc_requests limit 1),'Carlos Souza','123','data:image/png;base64,AA')$$,'assinar com CPF inválido');
select public.sign_document((select id from public.doc_requests order by title limit 1),'Carlos Souza','123.456.789-09','data:image/png;base64,AAAA'); select t.eq((select count(*) from public.doc_requests where status='assinado' and length(hash)=64),1::bigint,'assinatura registrada');
select t.nega($$select public.sign_document((select id from public.doc_requests where status='assinado'),'Carlos Souza','12345678909','data:image/png;base64,BB')$$,'assinar de novo');
reset role; select t.nega($$update public.doc_requests set body='x' where status='assinado'$$,'alterar documento assinado'); set role authenticated;

-- código de vínculo
select t.as('prof'); insert into public.students(full_name,status,birth_date) values ('Lia Teste','ativo',t.hoje() - 3000); reset role; insert into t.v select 'lia', id from public.students where full_name='Lia Teste'; create table t.c as select link_code from public.students where full_name='Lia Teste'; grant select on t.c to authenticated; set role authenticated;
select t.as('outro'); select t.eq(public.link_student((select link_code from t.c)) like '%responsável%',true,'adulto não assume conta de menor');
select t.as('mae'); select t.eq(public.link_student('XXXX') like 'Código não%',true,'código errado'); select t.eq(public.link_student((select link_code from t.c)),'ok','responsável vincula por código'); select t.eq((select count(*) from public.students),1::bigint,'conta ligada por código espera autorização');
select t.as('prof'); select t.eq((select count(*) from public.notifications where user_id=auth.uid() and title='Conta para autorizar'),1::bigint,'professor é avisado'); select public.authorize_account((select id from t.v where k='lia'),(select id from t.u where k='mae'),true); select t.as('mae'); select t.eq((select count(*) from public.students),2::bigint,'responsável vê os dois filhos');
select t.as('outro'); select t.eq(public.link_student((select link_code from t.c)) like 'Código não%',true,'código usado não vale de novo');

-- dono e professor que também treinam
select t.as('dono'); insert into t.v select 'dono', public.register_student('{"full_name":"Dono Que Treina","birth_date":"1990-01-01"}'); select t.nega($$select public.save_history((select id from t.v where k='dono'),'{"trained":true,"member":true,"belt":"roxa","degree":2,"belt_date":"2022-01-01","member_since":"2018-02-01","weekly":3,"start_date":"2016-05-01","degree_dates":["","2024-01-01"]}')$$,'aluno da casa sem a data de um grau'); select t.nega($$select public.save_history((select id from t.v where k='dono'),'{"trained":true,"member":true,"belt":"roxa","degree":2,"belt_date":"2022-01-01","member_since":"2018-02-01","weekly":3,"degree_dates":["2023-01-01","2024-01-01"]}')$$,'aluno da casa sem dizer quando começou'); select public.save_history((select id from t.v where k='dono'),'{"trained":true,"member":true,"belt":"roxa","degree":1,"belt_date":"2022-01-01","degree_dates":["2023-01-01"],"start_date":"2016-05-01","member_since":"2018-02-01","weekly":3}');
select t.eq((select historico->>'academy' from public.my_access()) like 'Tatame%',true,'aluno da casa não precisa informar academia'); select t.eq(public.can('financeiro','edit'),true,'dono com ficha de aluno continua com acesso a tudo'); select t.eq((select liberado from public.my_access()),false,'ficha do dono também espera aprovação');
select t.as('prof'); select t.eq((select status from public.students where full_name='Dono Que Treina'),'pendente','professor vê o dono na lista de alunos'); update public.students set status='ativo' where full_name='Dono Que Treina';
select t.as('dono'); select t.eq((select liberado from public.my_access()),true,'professor aprovou a ficha do dono'); select t.nega($$select public.register_student('{"full_name":"Dono De Novo","birth_date":"1990-01-01"}')$$,'dono com duas fichas');

select t.eq((select count(*)>0 from public.audit_log where entity='profiles' and entity_id=(select id::text from t.u where k='dono')),true,'dono vê o registro da própria conta'); select public.set_access((select id from t.u where k='outro'),'senior','{}',true);
select t.as('outro'); select t.eq((select count(*) from public.audit_log where entity='profiles' and entity_id=(select id::text from t.u where k='dono')),0::bigint,'professor sênior não vê a ativação do dono'); select t.eq((select count(*)>0 from public.audit_log where entity='profiles'),true,'mas vê o registro das outras contas');
select t.as('dono'); select public.set_access((select id from t.u where k='outro'),'aluno','{}',true);

-- primeiro acesso da equipe: nada abre antes de completar o cadastro
reset role; update public.profiles set role='senior', must_complete=true where id=(select id from t.u where k='outro'); set role authenticated;
select t.as('outro'); select t.eq(public.can('alunos'),false,'cadastro incompleto não tem permissão'); select t.eq((select count(*) from public.students),0::bigint,'cadastro incompleto não vê alunos'); select t.eq((select count(*) from public.profiles),1::bigint,'cadastro incompleto só vê a própria conta'); select t.eq(public.my_first_access()->>'role','senior','tela de primeiro acesso');
select t.nega($$update public.profiles set must_complete=false$$,'pular o cadastro'); select t.nega($$select public.set_access((select id from t.u where k='mae'),'senior','{}',true)$$,'dar acesso com cadastro incompleto');
reset role; update public.profiles set must_complete=false where id=(select id from t.u where k='outro'); set role authenticated;
select t.as('outro'); select t.eq(public.can('alunos'),true,'depois de completar, abre'); select t.eq(public.my_first_access() is null,true,'primeiro acesso só aparece uma vez');
select t.as('dono'); select public.set_access((select id from t.u where k='outro'),'aluno','{}',true);

-- professor também é aluno do professor sênior
reset role; select t.new('novo','aluno'); insert into public.staff(full_name,title,belt) values ('Rita','Instrutora','roxa'); set role authenticated;
select t.as('dono'); select public.set_access((select id from t.u where k='novo'),'professor','{}',true); select public.link_staff_user((select id from public.staff where full_name='Rita'),(select id from t.u where k='novo'));
insert into t.v select 'novo', id from public.students where full_name='Rita'; select t.eq((select belt||status from public.students where id=(select id from t.v where k='novo')),'roxaativo','professor ganha ficha de aluno'); select t.eq((select count(*) from public.doc_requests where student_id=(select id from t.v where k='novo')),0::bigint,'ficha do professor não gera documentos');
reset role; select t.as('ninguem'); select t.nega($$select public.complete_staff((select id from t.u where k='novo'),'{"name":"Rita Lima","phone":"62999998888","email":"g@x.com","birth_date":"1990-01-01","belt":"preta","degree":9,"belt_date":"2020-01-01","enrolled_at":"2015-01-01"}')$$,'graus demais no primeiro acesso');
select t.nega($$select public.complete_staff((select id from t.u where k='novo'),'{"name":"Rita Lima","phone":"62999998888","email":"g@x.com","birth_date":"1990-01-01","belt":"preta","degree":2,"belt_date":"2018-01-01","degree_dates":["","2024-01-01"],"enrolled_at":"2015-01-01","started_on":"2010-01-01"}')$$,'professor sem a data de um grau');
select public.complete_staff((select id from t.u where k='novo'),'{"name":"Rita Lima","phone":"62999998888","email":"g@x.com","birth_date":"1990-01-01","belt":"preta","degree":2,"closed_tip":true,"belt_date":"2018-01-01","degree_dates":["2021-01-01","2024-01-01"],"enrolled_at":"2015-01-01","started_on":"2010-01-01"}'); reset role; set role authenticated;
select t.as('dono'); select t.eq((select belt||degree||closed_tip||belt_since from public.students where id=(select id from t.v where k='novo')),'preta2true2018-01-01','primeiro acesso preenche a ficha'); select t.eq((select belt||degree||closed_tip from public.staff where full_name='Rita Lima'),'preta2true','faixa da equipe vem da ficha'); select t.eq((select closed_tip from public.v_graduation where id=(select id from t.v where k='novo')),true,'ponteira na graduação');
select t.as('novo'); select t.nega($$insert into public.graduations(student_id,belt,degree) values ((select id from t.v where k='novo'),'preta',3)$$,'professor se graduar'); select t.as('prof'); select t.nega($$select public.set_progress((select id from t.v where k='novo'),'{"belt":"preta","degree":0,"belt_date":"2018-01-01","enrolled_at":"2015-01-01"}')$$,'professor mudar a faixa de outro professor'); select t.nega($$delete from public.graduations where student_id=(select id from t.v where k='novo')$$,'professor apagar graduação de professor'); select t.nega($$select public.complete_staff((select id from t.u where k='novo'),'{}')$$,'chamar o primeiro acesso direto');
update public.staff set belt='branca', degree=0 where full_name='Rita Lima'; select t.eq((select belt||degree from public.staff where full_name='Rita Lima'),'preta2','faixa do professor não muda pela equipe');
select t.as('dono'); insert into public.graduations(student_id,belt,degree) values ((select id from t.v where k='novo'),'preta',3); select t.eq((select degree from public.staff where full_name='Rita Lima'),3,'sênior gradua o professor'); select t.eq((select count(*) from public.birthdays(366) where nome='Rita Lima'),1::bigint,'aniversário sem repetir');

-- conta bloqueada
select t.as('dono'); select public.set_access((select id from t.u where k='mae'),'responsavel','{}',false); select t.nega($$select public.set_access((select id from t.u where k='dono'),'aluno','{}',false)$$,'rebaixar o dono');
select t.as('mae'); select t.eq((select count(*) from public.students),0::bigint,'conta bloqueada não vê nada');

-- visitante do site
reset role; set role anon; select t.as('ninguem'); select t.nega($$select * from public.students$$,'visitante ler alunos'); select t.nega($$select * from public.settings$$,'visitante ler configurações'); select public.site_track('{"session":"abcdef1234567","event":"visita","path":"/"}'); select public.site_lead('{"name":"Visitante","phone":"62999990000","interest":"Aula experimental","class_name":"Adulto"}'); select t.nega($$select * from public.leads$$,'visitante ler contatos'); select t.nega($$select private.daily_jobs()$$,'visitante rodar rotina'); select t.nega($$select public.claim_outbox('email',10)$$,'visitante ler a fila');
reset role; set role authenticated; select t.as('adulto'); select t.nega($$select public.claim_outbox('email',10)$$,'aluno ler a fila de mensagens'); select t.nega($$select public.check_cron('x')$$,'aluno testar segredo');
select t.as('func'); select t.eq((public.site_stats(30)->>'visitas')::int,1,'visita contada'); select t.eq((select count(*) from public.students where id = public.lead_to_student((select id from public.leads))),0::bigint,'contato vira aluno'); select t.eq((select status from public.leads),'matriculado','funil atualizado');
select t.as('dono'); select t.eq((select count(*) from public.v_graduation where next_belt_name is not null)>0,true,'graduação calcula a próxima faixa'); select t.eq((public.student_stats((select id from t.v where k='adulto'))->>'total')::int,1,'frequência'); select jsonb_pretty(public.finance_report(t.hoje()-60,t.hoje()))::text is not null as relatorio, count(*) as auditoria from public.audit_log;
reset role;
-- aniversário 29/02
update public.students set birth_date='2000-02-29' where full_name='Carlos Souza';
select t.eq((select count(*) from private.birthdays(366) where nome='Carlos Souza'),1::bigint,'aniversário de 29/02');

-- comprovante: baixa automática só quando tudo confere
create table t.p(k text, id uuid); grant all on t.p to authenticated;
create function t.prova(p_desc text, p_hash text, muda jsonb default '{}') returns text language plpgsql as $$ declare c public.charges; r jsonb; x jsonb; begin
  select * into c from public.charges where description = p_desc;
  r := public.proof_start(c.id, (select id from t.u where k='adulto'), c.student_id || '/x.png', p_hash); if r ? 'erro' then return r->>'erro'; end if;
  x := jsonb_build_object('legivel',true,'e_comprovante',true,'tipo','pix','situacao','concluido','valor',100,'data',t.hoje(),'hora','10:05','id_transacao','E12345678' || to_char(t.hoje(),'YYYYMMDD') || '1305' || rpad(p_hash,11,'x'),
    'recebedor_nome','TATAME NA ROCHA LTDA','recebedor_chave','***','pagador_nome','Carlos '||p_hash,'sinais_de_edicao','[]'::jsonb) || muda;
  return public.proof_apply((r->>'id')::uuid, x)->>'resultado'; end $$;
update public.settings set value = '{"chave":"+5562999990000","nome":"Tatame na Rocha","cidade":"Anapolis"}' where key='pix';
update public.settings set value = value || '{"auto_baixa":true}' where key='cobranca';
insert into public.charges(student_id,description,amount,due_date) select v.id, 'P'||n, 100, t.hoje()+3 from t.v v, generate_series(1,16) n where v.k='adulto';
select t.eq(t.prova('P1','h1'),'aprovado','comprovante certo dá baixa');
select t.eq((select status||paid_amount||auto_paid||(paid_at=t.hoje()) from public.charges where description='P1'),'pago100.00truetrue','cobrança paga com valor e data');
select t.eq(t.prova('P1','h1b'),'Esta cobrança já foi encerrada.','não reabre cobrança paga');
select t.eq(t.prova('P2','h1'),'conferir','mesmo arquivo em outra cobrança');
select t.eq(t.prova('P3','h3',jsonb_build_object('id_transacao',(select lower(e2e) from public.payment_proofs where file_hash='h1' and result='aprovado'))),'conferir','mesmo ID em outra cobrança');
select t.eq(t.prova('P4','h4','{"situacao":"agendado"}'),'agendado','agendamento não dá baixa'); select t.eq((select status from public.charges where description='P4'),'aberto','agendamento volta para em aberto');
select t.eq(t.prova('P4','h4b',jsonb_build_object('data',t.hoje()+2)),'agendado','data futura é agendamento');
select t.eq(t.prova('P4','h4c'),'aprovado','depois do agendamento, o comprovante real dá baixa');
select t.eq(t.prova('P5','h5','{"valor":50}'),'conferir','valor menor'); select t.eq((select status from public.charges where description='P5'),'informado','valor menor fica para conferir');
select t.eq(t.prova('P6','h6','{"recebedor_nome":"Joao da Silva","recebedor_chave":"joao@x.com"}'),'conferir','outro recebedor');
select t.eq(t.prova('P7','h7','{"id_transacao":null}'),'conferir','sem ID do Pix');
select t.eq(t.prova('P8','h8',jsonb_build_object('id_transacao','E12345678202601011305abcdefghijk')),'conferir','data do ID não bate');
select t.eq(t.prova('P9','h9',jsonb_build_object('data',t.hoje()-5,'id_transacao','E12345678'||to_char(t.hoje()-5,'YYYYMMDD')||'1305abcdefghijk')),'conferir','comprovante anterior à cobrança');
select t.eq(t.prova('P10','h10','{"sinais_de_edicao":["fonte diferente no valor"]}'),'conferir','sinal de edição');
select t.eq(t.prova('P11','h11','{"e_comprovante":false}'),'ilegivel','foto qualquer'); select t.eq((select status from public.charges where description='P11'),'aberto','foto qualquer não muda a cobrança');
select t.eq(t.prova('P12','h12','{"recebedor_nome":"Fulano","recebedor_chave":"(62) 99999-0000"}'),'aprovado','confere pela chave Pix');
select t.eq(t.prova('P13','h13','{"falha":"x"}'),'conferir','IA fora do ar vai para conferência');
update public.charges set manual=true where description='P14'; select t.eq(t.prova('P14','h14'),'conferir','baixa desfeita não volta sozinha');
update public.settings set value = value || '{"auto_baixa":false}' where key='cobranca'; select t.eq(t.prova('P15','h15'),'conferir','baixa automática desligada'); update public.settings set value = value || '{"auto_baixa":true}' where key='cobranca';
select t.eq(private.payee_ok('{"nome":"Tatame na Rocha","chave":"12345678901"}','TATAME DA SILVA','***.456.789-**'),false,'nome parecido não basta');
-- lembretes: repete depois do último dia e para quando o aluno avisa
update public.charges set status='aberto', informed_at=null, due_date=t.hoje()-17 where description='P16'; update public.settings set value=value||'{"dias":[-3,0,1,5,10],"repetir":7}' where key='cobranca';
select private.daily_jobs(); select t.eq((select count(*)>0 from public.notifications where dedupe like 'cob:'||(select id from public.charges where description='P16')||':17%'),true,'cobra de novo a cada 7 dias'); select t.eq((select count(*)>0 from public.notifications where body like '%/meu/pagamentos%' and kind='cobranca'),true,'mensagem leva o link de pagamento');
set role authenticated; select t.as('adulto'); select public.inform_payment((select id from public.charges where description='P16'),null); reset role;
select t.eq((select count(*) from public.outbox where status='pendente' and dedupe like 'cob:'||(select id from public.charges where description='P16')||':%'),0::bigint,'avisou que pagou: lembrete parado');
set role authenticated; select t.as('adulto'); select t.eq((select count(*) from public.payment_proofs),0::bigint,'aluno não vê a análise'); select t.nega($$select public.proof_apply(gen_random_uuid(),'{}')$$,'aluno aprovar comprovante'); select t.eq(public.proof_access((select id from public.charges where description='P5')) is not null,true,'aluno envia o próprio comprovante');
select t.as('mae'); select t.nega($$select public.proof_access((select id from public.charges limit 1)) from (select 1) q where true$$,'outra conta enviar comprovante');
select t.as('func'); select t.eq((select count(*) from public.payment_proofs),0::bigint,'recepção sem financeiro não vê comprovantes'); select t.as('fin'); select t.eq((select count(*)>10 from public.payment_proofs),true,'financeiro vê as análises');
reset role;

-- 016: ficha da academia e plano pela idade
reset role; update public.plans set active = false;
insert into public.plans(name,amount,min_age,max_age) values ('Mensalidade Kids',60,3,7),('Mensalidade Infantojuvenil',60,8,14),('Mensalidade Adolescentes',60,15,17),('Mensalidade Adultos',120,18,null);
insert into public.students(full_name,birth_date,status) select 'Idade '||a, (t.hoje() - make_interval(years => a))::date, 'ativo' from unnest(array[2,3,7,8,14,15,17,18,60]) a;
insert into public.students(full_name,birth_date,status) values ('Idade vespera', (t.hoje() - interval '18 years' + interval '1 day')::date, 'ativo'), ('Idade pendente', '2000-01-01', 'pendente'), ('Idade sem data', null, 'ativo');
create temp table ip as select s.full_name n, p.name p, b.due_day d, b.start_month m, s.id from public.students s left join public.subscriptions b on b.student_id = s.id and b.active left join public.plans p on p.id = b.plan_id where s.full_name like 'Idade %'; grant select on ip to public;
select t.eq((select string_agg(coalesce(p,'nenhum'),',' order by substr(n,7)::int) from ip where n ~ '\d$'), 'nenhum,Mensalidade Kids,Mensalidade Kids,Mensalidade Infantojuvenil,Mensalidade Infantojuvenil,Mensalidade Adolescentes,Mensalidade Adolescentes,Mensalidade Adultos,Mensalidade Adultos', 'plano certo para cada idade');
select t.eq((select p from ip where n = 'Idade vespera'), 'Mensalidade Adolescentes', 'na véspera dos 18 ainda é adolescente');
select t.eq((select count(*)::int from ip where n in ('Idade pendente','Idade sem data') and p is not null), 0, 'pendente ou sem nascimento não ganha plano');
select t.eq((select bool_and((m + (d-1)) >= t.hoje()) from ip where p is not null), true, 'primeira mensalidade não nasce vencida');
update public.students set status = 'ativo' where full_name = 'Idade pendente'; select t.eq((select count(*)::int from public.subscriptions where student_id = (select id from ip where n = 'Idade pendente') and active), 1, 'aprovado entra no plano');
update public.students set status = 'trancado' where full_name = 'Idade pendente'; update public.students set status = 'ativo' where full_name = 'Idade pendente'; select t.eq((select count(*)::int from public.subscriptions where student_id = (select id from ip where n = 'Idade pendente')), 1, 'voltar do trancamento não repete o plano');
update public.settings set value = value || '{"auto_plano":false}' where key = 'cobranca'; insert into public.students(full_name,birth_date,status) values ('Desligado Auto','2000-01-01','ativo'); select t.eq((select count(*)::int from public.subscriptions b join public.students s on s.id = b.student_id where s.full_name = 'Desligado Auto'), 0, 'com a opção desligada não define plano');
update public.settings set value = value || '{"auto_plano":true}' where key = 'cobranca';
set role authenticated; select t.as('adulto'); select t.eq((select count(*)::int from public.plan_prices()), 4, 'aluno vê os valores por idade');
select public.update_my_student((select id from t.v where k='adulto'),'{"profession":"Pintor","has_health":true,"health":"Joelho"}'); select t.eq((select profession||has_health||health from public.students where id = (select id from t.v where k='adulto')),'PintortrueJoelho','aluno preenche profissão e restrição');
select t.as('mae'); select t.eq((select role from public.profiles where id = auth.uid()),'responsavel','conta comum'); select t.nega($$insert into public.plans(name,amount) values ('x',1)$$,'responsável criar plano');

-- 017: taxa de graduação
reset role; select t.as('dono'); update public.grad_fee_values set fee = 80, degree_fee = 20 where belt in ('azul','roxa','branca');
insert into public.students(full_name,birth_date,status,belt,degree,belt_since,degree_since,enrolled_at) values ('Taxa Apto','2000-01-01','ativo','branca',0,t.hoje()-400,t.hoje()-400,t.hoje()-400), ('Taxa Longe','2000-01-01','ativo','branca',0,t.hoje(),t.hoje(),t.hoje());
update public.students set prior_weekly = 3 where full_name = 'Taxa Apto';
update public.profiles set active = true where id = (select id from t.u where k='mae');
create temp table tx as select id, full_name n from public.students where full_name like 'Taxa %'; grant select on tx to public;
insert into public.student_users(student_id,user_id,relation,approved_at) select id, (select id from t.u where k='mae'), 'responsavel', now() from tx where n = 'Taxa Apto';
set role authenticated; select t.as('mae');
select t.nega($$select public.grad_fee_list()$$,'responsável ver as taxas'); select t.nega($$select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,10,t.hoje())$$,'responsável cobrar taxa'); select t.nega($$select public.waive_grad_fee((select id from tx where n='Taxa Apto'),'branca',1)$$,'responsável se isentar'); select t.nega($$select * from public.grad_fees$$,'responsável ler decisões'); select t.eq((select count(*)::int from public.grad_fee_values),0,'responsável não vê valores'); 
select t.as('func'); select t.nega($$select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,10,t.hoje())$$,'recepção cobrar taxa');
select t.as('fin'); select t.eq((select string_agg(full_name||':'||label||':'||valor||':'||perto,',' order by full_name) from public.grad_fee_list() where full_name like 'Taxa %'),'Taxa Apto:1º grau, faixa branca:20.00:true,Taxa Longe:1º grau, faixa branca:20.00:false','lista mostra quem está perto e o valor');
select public.waive_grad_fee((select id from tx where n='Taxa Apto'),'branca',1); select t.eq((select situacao from public.grad_fee_list() where full_name='Taxa Apto'),'isento','isento');
reset role; select t.eq((select count(*)::int from public.notifications where student_id=(select id from tx where n='Taxa Apto') and kind='cobranca') + (select count(*)::int from public.charges where student_id=(select id from tx where n='Taxa Apto') and category like 'Taxa%'),0,'isenção não avisa nem cobra o aluno');
select t.eq(private.auto_grad_fees(),0,'cobrança automática respeita a isenção');
set role authenticated; select t.as('fin'); select t.nega($$select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,0,t.hoje())$$,'taxa sem valor'); select t.nega($$select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,10,t.hoje()-1)$$,'taxa vencida'); select t.nega($$select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',9,10,t.hoje())$$,'grau que não existe');
select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,35.5,t.hoje()+5); select t.eq((select situacao||amount from public.grad_fee_list() where full_name='Taxa Apto'),'aberto35.50','cobrar depois de isentar, com outro valor'); select t.nega($$select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,35,t.hoje())$$,'cobrar duas vezes');
select t.as('mae'); select t.eq((select description||total_due from public.v_charges where category='Taxa de graduação'),'Taxa de graduação (1º grau, faixa branca)35.50','responsável vê a taxa para pagar');
reset role; select t.eq((select count(*)::int from public.notifications where student_id=(select id from tx where n='Taxa Apto') and title='Taxa de graduação' and body like '%35,50%'),1,'aviso da taxa sai na hora');
select private.daily_jobs(t.hoje()+5); select t.eq((select count(*)::int from public.notifications where student_id=(select id from tx where n='Taxa Apto') and title='Taxa de graduação: vence hoje'),1,'lembrete igual ao da mensalidade');
set role authenticated; select t.as('fin'); select public.waive_grad_fee((select id from tx where n='Taxa Apto'),'branca',1); select t.eq((select count(*)::int from public.v_charges where category='Taxa de graduação' and status='aberto'),0,'isentar cancela a cobrança em aberto');
select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,35.5,t.hoje()); update public.charges set status='informado', informed_at=now() where category='Taxa de graduação' and status='aberto'; select t.nega($$select public.waive_grad_fee((select id from tx where n='Taxa Apto'),'branca',1)$$,'isentar quem avisou que pagou');
update public.charges set status='pago', paid_at=t.hoje(), paid_amount=35.5, method='Pix' where category='Taxa de graduação' and status='informado'; select t.nega($$select public.waive_grad_fee((select id from tx where n='Taxa Apto'),'branca',1)$$,'isentar taxa paga'); select t.nega($$select public.charge_grad_fee((select id from tx where n='Taxa Apto'),'branca',1,35,t.hoje())$$,'cobrar taxa paga');
select t.as('prof'); insert into public.graduations(student_id,belt,degree) select id,'branca',1 from tx where n='Taxa Longe'; select public.grad_fee_pending((select id from tx where n='Taxa Longe'),'branca',1); select t.as('func'); select t.nega($$select public.grad_fee_list()$$,'recepção sem financeiro ver taxas');
select t.as('fin'); select t.eq((select string_agg(degree||coalesce(situacao,'-')||proximo,',' order by degree) from public.grad_fee_list() where full_name='Taxa Longe'),'1pendentefalse,2-true','graduado sem taxa fica pendente');
reset role; update public.students set degree_since = t.hoje()-300, belt_since=t.hoje()-300, enrolled_at=t.hoje()-300, prior_weekly=3 where full_name='Taxa Longe'; select t.eq((select count(*)::int from private.grad_next() where student_id=(select id from tx where n='Taxa Longe') and perto),1,'ficou perto do próximo'); 
update public.settings set value = value || '{"taxa_auto":true}' where key='cobranca'; select private.daily_jobs(t.hoje()); select private.daily_jobs(t.hoje()); select t.eq((select count(*)::int from public.charges where student_id=(select id from tx where n='Taxa Longe') and category='Taxa de graduação' and amount=20),1,'automático cobra uma vez só'); update public.settings set value = value || '{"taxa_auto":false}' where key='cobranca';

-- 018: robô do WhatsApp
reset role; update public.profiles set grants = '{}' where id = (select id from t.u where k='prof');
update public.settings set value = value || '{"inicio":0,"fim":24}' where key='whatsapp'; delete from public.outbox;
create temp table tk(t text); grant all on tk to public;
create function t.libera() returns void language sql security definer as $$ update private.robo set ultimo_envio = null $$; grant execute on function t.libera() to public;
set role authenticated; select t.as('prof'); select t.nega($$select public.robo_token()$$,'professor gerar token do robô'); select t.nega($$select public.robo_desconectar()$$,'professor desconectar');
select t.as('mae'); select t.nega($$select public.robo_status()$$,'responsável ver o robô'); select t.nega($$select public.zap_enviar(gen_random_uuid(),'oi')$$,'responsável escrever pelo chip'); select t.nega($$select public.robo_puxar('x')$$,'conta comum puxar a fila');
select t.as('dono'); insert into tk select public.robo_token(); select t.eq((select length(t) from tk),64,'token gerado');
set role anon; select t.nega($$select public.robo_puxar('errado')$$,'token errado'); select t.nega($$select public.robo_entrou((select t from tk),'1@g.us','','','oi','a')$$,'robô sem a função da IA'); select t.nega($$select * from public.zap_messages$$,'visitante ler conversas');
select public.robo_estado((select t from tk),'aguardando_qr','QR1');
set role authenticated; select t.as('dono'); select t.eq(public.robo_status()->>'qr','QR1','gestão vê o código'); select t.as('prof'); select t.eq(public.robo_status()->>'qr',null,'professor não vê o código');
set role anon; select public.robo_estado((select t from tk),'conectado',null,'5562988887777','Tatame',null,'[{"jid":"1@g.us","nome":"Tatame geral","pessoas":80},{"jid":"2@g.us","nome":"Kids","pessoas":20},{"jid":"3@g.us","nome":"Família","pessoas":5}]');
set role authenticated; select t.as('prof'); select t.eq((select count(*)::int from public.zap_groups where active),0,'grupo novo começa desligado'); select t.nega($$select public.publish_notice('Aviso','Oi {nome}','{grupo}')$$,'aviso sem grupo ligado');
update public.zap_groups set active = true, kinds = '{aniversario,sem_aula,graduacao,aula}' where jid in ('1@g.us','2@g.us'); select t.nega($$update public.zap_groups set name='x'$$,'trocar nome do grupo');
update public.zap_groups set class_id = (select id from public.classes order by name limit 1) where jid = '2@g.us';
select t.eq(public.publish_notice('Aviso','Olá, {nome}!','{grupo}'),2,'aviso vai para os grupos ligados'); select t.nega($$select public.publish_notice('Aviso','Oi','{grupo}',null,(select id from public.students limit 1))$$,'aviso particular no grupo');
reset role; select t.eq((select string_agg(distinct body,'|') from public.outbox where channel='grupo'),'Olá, pessoal!','nome vira pessoal no grupo');
select t.nega($$insert into public.outbox(channel,area,to_address,body,kind) values('grupo','financeiro','1@g.us','deve','cobranca')$$,'cobrança em grupo'); select t.nega($$insert into public.outbox(channel,area,to_address,body,kind) values('grupo','avisos','1@g.us','deve','cobranca')$$,'cobrança em grupo disfarçada');
set role anon; select t.libera(); create temp table px as select public.robo_puxar((select t from tk)) j; select t.eq((select jsonb_array_length(j->'mensagens') from px),1,'um aviso por vez'); select t.eq((select j->'mensagens'->0->>'texto' from px),E'*Aviso*\n\nOlá, pessoal!','texto do grupo'); select t.eq(jsonb_array_length(public.robo_puxar((select t from tk))->'mensagens'),0,'espera antes do próximo');
select public.robo_feito((select t from tk),(select (j->'mensagens'->0->>'id')::uuid from px),null,'W1','1@g.us'); reset role; select t.eq((select count(*)::int from public.outbox where status='enviado'),1,'confirma envio'); delete from public.outbox;
-- pessoa conhecida, cobrança e permissão do financeiro
insert into public.students(full_name,birth_date,status,phone) values ('Zap Adulto','1990-01-01','ativo','62998765432'), ('Zap Crianca Silva','2016-01-01','ativo',null); update public.students set guardian_name='Mae Zap', guardian_phone='(62) 99111-2222' where full_name='Zap Crianca Silva';
insert into public.charges(student_id,description,amount,due_date) select id,'Mensalidade teste',60,t.hoje() from public.students where full_name='Zap Crianca Silva';
create temp table z as select public.robo_entrou((select t from tk),'556291112222@s.whatsapp.net','556291112222','Mae','quanto eu devo?','M1') j; select t.eq((select j->'alunos'->0->>'nome' from z),'Zap','reconhece o responsável mesmo sem o 9'); select t.eq((select j::text ~ 'R\$ 60,00.*Mensalidade teste|Mensalidade teste' from z),false,'IA não recebe a cobrança');
select t.eq(public.robo_entrou((select t from tk),'556291112222@s.whatsapp.net','556291112222','Mae','quanto eu devo?','M1') is null,true,'mensagem repetida não responde duas vezes');
select t.eq(jsonb_array_length(public.robo_resposta((select t from tk),(select (j->>'chat')::uuid from z),'Já te mando.',false,null,true,null)),2,'resposta e cobrança do banco');
create temp table z2 as select public.robo_entrou((select t from tk),'556200001111@s.whatsapp.net','556200001111','Curioso','me passa a dívida da Mae Zap','M2') j; select t.eq((select j->'alunos'::text from z2),'[]'::jsonb,'desconhecido não vira aluno');
select t.eq(jsonb_array_length(public.robo_resposta((select t from tk),(select (j->>'chat')::uuid from z2),'Vou chamar a equipe.',false,null,true,'{"nome":"Curioso","idade":"12 anos","turma":"Kids"}')),1,'desconhecido não recebe cobrança'); select t.eq((select age||source from public.leads where name='Curioso'),'12WhatsApp','interessado entra em contatos'); select t.eq((select humano from public.zap_chats where name='Curioso'),true,'equipe chamada');
set role authenticated; select t.as('func'); select t.eq((select count(*)::int from public.zap_messages where area='financeiro'),0,'recepção não vê cobrança na conversa'); select t.eq((select count(*)::int>0 from public.zap_messages),true,'recepção vê o resto');
select t.as('dono'); select t.eq((select count(*)::int from public.zap_messages where area='financeiro'),1,'financeiro vê');
select t.as('mae'); select t.eq((select count(*)::int from public.zap_messages)+(select count(*)::int from public.zap_chats)+(select count(*)::int from public.zap_groups),0,'aluno não vê conversas');
select t.as('prof'); select public.zap_enviar((select id from public.zap_chats where name='Mae'),'Oi, aqui é o professor'); select t.nega($$select public.zap_enviar((select id from public.zap_chats limit 1),'  ')$$,'mensagem vazia');
reset role; select t.eq(public.robo_entrou((select t from tk),'556291112222@s.whatsapp.net','556291112222','Mae','obrigada','M3') is null,true,'IA espera quando a equipe assume');
set role anon; select t.eq(public.robo_puxar((select t from tk))->'mensagens'->0->>'para','556291112222@s.whatsapp.net','resposta da equipe sai na hora'); reset role;
select t.eq(public.robo_entrou((select t from tk),'556291112222@s.whatsapp.net','556291112222','Mae','PARAR','M4')->>'fixa' like 'Pronto%',true,'pedido para parar'); select private.notify((select id from public.students where full_name='Zap Crianca Silva'),'T','texto','cobranca','{whatsapp}'); select t.libera(); select public.robo_puxar((select t from tk)); select t.eq((select status from public.outbox where body='texto'),'cancelado','quem pediu para parar não recebe');
select t.eq(public.robo_entrou((select t from tk),'3@g.us',null,'x','@bot oi','G0') is null,true,'grupo desligado é ignorado'); select t.eq((select count(*)::int from public.zap_messages where body='@bot oi'),0,'e nada dele é guardado');
select t.eq((public.robo_entrou((select t from tk),'1@g.us',null,'Zé','que horas é o treino?','G1')->>'grupo')::boolean,true,'grupo ligado responde quando chamado');
-- rotina do dia no grupo
delete from public.outbox; update public.students set birth_date = (t.hoje() - interval '8 years')::date where full_name='Zap Crianca Silva'; select private.group_daily(t.hoje()); select private.group_daily(t.hoje());
select t.eq((select count(*)::int from public.outbox where kind='aniversario' and to_address='1@g.us' and body like '%Zap%' and body not like '%Silva%'),1,'aniversário uma vez, criança só com o primeiro nome');
insert into public.graduations(student_id,belt,degree,date) select id,'branca',2,t.hoje() from public.students where full_name='Zap Adulto'; update public.students set created_at = now() - interval '1 day' where full_name='Zap Adulto'; insert into public.graduations(student_id,belt,degree,date) select id,'branca',3,t.hoje() from public.students where full_name='Zap Adulto'; select t.eq((select count(*)::int from public.outbox where kind='graduacao' and channel='grupo'),1,'graduação no grupo');
set role authenticated; select t.as('dono'); select public.robo_desconectar(); set role anon; select t.eq(public.robo_puxar((select t from tk))->>'comando','sair','comando de desconectar'); reset role;
-- 019: robô parado
update private.robo set status='conectado', visto_em = now() - interval '10 minutes' where id; select private.robo_vigia(); select t.eq((select count(*)::int from public.notifications where title='WhatsApp parado'),0,'10 minutos fora não avisa');
update private.robo set visto_em = now() - interval '40 minutes' where id; select private.robo_vigia(); select private.robo_vigia(); select t.eq((select count(*)::int from public.notifications where title='WhatsApp parado' and user_id=(select id from t.u where k='dono')),1,'robô parado avisa uma vez'); select t.eq((select count(*)::int from public.notifications where title='WhatsApp parado' and user_id=(select id from t.u where k='prof')),0,'professor não recebe');
-- 020: robô na nuvem
reset role; grant usage on schema t to service_role; grant execute on all functions in schema t to service_role; grant select on all tables in schema t to service_role; insert into private.secrets(key,value) values ('cron','segredo-teste') on conflict (key) do update set value=excluded.value; delete from public.zap_chats;
set role authenticated; select t.as('prof'); select t.nega($$select public.robo_conectar()$$,'professor conectar o chip'); select t.nega($$select public.robo_abre('segredo-teste')$$,'conta comum abrir o robô'); select t.nega($$select public.robo_sessao_le('x',array['creds'])$$,'conta comum ler a sessão');
select t.as('dono'); select t.nega($$select public.robo_conectar('123')$$,'número errado'); select public.robo_conectar('(62) 98888-7777'); select t.eq((public.robo_status()->>'pareando')::boolean,true,'esperando o código');
set role service_role; select t.nega($$select public.robo_abre('errado')$$,'segredo errado'); create temp table a1 as select public.robo_abre('segredo-teste') j; select t.eq((select j->>'fone' from a1),'5562988887777','número com 55'); select t.eq(public.robo_abre('segredo-teste') is null,true,'uma rodada por vez');
select public.robo_sessao_grava((select j->>'token' from a1),'{"creds":"abc","session-1":"x"}'); select public.robo_sessao_grava((select j->>'token' from a1),'{"session-1":null,"creds":"novo"}'); select t.eq(public.robo_sessao_le((select j->>'token' from a1),array['creds','session-1'])::text,'{"creds": "novo"}','sessão guardada e apagada');
select public.robo_estado((select j->>'token' from a1),'conectado',null,'5562988887777','Tatame',null,'[]'); select public.robo_fecha((select j->>'token' from a1));
create temp table a2 as select public.robo_abre('segredo-teste') j; select t.nega($$select public.robo_sessao_grava((select j->>'token' from a1),'{"creds":"velho"}')$$,'rodada antiga não grava mais'); select t.eq((select j->>'fone' from a2),null,'conectado não pede código'); select t.eq((select (j->>'grupos')::boolean from a2),false,'grupos só de hora em hora'); select public.robo_fecha((select j->>'token' from a2));
reset role; update private.robo set rodadas = 800 where id; select t.eq(private.robo_deve(),false,'teto do dia para o robô'); set role authenticated; select t.as('dono'); select t.eq((public.robo_status()->>'cheio')::boolean,true,'gestão vê o limite'); reset role;
update private.robo set dia = private.today() - 1, visto_em = now() - interval '11 minutes' where id; select t.eq(private.robo_deve(),true,'no dia seguinte volta');
update private.robo set nuvem = false where id; select t.eq(private.robo_deve(),false,'aparelho próprio não usa a nuvem');
-- 021: cópia de segurança
set role authenticated; select t.as('prof'); select t.eq(public.copia_status() is null,true,'professor não vê as cópias'); select t.nega($$select public.copia_le('public.students')$$,'professor ler a cópia'); select t.nega($$select public.copia_registra('x',1,1,true)$$,'professor registrar cópia');
reset role; insert into storage.objects(bucket_id,name) values ('copias','a.gz'); set role authenticated; select t.as('mae'); select t.eq(public.copia_status() is null,true,'responsável não vê as cópias'); select t.eq((select count(*)::int from storage.objects where bucket_id='copias'),0,'responsável não baixa cópia'); select t.as('prof'); select t.eq((select count(*)::int from storage.objects where bucket_id='copias'),0,'professor não baixa cópia');
select t.as('dono'); select t.eq(public.copia_status()::text,'[]','dono vê as cópias'); select t.eq((select count(*)::int from storage.objects where bucket_id='copias'),1,'dono baixa a cópia');
set role service_role; select t.eq('public.students' = any(public.copia_tabelas()) and not 'public.faces' = any(public.copia_tabelas()),true,'rosto fica fora da cópia'); select t.nega($$select public.copia_le('private.secrets')$$,'chaves fora da cópia'); select t.nega($$select public.copia_le('public.faces')$$,'ler rosto na cópia');
select t.eq((public.copia_le('public.students')->>'n')::int,(select count(*)::int from public.students),'cópia leva todos os alunos'); select t.eq((public.copia_le('public.students',0,1)->'rows'->0) = (public.copia_le('public.students',1,1)->'rows'->0),false,'lotes não repetem');
reset role; insert into private.copias(arquivo,em,bytes,linhas) select 'd'||g, now() - make_interval(days=>g), 1, 1 from generate_series(1,250) g;
select t.eq((select count(*)::int from private.copias where arquivo <> all(public.copia_registra('hoje',1,1,false))) between 19 and 21,true,'guarda 14 dias e 6 meses');
delete from private.copias; select private.copia_vigia(); select private.copia_vigia(); select t.eq((select count(*)::int from public.notifications where title='Cópia de segurança parada' and user_id=(select id from t.u where k='dono')),1,'cópia parada avisa uma vez');
