-- Migration 003_player_links, applied to f1gridmasters-2027 on 3 Dec 2026.
-- Passwordless player identity. The device signs in anonymously, then claims a
-- personal link token. Tokens are stored only as SHA-256 hashes.

create or replace function public.my_player_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select d.player_id
  from public.player_devices d
  join public.player_links l on l.id = d.link_id
  where d.auth_uid = auth.uid() and l.revoked_at is null;
$$;

-- Admin: issue a new personal link for a player. Revokes the player's older links
-- (and so every device that claimed them). Returns the raw token once; it is never stored.
create or replace function public.admin_issue_player_link(p_player_id uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_token text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  v_name text;
begin
  if not public.is_admin() then raise exception 'not_admin' using errcode = '42501'; end if;
  select display_name into v_name from public.players where id = p_player_id;
  if v_name is null then raise exception 'unknown_player'; end if;

  update public.player_links set revoked_at = now()
   where player_id = p_player_id and revoked_at is null;
  insert into public.player_links (player_id, token_hash)
  values (p_player_id, encode(sha256(convert_to(v_token, 'UTF8')), 'hex'));

  insert into public.audit_log (actor, action, player_id, payload)
  values ('admin:' || lower(auth.jwt() ->> 'email'), 'issue_player_link', p_player_id, '{}'::jsonb);
  return v_token;
end;
$$;

-- Player device: claim a personal link. Returns the player's id and name.
create or replace function public.claim_player_link(p_token text)
returns table (player_id uuid, display_name text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_link public.player_links%rowtype;
begin
  if auth.uid() is null then raise exception 'not_signed_in' using errcode = '42501'; end if;
  select * into v_link from public.player_links
   where token_hash = encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex')
     and revoked_at is null;
  if not found then raise exception 'invalid_link' using errcode = '42501'; end if;

  insert into public.player_devices (auth_uid, player_id, link_id)
  values (auth.uid(), v_link.player_id, v_link.id)
  on conflict (auth_uid) do update
    set player_id = excluded.player_id, link_id = excluded.link_id, claimed_at = now();

  insert into public.audit_log (actor, action, player_id, payload)
  select 'player:' || p.display_name, 'claim_link', p.id, '{}'::jsonb
  from public.players p where p.id = v_link.player_id;

  return query select p.id, p.display_name from public.players p where p.id = v_link.player_id;
end;
$$;

revoke all on function public.my_player_id() from public, anon;
revoke all on function public.admin_issue_player_link(uuid) from public, anon;
revoke all on function public.claim_player_link(text) from public, anon;
grant execute on function public.my_player_id() to authenticated;
grant execute on function public.admin_issue_player_link(uuid) to authenticated;
grant execute on function public.claim_player_link(text) to authenticated;
