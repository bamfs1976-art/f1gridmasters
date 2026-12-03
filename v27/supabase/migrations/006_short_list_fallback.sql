-- Migration 006_short_list_fallback, applied to f1gridmasters-2027 on 3 Dec 2026.
-- A player who submitted but whose whole list is taken gets the highest-rated
-- driver still free, at their own turn. Players who didn't submit still get the
-- lowest-rated driver still free, after everyone else has picked.
-- Tested 3 Dec 2026 in a rolled-back transaction.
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
