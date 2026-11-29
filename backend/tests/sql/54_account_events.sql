-- BE-4: rebind flag returned by pc_login_start, account_events journal
-- written by pc_login_consume on rebind to another account, RLS, cleanup
-- (90 days), cascade on user delete, grants.
\set ON_ERROR_STOP on

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000054a1', 'ea@example.test'),
  ('00000000-0000-0000-0000-0000000054b1', 'eb@example.test'),
  ('00000000-0000-0000-0000-0000000054c1', 'ec@example.test');

create temp table _results (name text);
grant insert on _results to authenticated, anon, service_role;

create function pg_temp.h(t text) returns bytea language sql immutable
  as $$ select sha256(convert_to(t, 'UTF8')) $$;
-- Fake SPKI n -> prefix + 0x04 + 64 bytes of 0xe8+n (0xe8..0xf7 are not used
-- by other test files or race_tests.sh).
create function pg_temp.k(n int) returns bytea language sql immutable
  as $$ select decode('3059301306072a8648ce3d020106082a8648ce3d03010703420004'
          || repeat(to_hex(232 + n), 64), 'hex') $$;
create function pg_temp.pc(n int) returns uuid language sql immutable security definer
  as $$ select public.pc_id_from_spki(pg_temp.k(n)) $$;
create function pg_temp.nn() returns bytea language sql volatile
  as $$ select uuid_send(gen_random_uuid()) $$;
create function pg_temp.as_user(u text) returns void language sql
  as $$ select set_config('request.jwt.claims',
          json_build_object('sub', u, 'role', 'authenticated')::text, false) $$;
-- Start of PC n (signed by its own key); full row as jsonb.
create function pg_temp.st(n int, dev text, name text) returns jsonb language sql volatile
  as $$ select to_jsonb(t) from public.pc_login_start(pg_temp.pc(n), pg_temp.k(n), name, pg_temp.h(dev),
          pg_temp.h(upper(dev)), pg_temp.k(n), pg_temp.nn(), now()) t $$;
create function pg_temp.approve(dev text, u uuid) returns void language sql volatile
  as $$ update public.pc_login_codes set approved_by = u, approved_at = now()
         where device_code_hash = pg_temp.h(dev) $$;
create function pg_temp.co(dev text, n int) returns text language plpgsql volatile as $$
declare s text;
begin
  update public.pc_login_codes set last_poll_at = last_poll_at - interval '10 seconds'
   where device_code_hash = pg_temp.h(dev);
  select c.status into s from public.pc_login_consume(pg_temp.h(dev),
    sha256(uuid_send(gen_random_uuid())), pg_temp.k(n), pg_temp.nn(), now()) c;
  return s;
end $$;
create function pg_temp.ev(u uuid) returns int language sql stable security definer
  as $$ select count(*)::int from public.account_events where user_id = u $$;
-- Events of this file's users only (other files rebind too). Under RLS the
-- caller sees only own rows, so it is not security definer.
create function pg_temp.ev54() returns int language sql stable
  as $$ select count(*)::int from public.account_events where user_id::text like '%-0000000054%' $$;
grant execute on all functions in schema pg_temp to authenticated, anon, service_role;

set role service_role;
-- 1. start: first binding ok/false; row has exactly status and rebind.
do $$ declare r jsonb; begin
  r := pg_temp.st(1, 'ev1-a', 'Old Desk');
  if r <> '{"status":"ok","rebind":false}'::jsonb then
    raise exception 'FAIL start_first_binding_rebind_false (%)', r;
  end if;
  insert into _results values ('start_first_binding_rebind_false');
end $$;
-- 2. First consume by A: no event.
reset role;
select pg_temp.approve('ev1-a', '00000000-0000-0000-0000-0000000054a1') \g /dev/null
set role service_role;
do $$ begin
  if pg_temp.co('ev1-a', 1) <> 'ok' or pg_temp.ev54() <> 0 then
    raise exception 'FAIL first_binding_no_event';
  end if;
  insert into _results values ('first_binding_no_event');
end $$;
-- 3. start of a bound PC: ok/true (rebind, same account later).
do $$ declare r jsonb; begin
  r := pg_temp.st(1, 'ev1-b', 'Old Desk');
  if r <> '{"status":"ok","rebind":true}'::jsonb then
    raise exception 'FAIL start_rebind_true (%)', r;
  end if;
  insert into _results values ('start_rebind_true');
