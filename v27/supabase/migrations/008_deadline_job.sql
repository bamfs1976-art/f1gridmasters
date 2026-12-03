-- Migration 008_deadline_job, applied to f1gridmasters-2027 on 3 Dec 2026.
-- Resolve every open race whose deadline has passed. Runs on the server every
-- 5 minutes, so nothing depends on anyone having the app open. resolve_race
-- does nothing for a race that is already resolved, so overlapping runs are safe.
create extension if not exists pg_cron;

create or replace function public.resolve_due_races()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_race record;
  v_done integer := 0;
begin
  if not public.is_system() then raise exception 'not_allowed' using errcode = '42501'; end if;
  for v_race in select id from public.races where status = 'open' and deadline_at <= now() order by deadline_at loop
    perform public.resolve_race(v_race.id);
    v_done := v_done + 1;
  end loop;
  return v_done;
end;
$$;

revoke all on function public.resolve_due_races() from public, anon, authenticated;

select cron.schedule('resolve-due-races', '*/5 * * * *', $$select public.resolve_due_races()$$);
