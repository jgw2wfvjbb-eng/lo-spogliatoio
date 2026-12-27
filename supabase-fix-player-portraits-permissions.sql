-- LO SPOGLIATOIO · fix permessi worker figurine
-- Eseguire una sola volta nel SQL Editor del progetto Supabase.
-- Non modifica né cancella dati.

begin;
grant select on table public.player_profiles to service_role;
grant insert, update on table public.player_profiles to service_role;
grant usage on schema public to service_role;

select
  has_table_privilege('service_role', 'public.player_profiles', 'SELECT') as worker_can_read_profiles,
  has_table_privilege('service_role', 'public.player_profiles', 'INSERT') as worker_can_insert_profiles,
  has_table_privilege('service_role', 'public.player_profiles', 'UPDATE') as worker_can_update_profiles;

commit;
