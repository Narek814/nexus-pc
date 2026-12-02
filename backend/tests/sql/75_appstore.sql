-- Tests for migration 000016 (E7-1): apply_appstore_event, grace/billing_retry
-- in entitlement_for_user, grants and RLS. Each check raises with its name.
\set ON_ERROR_STOP on

create temp table _results (name text);
grant insert on _results to authenticated, anon, service_role;

insert into auth.users (id) select ('75000000-0000-0000-0000-00000000000' || i)::uuid
  from generate_series(1, 6) i;

-- Grants: only service_role may execute apply_appstore_event.
do $$
declare
  f text := 'public.apply_appstore_event(text,text,text,uuid,text,text,text,timestamptz,timestamptz,boolean,timestamptz,text)';
begin
  if has_function_privilege('authenticated', f, 'execute')
     or has_function_privilege('anon', f, 'execute')
     or not has_function_privilege('service_role', f, 'execute') then
    raise exception 'FAIL apply_grants';
  end if;
  if (select prosecdef from pg_proc where oid = f::regprocedure) is not true
     or not exists (select 1 from pg_proc where oid = f::regprocedure
                    and proconfig @> array['search_path=""']) then
    raise exception 'FAIL apply_definer_search_path';
  end if;
  insert into _results values ('apply_grants'), ('apply_definer_search_path');
end $$;

-- authenticated: execute denied.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"75000000-0000-0000-0000-000000000001"}', false);
do $$
begin
  begin
    perform public.apply_appstore_event('x-auth', 'Production', 'SUBSCRIBED',
      '75000000-0000-0000-0000-000000000001', 'otid-auth', 'pro_monthly', 'active',
      now() + interval '30 days', null, true, now());
    raise exception 'FAIL auth_execute_denied (executed)';
  exception when insufficient_privilege then null;
  end;
  insert into _results values ('auth_execute_denied');
end $$;
-- authenticated cannot write subscriptions or payment_events.
do $$
begin
  begin
    insert into public.subscriptions (user_id, source, status, product, current_period_end)
      values ('75000000-0000-0000-0000-000000000001', 'appstore', 'active', 'pro_monthly', now() + interval '1 day');
    raise exception 'FAIL auth_insert_subscriptions';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.subscriptions set status = 'active';
    raise exception 'FAIL auth_update_subscriptions';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.payment_events (provider, event_id) values ('appstore', 'x');
    raise exception 'FAIL auth_insert_payment_events';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.payment_events;
    raise exception 'FAIL auth_select_payment_events';
  exception when insufficient_privilege then null;
  end;
  insert into _results values ('auth_no_write_subscriptions'), ('auth_no_payment_events');
end $$;
reset role;

set role service_role;
do $$
declare
  u1 uuid := '75000000-0000-0000-0000-000000000001';
  u2 uuid := '75000000-0000-0000-0000-000000000002';
  u3 uuid := '75000000-0000-0000-0000-000000000003';
  u4 uuid := '75000000-0000-0000-0000-000000000004';
  u5 uuid := '75000000-0000-0000-0000-000000000005';
  t0 timestamptz := now() - interval '1 hour';
  r text;
  s record;
  e record;
  n int;
  snap text;
