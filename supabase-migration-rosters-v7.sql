-- LO SPOGLIATOIO · migration v7 — rose condivise
-- Eseguire dopo schema v1 e migrazioni v2-v6.
alter table public.roster_entries alter column player_id drop not null;
alter table public.roster_entries add column if not exists player_name text;
alter table public.roster_entries add column if not exists player_club text;
alter table public.roster_entries add column if not exists player_role text;
alter table public.roster_entries add column if not exists photo_url text;
update public.roster_entries re
set player_name=p.name, player_club=p.club, player_role=p.role, photo_url=p.photo_url
from public.players p where p.id=re.player_id and re.player_name is null;
alter table public.roster_entries alter column player_name set not null;
alter table public.roster_entries add constraint roster_entries_role_check
check (player_role is null or player_role in ('P','D','C','A'));
create index if not exists roster_entries_league_team_idx on public.roster_entries(league_id,team_id);
create or replace function public.is_team_manager(p_team_id uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from public.teams t where t.id=p_team_id and t.manager_id=auth.uid()); $$;
drop policy if exists "roster manager insert own" on public.roster_entries;
create policy "roster manager insert own" on public.roster_entries
for insert to authenticated with check (
  public.is_league_member(league_id) and public.is_team_manager(team_id)
  and exists(select 1 from public.teams t where t.id=team_id and t.league_id=roster_entries.league_id)
);
drop policy if exists "roster manager update own" on public.roster_entries;
create policy "roster manager update own" on public.roster_entries
for update to authenticated using (public.is_team_manager(team_id) and public.is_league_member(league_id))
with check (public.is_team_manager(team_id) and public.is_league_member(league_id)
  and exists(select 1 from public.teams t where t.id=team_id and t.league_id=roster_entries.league_id));
drop policy if exists "roster manager delete own" on public.roster_entries;
create policy "roster manager delete own" on public.roster_entries
for delete to authenticated using (public.is_team_manager(team_id) and public.is_league_member(league_id));
grant select,insert,update,delete on public.roster_entries to authenticated;
revoke all on function public.is_team_manager(uuid) from public,anon;
grant execute on function public.is_team_manager(uuid) to authenticated;
