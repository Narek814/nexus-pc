-- PRO-SYNC-3A: the retry window of pc_rotate_refresh is 15 minutes, was 60 s.
-- Why: if the answer of pc-token is lost, the PC still holds the old refresh
-- token. The first call retries only for a few seconds; the next attempt of
-- the PC service comes 4-6 minutes later (5 min +-20 %, checked once a
-- minute). With 60 s that attempt got 'reuse.detected' and signed the PC out.
-- 15 minutes cover it with a margin. The attempt after that (16 minutes or
-- more after the first call) is outside the window.
-- The window is the only change of logic against 20261123000006_pc_refresh.sql:
-- - it is counted from the rotation (used_at); a retry does not extend it;
-- - the other retry conditions are the same: PC key signature, same new hash,
--   new token live and unused; anything else is still 'reuse.detected' and
--   revokes the family;
-- - nonce, ts window, rate limit, lock order and statuses are the same.
-- create or replace keeps the existing grants; they are restated below.

create or replace function public.pc_rotate_refresh(p_old_hash bytea, p_new_hash bytea, p_pc_id uuid,
  p_signer_spki bytea, p_nonce bytea, p_ts timestamptz)
returns table (status text, user_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  f text;
  owner uuid;
  cur_key bytea;
  t public.pc_refresh_tokens%rowtype;
begin
  if p_new_hash is null or octet_length(p_new_hash) <> 32 then
    raise exception 'invalid refresh hash' using errcode = 'invalid_parameter_value';
  end if;
  f := public.pc_nonce_use(p_nonce, p_ts);
  if f is not null then
    return query select f, null::uuid;
    return;
  end if;
  perform public.pc_lock(p_pc_id);
  select m.user_id into owner from public.my_pcs m where m.pc_id = p_pc_id for key share;
  select k.public_key_spki into cur_key from public.pc_keys k where k.pc_id = p_pc_id;
  -- Released/deleted PC (tokens gone with my_pcs) and a wrong key look the
  -- same: no hint whether the pc_id is bound (R-4).
  if owner is null or p_signer_spki is null or cur_key is null or p_signer_spki <> cur_key then
    return query select 'revoked'::text, null::uuid;
    return;
  end if;
  if not public.rate_limit_hit('pc_refresh', p_pc_id::text, 30, 3600) then
    return query select 'rate.limited'::text, null::uuid;
    return;
  end if;

  select * into t from public.pc_refresh_tokens r
   where r.token_hash = p_old_hash and r.pc_id = p_pc_id
   for update;
  if not found or t.revoked_at is not null then
    return query select 'revoked'::text, null::uuid;
    return;
  end if;
  if t.used_at is not null then
    -- Retry after a lost response: same new hash, within 15 minutes, and
    -- the new token was neither used nor revoked since.
    if t.replaced_by_hash = p_new_hash
       and t.used_at > pg_catalog.now() - interval '15 minutes'
       and exists (select 1 from public.pc_refresh_tokens n
                    where n.token_hash = p_new_hash and n.family_id = t.family_id
                      and n.pc_id = p_pc_id and n.used_at is null and n.revoked_at is null
                      and n.expires_at > pg_catalog.now()) then
      return query select 'ok'::text, owner;
      return;
    end if;
    -- A used token presented again: a clone exists. Kill the family.
    update public.pc_refresh_tokens r set revoked_at = pg_catalog.now()
     where r.family_id = t.family_id and r.revoked_at is null;
    return query select 'reuse.detected'::text, null::uuid;
    return;
  end if;
  if t.expires_at <= pg_catalog.now() then
    return query select 'revoked'::text, null::uuid;
    return;
  end if;

  update public.pc_refresh_tokens r set used_at = pg_catalog.now(), replaced_by_hash = p_new_hash
   where r.id = t.id;
  insert into public.pc_refresh_tokens (pc_id, family_id, token_hash)
  values (p_pc_id, t.family_id, p_new_hash);
  update public.my_pcs m set last_seen_at = pg_catalog.now() where m.pc_id = p_pc_id;
  return query select 'ok'::text, owner;
end;
$$;

revoke all on function public.pc_rotate_refresh(bytea, bytea, uuid, bytea, bytea, timestamptz)
  from public, anon, authenticated;
grant execute on function public.pc_rotate_refresh(bytea, bytea, uuid, bytea, bytea, timestamptz)
  to service_role;
