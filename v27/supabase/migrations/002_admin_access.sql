-- Migration 002_admin_access, applied to f1gridmasters-2027 on 3 Dec 2026.
-- Admin is identified by a verified email (magic-link sign-in), not a client-side password.
drop table public.admins;

create table public.admins (
  email text primary key check (email = lower(email)),
  added_at timestamptz not null default now()
);
alter table public.admins enable row level security;
revoke all on public.admins from anon, authenticated;

insert into public.admins (email) values ('bamfs1976@gmail.com');

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) = false
     and exists (select 1 from public.admins a where a.email = lower(auth.jwt() ->> 'email'));
$$;

-- Internal callers (pg_cron, service role) have no end-user JWT.
-- Superseded by 005_harden_is_system.
create or replace function public.is_system()
returns boolean
language sql
stable
as $$
  select auth.uid() is null and current_user in ('postgres', 'service_role', 'supabase_admin');
$$;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;
revoke all on function public.is_system() from public, anon, authenticated;
