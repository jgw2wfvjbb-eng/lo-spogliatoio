-- LO SPOGLIATOIO · profilo e identità squadra (migrazione v2)
-- Eseguire una sola volta nel SQL Editor di Supabase.
alter table public.profiles add column if not exists phone text;
alter table public.teams add column if not exists primary_color text not null default '#00e676';
alter table public.teams add column if not exists secondary_color text not null default '#0b7a3b';
alter table public.teams add column if not exists kit_style text not null default 'plain';
alter table public.teams drop constraint if exists teams_kit_style_check;
alter table public.teams add constraint teams_kit_style_check check (kit_style in ('plain','stripes','halves'));
grant select, update on public.profiles to authenticated;
grant select, update on public.teams to authenticated;
drop policy if exists "teams manager update own" on public.teams;
create policy "teams manager update own" on public.teams
for update to authenticated
using (manager_id = auth.uid() and public.is_league_member(league_id))
with check (manager_id = auth.uid() and public.is_league_member(league_id));
