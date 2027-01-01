-- LO SPOGLIATOIO · hardening community v31
-- L'app non modifica post o commenti dopo la pubblicazione.
-- Revoca quindi UPDATE agli utenti autenticati: pubblicazione e cancellazione
-- restano regolate dalle policy RLS già installate.

begin;

revoke update on table public.posts from authenticated;
revoke update on table public.comments from authenticated;

commit;