end $$;
-- 4. Rebind to the same account A: no event.
reset role;
select pg_temp.approve('ev1-b', '00000000-0000-0000-0000-0000000054a1') \g /dev/null
set role service_role;
do $$ begin
  if pg_temp.co('ev1-b', 1) <> 'ok' or pg_temp.ev54() <> 0 then
    raise exception 'FAIL same_account_rebind_no_event';
  end if;
  insert into _results values ('same_account_rebind_no_event');
end $$;
-- 5. Rebind to B with a new name: pending and code.invalid write nothing,
--    ok writes exactly one event for A with the previous name.
do $$ declare r jsonb; begin
  r := pg_temp.st(1, 'ev1-c', 'New Name Of B');
  if r <> '{"status":"ok","rebind":true}'::jsonb then
    raise exception 'FAIL start_rebind_other_true (%)', r;
  end if;
  if pg_temp.co('ev1-c', 1) <> 'pending' or pg_temp.co('ev1-nope', 1) <> 'code.invalid'
     or pg_temp.ev54() <> 0 then
    raise exception 'FAIL pending_invalid_no_event';
  end if;
  insert into _results values ('pending_invalid_no_event');
end $$;
reset role;
select pg_temp.approve('ev1-c', '00000000-0000-0000-0000-0000000054b1') \g /dev/null
set role service_role;
do $$ declare e record; begin
  if pg_temp.co('ev1-c', 1) <> 'ok' then raise exception 'FAIL rebind_other_ok'; end if;
  if pg_temp.ev54() <> 1 then
    raise exception 'FAIL rebind_other_one_event';
  end if;
  select * into e from public.account_events where user_id::text like '%-0000000054%';
  if e.user_id <> '00000000-0000-0000-0000-0000000054a1' or e.kind <> 'pc.rebound'
     or e.pc_display_name <> 'Old Desk' or e.created_at is null then
    raise exception 'FAIL rebind_event_fields (%)', row_to_json(e);
  end if;
  insert into _results values ('rebind_other_one_event'), ('rebind_event_fields');
  -- No data of the new owner and no pc_id: the table has only these columns.
  if (select array_agg(column_name::text order by column_name) from information_schema.columns
       where table_schema = 'public' and table_name = 'account_events')
     <> array['created_at', 'id', 'kind', 'pc_display_name', 'user_id'] then
    raise exception 'FAIL event_columns';
  end if;
  if position('New Name Of B' in row_to_json(e)::text) > 0
     or position('54b1' in row_to_json(e)::text) > 0 then
    raise exception 'FAIL event_no_new_owner_data';
  end if;
  insert into _results values ('event_columns'), ('event_no_new_owner_data');
end $$;
-- 6. Error statuses of start: rebind false (nonce replay, foreign pcId, rate limit).
do $$ declare r jsonb; n bytea := pg_temp.nn(); begin
  perform 1 from public.pc_login_start(pg_temp.pc(2), pg_temp.k(2), 'E54', pg_temp.h('ev2-a'),
    pg_temp.h('EV2-A'), pg_temp.k(2), n, now());
  select to_jsonb(t) into r from public.pc_login_start(pg_temp.pc(2), pg_temp.k(2), 'E54', pg_temp.h('ev2-b'),
    pg_temp.h('EV2-B'), pg_temp.k(2), n, now()) t;
  if r <> '{"status":"nonce.replay","rebind":false}'::jsonb then raise exception 'FAIL start_replay_false (%)', r; end if;
  select to_jsonb(t) into r from public.pc_login_start(pg_temp.pc(1), pg_temp.k(2), 'E54', pg_temp.h('ev2-c'),
    pg_temp.h('EV2-C'), pg_temp.k(2), pg_temp.nn(), now()) t;
  if r <> '{"status":"pc.key_required","rebind":false}'::jsonb then raise exception 'FAIL start_key_false (%)', r; end if;
  -- Bound PC 1 signed by a wrong key.
  select to_jsonb(t) into r from public.pc_login_start(pg_temp.pc(1), pg_temp.k(1), 'E54', pg_temp.h('ev2-d'),
    pg_temp.h('EV2-D'), pg_temp.k(3), pg_temp.nn(), now()) t;
  if r <> '{"status":"pc.key_required","rebind":false}'::jsonb then raise exception 'FAIL start_bound_key_false (%)', r; end if;
  select to_jsonb(t) into r from public.pc_login_start(pg_temp.pc(2), pg_temp.k(2), 'E54', pg_temp.h('ev2-e'),
    pg_temp.h('EV2-E'), pg_temp.k(2), pg_temp.nn(), now() - interval '1 hour') t;
  if r <> '{"status":"request.stale","rebind":false}'::jsonb then raise exception 'FAIL start_stale_false (%)', r; end if;
  -- Live code limit (3): codes 2..3, then rate.limited.
  perform 1 from public.pc_login_start(pg_temp.pc(2), pg_temp.k(2), 'E54', pg_temp.h('ev2-f'), pg_temp.h('EV2-F'), pg_temp.k(2), pg_temp.nn(), now());
  perform 1 from public.pc_login_start(pg_temp.pc(2), pg_temp.k(2), 'E54', pg_temp.h('ev2-g'), pg_temp.h('EV2-G'), pg_temp.k(2), pg_temp.nn(), now());
  select to_jsonb(t) into r from public.pc_login_start(pg_temp.pc(2), pg_temp.k(2), 'E54', pg_temp.h('ev2-h'),
    pg_temp.h('EV2-H'), pg_temp.k(2), pg_temp.nn(), now()) t;
  if r <> '{"status":"rate.limited","rebind":false}'::jsonb then raise exception 'FAIL start_limited_false (%)', r; end if;
  insert into _results values ('start_errors_rebind_false');
