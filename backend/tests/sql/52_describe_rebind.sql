-- BE-2: 'rebind' in pc_login_describe (snapshot of prev_key_spki at start),
-- uniform code.invalid without the flag, re-check at consume, 20-PC limit at approve.
\set ON_ERROR_STOP on

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000052a1', 'ra@example.test'),
  ('00000000-0000-0000-0000-0000000052b1', 'rb@example.test'),
  ('00000000-0000-0000-0000-0000000052c1', 'rc@example.test'),
  ('00000000-0000-0000-0000-0000000052d1', 'rd@example.test');

create temp table _results (name text);
grant insert on _results to authenticated, anon, service_role;

create function pg_temp.h(t text) returns bytea language sql immutable
  as $$ select sha256(convert_to(t, 'UTF8')) $$;
-- Fake SPKI n -> P-256 SPKI prefix + 0x04 + 64 bytes of 0x80+n (0x80..0x8f are
-- not used by other test files, so pcIds do not collide in the shared cluster).
create function pg_temp.k(n int) returns bytea language sql immutable
  as $$ select decode('3059301306072a8648ce3d020106082a8648ce3d03010703420004'
          || repeat(to_hex(128 + n), 64), 'hex') $$;
create function pg_temp.pc(n int) returns uuid language sql immutable security definer
  as $$ select public.pc_id_from_spki(pg_temp.k(n)) $$;
create function pg_temp.nn() returns bytea language sql volatile
  as $$ select uuid_send(gen_random_uuid()) $$;
create function pg_temp.as_user(u text) returns void language sql
  as $$ select set_config('request.jwt.claims',
          json_build_object('sub', u, 'role', 'authenticated')::text, false) $$;
-- Start of PC n signed by key `signer` (the PC key itself).
create function pg_temp.st(n int, dev text, usr text) returns text language sql volatile
  as $$ select (select t.status from public.pc_login_start(pg_temp.pc(n), pg_temp.k(n), 'Desk ' || n, pg_temp.h(dev),
          pg_temp.h(usr), pg_temp.k(n), pg_temp.nn(), now()) t) $$;
-- Signed poll of PC n; moves last_poll_at back to skip slow_down.
create function pg_temp.co(dev text, n int) returns text language plpgsql volatile as $$
declare s text;
begin
  update public.pc_login_codes set last_poll_at = last_poll_at - interval '10 seconds'
   where device_code_hash = pg_temp.h(dev);
  select c.status into s from public.pc_login_consume(pg_temp.h(dev),
    sha256(uuid_send(gen_random_uuid())), pg_temp.k(n), pg_temp.nn(), now()) c;
  return s;
end $$;
-- Full describe row as jsonb (keys and values).
create function pg_temp.d(usr text) returns jsonb language sql volatile
  as $$ select to_jsonb(x) from public.pc_login_describe(pg_temp.h(usr)) x $$;
grant execute on all functions in schema pg_temp to authenticated, anon, service_role;

-- 1. First binding: rebind false. Row has exactly the four columns, no ids.
set role service_role;
select pg_temp.st(1, 'rb1-d', 'RB1-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052a1') \g /dev/null
do $$ declare r jsonb; begin
  r := pg_temp.d('RB1-U');
  if r->>'status' <> 'ok' or r->'rebind' <> 'false'::jsonb or r->>'display_name' <> 'Desk 1' then
    raise exception 'FAIL rebind_first_binding_false (%)', r;
  end if;
  if (select array_agg(k order by k) from jsonb_object_keys(r) k)
     <> array['display_name', 'rebind', 'requested_at', 'status'] then
    raise exception 'FAIL describe_no_pc_id_user_id (%)', r;
  end if;
  if public.pc_login_approve(pg_temp.h('RB1-U')) <> 'ok' then raise exception 'FAIL rb1_approve'; end if;
  insert into _results values ('rebind_first_binding_false'), ('describe_no_pc_id_user_id');
end $$;
reset role;
set role service_role;
do $$ begin
  if pg_temp.co('rb1-d', 1) <> 'ok' then raise exception 'FAIL rb1_consume'; end if;
