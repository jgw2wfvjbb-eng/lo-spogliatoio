-- LO SPOGLIATOIO · notifiche messaggi trattative v22
begin;

create or replace function public.notify_trade_message()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  p public.trade_proposals%rowtype;
  recipient uuid;
begin
  select * into p
  from public.trade_proposals
  where id=new.proposal_id and league_id=new.league_id;

  if not found then
    raise exception 'Trattativa non trovata.';
  end if;
  if new.author_id=p.from_user_id then
    recipient := p.to_user_id;
  elsif new.author_id=p.to_user_id then
    recipient := p.from_user_id;
  else
    raise exception 'Autore non autorizzato per questa trattativa.';
  end if;

  insert into public.notifications(
    league_id,recipient_id,actor_id,event_type,entity_id,message
  ) values (
    new.league_id,recipient,new.author_id,'trade',p.id,
    'Hai ricevuto un nuovo messaggio in una trattativa'
  );
  return new;
end;
$$;

drop trigger if exists trade_message_notify on public.trade_messages;
create trigger trade_message_notify
after insert on public.trade_messages
for each row execute function public.notify_trade_message();

revoke all on function public.notify_trade_message() from public,anon,authenticated;

commit;
