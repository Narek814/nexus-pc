-- BE-2: pc_login_describe also returns 'rebind' (owner decision, variant A;
-- SEC-REBIND verdict in .claude/handoff/E6-PLAN.md).
-- rebind = the code was started while the PC was bound (prev_key_spki set at
-- start). It is a snapshot of start time; pc_login_consume re-checks the
-- binding, so a stale flag can never bind anything. Computed in the same
-- UPDATE ... RETURNING as before: no join with my_pcs / pc_keys, the same
-- single unique-index probe for every outcome. code.invalid and rate.limited
-- rows carry rebind = null (the Edge Function sends no such field for them).
-- The return type changes, so the function is dropped and re-created; grants
-- are restored below exactly as in 000005.
drop function public.pc_login_describe(bytea);

create function public.pc_login_describe(p_user_code_hash bytea)
returns table (status text, display_name text, requested_at timestamptz, rebind boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  n text;
  t timestamptz;
  rb boolean;
begin
  if uid is null then
    raise exception 'not authenticated' using errcode = 'insufficient_privilege';
  end if;
  if not public.pc_approve_gate(uid) then
    return query select 'rate.limited'::text, null::text, null::timestamptz, null::boolean;
    return;
  end if;
  update public.pc_login_codes l
     set described_by = uid, described_at = pg_catalog.now()
   where l.user_code_hash = p_user_code_hash
     and (l.described_by is null or l.described_by = uid)
     and l.approved_by is null
     and l.consumed_at is null
     and l.expires_at > pg_catalog.now()
  returning l.display_name, l.created_at, (l.prev_key_spki is not null) into n, t, rb;
  if n is null then
    return query select 'code.invalid'::text, null::text, null::timestamptz, null::boolean;
  else
    return query select 'ok'::text, n, t, rb;
  end if;
end;
$$;

revoke all on function public.pc_login_describe(bytea) from public, anon;
grant execute on function public.pc_login_describe(bytea) to authenticated;