end $$;
-- 2. PC 1 is bound to A: starts with the old (current) key are rebinds.
select pg_temp.st(1, 'rb2-d', 'RB2-U') \g /dev/null
select pg_temp.st(1, 'rb3-d', 'RB3-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052b1') \g /dev/null
do $$ declare r jsonb; begin
  r := pg_temp.d('RB2-U');
  if r->>'status' <> 'ok' or r->'rebind' <> 'true'::jsonb then
    raise exception 'FAIL rebind_true_after_binding (%)', r;
  end if;
  -- Re-describe by the same user gives the same snapshot.
  if pg_temp.d('RB2-U')->'rebind' <> 'true'::jsonb then raise exception 'FAIL rebind_redescribe'; end if;
  if public.pc_login_approve(pg_temp.h('RB2-U')) <> 'ok' then raise exception 'FAIL rb2_approve'; end if;
  insert into _results values ('rebind_true_after_binding'), ('rebind_redescribe');
end $$;
-- Invalid codes: identical rows without a rebind value, whatever the code was:
-- never issued, approved (RB2, true), expired (RB3, true), consumed (RB1, false).
-- Foreign-described codes: section 3.
reset role;
update public.pc_login_codes set expires_at = now() - interval '1 second'
 where device_code_hash = pg_temp.h('rb3-d');
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052a1') \g /dev/null
do $$ declare r text[]; begin
  select array_agg(x::text) into r from (
    select public.pc_login_describe(pg_temp.h(c)) x
      from unnest(array['RB-NEVER', 'RB2-U', 'RB3-U', 'RB1-U']) c) s;
  if r <> array_fill('(code.invalid,,,)'::text, array[4]) then
    raise exception 'FAIL invalid_no_rebind_identical (%)', r;
  end if;
  insert into _results values ('invalid_no_rebind_identical');
end $$;
reset role;

-- 3. A true code that was only described by B is foreign for C.
set role service_role;
select pg_temp.st(1, 'rb4-d', 'RB4-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052b1') \g /dev/null
do $$ begin
  if pg_temp.d('RB4-U')->'rebind' <> 'true'::jsonb then raise exception 'FAIL rb4_true'; end if;
end $$;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052c1') \g /dev/null
do $$ begin
  if pg_temp.d('RB4-U')::text <> pg_temp.d('RB-NEVER')::text
     or pg_temp.d('RB4-U') <> '{"status":"code.invalid","rebind":null,"display_name":null,"requested_at":null}'::jsonb then
    raise exception 'FAIL foreign_true_code_invalid_same';
  end if;
  insert into _results values ('foreign_true_code_invalid_same');
end $$;
reset role;

-- 4. Snapshot true, then the owner releases the PC: the old codes are void
-- (describe and consume give code.invalid) even though RB2 was approved.
truncate public.rate_limits;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052a1') \g /dev/null
do $$ begin
  if public.pc_release(pg_temp.pc(1)) <> 'ok' then raise exception 'FAIL rb_release'; end if;
end $$;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052b1') \g /dev/null
do $$ begin
  if pg_temp.d('RB4-U')->>'status' <> 'code.invalid' then raise exception 'FAIL release_voids_true_codes'; end if;
  insert into _results values ('release_voids_true_codes');
end $$;
reset role;
set role service_role;
do $$ begin
  if pg_temp.co('rb2-d', 1) <> 'code.invalid' then raise exception 'FAIL consume_true_after_release_invalid'; end if;
  if exists (select 1 from public.my_pcs where pc_id = pg_temp.pc(1)) then
    raise exception 'FAIL consume_true_after_release_unbound';
  end if;
  insert into _results values ('consume_true_after_release_invalid'), ('consume_true_after_release_unbound');
end $$;
reset role;
-- Also when the key row is gone without the voiding (binding changed by other
-- means, e.g. account deletion path): consume re-checks prev_key against pc_keys.
set role service_role;
select pg_temp.st(2, 'rk1-d', 'RK1-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052a1') \g /dev/null
do $$ begin
  if pg_temp.d('RK1-U')->'rebind' <> 'false'::jsonb or public.pc_login_approve(pg_temp.h('RK1-U')) <> 'ok' then
    raise exception 'FAIL rk1_setup';
  end if;
end $$;
reset role;
set role service_role;
select pg_temp.co('rk1-d', 2) \g /dev/null
select pg_temp.st(2, 'rk2-d', 'RK2-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052b1') \g /dev/null
do $$ begin
  if pg_temp.d('RK2-U')->'rebind' <> 'true'::jsonb or public.pc_login_approve(pg_temp.h('RK2-U')) <> 'ok' then
    raise exception 'FAIL rk2_setup';
  end if;