end $$;
reset role;

-- 7. pcs.limit on rebind to another account: no event. C has 20 PCs.
insert into public.my_pcs (pc_id, user_id, display_name, platform)
  select gen_random_uuid(), '00000000-0000-0000-0000-0000000054c1', 'F' || g, 'windows'
    from generate_series(1, 20) g;
set role service_role;
select pg_temp.st(1, 'ev1-d', 'Lim') \g /dev/null
reset role;
select pg_temp.approve('ev1-d', '00000000-0000-0000-0000-0000000054c1') \g /dev/null
set role service_role;
do $$ begin
  if pg_temp.co('ev1-d', 1) <> 'pcs.limit' or pg_temp.ev54() <> 1 then
    raise exception 'FAIL pcs_limit_no_event';
  end if;
  insert into _results values ('pcs_limit_no_event');
end $$;
reset role;

-- 8. RLS: A sees its event, B and C see nothing; anon cannot read; nobody writes.
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000054a1') \g /dev/null
do $$ begin
  if pg_temp.ev54() <> 1 then raise exception 'FAIL rls_own_visible'; end if;
  insert into _results values ('rls_own_visible');
end $$;
select pg_temp.as_user('00000000-0000-0000-0000-0000000054b1') \g /dev/null
do $$ begin
  if pg_temp.ev54() <> 0 then raise exception 'FAIL rls_foreign_hidden'; end if;
  insert into _results values ('rls_foreign_hidden');
end $$;
do $$ begin
  begin
    insert into public.account_events (user_id, kind, pc_display_name)
      values ('00000000-0000-0000-0000-0000000054b1', 'pc.rebound', 'x');
    raise exception 'FAIL auth_insert_denied';
  exception when insufficient_privilege then null; end;
  begin
    update public.account_events set pc_display_name = 'y';
    raise exception 'FAIL auth_update_denied';
  exception when insufficient_privilege then null; end;
  begin
    delete from public.account_events;
    raise exception 'FAIL auth_delete_denied';
  exception when insufficient_privilege then null; end;
  insert into _results values ('auth_write_denied');
end $$;
select pg_temp.as_user('00000000-0000-0000-0000-0000000054a1') \g /dev/null
do $$ begin
  begin
    delete from public.account_events;
    raise exception 'FAIL owner_delete_denied';
  exception when insufficient_privilege then null; end;
  insert into _results values ('owner_delete_denied');
end $$;
reset role;
select set_config('request.jwt.claims', '', false) \g /dev/null
set role anon;
do $$ begin
  begin
    perform 1 from public.account_events;
    raise exception 'FAIL anon_read_denied';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.account_events (user_id, kind, pc_display_name)
      values ('00000000-0000-0000-0000-0000000054a1', 'pc.rebound', 'x');
    raise exception 'FAIL anon_insert_denied';
  exception when insufficient_privilege then null; end;
  insert into _results values ('anon_denied');
end $$;
reset role;