begin
  -- New subscription: applied, row with App Store columns, ledger row.
  r := public.apply_appstore_event('ev-1', 'Production', 'SUBSCRIBED', u1, 'otid-1',
         'pro_monthly', 'active', now() + interval '30 days', null, true, t0);
  select * into s from public.subscriptions where original_transaction_id = 'otid-1';
  if r <> 'applied' or s.user_id <> u1 or s.source <> 'appstore' or s.status <> 'active'
     or s.environment <> 'Production' or s.app_account_token <> u1
     or s.auto_renew is not true or s.last_event_at <> t0 then
    raise exception 'FAIL applied_new (%, %)', r, s;
  end if;
  if not exists (select 1 from public.payment_events where provider = 'appstore'
                 and event_id = 'ev-1' and notification_type = 'SUBSCRIBED'
                 and environment = 'Production') then
    raise exception 'FAIL ledger_row';
  end if;
  insert into _results values ('applied_new'), ('ledger_row');
  select x::text into snap from public.subscriptions x where original_transaction_id = 'otid-1';

  -- Duplicate event_id: 'duplicate', nothing changes.
  r := public.apply_appstore_event('ev-1', 'Production', 'REFUND', u1, 'otid-1',
         'pro_monthly', 'refunded', null, now(), false, t0 + interval '10 minutes');
  if r <> 'duplicate' or (select x::text from public.subscriptions x
                          where original_transaction_id = 'otid-1') <> snap then
    raise exception 'FAIL duplicate (%)', r;
  end if;
  insert into _results values ('duplicate');

  -- Newer event applies; older (out of order) is 'stale', row unchanged.
  r := public.apply_appstore_event('ev-2', 'Production', 'DID_CHANGE_RENEWAL_STATUS', null, 'otid-1',
         'pro_monthly', 'canceled', now() + interval '30 days', null, false, t0 + interval '20 minutes');
  if r <> 'applied' then raise exception 'FAIL applied_update (%)', r; end if;
  select * into s from public.subscriptions where original_transaction_id = 'otid-1';
  if s.status <> 'canceled' or s.auto_renew or s.user_id <> u1 or s.app_account_token <> u1 then
    raise exception 'FAIL applied_update_row';
  end if;
  select x::text into snap from public.subscriptions x where original_transaction_id = 'otid-1';
  r := public.apply_appstore_event('ev-3', 'Production', 'DID_RENEW', u1, 'otid-1',
         'pro_monthly', 'active', now() + interval '60 days', null, true, t0 + interval '5 minutes');
  if r <> 'stale' or (select x::text from public.subscriptions x
                      where original_transaction_id = 'otid-1') <> snap then
    raise exception 'FAIL stale (%)', r;
  end if;
  insert into _results values ('applied_update'), ('stale');

  -- Owner of an existing row is never changed by an event's user (E7-2 B):
  -- 'owner_mismatch', ledger row kept, subscription row (incl. token) unchanged.
  select x::text into snap from public.subscriptions x where original_transaction_id = 'otid-1';
  r := public.apply_appstore_event('ev-4', 'Production', 'DID_RENEW', u2, 'otid-1',
         'pro_monthly', 'active', now() + interval '90 days', null, true, t0 + interval '30 minutes');
  if r <> 'owner_mismatch'
     or (select x::text from public.subscriptions x where original_transaction_id = 'otid-1') <> snap
     or (select app_account_token from public.subscriptions where original_transaction_id = 'otid-1') <> u1
     or exists (select 1 from public.subscriptions where user_id = u2) then
    raise exception 'FAIL owner_kept (%)', r;
  end if;
  if not exists (select 1 from public.payment_events where event_id = 'ev-4') then
    raise exception 'FAIL owner_mismatch_ledger';
  end if;
  insert into _results values ('owner_kept'), ('owner_mismatch_ledger');

  -- p_txid: stored on insert and update; omitted (default null) keeps the last one.
  perform public.apply_appstore_event('ev-tx1', 'Production', 'SUBSCRIBED', u5, 'otid-tx',
    'pro_monthly', 'active', now() + interval '30 days', null, true, now(), 'tx-1');
  if (select last_transaction_id from public.subscriptions where original_transaction_id = 'otid-tx') <> 'tx-1' then
    raise exception 'FAIL txid_insert';
  end if;
  perform public.apply_appstore_event('ev-tx2', 'Production', 'DID_RENEW', null, 'otid-tx',
    'pro_monthly', 'active', now() + interval '60 days', null, true, now() + interval '1 minute', 'tx-2');
  if (select last_transaction_id from public.subscriptions where original_transaction_id = 'otid-tx') <> 'tx-2' then
    raise exception 'FAIL txid_update';
  end if;
  perform public.apply_appstore_event('ev-tx3', 'Production', 'DID_CHANGE_RENEWAL_STATUS', null, 'otid-tx',
    'pro_monthly', 'canceled', now() + interval '60 days', null, false, now() + interval '2 minutes');
  if (select last_transaction_id from public.subscriptions where original_transaction_id = 'otid-tx') <> 'tx-2' then
    raise exception 'FAIL txid_kept';
  end if;
  delete from public.subscriptions where original_transaction_id = 'otid-tx';
  insert into _results values ('txid_insert'), ('txid_update'), ('txid_kept');

  -- p_user null and no row (E7-2 C): 'orphan', no row, ledger row kept.
  r := public.apply_appstore_event('ev-5', 'Production', 'DID_RENEW', null, 'otid-none',
    'pro_monthly', 'active', now() + interval '30 days', null, true, now());
  if r <> 'orphan'
     or exists (select 1 from public.subscriptions where original_transaction_id = 'otid-none')
     or not exists (select 1 from public.payment_events where event_id = 'ev-5') then
    raise exception 'FAIL no_user_no_row (%)', r;
  end if;
  -- User absent from auth.users (deleted account): 'orphan', no FK error.
  r := public.apply_appstore_event('ev-5b', 'Production', 'DID_RENEW',
    '75000000-0000-0000-0000-0000000000ff', 'otid-gone',
    'pro_monthly', 'active', now() + interval '30 days', null, true, now());
  if r <> 'orphan'
     or exists (select 1 from public.subscriptions where original_transaction_id = 'otid-gone')
     or not exists (select 1 from public.payment_events where event_id = 'ev-5b') then
    raise exception 'FAIL orphan_deleted_user (%)', r;
  end if;
  -- Repeat of an orphan event: 'duplicate'.
  r := public.apply_appstore_event('ev-5b', 'Production', 'DID_RENEW', null, 'otid-gone',
    'pro_monthly', 'active', now() + interval '30 days', null, true, now());
  if r <> 'duplicate' then raise exception 'FAIL orphan_duplicate (%)', r; end if;
  insert into _results values ('no_user_no_row'), ('orphan_deleted_user'), ('orphan_duplicate');

  -- auto_renew null (verify) keeps the stored value; p_status null
  -- (DID_CHANGE_RENEWAL_PREF) keeps status/period/revoked_at, updates product;
  -- p_status null never creates a row.
  perform public.apply_appstore_event('ev-ar1', 'Production', 'SUBSCRIBED', u5, 'otid-ar',
    'pro_monthly', 'active', now() + interval '30 days', null, true, now());
  perform public.apply_appstore_event('ev-ar2', 'Production', 'VERIFY', u5, 'otid-ar',
    'pro_monthly', 'active', now() + interval '31 days', null, null, now() + interval '1 minute');
  if (select auto_renew from public.subscriptions where original_transaction_id = 'otid-ar') is not true then
    raise exception 'FAIL auto_renew_kept';
  end if;
  select * into s from public.subscriptions where original_transaction_id = 'otid-ar';
  r := public.apply_appstore_event('ev-ar3', 'Production', 'DID_CHANGE_RENEWAL_PREF', u5, 'otid-ar',
    'pro_yearly', null, null, null, false, now() + interval '2 minutes');
  if r <> 'applied' or (select status from public.subscriptions where original_transaction_id = 'otid-ar') <> 'active'
     or (select current_period_end from public.subscriptions where original_transaction_id = 'otid-ar') <> s.current_period_end
     or (select product from public.subscriptions where original_transaction_id = 'otid-ar') <> 'pro_yearly' then
    raise exception 'FAIL pref_keeps_status (%)', r;
  end if;
  r := public.apply_appstore_event('ev-ar4', 'Production', 'DID_CHANGE_RENEWAL_PREF', u5, 'otid-ar-new',
    'pro_yearly', null, null, null, true, now());
  if r <> 'orphan' or exists (select 1 from public.subscriptions where original_transaction_id = 'otid-ar-new') then
    raise exception 'FAIL pref_no_insert (%)', r;
  end if;
  delete from public.subscriptions where original_transaction_id = 'otid-ar';
  insert into _results values ('auto_renew_kept'), ('pref_keeps_status'), ('pref_no_insert');

  -- period_end beyond now() + 400 days (E7-2 D): 'rejected', nothing written,
  -- for a new and for an existing subscription; 399 days is accepted.
  select x::text into snap from public.subscriptions x where original_transaction_id = 'otid-1';
  r := public.apply_appstore_event('ev-far1', 'Production', 'DID_RENEW', u1, 'otid-1',
    'pro_yearly', 'active', now() + interval '401 days', null, true, now() + interval '1 day');
  if r <> 'rejected'
     or (select x::text from public.subscriptions x where original_transaction_id = 'otid-1') <> snap
     or exists (select 1 from public.payment_events where event_id = 'ev-far1') then
    raise exception 'FAIL period_limit_existing (%)', r;
  end if;
  r := public.apply_appstore_event('ev-far2', 'Production', 'SUBSCRIBED', u5, 'otid-far',
    'pro_yearly', 'active', now() + interval '401 days', null, true, now());
  if r <> 'rejected'
     or exists (select 1 from public.subscriptions where original_transaction_id = 'otid-far')
     or exists (select 1 from public.payment_events where event_id = 'ev-far2') then
    raise exception 'FAIL period_limit_new (%)', r;
  end if;
  r := public.apply_appstore_event('ev-far3', 'Production', 'SUBSCRIBED', u5, 'otid-far',
    'pro_yearly', 'active', now() + interval '399 days', null, true, now());
  if r <> 'applied' then raise exception 'FAIL period_limit_399 (%)', r; end if;
  delete from public.subscriptions where original_transaction_id = 'otid-far';
  insert into _results values ('period_limit_existing'), ('period_limit_new'), ('period_limit_399');

  -- TEST notification without transaction: ledger only.
  select count(*) into n from public.subscriptions;
  r := public.apply_appstore_event('ev-test', 'Sandbox', 'TEST', null, null,
         null, null, null, null, null, now());
  if r <> 'applied' or (select count(*) from public.subscriptions) <> n
     or not exists (select 1 from public.payment_events where event_id = 'ev-test'
                    and environment = 'Sandbox') then
    raise exception 'FAIL test_ledger_only';
  end if;
  insert into _results values ('test_ledger_only');

  -- Invalid environment is rejected by the check (whole call rolled back).
  begin
    perform public.apply_appstore_event('ev-env', 'Xcode', 'SUBSCRIBED', u5, 'otid-env',
      'pro_monthly', 'active', now() + interval '1 day', null, true, now());
    raise exception 'FAIL env_check (no error)';
  exception when check_violation then null;
  end;
  if exists (select 1 from public.payment_events where event_id = 'ev-env') then
    raise exception 'FAIL env_check';
  end if;
  insert into _results values ('env_check');

  -- Unique (source, original_transaction_id).
  begin
    insert into public.subscriptions (user_id, source, status, product, original_transaction_id)
      values (u5, 'appstore', 'expired', 'pro_monthly', 'otid-1');
    raise exception 'FAIL otid_unique (no error)';
  exception when unique_violation then null;
  end;
  insert into _results values ('otid_unique');

  -- Entitlement: grace with future end -> pro; billing_retry -> free.
  perform public.apply_appstore_event('ev-g', 'Sandbox', 'DID_FAIL_TO_RENEW', u2, 'otid-g',
    'pro_yearly', 'grace', now() + interval '6 days', null, true, now());
  select * into e from public.entitlement_for_user(u2);
  if e.state <> 'active' or e.plan <> 'pro' then raise exception 'FAIL grace_pro (%)', e; end if;
  perform public.apply_appstore_event('ev-b', 'Production', 'DID_FAIL_TO_RENEW', u3, 'otid-b',
    'pro_monthly', 'billing_retry', now() + interval '6 days', null, true, now());
  select * into e from public.entitlement_for_user(u3);
  if e.state <> 'active' or e.plan <> 'free' then raise exception 'FAIL billing_retry_free (%)', e; end if;
  -- grace whose end has passed -> free.
  perform public.apply_appstore_event('ev-g2', 'Production', 'DID_FAIL_TO_RENEW', u5, 'otid-g2',
    'pro_monthly', 'grace', now() - interval '1 second', null, true, now());
  select * into e from public.entitlement_for_user(u5);
  if e.plan <> 'free' then raise exception 'FAIL grace_ended_free (%)', e; end if;
  insert into _results values ('grace_pro'), ('billing_retry_free'), ('grace_ended_free');

  -- refunded / revoked with no active subscription -> state revoked.
  perform public.apply_appstore_event('ev-r', 'Production', 'REFUND', u4, 'otid-r',
    'pro_monthly', 'refunded', now() + interval '20 days', now(), false, now());
  select * into e from public.entitlement_for_user(u4);
  if e.state <> 'revoked' or e.plan <> 'free' then raise exception 'FAIL refunded_revoked (%)', e; end if;
  perform public.apply_appstore_event('ev-r2', 'Production', 'SUBSCRIBED', u3, 'otid-b',
    'pro_monthly', 'active', now() + interval '20 days', null, true, now() + interval '1 minute');
  perform public.apply_appstore_event('ev-r3', 'Production', 'REVOKE', u3, 'otid-b',
    'pro_monthly', 'revoked', now() + interval '20 days', now(), false, now() + interval '2 minutes');
  select * into e from public.entitlement_for_user(u3);
  if e.state <> 'revoked' or e.plan <> 'free' then raise exception 'FAIL revoke_revoked (%)', e; end if;
  insert into _results values ('refunded_revoked'), ('revoke_revoked');

  -- canceled with running period still pro (unchanged behaviour).
  select * into e from public.entitlement_for_user(u1);
  if e.plan <> 'pro' then raise exception 'FAIL active_pro (%)', e; end if;
  insert into _results values ('active_pro');
end $$;
reset role;

-- RLS: a user sees only own App Store rows, foreign user_id -> empty.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"75000000-0000-0000-0000-000000000002"}', false);
do $$
begin
  if exists (select 1 from public.subscriptions where user_id <> '75000000-0000-0000-0000-000000000002')
     or not exists (select 1 from public.subscriptions where original_transaction_id = 'otid-g')
     or exists (select 1 from public.subscriptions where original_transaction_id = 'otid-1') then
    raise exception 'FAIL rls_own_only';
  end if;
  insert into _results values ('rls_own_only');
end $$;
select set_config('request.jwt.claims', '', false);
reset role;

select 'PASSED ' || count(*) from _results;
