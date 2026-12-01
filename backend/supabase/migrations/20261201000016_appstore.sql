-- E7-1: App Store subscriptions. Adds App Store columns to subscriptions and
-- payment_events, statuses 'grace' / 'billing_retry', Pro for 'grace' in
-- entitlement_for_user, and apply_appstore_event for the Edge Functions.
-- Owner decisions: no Family Sharing, no trial, sandbox allowed (environment
-- column), Apple refresh token is not stored. No card data, no user_id or
-- email in payment_events (E3-8).

alter table public.subscriptions
  add column original_transaction_id text,
  add column environment text check (environment in ('Sandbox', 'Production')),
  add column app_account_token uuid,
  add column auto_renew boolean,
  add column last_transaction_id text,
  -- signedDate of the last applied event (out-of-order protection).
  add column last_event_at timestamptz;

create unique index subscriptions_source_otid_key
  on public.subscriptions (source, original_transaction_id)
  where original_transaction_id is not null;

-- active = paid; canceled = auto-renew off, period still running;
-- grace = billing grace period, current_period_end = gracePeriodExpiresDate;
-- billing_retry = payment failed, no Pro; expired/refunded/revoked unchanged.
alter table public.subscriptions drop constraint subscriptions_status_check;
alter table public.subscriptions add constraint subscriptions_status_check
  check (status in ('active', 'canceled', 'grace', 'billing_retry',
                    'refunded', 'revoked', 'expired'));

alter table public.payment_events
  add column notification_type text,
  add column environment text check (environment in ('Sandbox', 'Production'));

-- Same as 000011, Pro also for 'grace'. Signature and features unchanged;
-- entitlement_for_pc delegates here (000007). create or replace keeps grants.
create or replace function public.entitlement_for_user(p_user_id uuid)
returns table (state text, plan text, features text[])
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_last text;
begin
  if p_user_id is null then
    return query select 'unlinked'::text, 'free'::text, '{}'::text[];
    return;
  end if;

  if exists (select 1 from public.subscriptions s
             where s.user_id = p_user_id
               and s.status in ('active', 'canceled', 'grace')
               and s.current_period_end > pg_catalog.now()) then
    return query select 'active'::text, 'pro'::text,
      array['profiles', 'rgb.sync', 'automations', 'monitoring.extended', 'files.unlimited',
            'screen.video']::text[];
    return;
  end if;

  select s.status into v_last from public.subscriptions s
   where s.user_id = p_user_id
   order by s.updated_at desc, s.created_at desc, s.id desc
   limit 1;

  if v_last in ('refunded', 'revoked') then
    return query select 'revoked'::text, 'free'::text, '{}'::text[];
  else
    return query select 'active'::text, 'free'::text, '{}'::text[];
  end if;
end;
$$;

-- Applies one verified App Store event. Returns 'applied' | 'duplicate' | 'stale'.
-- Ledger insert and subscription upsert are one transaction (one call).
-- p_otid null (e.g. TEST notification): ledger only, 'applied'.
-- p_user null: only an existing row is updated; with no row an exception is
-- raised (whole call rolled back, ledger included, so Apple may retry).
-- The owner (user_id) of an existing row is never changed by an event.
create function public.apply_appstore_event(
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
  v_last timestamptz;
begin
  if p_event_id is null or p_signed_at is null then
    raise exception 'event_id and signed_at required' using errcode = 'invalid_parameter_value';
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

  select s.id, s.last_event_at into v_id, v_last from public.subscriptions s
   where s.source = 'appstore' and s.original_transaction_id = p_otid
   for update;

  if v_id is not null then
    if v_last is not null and p_signed_at < v_last then
      return 'stale';
    end if;
    update public.subscriptions
       set status = p_status,
           product = p_product,
           environment = p_env,
           current_period_end = p_period_end,
           revoked_at = p_revoked_at,
           auto_renew = p_auto_renew,
           app_account_token = coalesce(p_user, app_account_token),
           last_event_at = p_signed_at,
           last_transaction_id = coalesce(p_txid, last_transaction_id),
           updated_at = pg_catalog.now()
     where id = v_id;
    return 'applied';
  end if;

  if p_user is null then
    raise exception 'appstore subscription not found and no user'
      using errcode = 'no_data_found';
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
