-- LO SPOGLIATOIO · riparazione permessi lettura leghe
-- Eseguire una sola volta nel SQL Editor del progetto Supabase.
-- Non modifica né cancella dati. Le policy RLS continuano a limitare
-- le righe visibili agli utenti autenticati.

begin;

grant select on table public.memberships to authenticated;
grant select on table public.leagues to authenticated;

drop policy if exists "members read same league" on public.memberships;
create policy "members read same league"
on public.memberships
for select
to authenticated
using (
  public.is_league_member(league_id)
  or user_id = auth.uid()
);

select
  has_table_privilege('authenticated', 'public.memberships', 'SELECT') as memberships_select,
  has_table_privilege('authenticated', 'public.leagues', 'SELECT') as leagues_select;

commit;
