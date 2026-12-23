// Transforma uma cópia de segurança em comandos para o banco. Não mexe em nada sozinho: mostra um resumo ou escreve o SQL.
//   node ferramentas/restaurar.mjs copia.json.gz                                  resumo
//   node ferramentas/restaurar.mjs copia.json.gz --repor [tabela ...] > volta.sql  põe de volta só o que sumiu, sem alterar o que existe
//   node ferramentas/restaurar.mjs copia.json.gz --tudo > volta.sql                para um banco novo e vazio: apaga os dados iniciais e carrega tudo
// As senhas não vão na cópia: quem tiver a conta recriada recebe uma senha nova em Acessos.
import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
const [arq, modo, ...so] = process.argv.slice(2); if (!arq) { console.error("Informe o arquivo da cópia."); process.exit(1); }
const L = gunzipSync(readFileSync(arq)).toString("utf8").trimEnd().split("\n").map((l) => { const o = JSON.parse(l); if (o.rows) o.cru = l.slice(l.indexOf('"rows":') + 7, l.lastIndexOf("}")); return o; }), fim = L.at(-1), lotes = L.slice(1, -1);
if (!L[0].copia || !fim.fim || lotes.reduce((s, x) => s + x.n, 0) !== fim.linhas || lotes.some((x) => x.rows.length !== x.n)) { console.error("Arquivo incompleto ou estragado."); process.exit(1); }
const total = {}; for (const x of lotes) total[x.t] = (total[x.t] ?? 0) + x.n;
if (!modo) { console.log(`Cópia de ${L[0].em}, ${fim.linhas} registros`); for (const t in total) if (total[t]) console.log(String(total[t]).padStart(7), t); process.exit(); }
if (!["--repor", "--tudo"].includes(modo)) { console.error("Use --repor ou --tudo."); process.exit(1); }
const alvo = so.map((t) => (t.includes(".") ? t : "public." + t)), falta = alvo.filter((t) => !(t in total)); if (falta.length) { console.error("Não está na cópia: " + falta.join(", ")); process.exit(1); }
// usa o texto original da cópia, para os números voltarem exatamente iguais
const texto = (j) => { let m = "$c$"; for (let i = 0; j.includes(m); i++) m = `$c${i}$`; return m + j + m; }, out = [];
out.push("begin;", "set local session_replication_role = replica;", "set local statement_timeout = '10min';", `create function pg_temp.repor(t regclass, r jsonb) returns int language plpgsql as $f$
declare c text; n int; q record; begin
  select string_agg(quote_ident(attname), ',' order by attnum) into c from pg_attribute where attrelid = t and attnum > 0 and not attisdropped and attgenerated = '' and exists (select 1 from jsonb_array_elements(r) e where e ? attname);
  if c is null then return 0; end if;
  execute format('insert into %s (%s) overriding system value select %s from jsonb_populate_recordset(null::%s, $1) on conflict do nothing', t, c, c, t) using r; get diagnostics n = row_count;
  for q in select attname from pg_attribute where attrelid = t and attidentity <> '' loop execute format('select setval(pg_get_serial_sequence(%L, %L), greatest((select max(%I) from %s), 1))', t, q.attname, q.attname, t); end loop;
  return n; end $f$;`);
if (modo === "--tudo") out.push(`truncate ${Object.keys(total).filter((t) => t !== "auth.users").join(", ")} cascade;`);
for (const x of lotes) {
  if (!x.n || (alvo.length && !alvo.includes(x.t))) continue;
  // mensagem que estava na fila não sai de novo
  const r = x.t === "public.outbox" ? x.rows.map((o) => (["pendente", "enviando"].includes(o.status) ? { ...o, status: "cancelado", error: "Veio da cópia de segurança." } : o))
    : x.t === "auth.users" ? x.rows.map((u) => ({ ...u, instance_id: "00000000-0000-0000-0000-000000000000", aud: "authenticated", role: "authenticated", encrypted_password: "", confirmation_token: "", recovery_token: "", email_change: "", email_change_token_new: "", email_change_token_current: "", reauthentication_token: "", phone_change: "", phone_change_token: "", is_sso_user: false, is_anonymous: false, updated_at: u.created_at })) : null;
  out.push(`select '${x.t}' tabela, pg_temp.repor('${x.t}', ${texto(r ? JSON.stringify(r) : x.cru)}::jsonb) repostos;`);
  if (x.t === "auth.users") out.push(`do $f$ begin if to_regclass('auth.identities') is not null then insert into auth.identities(id, user_id, provider_id, provider, identity_data, created_at, updated_at) select gen_random_uuid(), u.id, u.id::text, 'email', jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', true), now(), now() from auth.users u where u.email is not null and not exists (select 1 from auth.identities i where i.user_id = u.id); end if; end $f$;`);
}
out.push("commit;"); console.log(out.join("\n"));