end $$;
reset role;
delete from public.pc_keys where pc_id = pg_temp.pc(2);
set role service_role;
do $$ begin
  if pg_temp.co('rk2-d', 2) <> 'code.invalid'
     or (select user_id from public.my_pcs where pc_id = pg_temp.pc(2)) <> '00000000-0000-0000-0000-0000000052a1' then
    raise exception 'FAIL consume_true_key_changed_invalid';
  end if;
  insert into _results values ('consume_true_key_changed_invalid');
end $$;
reset role;

-- 5. Stale false: two first-binding codes described (false); one is consumed,
-- the other one's consume is code.invalid (PC is bound now).
set role service_role;
select pg_temp.st(3, 'sf1-d', 'SF1-U') \g /dev/null
select pg_temp.st(3, 'sf2-d', 'SF2-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052a1') \g /dev/null
do $$ begin
  if pg_temp.d('SF1-U')->'rebind' <> 'false'::jsonb or public.pc_login_approve(pg_temp.h('SF1-U')) <> 'ok' then
    raise exception 'FAIL sf1_setup';
  end if;
end $$;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052b1') \g /dev/null
do $$ begin
  if pg_temp.d('SF2-U')->'rebind' <> 'false'::jsonb or public.pc_login_approve(pg_temp.h('SF2-U')) <> 'ok' then
    raise exception 'FAIL sf2_setup';
  end if;
end $$;
reset role;
set role service_role;
do $$ begin
  if pg_temp.co('sf2-d', 3) <> 'ok' then raise exception 'FAIL sf2_consume'; end if;
  if pg_temp.co('sf1-d', 3) <> 'code.invalid'
     or (select user_id from public.my_pcs where pc_id = pg_temp.pc(3)) <> '00000000-0000-0000-0000-0000000052b1' then
    raise exception 'FAIL consume_stale_false_invalid';
  end if;
  insert into _results values ('consume_stale_false_invalid');
end $$;
reset role;

-- 6. 20-PC limit at approve (D has 20 other PCs): a new PC -> pcs.limit, the
-- code stays unapproved and live (describe still ok); D's own bound PC -> ok.
insert into public.my_pcs (pc_id, user_id, display_name, platform)
  select ('52000000-0000-0000-0000-0000000d' || lpad(g::text, 4, '0'))::uuid,
         '00000000-0000-0000-0000-0000000052d1', 'L' || g, 'windows' from generate_series(1, 19) g;
insert into public.my_pcs (pc_id, user_id, display_name, platform)
  values (pg_temp.pc(5), '00000000-0000-0000-0000-0000000052d1', 'Own', 'windows');
insert into public.pc_keys (pc_id, public_key_spki) values (pg_temp.pc(5), pg_temp.k(5));
truncate public.rate_limits;
set role service_role;
select pg_temp.st(4, 'lm-d', 'LM-U') \g /dev/null
select pg_temp.st(5, 'lo-d', 'LO-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052d1') \g /dev/null
do $$ declare r jsonb; begin
  if pg_temp.d('LM-U')->'rebind' <> 'false'::jsonb then raise exception 'FAIL lm_describe'; end if;
  if public.pc_login_approve(pg_temp.h('LM-U')) <> 'pcs.limit' then raise exception 'FAIL approve_new_pc_at_20_limit'; end if;
  r := pg_temp.d('LM-U');
  if r->>'status' <> 'ok' then raise exception 'FAIL pcs_limit_code_stays_live (%)', r; end if;
  r := pg_temp.d('LO-U');
  if r->'rebind' <> 'true'::jsonb then raise exception 'FAIL own_pc_rebind_true (%)', r; end if;
  if public.pc_login_approve(pg_temp.h('LO-U')) <> 'ok' then raise exception 'FAIL approve_own_pc_at_20_ok'; end if;
  insert into _results values ('approve_new_pc_at_20_limit'), ('pcs_limit_code_stays_live'),
    ('own_pc_rebind_true'), ('approve_own_pc_at_20_ok');
end $$;
reset role;
do $$ begin
  if not exists (select 1 from public.pc_login_codes where device_code_hash = pg_temp.h('lm-d')
                 and approved_by is null and consumed_at is null and expires_at > now()) then
    raise exception 'FAIL pcs_limit_code_unapproved';
  end if;
  insert into _results values ('pcs_limit_code_unapproved');
