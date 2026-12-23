-- Para a equipe, a conta do proprietário aparece como a de um aluno comum: as mudanças na conta dele ficam fora do registro dos outros.
-- O que ele altera nos dados da academia continua registrado normalmente.
create or replace function private.is_owner_account(p_id text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id::text = p_id and is_owner) $$;
revoke execute on function private.is_owner_account(text) from public, anon;
grant execute on function private.is_owner_account(text) to authenticated;
drop policy ver on public.audit_log;
create policy ver on public.audit_log for select to authenticated using ((select public.can('auditoria'))
  and (entity <> 'profiles' or (select private.is_owner_account((select auth.uid())::text)) or not private.is_owner_account(entity_id)));
