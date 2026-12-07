-- Migration 015_app_context: one call for what every screen needs.
-- The season shown is the newest one not archived (else the newest), with its grid,
-- the signed-in player (if any) and whether the caller is the admin.
create or replace function public.get_app_context()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  with s as (
    select id, status from public.seasons
    order by (status = 'archived'), id desc limit 1
  ), me as (
    select p.id, p.display_name from public.players p where p.id = public.my_player_id()
  )
  select jsonb_build_object(
    'season', (select id from s),
    'season_status', (select status from s),
    'archived_seasons', coalesce((select jsonb_agg(id order by id desc) from public.seasons where status = 'archived'), '[]'::jsonb),
    'me', (select jsonb_build_object('id', id, 'name', display_name) from me),
    'in_season', exists (select 1 from public.season_players sp, s, me where sp.season_id = s.id and sp.player_id = me.id),
    'is_admin', public.is_admin(),
    'drivers', coalesce((
      select jsonb_agg(jsonb_build_object('code', d.code, 'first', d.first_name, 'last', d.last_name, 'team', sd.team)
                       order by sd.team, d.last_name)
      from public.season_drivers sd join public.drivers d on d.code = sd.driver_code, s
      where sd.season_id = s.id and sd.active), '[]'::jsonb)
  );
$$;

revoke all on function public.get_app_context() from public, anon;
grant execute on function public.get_app_context() to authenticated;