end $$;
set role service_role;
do $$ begin
  if pg_temp.co('lo-d', 5) <> 'ok'
     or (select count(*) from public.my_pcs where user_id = '00000000-0000-0000-0000-0000000052d1') <> 20 then
    raise exception 'FAIL consume_own_pc_at_20';
  end if;
  insert into _results values ('consume_own_pc_at_20');
end $$;
reset role;

-- 7. Same per-user lock in approve and in the my_pcs trigger (the parallel
-- check itself is race 'approve_vs_insert' in race_tests.sh).
do $$ begin
  if position('hashtextextended(uid::text, 20261123)' in
       (select prosrc from pg_proc where oid = 'public.pc_login_approve(bytea)'::regprocedure)) = 0
     or position('hashtextextended(new.user_id::text, 20261123)' in
       (select prosrc from pg_proc where oid = 'public.my_pcs_enforce_limit()'::regprocedure)) = 0 then
    raise exception 'FAIL approve_and_trigger_same_lock';
  end if;
  -- Describe stays a single statement on pc_login_codes: no my_pcs / pc_keys.
  if (select prosrc from pg_proc where oid = 'public.pc_login_describe(bytea)'::regprocedure)
       ~ '(my_pcs|pc_keys)' then
    raise exception 'FAIL describe_no_join';
  end if;
  if has_function_privilege('anon', 'public.pc_login_describe(bytea)', 'execute')
     or not has_function_privilege('authenticated', 'public.pc_login_describe(bytea)', 'execute')
     or has_function_privilege('public', 'public.pc_login_describe(bytea)', 'execute') then
    raise exception 'FAIL describe_grants_restored';
  end if;
  insert into _results values ('approve_and_trigger_same_lock'), ('describe_no_join'), ('describe_grants_restored');
end $$;

-- 8. BE-3: a code voided by a successful consume of another code of the same
-- PC describes exactly like an expired or never issued code.
truncate public.rate_limits;
set role service_role;
select pg_temp.st(6, 'rv0-d', 'RV0-U') \g /dev/null
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052a1') \g /dev/null
do $$ begin
  if pg_temp.d('RV0-U')->>'status' <> 'ok' or public.pc_login_approve(pg_temp.h('RV0-U')) <> 'ok' then
    raise exception 'FAIL rv0_setup';
  end if;
end $$;
reset role;
set role service_role;
select pg_temp.co('rv0-d', 6) \g /dev/null
select pg_temp.st(6, 'rv1-d', 'RV1-U') \g /dev/null
select pg_temp.st(6, 'rv2-d', 'RV2-U') \g /dev/null
select pg_temp.st(6, 'rv3-d', 'RV3-U') \g /dev/null
reset role;
update public.pc_login_codes set expires_at = now() - interval '1 second'
 where device_code_hash = pg_temp.h('rv3-d');
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052b1') \g /dev/null
do $$ begin
  if pg_temp.d('RV2-U')->'rebind' <> 'true'::jsonb then raise exception 'FAIL rv2_setup'; end if;
end $$;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052a1') \g /dev/null
do $$ begin
  if pg_temp.d('RV1-U')->>'status' <> 'ok' or public.pc_login_approve(pg_temp.h('RV1-U')) <> 'ok' then
    raise exception 'FAIL rv1_setup';
  end if;
end $$;
reset role;
set role service_role;
do $$ begin
  if pg_temp.co('rv1-d', 6) <> 'ok' then raise exception 'FAIL rv1_consume'; end if;
end $$;
reset role;
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-0000000052b1') \g /dev/null
do $$ begin
  if pg_temp.d('RV2-U') <> pg_temp.d('RV3-U') or pg_temp.d('RV2-U') <> pg_temp.d('RB-NEVER')
     or pg_temp.d('RV2-U') <> '{"status":"code.invalid","rebind":null,"display_name":null,"requested_at":null}'::jsonb then
    raise exception 'FAIL voided_by_consume_describe_like_expired (%)', pg_temp.d('RV2-U');
  end if;
  insert into _results values ('voided_by_consume_describe_like_expired');
end $$;
reset role;

select 'PASSED ' || count(*) from _results;
