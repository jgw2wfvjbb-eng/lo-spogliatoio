-- LO SPOGLIATOIO · hardening notifiche v29
-- I destinatari possono aggiornare soltanto la data di lettura.
-- Impedisce di alterare contenuto, autore, destinatario, lega o tipo evento.

begin;

revoke update on table public.notifications from authenticated;
grant update (read_at) on table public.notifications to authenticated;

commit;