-- 9. kind check.
do $$ begin
  begin
    insert into public.account_events (user_id, kind, pc_display_name)
      values ('00000000-0000-0000-0000-0000000054a1', 'other', 'x');
    raise exception 'FAIL kind_check';
  exception when check_violation then null; end;
  insert into _results values ('kind_check');
end $$;

-- 10. cleanup: 91 days deleted, 89 days kept.
insert into public.account_events (user_id, kind, pc_display_name, created_at) values
  ('00000000-0000-0000-0000-0000000054b1', 'pc.rebound', 'd91', now() - interval '91 days'),
  ('00000000-0000-0000-0000-0000000054b1', 'pc.rebound', 'd89', now() - interval '89 days');
set role service_role;
select public.cleanup() \g /dev/null
reset role;
do $$ begin
  if exists (select 1 from public.account_events where pc_display_name = 'd91')
     or not exists (select 1 from public.account_events where pc_display_name = 'd89')
     or pg_temp.ev('00000000-0000-0000-0000-0000000054a1') <> 1 then
    raise exception 'FAIL cleanup_90_days';
  end if;
  insert into _results values ('cleanup_90_days');
end $$;

-- 11. Deleting the user in auth.users removes its events (cascade) and is not blocked.
do $$ begin
  delete from auth.users where id = '00000000-0000-0000-0000-0000000054b1';
  if pg_temp.ev('00000000-0000-0000-0000-0000000054b1') <> 0
     or pg_temp.ev('00000000-0000-0000-0000-0000000054a1') <> 1 then
    raise exception 'FAIL cascade_user_delete';
  end if;
  insert into _results values ('cascade_user_delete');
end $$;

-- 12. Catalog: RLS on, only the select policy, table and function grants.
do $$ begin
  if not (select relrowsecurity from pg_class where oid = 'public.account_events'::regclass)
     or (select count(*) from pg_policies where schemaname = 'public' and tablename = 'account_events') <> 1
     or not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'account_events'
         and cmd = 'SELECT' and qual = '(user_id = auth.uid())' and roles = '{authenticated}') then
    raise exception 'FAIL catalog_rls_policy';
  end if;
  insert into _results values ('catalog_rls_policy');
  if has_table_privilege('anon', 'public.account_events', 'select,insert,update,delete,truncate,references,trigger')
     or has_table_privilege('authenticated', 'public.account_events', 'insert,update,delete,truncate,references,trigger')
     or not has_table_privilege('authenticated', 'public.account_events', 'select') then
    raise exception 'FAIL catalog_table_grants';
  end if;
  insert into _results values ('catalog_table_grants');
  if (select confdeltype from pg_constraint where conrelid = 'public.account_events'::regclass
        and contype = 'f') <> 'c' then
    raise exception 'FAIL catalog_fk_cascade';
  end if;
  insert into _results values ('catalog_fk_cascade');
  if has_function_privilege('anon', 'public.pc_login_start(uuid,bytea,text,bytea,bytea,bytea,bytea,timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'public.pc_login_start(uuid,bytea,text,bytea,bytea,bytea,bytea,timestamptz)', 'execute')
     or not has_function_privilege('service_role', 'public.pc_login_start(uuid,bytea,text,bytea,bytea,bytea,bytea,timestamptz)', 'execute')
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                 where p.oid = 'public.pc_login_start(uuid,bytea,text,bytea,bytea,bytea,bytea,timestamptz)'::regprocedure
                   and a.grantee = 0) then
    raise exception 'FAIL catalog_start_grants';
  end if;
  if pg_get_function_result('public.pc_login_start(uuid,bytea,text,bytea,bytea,bytea,bytea,timestamptz)'::regprocedure)
     <> 'TABLE(status text, rebind boolean)' then
    raise exception 'FAIL catalog_start_result';
  end if;
  insert into _results values ('catalog_start_grants');
  if has_function_privilege('anon', 'public.cleanup()', 'execute')
     or has_function_privilege('authenticated', 'public.cleanup()', 'execute')
     or not has_function_privilege('service_role', 'public.cleanup()', 'execute')
     or exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                 where p.oid = 'public.cleanup()'::regprocedure and a.grantee = 0) then
    raise exception 'FAIL catalog_cleanup_grants';
  end if;
  insert into _results values ('catalog_cleanup_grants');
end $$;

select 'PASSED ' || count(*) from _results;
