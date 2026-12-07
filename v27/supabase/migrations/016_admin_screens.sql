-- Migration 016_admin_screens: what the admin screens read, and starting a season.

-- Everything the admin home needs in one call. Before the draw, the player list
-- is the previous season's players so links can be sent early.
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
        'base_position', case when v_drawn then sp.base_position end,
        'link_active', exists (select 1 from public.player_links l where l.player_id = p.id and l.revoked_at is null),
        'devices', (select count(*) from public.player_devices d join public.player_links l on l.id = d.link_id
                     where d.player_id = p.id and l.revoked_at is null),
        'last_claim', (select max(d.claimed_at) from public.player_devices d where d.player_id = p.id))
        order by case when v_drawn then sp.base_position end, p.display_name)
      from public.season_players sp join public.players p on p.id = sp.player_id
      where sp.season_id = case when v_drawn then p_season else p_season - 1 end), '[]'::jsonb),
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

-- Start a season after the draw: mark it active and open round 1 for picks.
create or replace function public.admin_start_season(p_season smallint)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_first uuid;
begin
  if not public.is_admin() then raise exception 'not_admin' using errcode = '42501'; end if;
  if not exists (select 1 from public.seasons where id = p_season and status = 'setup') then
    raise exception 'season_not_in_setup';
  end if;
  if not exists (select 1 from public.season_players where season_id = p_season) then
    raise exception 'draw_first';
  end if;
  select id into v_first from public.races
   where season_id = p_season and status = 'upcoming' and deadline_at > now()
   order by round_no limit 1;
  if v_first is null then raise exception 'no_race_to_open'; end if;

  update public.seasons set status = 'active' where id = p_season;
  update public.races set status = 'open' where id = v_first;
  insert into public.audit_log (actor, action, race_id, payload)
  values ('admin:' || lower(auth.jwt() ->> 'email'), 'start_season', v_first, jsonb_build_object('season', p_season));
  return v_first;
end;
$$;

revoke all on function public.admin_overview(smallint) from public, anon;
revoke all on function public.admin_start_season(smallint) from public, anon;
grant execute on function public.admin_overview(smallint) to authenticated;
grant execute on function public.admin_start_season(smallint) to authenticated;
