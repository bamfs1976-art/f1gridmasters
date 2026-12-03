-- Migration 007_results_functions, applied to f1gridmasters-2027 on 3 Dec 2026.
-- Results: stored as pending first (from Jolpica or typed in), then confirmed
-- by the admin with one tap. Confirming completes the race and opens the next one.

create or replace function public.set_results(p_race_id uuid, p_codes text[], p_source text default 'manual')
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race public.races%rowtype;
  v_bad text;
  i integer;
begin
  if not (public.is_admin() or public.is_system()) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_source not in ('manual', 'jolpica') then raise exception 'bad_source'; end if;
  select * into v_race from public.races where id = p_race_id for update;
  if not found then raise exception 'unknown_race'; end if;
  if v_race.status not in ('resolved', 'results_pending') then
    raise exception 'race_not_ready: %', v_race.status;
  end if;
  if coalesce(array_length(p_codes, 1), 0) < 10 then raise exception 'need_top_10'; end if;
  if array_length(p_codes, 1) <> (select count(distinct c) from unnest(p_codes) c) then
    raise exception 'duplicate_driver';
  end if;
  select c into v_bad from unnest(p_codes) c
   where not exists (select 1 from public.season_drivers sd
                      where sd.season_id = v_race.season_id and sd.driver_code = c)
   limit 1;
  if v_bad is not null then raise exception 'unknown_driver: %', v_bad; end if;

  delete from public.results where race_id = p_race_id;
  for i in 1 .. array_length(p_codes, 1) loop
    insert into public.results (race_id, position, driver_code, status, source)
    values (p_race_id, i, p_codes[i], 'pending', p_source);
  end loop;
  update public.races set status = 'results_pending' where id = p_race_id;

  insert into public.audit_log (actor, action, race_id, payload)
  values (case when public.is_system() then 'system' else 'admin:' || lower(auth.jwt() ->> 'email') end,
          'set_results', p_race_id, jsonb_build_object('source', p_source, 'codes', to_jsonb(p_codes)));
  return array_length(p_codes, 1);
end;
$$;

-- Admin: confirm pending results. Scores count from this moment, the race is
-- complete and the next race in the season opens for picks.
create or replace function public.confirm_results(p_race_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race public.races%rowtype;
  v_next uuid;
begin
  if not public.is_admin() then raise exception 'not_admin' using errcode = '42501'; end if;
  select * into v_race from public.races where id = p_race_id for update;
  if not found then raise exception 'unknown_race'; end if;
  if v_race.status <> 'results_pending' then raise exception 'nothing_to_confirm'; end if;

  update public.results set status = 'confirmed' where race_id = p_race_id;
  update public.races set status = 'complete' where id = p_race_id;

  select id into v_next from public.races
   where season_id = v_race.season_id and round_no > v_race.round_no and status = 'upcoming'
   order by round_no limit 1;
  if v_next is not null then
    update public.races set status = 'open' where id = v_next;
  end if;

  insert into public.audit_log (actor, action, race_id, payload)
  values ('admin:' || lower(auth.jwt() ->> 'email'), 'confirm_results', p_race_id,
          jsonb_build_object('next_race', v_next));
  return v_next;
end;
$$;

revoke all on function public.set_results(uuid, text[], text) from public, anon;
revoke all on function public.confirm_results(uuid) from public, anon;
grant execute on function public.set_results(uuid, text[], text) to authenticated;
grant execute on function public.confirm_results(uuid) to authenticated;
