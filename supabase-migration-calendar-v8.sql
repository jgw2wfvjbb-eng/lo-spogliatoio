-- LO SPOGLIATOIO · migration v8 — calendario condiviso
-- Eseguire dopo schema v1 e migrazioni v2-v7.
create index if not exists matches_league_round_idx on public.matches(league_id,matchday);
drop policy if exists "matches commissioner insert" on public.matches;
create policy "matches commissioner insert" on public.matches for insert to authenticated
with check (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
) and exists(select 1 from public.teams t where t.id=home_team_id and t.league_id=matches.league_id)
 and exists(select 1 from public.teams t where t.id=away_team_id and t.league_id=matches.league_id));
drop policy if exists "matches commissioner update" on public.matches;
create policy "matches commissioner update" on public.matches for update to authenticated
using (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
))
with check (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
) and exists(select 1 from public.teams t where t.id=home_team_id and t.league_id=matches.league_id)
 and exists(select 1 from public.teams t where t.id=away_team_id and t.league_id=matches.league_id));
drop policy if exists "matches commissioner delete" on public.matches;
create policy "matches commissioner delete" on public.matches for delete to authenticated
using (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
));
grant select,insert,update,delete on public.matches to authenticated;
