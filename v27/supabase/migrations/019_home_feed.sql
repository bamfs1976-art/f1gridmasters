-- Migration 019_home_feed, applied to f1gridmasters-2027 on 31 Dec 2026: one read for the "everything in one place" Home.
-- Read only. Returns nothing unless the caller has a player link or is the admin.
--   calendar: every race, with the caller's own pick slot, driver and points
--   form:     each driver's average points over the last five confirmed races,
--             across seasons, and the finishes behind it (null = outside the top 10)
--   entrants: who is confirmed to play, for the grid before the draw
create or replace function public.get_home_feed(p_season smallint)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  with me as (select public.my_player_id() as id),
  pts as (select rules -> 'points' as p from public.seasons where id = p_season),
  recent as (
    select ra.id, row_number() over (order by ra.starts_at desc) as n
    from public.races ra
    where ra.status = 'complete'
      and exists (select 1 from public.results x where x.race_id = ra.id and x.status = 'confirmed')
    order by ra.starts_at desc limit 5
  ),
  form as (
    select sd.driver_code,
           round(coalesce(avg(coalesce((pts.p ->> (res.position - 1))::int, 0)), 0), 1) as average,
           coalesce(jsonb_agg(res.position order by recent.n desc) filter (where recent.id is not null), '[]'::jsonb) as finishes
    from public.season_drivers sd
    cross join pts
    left join recent on true
    left join public.results res on res.race_id = recent.id and res.driver_code = sd.driver_code and res.status = 'confirmed'
    where sd.season_id = p_season and sd.active
    group by sd.driver_code
  )
  select jsonb_build_object(
    'calendar', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'round', r.round_no, 'name', r.name, 'circuit', r.circuit,
        'starts_at', r.starts_at, 'deadline_at', r.deadline_at, 'status', r.status,
        'provisional', r.provisional, 'time_confirmed', r.time_confirmed,
        'my_slot', (select d.pick_slot from public.draft_order(r.id) d where d.player_id = me.id),
        'my_driver', pk.driver_code, 'my_finish', res.position,
        'my_points', case when r.status = 'complete' and pk.driver_code is not null
                          then coalesce((pts.p ->> (res.position - 1))::int, 0) end
      ) order by r.round_no)
      from public.races r
      cross join me cross join pts
      left join public.picks pk on pk.race_id = r.id and pk.player_id = me.id
      left join public.results res on res.race_id = r.id and res.driver_code = pk.driver_code and res.status = 'confirmed'
      where r.season_id = p_season and r.status <> 'cancelled'), '[]'::jsonb),
    'form', coalesce((
      select jsonb_agg(jsonb_build_object('code', driver_code, 'average', average, 'finishes', finishes)
                       order by average desc, driver_code) from form), '[]'::jsonb),
    'entrants', coalesce((
      select jsonb_agg(p.display_name order by p.display_name)
      from public.season_entries e join public.players p on p.id = e.player_id
      where e.season_id = p_season and e.status = 'confirmed'), '[]'::jsonb)
  )
  where public.can_view();
$$;

revoke all on function public.get_home_feed(smallint) from public, anon;
grant execute on function public.get_home_feed(smallint) to authenticated;
