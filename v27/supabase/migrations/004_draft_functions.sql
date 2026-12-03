-- Migration 004_draft_functions, applied to f1gridmasters-2027 on 3 Dec 2026.
-- Tested 3 Dec 2026 in a rolled-back transaction: snake order reverses on race 2,
-- second choices work, draft-only lists count as no submission, fallback gives the
-- lowest-rated free driver, resolving twice does nothing, stale versions are refused.

-- Snake draft order: the season's base order on odd races, reversed on even races.
-- Cancelled races are skipped when counting, so the alternation never breaks.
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
  )
  select (row_number() over (order by case when n.k % 2 = 1 then sp.base_position else -sp.base_position end))::smallint,
         sp.player_id
  from public.season_players sp, r, n
  where sp.season_id = r.season_id
  order by 1;
$$;

-- Player: save a ranked list, and optionally submit it. Submitting stores the list
-- and the submitted time in one write, so a submission can't be half-saved.
-- p_expected_version guards against a stale tab overwriting a newer list.
create or replace function public.save_preferences(
  p_race_id uuid, p_codes text[], p_submit boolean, p_expected_version integer default null)
returns table (version integer, submitted_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_player uuid := public.my_player_id();
  v_race public.races%rowtype;
  v_current integer;
  v_bad text;
begin
  if v_player is null then raise exception 'not_a_player' using errcode = '42501'; end if;
  select * into v_race from public.races where id = p_race_id;
  if not found then raise exception 'unknown_race'; end if;
  if v_race.status <> 'open' or now() >= v_race.deadline_at then raise exception 'picks_closed'; end if;
  if not exists (select 1 from public.season_players
                  where season_id = v_race.season_id and player_id = v_player) then
    raise exception 'not_in_season' using errcode = '42501';
  end if;
  if coalesce(array_length(p_codes, 1), 0) <> (select count(distinct c) from unnest(p_codes) c) then
    raise exception 'duplicate_driver';
  end if;
  select c into v_bad from unnest(p_codes) c
   where not exists (select 1 from public.season_drivers sd
                      where sd.season_id = v_race.season_id and sd.driver_code = c and sd.active)
   limit 1;
  if v_bad is not null then raise exception 'unknown_driver: %', v_bad; end if;
  if p_submit and coalesce(array_length(p_codes, 1), 0) = 0 then raise exception 'empty_list'; end if;

  select pr.version into v_current from public.preferences pr
   where pr.race_id = p_race_id and pr.player_id = v_player for update;
  if p_expected_version is not null and v_current is not null and v_current <> p_expected_version then
    raise exception 'stale_version' using detail = v_current::text;
  end if;

  insert into public.preferences as pr (race_id, player_id, ranked_codes, submitted_at, updated_at, version)
  values (p_race_id, v_player, p_codes, case when p_submit then now() end, now(), 1)
  on conflict (race_id, player_id) do update
    set ranked_codes = excluded.ranked_codes,
        submitted_at = excluded.submitted_at,
        updated_at = now(),
        version = pr.version + 1;

  if p_submit then
    insert into public.audit_log (actor, action, race_id, player_id, payload)
    select 'player:' || p.display_name, 'submit_preferences', p_race_id, v_player,
           jsonb_build_object('codes', to_jsonb(p_codes))
    from public.players p where p.id = v_player;
  end if;

  return query select pr.version, pr.submitted_at from public.preferences pr
   where pr.race_id = p_race_id and pr.player_id = v_player;
end;
$$;

-- Player: read your own list for a race.
create or replace function public.get_my_preferences(p_race_id uuid)
returns table (ranked_codes text[], submitted_at timestamptz, version integer)
language sql
stable
security definer
set search_path = public
as $$
  select pr.ranked_codes, pr.submitted_at, pr.version from public.preferences pr
  where pr.race_id = p_race_id and pr.player_id = public.my_player_id();
$$;

-- Resolve a race's draft, once, in a single transaction.
-- Pass 1: submitted players in snake order take their highest-ranked driver still free.
-- Pass 2: players who didn't submit (or whose list ran out) get the lowest-rated
--         driver still free, by this race's form ratings, in snake order.
create or replace function public.resolve_race(p_race_id uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race public.races%rowtype;
  v_slot record;
  v_codes text[];
  v_code text;
  v_choice integer;
  v_pending uuid[] := '{}';
  v_slots smallint[] := '{}';
  i integer;
  v_count integer := 0;
begin
  if not (public.is_admin() or public.is_system()) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into v_race from public.races where id = p_race_id for update;
  if not found then raise exception 'unknown_race'; end if;
  if v_race.status <> 'open' then return 0; end if;   -- already resolved: do nothing

  for v_slot in select * from public.draft_order(p_race_id) loop
    select pr.ranked_codes into v_codes from public.preferences pr
     where pr.race_id = p_race_id and pr.player_id = v_slot.player_id and pr.submitted_at is not null;
    v_code := null; v_choice := null;
    if v_codes is not null then
      for i in 1 .. coalesce(array_length(v_codes, 1), 0) loop
        if not exists (select 1 from public.picks pk where pk.race_id = p_race_id and pk.driver_code = v_codes[i])
           and exists (select 1 from public.season_drivers sd
                        where sd.season_id = v_race.season_id and sd.driver_code = v_codes[i] and sd.active) then
          v_code := v_codes[i]; v_choice := i; exit;
        end if;
      end loop;
    end if;
    if v_code is null then
      v_pending := v_pending || v_slot.player_id;
      v_slots := v_slots || v_slot.pick_slot;
    else
      insert into public.picks (race_id, player_id, driver_code, pick_slot, choice_no, source)
      values (p_race_id, v_slot.player_id, v_code, v_slot.pick_slot, v_choice, 'draft');
      v_count := v_count + 1;
    end if;
  end loop;

  for i in 1 .. coalesce(array_length(v_pending, 1), 0) loop
    select sd.driver_code into v_code
    from public.season_drivers sd
    left join public.driver_form f on f.race_id = p_race_id and f.driver_code = sd.driver_code
    where sd.season_id = v_race.season_id and sd.active
      and not exists (select 1 from public.picks pk where pk.race_id = p_race_id and pk.driver_code = sd.driver_code)
    order by coalesce(f.rating, -1e9) asc, sd.driver_code
    limit 1;
    insert into public.picks (race_id, player_id, driver_code, pick_slot, choice_no, source)
    values (p_race_id, v_pending[i], v_code, v_slots[i], null, 'fallback');
    v_count := v_count + 1;
  end loop;

  update public.races set status = 'resolved' where id = p_race_id;
  insert into public.audit_log (actor, action, race_id, payload)
  values (case when public.is_system() then 'system' else 'admin:' || lower(auth.jwt() ->> 'email') end,
          'resolve_race', p_race_id, jsonb_build_object('picks', v_count, 'fallbacks', coalesce(array_length(v_pending, 1), 0)));
  return v_count;
end;
$$;

revoke all on function public.draft_order(uuid) from public, anon;
revoke all on function public.save_preferences(uuid, text[], boolean, integer) from public, anon;
revoke all on function public.get_my_preferences(uuid) from public, anon;
revoke all on function public.resolve_race(uuid) from public, anon;
grant execute on function public.draft_order(uuid) to authenticated;
grant execute on function public.save_preferences(uuid, text[], boolean, integer) to authenticated;
grant execute on function public.get_my_preferences(uuid) to authenticated;
grant execute on function public.resolve_race(uuid) to authenticated;
