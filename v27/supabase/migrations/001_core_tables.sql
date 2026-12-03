-- Migration 001_core_tables, applied to f1gridmasters-2027 (hvmowagjznrgbkhwzcuy) on 3 Dec 2026.
-- F1 Grid Masters 2027: core tables. Every table has RLS on and no policies,
-- so nothing is readable or writable by anon/authenticated until RPCs are added.

create table public.seasons (
  id smallint primary key,                       -- the year, e.g. 2027
  status text not null default 'setup' check (status in ('setup','active','archived')),
  rules jsonb not null default jsonb_build_object(
    'points', jsonb_build_array(10,9,8,7,6,5,4,3,2,1),
    'sprints_scored', false,
    'rotation', 'snake',
    'no_submit', 'lowest_ranked_available',
    'deadline_rule', 'thursday_2100_europe_london'),
  created_at timestamptz not null default now()
);

create table public.drivers (
  code text primary key check (code ~ '^[A-Z]{3}$'),
  first_name text not null,
  last_name text not null
);

create table public.season_drivers (
  season_id smallint not null references public.seasons(id),
  driver_code text not null references public.drivers(code),
  team text not null,
  active boolean not null default true,
  primary key (season_id, driver_code)
);

create table public.players (
  id uuid primary key default gen_random_uuid(),
  display_name text not null unique,
  created_at timestamptz not null default now()
);

create table public.season_players (
  season_id smallint not null references public.seasons(id),
  player_id uuid not null references public.players(id),
  base_position smallint not null check (base_position >= 1),
  primary key (season_id, player_id),
  unique (season_id, base_position)
);

create table public.races (
  id uuid primary key default gen_random_uuid(),
  season_id smallint not null references public.seasons(id),
  round_no smallint not null,                    -- running order in the game
  official_round smallint,                       -- F1 / Jolpica round number
  legacy_key text,                               -- 2026 import only, e.g. 'r4'
  name text not null,
  country text,
  circuit text,
  starts_at timestamptz not null,
  deadline_at timestamptz not null,
  status text not null default 'upcoming'
    check (status in ('upcoming','open','resolved','revealed','results_pending','complete','cancelled')),
  created_at timestamptz not null default now(),
  unique (season_id, round_no)
);

create table public.preferences (
  race_id uuid not null references public.races(id) on delete cascade,
  player_id uuid not null references public.players(id),
  ranked_codes text[] not null default '{}',
  submitted_at timestamptz,                      -- null = draft saved, not submitted
  updated_at timestamptz not null default now(),
  version integer not null default 1,
  primary key (race_id, player_id)
);

create table public.picks (
  race_id uuid not null references public.races(id) on delete cascade,
  player_id uuid not null references public.players(id),
  driver_code text not null references public.drivers(code),
  pick_slot smallint not null,                   -- position in this race's draft order
  choice_no smallint,                            -- which of the player's choices they got; null for fallback
  source text not null check (source in ('draft','fallback','admin')),
  created_at timestamptz not null default now(),
  primary key (race_id, player_id),
  unique (race_id, driver_code),
  unique (race_id, pick_slot)
);

create table public.results (
  race_id uuid not null references public.races(id) on delete cascade,
  position smallint not null check (position between 1 and 30),
  driver_code text not null references public.drivers(code),
  status text not null default 'pending' check (status in ('pending','confirmed')),
  source text not null check (source in ('jolpica','manual','import')),
  primary key (race_id, position),
  unique (race_id, driver_code)
);

-- Form ratings snapshot per race, used for the no-submit fallback
-- (lowest-ranked driver still available).
create table public.driver_form (
  race_id uuid not null references public.races(id) on delete cascade,
  driver_code text not null references public.drivers(code),
  rating numeric not null,
  primary key (race_id, driver_code)
);

-- Passwordless player access: a personal link token (stored hashed),
-- claimed by a device that is signed in anonymously.
create table public.player_links (
  id uuid primary key default gen_random_uuid(),
  player_id uuid not null references public.players(id),
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);

create table public.player_devices (
  auth_uid uuid primary key,
  player_id uuid not null references public.players(id),
  link_id uuid not null references public.player_links(id),
  claimed_at timestamptz not null default now()
);

create table public.admins (
  auth_uid uuid primary key,
  email text not null unique
);

create table public.audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor text not null,                           -- 'system', 'admin:<email>' or 'player:<name>'
  action text not null,
  race_id uuid references public.races(id),
  player_id uuid references public.players(id),
  payload jsonb not null default '{}'::jsonb
);

create index on public.races (season_id, starts_at);
create index on public.audit_log (race_id, at desc);
create index on public.audit_log (player_id, at desc);

-- Lock everything down: RLS on, no policies, no direct grants.
do $$
declare t text;
begin
  foreach t in array array['seasons','drivers','season_drivers','players','season_players','races',
    'preferences','picks','results','driver_form','player_links','player_devices','admins','audit_log']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

-- Standings: points per pick come from the season's rules, sprints are not stored.
create view public.standings with (security_invoker = true) as
select r.season_id,
       p.player_id,
       sum(coalesce((s.rules->'points'->>(res.position - 1))::int, 0)) filter (where res.status = 'confirmed') as points,
       count(*) filter (where res.status = 'confirmed' and res.position <= jsonb_array_length(s.rules->'points')) as scoring_races
from public.picks p
join public.races r on r.id = p.race_id
join public.seasons s on s.id = r.season_id
left join public.results res on res.race_id = p.race_id and res.driver_code = p.driver_code
group by r.season_id, p.player_id;

revoke all on public.standings from anon, authenticated;
