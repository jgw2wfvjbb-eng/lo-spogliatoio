-- LO SPOGLIATOIO · fix permessi worker Player Intelligence
-- Eseguire nel SQL Editor di Supabase DOPO la migrazione Player Intelligence v1.
-- Permette al worker GitHub Actions di leggere rose/catalogo e aggiornare la coda e i profili.
-- Non concede accesso anonimo o agli utenti autenticati.
begin;
grant usage on schema public to service_role;
grant select, update on public.roster_entries to service_role;
grant select on public.players to service_role;
grant insert, update on public.player_profiles to service_role;
grant select, insert, update on public.player_enrichment_queue to service_role;
commit;
