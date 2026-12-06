-- Migration 010_results_fetch, applied to f1gridmasters-2027 on 6 Dec 2026.
-- Fetch race results from Jolpica (the Ergast successor) inside the database.
-- The 2026 bug: the app asked for results by its own round number, but F1
-- renumbered rounds after cancellations. Here every response is checked against
-- the race's date before it is used, so a wrong round can never be accepted.
--
-- Tested live on 6 Dec 2026 against 2026 Qatar and Abu Dhabi:
--   * schedule lookup found Qatar = round 22 and Abu Dhabi = round 23 by date
--   * asking for round 22 for the Abu Dhabi race was refused (date_mismatch)
--   * Rafael Camara (CAM, Haas) was reported as unmapped instead of being dropped
--   * after adding CAM, both races loaded 22 classified finishers as pending
--   * Jolpica's Abu Dhabi order did not yet include Norris's 5 s penalty, which is
--     why results stay pending until the admin confirms them

create extension if not exists pg_net;

create table public.results_fetch (
  id bigint generated always as identity primary key,
  race_id uuid not null references public.races(id) on delete cascade,
  kind text not null check (kind in ('results', 'schedule')),
  request_id bigint,
  requested_at timestamptz not null default now(),
  status text not null default 'requested'
    check (status in ('requested', 'done', 'not_ready', 'date_mismatch', 'unmapped', 'error')),
  note text
);
create index on public.results_fetch (race_id, requested_at desc);
alter table public.results_fetch enable row level security;
revoke all on public.results_fetch from anon, authenticated;

-- Queue an HTTP request for a race. 'schedule' finds the official round by date;
-- 'results' fetches that round's classification.
create or replace function public.request_jolpica(p_race_id uuid, p_kind text)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race public.races%rowtype;
  v_url text;
  v_req bigint;
begin
  if not (public.is_admin() or public.is_system()) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into v_race from public.races where id = p_race_id;
  if not found then raise exception 'unknown_race'; end if;

  if p_kind = 'schedule' then
    v_url := format('https://api.jolpi.ca/ergast/f1/%s/races/?limit=100', v_race.season_id);
  elsif p_kind = 'results' then
    if v_race.official_round is null then raise exception 'no_official_round'; end if;
    v_url := format('https://api.jolpi.ca/ergast/f1/%s/%s/results/?limit=100', v_race.season_id, v_race.official_round);
  else
    raise exception 'bad_kind';
  end if;

  v_req := net.http_get(url := v_url, timeout_milliseconds := 20000);
  insert into public.results_fetch (race_id, kind, request_id) values (p_race_id, p_kind, v_req);
  return v_req;
end;
$$;

