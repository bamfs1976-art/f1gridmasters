-- Migration 017_members_only_reads: only players with a live link, or the admin,
-- can read the race board, current race or standings. Before this, any device
-- with an anonymous sign-in could read every player's name.
create or replace function public.can_view()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.my_player_id() is not null or public.is_admin();
$$;
revoke all on function public.can_view() from public, anon, authenticated;

create or replace function public.get_race_board(p_race_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  with r as (select * from public.races where id = p_race_id and public.can_view()),
  s as (select se.rules from public.seasons se, r where se.id = r.season_id),
  o as (
    select d.pick_slot, d.player_id, p.display_name,
           (pr.submitted_at is not null) as submitted,
           (d.player_id = public.my_player_id()) as is_me
    from public.draft_order(p_race_id) d
    join public.players p on p.id = d.player_id
    left join public.preferences pr on pr.race_id = p_race_id and pr.player_id = d.player_id
  )
  select jsonb_build_object(
    'race', (select jsonb_build_object('id', id, 'season', season_id, 'round', round_no, 'name', name,
              'country', country, 'circuit', circuit, 'starts_at', starts_at, 'deadline_at', deadline_at,
              'status', status) from r),
    'submitted_count', (select count(*) filter (where submitted) from o),
    'players', coalesce((
      select jsonb_agg(jsonb_build_object(
        'slot', o.pick_slot, 'player', o.display_name, 'submitted', o.submitted, 'is_me', o.is_me,
        'driver', case when (select status from r) <> 'open' then pk.driver_code end,
        'choice', case when (select status from r) <> 'open' then pk.choice_no end,
        'source', case when (select status from r) <> 'open' then pk.source end,
        'finish', res.position,
        'points', case when res.status = 'confirmed'
                       then coalesce(((select rules from s)->'points'->>(res.position - 1))::int, 0) end
      ) order by o.pick_slot)
      from o
      left join public.picks pk on pk.race_id = p_race_id and pk.player_id = o.player_id
      left join public.results res on res.race_id = p_race_id and res.driver_code = pk.driver_code
    ), '[]'::jsonb)
  )
  where public.can_view();
$$;

-- The race to show on Home: the open race, else the most recent with activity.
create or replace function public.get_current_race(p_season smallint)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select id from public.races
  where season_id = p_season and status <> 'cancelled' and public.can_view()
  order by case status when 'open' then 0 when 'results_pending' then 1 when 'resolved' then 2
                       when 'complete' then 3 else 4 end,
           case when status = 'complete' then -round_no else round_no end
  limit 1;
$$;

create or replace function public.get_standings(p_season smallint)
returns table (rank_pos bigint, player text, points bigint, scoring_races bigint, is_me boolean)
language sql
stable
security definer
set search_path = public
as $$
  select rank() over (order by coalesce(st.points, 0) desc),
         p.display_name, coalesce(st.points, 0)::bigint, coalesce(st.scoring_races, 0)::bigint,
         p.id = public.my_player_id()
  from public.season_players sp
  join public.players p on p.id = sp.player_id
  left join public.standings st on st.season_id = sp.season_id and st.player_id = sp.player_id
  where sp.season_id = p_season and public.can_view()
  order by 1, p.display_name;
$$;

-- Internal only: called by the functions above and by resolve_race.
revoke all on function public.draft_order(uuid) from public, anon, authenticated;
