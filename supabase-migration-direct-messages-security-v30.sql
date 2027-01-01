-- LO SPOGLIATOIO · hardening messaggi privati v30
-- Consente al destinatario di aggiornare solo read_at.
-- Il contenuto e i dati dei partecipanti restano immutabili.

begin;

revoke update on table public.direct_messages from authenticated;
grant update (read_at) on table public.direct_messages to authenticated;

commit;
