-- LO SPOGLIATOIO · hardening decisioni trattative v20
-- Le decisioni vengono effettuate solo tramite RPC; evita aggiornamenti diretti dello status.
begin;

create or replace function public.respond_trade_proposal(p_proposal_id uuid, p_decision text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  uid uuid := auth.uid();
  p public.trade_proposals%rowtype;
begin
  if uid is null then raise exception 'Devi accedere.'; end if;
  if p_decision not in ('rejected','countered') then raise exception 'Decisione non valida.'; end if;
  select * into p from public.trade_proposals where id=p_proposal_id for update;
  if not found then raise exception 'Proposta non trovata.'; end if;
  if p.to_user_id<>uid then raise exception 'Solo il destinatario può rispondere.'; end if;
  if p.status<>'pending' then raise exception 'La proposta non è più in attesa.'; end if;
  if not public.is_league_member(p.league_id) then raise exception 'Non fai più parte della lega.'; end if;
  update public.trade_proposals set status=p_decision,updated_at=now() where id=p.id;
  return jsonb_build_object('success',true,'status',p_decision);
end;
$$;

revoke all on function public.respond_trade_proposal(uuid,text) from public,anon;
grant execute on function public.respond_trade_proposal(uuid,text) to authenticated;
revoke update on public.trade_proposals from authenticated;

commit;
