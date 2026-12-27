-- LO SPOGLIATOIO · permessi catalogo giocatori per worker automatico
-- Eseguire una sola volta nel SQL Editor del progetto Supabase.
-- Non modifica né cancella dati.

begin;
grant usage on schema public to service_role;
grant select, insert, update on table public.players to service_role;
grant usage, select on all sequences in schema public to service_role;

select
  has_table_privilege('service_role', 'public.players', 'SELECT') as worker_can_read_players,
  has_table_privilege('service_role', 'public.players', 'INSERT') as worker_can_insert_players,
  has_table_privilege('service_role', 'public.players', 'UPDATE') as worker_can_update_players;

commit;