-- Turn a Jolpica schedule into official round numbers, matched by race date.
create or replace function public.apply_jolpica_schedule(p_race_id uuid, p_body jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race public.races%rowtype;
  v_round int;
begin
  select * into v_race from public.races where id = p_race_id;
  select (r ->> 'round')::int into v_round
  from jsonb_array_elements(p_body -> 'MRData' -> 'RaceTable' -> 'Races') r
  where (r ->> 'date')::date = (v_race.starts_at at time zone 'UTC')::date
  limit 1;
  if v_round is null then return 'date_mismatch'; end if;
  update public.races set official_round = v_round where id = p_race_id;
  return 'done';
end;
$$;

-- Turn a Jolpica results response into pending results, after checking the date.
create or replace function public.apply_jolpica_results(p_race_id uuid, p_body jsonb, out o_status text, out o_note text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race public.races%rowtype;
  v_r jsonb;
  v_codes text[];
  v_missing text[];
begin
  select * into v_race from public.races where id = p_race_id;
  v_r := p_body -> 'MRData' -> 'RaceTable' -> 'Races' -> 0;
  if v_r is null then o_status := 'not_ready'; return; end if;
  if (v_r ->> 'date')::date <> (v_race.starts_at at time zone 'UTC')::date then
    o_status := 'date_mismatch';
    o_note := format('service returned %s on %s', v_r ->> 'raceName', v_r ->> 'date');
    return;
  end if;

  select array_agg(x ->> 'code' order by (x ->> 'pos')::int),
         array_agg(x ->> 'name' order by (x ->> 'pos')::int) filter (where x ->> 'code' is null
           or not exists (select 1 from public.season_drivers sd
                           where sd.season_id = v_race.season_id and sd.driver_code = x ->> 'code'))
    into v_codes, v_missing
  from (
    select jsonb_build_object('pos', res ->> 'position',
                              'code', res -> 'Driver' ->> 'code',
                              'name', (res -> 'Driver' ->> 'givenName') || ' ' || (res -> 'Driver' ->> 'familyName')) x
    from jsonb_array_elements(v_r -> 'Results') res
  ) t;

  if v_missing is not null then
    o_status := 'unmapped';
    o_note := 'drivers not in this season: ' || array_to_string(v_missing, ', ');
    return;
  end if;

  perform public.set_results(p_race_id, v_codes, 'jolpica');
  o_status := 'done';
  o_note := format('%s classified', array_length(v_codes, 1));
end;
$$;

-- Read finished HTTP responses and apply them.
create or replace function public.process_jolpica_responses()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_f record;
  v_status text;
  v_note text;
  v_done integer := 0;
begin
  if not (public.is_admin() or public.is_system()) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  for v_f in
    select f.id, f.race_id, f.kind, h.status_code, h.content, h.error_msg, h.timed_out
    from public.results_fetch f
    join net._http_response h on h.id = f.request_id
    where f.status = 'requested'
  loop
    begin
      if v_f.timed_out or v_f.status_code is distinct from 200 then
        v_status := 'error';
        v_note := coalesce(v_f.error_msg, 'HTTP ' || v_f.status_code);
      elsif v_f.kind = 'schedule' then
        v_status := public.apply_jolpica_schedule(v_f.race_id, v_f.content::jsonb);
        v_note := null;
      else
        select o_status, o_note into v_status, v_note
        from public.apply_jolpica_results(v_f.race_id, v_f.content::jsonb);
      end if;
    exception when others then
      v_status := 'error'; v_note := sqlerrm;
    end;
    update public.results_fetch set status = v_status, note = v_note where id = v_f.id;
    insert into public.audit_log (actor, action, race_id, payload)
    values ('system', 'jolpica_' || v_f.kind, v_f.race_id, jsonb_build_object('status', v_status, 'note', v_note));
    v_done := v_done + 1;
  end loop;
  return v_done;
end;
$$;

-- Scheduled: apply finished responses, then ask for results for any resolved race
-- that started more than 2 hours ago, at most every 30 minutes per race, giving up
-- after 48 hours so the admin enters it by hand.
create or replace function public.results_tick()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race record;
  v_asked integer := 0;
begin
  if not public.is_system() then raise exception 'not_allowed' using errcode = '42501'; end if;
  perform public.process_jolpica_responses();

  for v_race in
    select r.id, r.official_round from public.races r
    where r.status = 'resolved'
      and r.starts_at + interval '2 hours' <= now()
      and r.starts_at + interval '48 hours' > now()
      and not exists (select 1 from public.results_fetch f
                       where f.race_id = r.id and f.requested_at > now() - interval '30 minutes')
  loop
    perform public.request_jolpica(v_race.id, case when v_race.official_round is null then 'schedule' else 'results' end);
    v_asked := v_asked + 1;
  end loop;
  return v_asked;
end;
$$;

revoke all on function public.request_jolpica(uuid, text) from public, anon;
revoke all on function public.apply_jolpica_schedule(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.apply_jolpica_results(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.process_jolpica_responses() from public, anon;
revoke all on function public.results_tick() from public, anon, authenticated;
grant execute on function public.request_jolpica(uuid, text) to authenticated;
grant execute on function public.process_jolpica_responses() to authenticated;

select cron.schedule('results-tick', '*/15 * * * *', $$select public.results_tick()$$);
