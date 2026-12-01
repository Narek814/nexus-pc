-- E7-3: account_subscription_active(p_user_id) for delete-account. True if the
-- user has an App Store subscription in status active/canceled/grace with
-- current_period_end > now() (same rule as entitlement_for_user, 000016).
-- Deletion is not blocked by it; the client only shows a link to manage the
-- Apple subscription (it cannot be canceled from the server).
-- service_role only; no table grants change.

create function public.account_subscription_active(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user_id is not null and exists (
    select 1 from public.subscriptions s
     where s.user_id = p_user_id
       and s.source = 'appstore'
       and s.status in ('active', 'canceled', 'grace')
       and s.current_period_end > pg_catalog.now());
$$;

revoke all on function public.account_subscription_active(uuid) from public, anon, authenticated;
grant execute on function public.account_subscription_active(uuid) to service_role;
