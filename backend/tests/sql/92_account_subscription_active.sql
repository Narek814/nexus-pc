-- Tests for account_subscription_active (E7-3): statuses, period end, source,
-- other user's rows, grants (service_role only). Each check raises with its name.
\set ON_ERROR_STOP on

create temp table _results (name text);
grant insert on _results to authenticated, anon, service_role;

insert into auth.users (id) select ('92000000-0000-0000-0000-00000000000' || i)::uuid
  from generate_series(1, 9) i;

-- user i -> (source, status, period end offset)
insert into public.subscriptions (user_id, source, status, product, current_period_end) values
  ('92000000-0000-0000-0000-000000000001', 'appstore', 'active',        'pro_monthly', now() + interval '10 days'),
  ('92000000-0000-0000-0000-000000000002', 'appstore', 'canceled',      'pro_monthly', now() + interval '10 days'),
  ('92000000-0000-0000-0000-000000000003', 'appstore', 'grace',         'pro_yearly',  now() + interval '1 day'),
  ('92000000-0000-0000-0000-000000000004', 'appstore', 'active',        'pro_monthly', now() - interval '1 second'),
  ('92000000-0000-0000-0000-000000000005', 'appstore', 'billing_retry', 'pro_monthly', now() + interval '10 days'),
  ('92000000-0000-0000-0000-000000000006', 'appstore', 'refunded',      'pro_monthly', now() + interval '10 days'),
  ('92000000-0000-0000-0000-000000000007', 'web',      'active',        'pro_monthly', now() + interval '10 days'),
  ('92000000-0000-0000-0000-000000000008', 'appstore', 'active',        'pro_monthly', null);

do $$
declare
  want boolean[] := array[true, true, true, false, false, false, false, false, false];
  got boolean;
begin
  for i in 1..9 loop
    set local role service_role;
    got := public.account_subscription_active(('92000000-0000-0000-0000-00000000000' || i)::uuid);
    reset role;
    if got is distinct from want[i] then raise exception 'FAIL sub_active_% got %', i, got; end if;
  end loop;
  set local role service_role;
  got := public.account_subscription_active(null);
  reset role;
  if got is distinct from false then raise exception 'FAIL sub_active_null'; end if;
  insert into _results values ('sub_active_cases'), ('sub_active_null');
end $$;

do $$
declare f text := 'public.account_subscription_active(uuid)';
begin
  if has_function_privilege('authenticated', f, 'execute')
     or has_function_privilege('anon', f, 'execute')
     or not has_function_privilege('service_role', f, 'execute') then
    raise exception 'FAIL sub_active_grants';
  end if;
  if (select prosecdef from pg_proc where oid = f::regprocedure) is not true
     or not exists (select 1 from pg_proc where oid = f::regprocedure
                    and proconfig @> array['search_path=""']) then
    raise exception 'FAIL sub_active_definer_search_path';
  end if;
  insert into _results values ('sub_active_grants'), ('sub_active_definer_search_path');
end $$;

-- authenticated (user 1 itself, or probing another user): execute denied.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"92000000-0000-0000-0000-000000000009"}', false);
do $$
begin
  begin
    perform public.account_subscription_active('92000000-0000-0000-0000-000000000001');
    raise exception 'FAIL sub_active_auth_denied (executed)';
  exception when insufficient_privilege then null;
  end;
  insert into _results values ('sub_active_auth_denied');
end $$;
reset role;
select set_config('request.jwt.claims', '', false);

select 'PASSED ' || count(*) from _results;
