-- Migration 014_base_order_draw: the random draw that sets a season's base order.
-- Admin only, once per season, while the season is in setup. Players default to
-- everyone in the previous season. The result is audited so the draw can be shown.
-- Tested in a rolled-back transaction: 16 unique slots, non-admin refused,
-- second draw refused, one audit row.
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
    (select array_agg(sp.player_id) from public.season_players sp where sp.season_id = p_season - 1));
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

revoke all on function public.admin_draw_base_order(smallint, uuid[]) from public, anon;
grant execute on function public.admin_draw_base_order(smallint, uuid[]) to authenticated;
