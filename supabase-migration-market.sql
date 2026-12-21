-- LO SPOGLIATOIO · mercato condiviso (migrazione v3)
-- Eseguire una sola volta nel SQL Editor di Supabase.
create table if not exists public.market_offers (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  player_name text not null check (length(trim(player_name)) between 1 and 100),
  offer_type text not null check (offer_type in ('Cerco','Offro','Scambio')),
  details text not null check (length(trim(details)) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists market_offers_league_created_idx
  on public.market_offers(league_id, created_at desc);
alter table public.market_offers enable row level security;
drop policy if exists "market offers read members" on public.market_offers;
create policy "market offers read members" on public.market_offers
for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "market offers insert own team" on public.market_offers;
create policy "market offers insert own team" on public.market_offers
for insert to authenticated with check (
  author_id = auth.uid()
  and public.is_league_member(league_id)
  and exists (
    select 1 from public.teams t
    where t.id = team_id and t.league_id = league_id and t.manager_id = auth.uid()
  )
);
drop policy if exists "market offers delete own" on public.market_offers;
create policy "market offers delete own" on public.market_offers
for delete to authenticated using (
  author_id = auth.uid() and public.is_league_member(league_id)
);
grant select, insert, delete on public.market_offers to authenticated;
