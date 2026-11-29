-- BE-DEPLOY-PREP: migration 000015 (rls_auto_enable lockdown, account_events
-- FORCE RLS and no PUBLIC grants) and idempotent re-application.
\set ON_ERROR_STOP on

create temp table _results (name text);

-- Locally the function is absent: the migration must have been a no-op.
do $$ begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    raise exception 'FAIL rls_auto_enable_absent_locally'; end if;
  insert into _results values ('rls_auto_enable_absent_locally');
end $$;

-- Simulate the cloud function with cloud grants, re-apply the migration twice.
create function public.rls_auto_enable() returns void language plpgsql
  security definer set search_path = '' as $$ begin end; $$;
grant execute on function public.rls_auto_enable() to public, anon, authenticated;
\ir ../../supabase/migrations/20261129000015_lock_rls_auto_enable.sql
\ir ../../supabase/migrations/20261129000015_lock_rls_auto_enable.sql

do $$ begin
  if has_function_privilege('anon', 'public.rls_auto_enable()', 'execute')
     or has_function_privilege('authenticated', 'public.rls_auto_enable()', 'execute') then
    raise exception 'FAIL rls_auto_enable_revoked'; end if;
  if exists (select 1 from pg_proc p,
               aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
             where p.oid = 'public.rls_auto_enable()'::regprocedure
               and a.grantee = 0 and a.privilege_type = 'EXECUTE') then
    raise exception 'FAIL rls_auto_enable_no_public'; end if;
  insert into _results values ('rls_auto_enable_revoked'), ('rls_auto_enable_no_public');
end $$;
drop function public.rls_auto_enable();

do $$ begin
  if not (select relrowsecurity and relforcerowsecurity from pg_class
          where oid = 'public.account_events'::regclass) then
    raise exception 'FAIL account_events_force_rls'; end if;
  if exists (select 1 from pg_class c, aclexplode(c.relacl) a
             where c.oid = 'public.account_events'::regclass and a.grantee = 0) then
    raise exception 'FAIL account_events_no_public'; end if;
  if has_table_privilege('anon', 'public.account_events', 'select') then
    raise exception 'FAIL account_events_anon'; end if;
  if not has_table_privilege('authenticated', 'public.account_events', 'select')
     or has_table_privilege('authenticated', 'public.account_events', 'insert,update,delete') then
    raise exception 'FAIL account_events_authenticated_select_only'; end if;
  if not exists (select 1 from pg_policies where schemaname = 'public'
                 and tablename = 'account_events'
                 and policyname = 'account_events_select_own') then
    raise exception 'FAIL account_events_policy_kept'; end if;
  insert into _results values ('account_events_force_rls'), ('account_events_no_public'),
    ('account_events_anon'), ('account_events_authenticated_select_only'),
    ('account_events_policy_kept');
end $$;

select 'PASSED ' || count(*) from _results;
