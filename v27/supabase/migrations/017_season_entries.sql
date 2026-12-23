-- Migration 017_season_entries: who is playing in a season, tracked before the draw.
-- The draw now takes only confirmed entries, so a player who hasn't replied or has
-- dropped out is never given a pick slot by accident.

create table public.season_entries (
  season_id smallint not null references public.seasons(id),
  player_id uuid not null references public.players(id),
  status text not null default 'pending' check (status in ('confirmed', 'pending', 'out')),
  updated_at timestamptz not null default now(),
  primary key (season_id, player_id)
);
alter table public.season_entries enable row level security;
revoke all on public.season_entries from anon, authenticated;

-- Everyone from the previous season starts as pending for the new one.
insert into public.season_entries (season_id, player_id)
select 2027, player_id from public.season_players where season_id = 2026;

-- Admin: set one player's entry status.
create or replace function public.admin_set_entry(p_season smallint, p_player_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then raise exception 'not_admin' using errcode = '42501'; end if;
  if p_status not in ('confirmed', 'pending', 'out') then raise exception 'bad_status'; end if;
  if exists (select 1 from public.season_players where season_id = p_season) then
    raise exception 'already_drawn';
  end if;
  insert into public.season_entries (season_id, player_id, status)
  values (p_season, p_player_id, p_status)
  on conflict (season_id, player_id) do update set status = excluded.status, updated_at = now();
  insert into public.audit_log (actor, action, player_id, payload)
  values ('admin:' || lower(auth.jwt() ->> 'email'), 'set_entry', p_player_id,
          jsonb_build_object('season', p_season, 'status', p_status));
end;
$$;

-- Admin: add a new player and enter them as confirmed.
create or replace function public.admin_add_player(p_season smallint, p_name text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_name text := btrim(p_name);
begin
  if not public.is_admin() then raise exception 'not_admin' using errcode = '42501'; end if;
  if v_name = '' or length(v_name) > 30 then raise exception 'bad_name'; end if;
  insert into public.players (display_name) values (v_name)
  on conflict (display_name) do update set display_name = excluded.display_name
  returning id into v_id;
  perform public.admin_set_entry(p_season, v_id, 'confirmed');
  return v_id;
end;
$$;

-- The draw now defaults to confirmed entries for the season.
create or replace function public.admin_draw_base_order(p_season smallint, p_player_ids uuid[] default null)
returns table(base_position smallint, player_id uuid, display_name text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ids uuid[];
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if not exists (select 1 from public.seasons s where s.id = p_season and s.status = 'setup') then
    raise exception 'season % is not in setup', p_season;
  end if;
  if exists (select 1 from public.season_players sp where sp.season_id = p_season) then
    raise exception 'season % already has a base order', p_season;
  end if;

  v_ids := coalesce(p_player_ids,
    (select array_agg(e.player_id) from public.season_entries e
      where e.season_id = p_season and e.status = 'confirmed'));
  if v_ids is null or cardinality(v_ids) < 2 then raise exception 'no players to draw'; end if;
  if exists (select 1 from unnest(v_ids) i where not exists (select 1 from public.players p where p.id = i)) then
    raise exception 'unknown player id';
  end if;

  insert into public.season_players(season_id, player_id, base_position)
  select p_season, d.id, row_number() over (order by random())::smallint
  from (select distinct unnest(v_ids) id) d;

  insert into public.audit_log(actor, action, payload)
  select coalesce(auth.jwt() ->> 'email', 'system'), 'base_order_draw',
         jsonb_build_object('season', p_season,
           'order', jsonb_agg(jsonb_build_object('pos', sp.base_position, 'name', p.display_name) order by sp.base_position))
  from public.season_players sp join public.players p on p.id = sp.player_id
  where sp.season_id = p_season;

  return query
  select sp.base_position, sp.player_id, p.display_name
  from public.season_players sp join public.players p on p.id = sp.player_id
  where sp.season_id = p_season order by sp.base_position;
end;
$$;

-- Admin overview: before the draw, the player list is the season's entries with their status.
create or replace function public.admin_overview(p_season smallint)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_drawn boolean;
begin
  if not public.is_admin() then raise exception 'not_admin' using errcode = '42501'; end if;
  v_drawn := exists (select 1 from public.season_players where season_id = p_season);
  return jsonb_build_object(
    'season', p_season,
    'status', (select status from public.seasons where id = p_season),
    'drawn', v_drawn,
    'players', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.display_name,
        'base_position', x.base_position,
        'entry', x.entry,
        'link_active', exists (select 1 from public.player_links l where l.player_id = p.id and l.revoked_at is null),
        'devices', (select count(*) from public.player_devices d join public.player_links l on l.id = d.link_id
                     where d.player_id = p.id and l.revoked_at is null),
        'last_claim', (select max(d.claimed_at) from public.player_devices d where d.player_id = p.id))
        order by x.base_position, p.display_name)
      from (
        select sp.player_id, sp.base_position, 'confirmed'::text as entry
          from public.season_players sp where v_drawn and sp.season_id = p_season
        union all
        select e.player_id, null::smallint, e.status
          from public.season_entries e where not v_drawn and e.season_id = p_season
      ) x join public.players p on p.id = x.player_id), '[]'::jsonb),
    'races', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'round', r.round_no, 'name', r.name, 'status', r.status,
        'starts_at', r.starts_at, 'deadline_at', r.deadline_at,
        'results', (select jsonb_agg(jsonb_build_object('pos', res.position, 'code', res.driver_code, 'source', res.source) order by res.position)
                    from public.results res where res.race_id = r.id),
        'fetch', (select jsonb_build_object('status', f.status, 'note', f.note, 'at', f.requested_at)
                  from public.results_fetch f where f.race_id = r.id and f.kind = 'results'
                  order by f.requested_at desc limit 1))
        order by r.round_no)
      from public.races r
      where r.season_id = p_season and r.status in ('open', 'resolved', 'results_pending')), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.admin_set_entry(smallint, uuid, text) from public, anon;
revoke all on function public.admin_add_player(smallint, text) from public, anon;
grant execute on function public.admin_set_entry(smallint, uuid, text) to authenticated;
grant execute on function public.admin_add_player(smallint, text) to authenticated;

-- Replies from the WhatsApp group on 23 Dec 2026.
update public.season_entries e set status = 'confirmed', updated_at = now()
from public.players p
where p.id = e.player_id and e.season_id = 2027
  and p.display_name in ('Anthony','Adam','Craig','John','Kevin','Mark','Matthew','Rhys','Richard','Rob');
