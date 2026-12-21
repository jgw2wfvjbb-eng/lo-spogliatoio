-- LO SPOGLIATOIO · migration v9 — formazioni condivise
-- Eseguire dopo schema v1 e migrazioni v2-v8.
create index if not exists lineups_league_round_idx on public.lineups(league_id,matchday);
drop policy if exists "lineups manager insert own" on public.lineups;
create policy "lineups manager insert own" on public.lineups for insert to authenticated
with check (public.is_league_member(league_id) and public.is_team_manager(team_id)
 and exists(select 1 from public.teams t where t.id=team_id and t.league_id=lineups.league_id));
drop policy if exists "lineups manager update own" on public.lineups;
create policy "lineups manager update own" on public.lineups for update to authenticated
using (public.is_league_member(league_id) and public.is_team_manager(team_id))
with check (public.is_league_member(league_id) and public.is_team_manager(team_id)
 and exists(select 1 from public.teams t where t.id=team_id and t.league_id=lineups.league_id));
drop policy if exists "lineups manager delete own" on public.lineups;
create policy "lineups manager delete own" on public.lineups for delete to authenticated
using (public.is_league_member(league_id) and public.is_team_manager(team_id));
grant select,insert,update,delete on public.lineups to authenticated;
