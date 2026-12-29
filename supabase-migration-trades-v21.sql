-- LO SPOGLIATOIO · controproposte atomiche v21
begin;

create or replace function public.create_trade_counterproposal(
  p_proposal_id uuid,
  p_player_offered text,
  p_player_requested text,
  p_message text default null
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  uid uuid := auth.uid();
  original public.trade_proposals%rowtype;
  own_team public.teams%rowtype;
  new_id uuid;
begin
  if uid is null then raise exception 'Devi accedere.'; end if;
  if length(trim(coalesce(p_player_offered,''))) not between 1 and 100
     or length(trim(coalesce(p_player_requested,''))) not between 1 and 100 then
    raise exception 'Inserisci entrambi i calciatori.';
  end if;
  if length(trim(coalesce(p_message,'')))>1000 then raise exception 'Messaggio troppo lungo.'; end if;

  select * into original from public.trade_proposals where id=p_proposal_id for update;
  if not found then raise exception 'Proposta non trovata.'; end if;
  if original.to_user_id<>uid then raise exception 'Solo il destinatario può controproporre.'; end if;
  if original.status<>'pending' then raise exception 'La proposta non è più in attesa.'; end if;
  if not public.is_league_member(original.league_id) then raise exception 'Non fai più parte della lega.'; end if;

  select * into own_team from public.teams
    where id=original.to_team_id and league_id=original.league_id and manager_id=uid;
  if not found then raise exception 'La tua squadra non risulta più associata alla lega.'; end if;

  if not exists(select 1 from public.roster_entries
    where league_id=original.league_id and team_id=original.to_team_id
      and lower(trim(player_name))=lower(trim(p_player_offered))) then
    raise exception 'Il giocatore che offri non è nella tua rosa.';
  end if;
  if not exists(select 1 from public.roster_entries
    where league_id=original.league_id and team_id=original.from_team_id
      and lower(trim(player_name))=lower(trim(p_player_requested))) then
    raise exception 'Il giocatore richiesto non è nella rosa avversaria.';
  end if;

  update public.trade_proposals set status='countered',updated_at=now() where id=original.id;
  insert into public.trade_proposals(
    league_id,from_user_id,to_user_id,from_team_id,to_team_id,
    player_offered,player_requested,credits_offered,message,parent_id
  ) values (
    original.league_id,uid,original.from_user_id,original.to_team_id,original.from_team_id,
    trim(p_player_offered),trim(p_player_requested),0,nullif(trim(coalesce(p_message,'')),''),original.id
  ) returning id into new_id;
  return new_id;
end;
$$;

revoke all on function public.create_trade_counterproposal(uuid,text,text,text) from public,anon;
grant execute on function public.create_trade_counterproposal(uuid,text,text,text) to authenticated;

commit;
