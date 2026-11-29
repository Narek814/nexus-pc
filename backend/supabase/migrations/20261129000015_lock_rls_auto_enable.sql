-- BE-DEPLOY-PREP (pre-deploy security audit, owner decisions 2026-11-29).
-- Idempotent: safe to re-apply and safe where the function does not exist.
--
-- 1. Supabase cloud creates public.rls_auto_enable() (SECURITY DEFINER, owner
--    postgres) with EXECUTE for anon/authenticated. Lock it down; the
--    function and its event trigger are kept.
do $$
begin
  if pg_catalog.to_regprocedure('public.rls_auto_enable()') is not null then
    revoke all on function public.rls_auto_enable() from public, anon, authenticated;
  end if;
end;
$$;

-- 2. account_events (000014): RLS also applies to the table owner, no PUBLIC
--    grants. The select-own policy, the authenticated SELECT grant and the
--    service_role privileges are unchanged.
alter table public.account_events force row level security;
revoke all on public.account_events from public;
