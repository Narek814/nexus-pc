-- PC refresh: a late retry of a used token does not sign the PC out (REF-1,
-- owner decision 2026-12-22, changes the 60 s rule of E3-6).
-- The response of pc-token can be lost (sleep, power off, network), and the PC
-- may repeat the request much later than 60 s after the rotation.
-- Rule for a used token presented with the same new hash while that new token
-- (same family, same PC) is live and unused:
-- - within 60 s of the rotation: 'ok', nothing changes;
-- - later, and a late retry of this token was already accepted: 'ok', nothing
--   changes (long server outage);
-- - later, for the first time: 'ok' and late_retry_at is set, if fewer than 3
--   tokens of the family were marked in the last 7 days; otherwise the family
--   is revoked, 'reuse.detected'.
-- Any other use of a used token: the family is revoked, 'reuse.detected'.
-- Rotation also deletes tokens of this PC used more than 7 days ago; such a
-- token is then unknown: 'revoked', the live family is not touched.
-- Everything else (statuses, signature key, nonce, ts, limit of 30 per hour,
-- lock order) is as in 20261123000006. create or replace keeps the grants.

alter table public.pc_refresh_tokens add column late_retry_at timestamptz;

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
    -- Retry after a lost response: same new hash, and the new token is still
    -- live and unused.
    if t.replaced_by_hash = p_new_hash
       and exists (select 1 from public.pc_refresh_tokens n
                    where n.token_hash = p_new_hash and n.family_id = t.family_id
                      and n.pc_id = p_pc_id and n.used_at is null and n.revoked_at is null
                      and n.expires_at > pg_catalog.now()) then
      -- Within 60 s, or a late retry of this token was already accepted.
      if t.used_at > pg_catalog.now() - interval '60 seconds' or t.late_retry_at is not null then
        return query select 'ok'::text, owner;
        return;
      end if;
      -- First late retry of this token: at most 3 such tokens per family in
      -- 7 days, so that a clone taking turns with the original is detected.
      if (select count(*) from public.pc_refresh_tokens r
           where r.family_id = t.family_id
             and r.late_retry_at > pg_catalog.now() - interval '7 days') < 3 then
        update public.pc_refresh_tokens r set late_retry_at = pg_catalog.now() where r.id = t.id;
        return query select 'ok'::text, owner;
        return;
      end if;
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
  -- Purge used tokens of this PC after 7 days (a recent late-retry mark keeps
  -- the row, it is still counted above). Unused tokens are never matched.
  delete from public.pc_refresh_tokens r
   where r.pc_id = p_pc_id
     and greatest(r.used_at, r.late_retry_at) < pg_catalog.now() - interval '7 days';
  update public.my_pcs m set last_seen_at = pg_catalog.now() where m.pc_id = p_pc_id;
  return query select 'ok'::text, owner;
end;
$$;
