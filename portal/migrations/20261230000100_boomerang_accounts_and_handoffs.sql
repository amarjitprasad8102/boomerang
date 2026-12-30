create table public.admin_users (
  user_id text primary key,
  added_at timestamptz not null default now()
);
alter table public.admin_users enable row level security;
create policy "admin_users_select_self" on public.admin_users for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.admin_users to authenticated;

create table public.profiles (
  id text primary key default auth.uid(),
  email text not null,
  display_name text not null default '',
  created_at timestamptz not null default now(),
  last_seen_at timestamptz
);
create index profiles_created_at_idx on public.profiles (created_at desc);
alter table public.profiles enable row level security;
create policy "profile_select_self_or_admin" on public.profiles for select to authenticated
  using (id = (select auth.uid()) or exists (select 1 from public.admin_users a where a.user_id = (select auth.uid())));
create policy "profile_insert_self" on public.profiles for insert to authenticated
  with check (id = (select auth.uid()) and email = (select auth.email()));
create policy "profile_update_self_or_admin" on public.profiles for update to authenticated
  using (id = (select auth.uid()) or exists (select 1 from public.admin_users a where a.user_id = (select auth.uid())))
  with check (id = (select auth.uid()) or exists (select 1 from public.admin_users a where a.user_id = (select auth.uid())));
grant select, insert on public.profiles to authenticated;
grant update (display_name, last_seen_at) on public.profiles to authenticated;

create table public.download_events (
  id bigint generated always as identity primary key,
  owner_id text not null default auth.uid(),
  artifact text not null,
  created_at timestamptz not null default now()
);
create index download_events_owner_created_idx on public.download_events (owner_id, created_at desc);
alter table public.download_events enable row level security;
create policy "download_select_self_or_admin" on public.download_events for select to authenticated
  using (owner_id = (select auth.uid()) or exists (select 1 from public.admin_users a where a.user_id = (select auth.uid())));
create policy "download_insert_self" on public.download_events for insert to authenticated
  with check (owner_id = (select auth.uid()));
grant select on public.download_events to authenticated;
grant insert (artifact) on public.download_events to authenticated;

create table public.app_handoffs (
  id bigint generated always as identity primary key,
  owner_id text not null default auth.uid(),
  code_hash text not null unique,
  expires_at timestamptz not null default (now() + interval '5 minutes'),
  redeemed_at timestamptz,
  created_at timestamptz not null default now()
);
create index app_handoffs_expiry_idx on public.app_handoffs (expires_at);
alter table public.app_handoffs enable row level security;
create policy "handoff_insert_self" on public.app_handoffs for insert to authenticated
  with check (owner_id = (select auth.uid()));
grant insert (code_hash) on public.app_handoffs to authenticated;

create function public.redeem_app_handoff(p_code_hash text)
returns table (user_id text)
language sql
security definer
set search_path = ''
as $$
  update public.app_handoffs h
     set redeemed_at = now()
   where h.code_hash = p_code_hash
     and h.redeemed_at is null
     and h.expires_at > now()
  returning h.owner_id as user_id
$$;
revoke all on function public.redeem_app_handoff(text) from public;
grant execute on function public.redeem_app_handoff(text) to anon, authenticated;
