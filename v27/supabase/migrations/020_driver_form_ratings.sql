-- Migration 020_driver_form_ratings (rehearsed and rolled back 31 Dec 2026, not yet applied): fill driver_form, which nothing did before, so
-- the auto pick in resolve_race fell back to alphabetical order.
-- Rating = average points over the last five confirmed races (the number Home shows).
-- Ties are split by total points over the last 24 confirmed races, scaled so it can
-- never outweigh the five-race average (smallest step 0.2, largest tie-break 0.024).
-- Drivers still level (no points in either) go in code order.
-- The snapshot is taken as the race is resolved, so it covers any late driver change
-- and leaves a record of the ratings each auto pick used.
create or replace function public.snapshot_driver_form(p_race_id uuid)
returns void
language sql
volatile
security definer
set search_path = public
as $$
  with race as (select r.id, r.season_id, s.rules -> 'points' as pts
                from public.races r join public.seasons s on s.id = r.season_id where r.id = p_race_id),
  recent as (
    select ra.id, row_number() over (order by ra.starts_at desc) as n
    from public.races ra
    where ra.status = 'complete' and ra.id <> p_race_id
      and exists (select 1 from public.results x where x.race_id = ra.id and x.status = 'confirmed')
    order by ra.starts_at desc limit 24
  )
  insert into public.driver_form (race_id, driver_code, rating)
  select race.id, sd.driver_code,
         coalesce(sum(coalesce((race.pts ->> (res.position - 1))::int, 0)) filter (where recent.n <= 5), 0)
           / greatest(1, (select count(*) from recent where n <= 5))::numeric
         + coalesce(sum(coalesce((race.pts ->> (res.position - 1))::int, 0)), 0) / 10000.0
  from race
  join public.season_drivers sd on sd.season_id = race.season_id and sd.active
  left join recent on true
  left join public.results res on res.race_id = recent.id and res.driver_code = sd.driver_code and res.status = 'confirmed'
  group by race.id, sd.driver_code
  on conflict (race_id, driver_code) do update set rating = excluded.rating;
$$;
revoke all on function public.snapshot_driver_form(uuid) from public, anon, authenticated;

-- resolve_race is unchanged from migration 006 apart from the snapshot line.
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
  v_short integer := 0;
  i integer;
  v_count integer := 0;
begin
  if not (public.is_admin() or public.is_system()) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into v_race from public.races where id = p_race_id for update;
  if not found then raise exception 'unknown_race'; end if;
  if v_race.status <> 'open' then return 0; end if;   -- already resolved: do nothing
  perform public.snapshot_driver_form(p_race_id);     -- ratings for the auto picks below

  for v_slot in select * from public.draft_order(p_race_id) loop
    v_codes := null; v_code := null; v_choice := null;
    select pr.ranked_codes into v_codes from public.preferences pr
     where pr.race_id = p_race_id and pr.player_id = v_slot.player_id and pr.submitted_at is not null;

    if v_codes is null then
      -- no submission: picks after everyone else
      v_pending := v_pending || v_slot.player_id;
      v_slots := v_slots || v_slot.pick_slot;
      continue;
    end if;

    for i in 1 .. coalesce(array_length(v_codes, 1), 0) loop
      if not exists (select 1 from public.picks pk where pk.race_id = p_race_id and pk.driver_code = v_codes[i])
         and exists (select 1 from public.season_drivers sd
                      where sd.season_id = v_race.season_id and sd.driver_code = v_codes[i] and sd.active) then
        v_code := v_codes[i]; v_choice := i; exit;
      end if;
    end loop;

    if v_code is null then
      -- submitted, but the whole list is taken: highest-rated driver still free
      select sd.driver_code into v_code
      from public.season_drivers sd
      left join public.driver_form f on f.race_id = p_race_id and f.driver_code = sd.driver_code
      where sd.season_id = v_race.season_id and sd.active
        and not exists (select 1 from public.picks pk where pk.race_id = p_race_id and pk.driver_code = sd.driver_code)
      order by coalesce(f.rating, -1e9) desc, sd.driver_code
      limit 1;
      insert into public.picks (race_id, player_id, driver_code, pick_slot, choice_no, source)
      values (p_race_id, v_slot.player_id, v_code, v_slot.pick_slot, null, 'fallback');
      v_short := v_short + 1;
    else
      insert into public.picks (race_id, player_id, driver_code, pick_slot, choice_no, source)
      values (p_race_id, v_slot.player_id, v_code, v_slot.pick_slot, v_choice, 'draft');
    end if;
    v_count := v_count + 1;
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
          'resolve_race', p_race_id,
          jsonb_build_object('picks', v_count, 'short_list', v_short,
                             'no_submission', coalesce(array_length(v_pending, 1), 0)));
  return v_count;
end;
$$;

revoke all on function public.resolve_race(uuid) from public, anon;
grant execute on function public.resolve_race(uuid) to authenticated;
