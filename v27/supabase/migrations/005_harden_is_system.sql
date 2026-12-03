-- Migration 005_harden_is_system, applied to f1gridmasters-2027 on 3 Dec 2026.
-- Inside SECURITY DEFINER functions current_user is the owner, so check the
-- session user instead: only server-side sessions (pg_cron, dashboard) qualify.
-- API requests always arrive as session user 'authenticator'.
create or replace function public.is_system()
returns boolean
language sql
stable
set search_path = public
as $$
  select auth.uid() is null and session_user in ('postgres', 'supabase_admin');
$$;
revoke all on function public.is_system() from public, anon, authenticated;
