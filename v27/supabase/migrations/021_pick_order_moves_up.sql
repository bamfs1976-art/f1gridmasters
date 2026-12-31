-- Migration 021_pick_order_moves_up (tested and rolled back 31 Dec 2026, not yet applied).
-- Corrects the pick order. After the random draw, everyone moves up one place each
-- race and the player who picked first goes to the back, as in 2026. Migration 004
-- wrongly reversed the whole order every race.
-- Cancelled races are skipped when counting, so nobody loses a turn at the front.
-- Tested against all 368 real picks from 2026: every pick slot matches.
create or replace function public.draft_order(p_race_id uuid)
returns table (pick_slot smallint, player_id uuid)
language sql
stable
security definer
set search_path = public
as $$
  with r as (select id, season_id, round_no from public.races where id = p_race_id),
  n as (
    select count(*) as k from public.races x, r
    where x.season_id = r.season_id and x.round_no <= r.round_no and x.status <> 'cancelled'
  ),
  p as (
    select sp.player_id, row_number() over (order by sp.base_position) - 1 as seat, count(*) over () as size
    from public.season_players sp, r where sp.season_id = r.season_id
  )
  select ((((p.seat - (n.k - 1)) % p.size) + p.size) % p.size + 1)::smallint, p.player_id
  from p, n
  order by 1;
$$;
revoke all on function public.draft_order(uuid) from public, anon, authenticated;

update public.seasons set rules = rules || '{"rotation":"shift"}'::jsonb where id = 2027;
alter table public.seasons alter column rules set default jsonb_build_object(
  'points', jsonb_build_array(10,9,8,7,6,5,4,3,2,1),
  'sprints_scored', false,
  'rotation', 'shift',
  'no_submit', 'lowest_ranked_available',
  'deadline_rule', 'thursday_2100_europe_london');
