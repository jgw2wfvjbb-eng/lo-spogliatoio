-- LO SPOGLIATOIO · Player Intelligence v1
-- Adds a safe metadata/profile layer and an automatic queue for new roster players.
-- Idempotent: safe to apply once after the existing v7/v11 migrations.

create table if not exists public.player_profiles (
  player_id uuid primary key references public.players(id) on delete cascade,
  date_of_birth date,
  nationality text,
  height_cm integer check (height_cm is null or height_cm between 120 and 230),
  preferred_foot text check (preferred_foot is null or preferred_foot in ('left','right','both')),
  biography text,
  data_source text,
  data_source_url text,
  reference_photo_url text,
  reference_photo_license text,
  reference_photo_attribution text,
  portrait_url text,
  portrait_status text not null default 'pending'
    check (portrait_status in ('pending','ready','needs_review','unavailable','error')),
  portrait_style_version text not null default 'cartoon-bust-black-green-v1',
  last_enriched_at timestamptz,
  enrichment_error text,
  updated_at timestamptz not null default now()
);

create index if not exists player_profiles_portrait_status_idx
  on public.player_profiles(portrait_status);

alter table public.player_profiles enable row level security;
drop policy if exists "player profiles read authenticated" on public.player_profiles;
create policy "player profiles read authenticated" on public.player_profiles
  for select to authenticated using (true);
drop policy if exists "player profiles admin insert" on public.player_profiles;
create policy "player profiles admin insert" on public.player_profiles
  for insert to authenticated with check (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  );
drop policy if exists "player profiles admin update" on public.player_profiles;
create policy "player profiles admin update" on public.player_profiles
  for update to authenticated using (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  ) with check (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  );
grant select, insert, update on public.player_profiles to authenticated;

create table if not exists public.player_enrichment_queue (
  id uuid primary key default gen_random_uuid(),
  roster_entry_id uuid not null unique references public.roster_entries(id) on delete cascade,
  player_id uuid references public.players(id) on delete set null,
  player_name text not null,
  player_club text,
  player_role text,
  status text not null default 'pending'
    check (status in ('pending','processing','completed','needs_review','error')),
  attempts integer not null default 0 check (attempts >= 0),
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists player_enrichment_queue_status_idx
  on public.player_enrichment_queue(status, created_at);

alter table public.player_enrichment_queue enable row level security;
drop policy if exists "enrichment queue read league members" on public.player_enrichment_queue;
create policy "enrichment queue read league members" on public.player_enrichment_queue
  for select to authenticated using (
    exists (
      select 1 from public.roster_entries re
      where re.id = roster_entry_id and public.is_league_member(re.league_id)
    )
  );
grant select on public.player_enrichment_queue to authenticated;

create or replace function public.enqueue_player_enrichment()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.player_enrichment_queue
    (roster_entry_id, player_id, player_name, player_club, player_role)
  values
    (new.id, new.player_id, new.player_name, new.player_club, new.player_role)
  on conflict (roster_entry_id) do update set
    player_id = excluded.player_id,
    player_name = excluded.player_name,
    player_club = excluded.player_club,
    player_role = excluded.player_role,
    updated_at = now();
  return new;
end;
$$;

drop trigger if exists roster_entry_enqueue_player_enrichment on public.roster_entries;
create trigger roster_entry_enqueue_player_enrichment
after insert or update of player_id, player_name, player_club, player_role
on public.roster_entries
for each row execute function public.enqueue_player_enrichment();

revoke all on function public.enqueue_player_enrichment() from public, anon, authenticated;

-- Worker server-side (GitHub Actions): grants espliciti per il ruolo service_role.
-- RLS resta attiva; service_role la bypassa, ma ha comunque bisogno dei GRANT SQL.
grant usage on schema public to service_role;
grant select, update on public.roster_entries to service_role;
grant select on public.players to service_role;
grant select, insert, update on public.player_profiles to service_role;
grant select, insert, update on public.player_enrichment_queue to service_role;
