-- LO SPOGLIATOIO · Fix permessi lettura memberships
-- Eseguire una sola volta nel SQL Editor del progetto Supabase.
-- Non modifica né cancella dati: concede SELECT agli utenti autenticati,
-- mentre la policy RLS già prevista limita la lettura alle proprie leghe.

grant select on table public.memberships to authenticated;

drop policy if exists "members read same league" on public.memberships;
create policy "members read same league"
on public.memberships
for select
to authenticated
using (
  public.is_league_member(league_id)
  or user_id = auth.uid()
);
