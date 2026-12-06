-- Races can be provisional (e.g. Istanbul 2027) and can carry placeholder start
-- times until Jolpica publishes the official schedule.
alter table public.races
  add column provisional boolean not null default false,
  add column time_confirmed boolean not null default false;

-- Thursday 21:00 UK time before a race, from the race's UTC start.
create or replace function public.default_deadline(p_starts_at timestamptz)
returns timestamptz
language sql
immutable
set search_path = public
as $$
  select ((d - (((extract(isodow from d)::int - 4) + 7) % 7) * interval '1 day')::date + time '21:00')
         at time zone 'Europe/London'
  from (select (p_starts_at at time zone 'Europe/London')::date as d) x;
$$;

-- The schedule lookup now also sets the exact start time (and so the deadline)
-- the first time the official schedule is seen.
create or replace function public.apply_jolpica_schedule(p_race_id uuid, p_body jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race public.races%rowtype;
  v_r jsonb;
  v_start timestamptz;
begin
  select * into v_race from public.races where id = p_race_id;
  select r into v_r
  from jsonb_array_elements(p_body -> 'MRData' -> 'RaceTable' -> 'Races') r
  where (r ->> 'date')::date = (v_race.starts_at at time zone 'UTC')::date
  limit 1;
  if v_r is null then return 'date_mismatch'; end if;

  update public.races set official_round = (v_r ->> 'round')::int where id = p_race_id;
  if not v_race.time_confirmed and v_r ? 'time' then
    v_start := ((v_r ->> 'date') || ' ' || (v_r ->> 'time'))::timestamptz;
    update public.races
       set starts_at = v_start,
           deadline_at = case when status in ('upcoming', 'open') then public.default_deadline(v_start) else deadline_at end,
           time_confirmed = true
     where id = p_race_id;
  end if;
  return 'done';
end;
$$;

revoke all on function public.apply_jolpica_schedule(uuid, jsonb) from public, anon, authenticated;
