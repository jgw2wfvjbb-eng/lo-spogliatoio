-- LO SPOGLIATOIO · MIGRAZIONE v10
-- Voti e fantapunti per singola voce di rosa, incluse rose con giocatori non collegati al catalogo globale.
alter table public.player_match_performances
  alter column player_id drop not null;

alter table public.player_match_performances
  add column if not exists roster_entry_id uuid references public.roster_entries(id) on delete cascade,
  add column if not exists player_name text,
  add column if not exists player_role text;

create unique index if not exists player_match_performances_roster_unique
  on public.player_match_performances(league_id, matchday, roster_entry_id)
  where roster_entry_id is not null;

create index if not exists player_match_performances_round_idx
  on public.player_match_performances(league_id, matchday);

drop policy if exists "performances commissioner insert" on public.player_match_performances;
create policy "performances commissioner insert"
  on public.player_match_performances for insert to authenticated
  with check (
    public.is_league_member(league_id)
    and exists (
      select 1 from public.memberships m
      where m.league_id = player_match_performances.league_id
        and m.user_id = auth.uid()
        and m.status = 'active'
        and m.role = 'commissioner'
    )
  );

drop policy if exists "performances commissioner update" on public.player_match_performances;
create policy "performances commissioner update"
  on public.player_match_performances for update to authenticated
  using (
    exists (
      select 1 from public.memberships m
      where m.league_id = player_match_performances.league_id
        and m.user_id = auth.uid()
        and m.status = 'active'
        and m.role = 'commissioner'
    )
  )
  with check (
    public.is_league_member(league_id)
    and exists (
      select 1 from public.memberships m
      where m.league_id = player_match_performances.league_id
        and m.user_id = auth.uid()
        and m.status = 'active'
        and m.role = 'commissioner'
    )
  );

drop policy if exists "performances commissioner delete" on public.player_match_performances;
create policy "performances commissioner delete"
  on public.player_match_performances for delete to authenticated
  using (
    exists (
      select 1 from public.memberships m
      where m.league_id = player_match_performances.league_id
        and m.user_id = auth.uid()
        and m.status = 'active'
        and m.role = 'commissioner'
    )
  );

grant select, insert, update, delete on public.player_match_performances to authenticated;
