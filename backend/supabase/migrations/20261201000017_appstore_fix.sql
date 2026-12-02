-- E7-2 (audit of E7-1, owner decisions B, C, D): apply_appstore_event v2.
-- Same signature and grants. Changes:
--  * 'rejected' (no write at all) if p_period_end > now() + 400 days;
--  * 'owner_mismatch': event user (appAccountToken) differs from the owner of
--    the existing row -> ledger row kept, subscription unchanged, the stored
--    app_account_token is never overwritten (one Apple ID, several Nexus
--    accounts: Pro stays with the first buyer);
--  * 'orphan': no row and no user, or the user no longer exists in auth.users
--    (deleted account) -> ledger row kept, no subscription row, no exception
--    (Apple gets 200 and stops retrying).
-- Return values: 'applied' | 'duplicate' | 'stale' | 'owner_mismatch' |
-- 'orphan' | 'rejected'.

create or replace function public.apply_appstore_event(
  p_event_id text, p_env text, p_type text, p_user uuid, p_otid text,
  p_product text, p_status text, p_period_end timestamptz,
  p_revoked_at timestamptz, p_auto_renew boolean, p_signed_at timestamptz,
  p_txid text default null)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_owner uuid;
  v_last timestamptz;
begin
  if p_event_id is null or p_signed_at is null then
    raise exception 'event_id and signed_at required' using errcode = 'invalid_parameter_value';
  end if;

  -- An App Store period is at most one year; anything further is not trusted.
  if p_period_end is not null and p_period_end > pg_catalog.now() + interval '400 days' then
    return 'rejected';
  end if;

  insert into public.payment_events (provider, event_id, notification_type, environment)
  values ('appstore', p_event_id, p_type, p_env)
  on conflict (provider, event_id) do nothing;
  if not found then
    return 'duplicate';
  end if;

  if p_otid is null then
    return 'applied';
  end if;

  -- Serialize events of one original transaction (insert race on the index).
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('appstore:' || p_otid, 20261201));

  select s.id, s.user_id, s.last_event_at into v_id, v_owner, v_last
    from public.subscriptions s
   where s.source = 'appstore' and s.original_transaction_id = p_otid
   for update;

  if v_id is not null then
    if p_user is not null and p_user <> v_owner then
      return 'owner_mismatch';
    end if;
    if v_last is not null and p_signed_at < v_last then
      return 'stale';
    end if;
    update public.subscriptions
       -- p_status null (DID_CHANGE_RENEWAL_PREF): status, period and
       -- revocation are kept, only product etc. are updated.
       set status = coalesce(p_status, status),
           product = p_product,
           environment = p_env,
           current_period_end = case when p_status is null then current_period_end else p_period_end end,
           revoked_at = case when p_status is null then revoked_at else p_revoked_at end,
           -- null (appstore-verify has no renewal info) keeps the stored value.
           auto_renew = coalesce(p_auto_renew, auto_renew),
           last_event_at = p_signed_at,
           last_transaction_id = coalesce(p_txid, last_transaction_id),
           updated_at = pg_catalog.now()
     where id = v_id;
    return 'applied';
  end if;

  -- A status-less event cannot create a subscription.
  if p_status is null or p_user is null or not exists (select 1 from auth.users u where u.id = p_user) then
    return 'orphan';
  end if;

  insert into public.subscriptions
    (user_id, source, status, product, current_period_end, revoked_at,
     original_transaction_id, environment, app_account_token, auto_renew,
     last_event_at, last_transaction_id)
  values
    (p_user, 'appstore', p_status, p_product, p_period_end, p_revoked_at,
     p_otid, p_env, p_user, p_auto_renew, p_signed_at, p_txid);
  return 'applied';
end;
$$;

revoke all on function public.apply_appstore_event(text, text, text, uuid, text, text, text,
  timestamptz, timestamptz, boolean, timestamptz, text) from public, anon, authenticated;
grant execute on function public.apply_appstore_event(text, text, text, uuid, text, text, text,
  timestamptz, timestamptz, boolean, timestamptz, text) to service_role;
