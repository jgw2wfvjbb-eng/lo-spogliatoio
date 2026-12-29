-- LO SPOGLIATOIO · trasferimenti effettivi tra rose (v19)
-- La funzione esegue tutto in un'unica transazione e non usa mai i crediti d'asta:
-- i crediti non sono ancora modellati in modo affidabile per squadra.
begin;

create or replace function public.complete_trade_proposal(p_proposal_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  uid uuid := auth.uid();
  p public.trade_proposals%rowtype;
  offered public.roster_entries%rowtype;
  requested public.roster_entries%rowtype;
  n integer;
begin
  if uid is null then raise exception 'Devi accedere per completare lo scambio.'; end if;

  select * into p
  from public.trade_proposals
  where id=p_proposal_id
  for update;

  if not found then raise exception 'Proposta non trovata.'; end if;
  if p.status <> 'pending' then raise exception 'Questa proposta non è più in attesa.'; end if;
  if p.to_user_id <> uid then raise exception 'Solo il presidente destinatario può accettare.'; end if;
  if p.from_user_id = p.to_user_id or p.from_team_id = p.to_team_id then
    raise exception 'Scambio tra squadre non valido.';
  end if;
  if not public.is_league_member(p.league_id) then raise exception 'Non fai più parte di questa lega.'; end if;
  if not exists(select 1 from public.teams t where t.id=p.from_team_id and t.league_id=p.league_id and t.manager_id=p.from_user_id) then
    raise exception 'La squadra che offre non appartiene più al mittente.';
  end if;
  if not exists(select 1 from public.teams t where t.id=p.to_team_id and t.league_id=p.league_id and t.manager_id=p.to_user_id) then
    raise exception 'La squadra destinataria non appartiene più al destinatario.';
  end if;
  if p.credits_offered <> 0 then
    raise exception 'Gli scambi con crediti sono temporaneamente disabilitati: il saldo delle aste non è ancora gestito in modo sicuro.';
  end if;

  select count(*) into n from public.roster_entries
    where league_id=p.league_id and team_id=p.from_team_id
      and lower(trim(player_name))=lower(trim(p.player_offered));
  if n <> 1 then raise exception 'Il giocatore offerto non è presente una sola volta nella rosa del mittente.'; end if;
  select * into offered from public.roster_entries
    where league_id=p.league_id and team_id=p.from_team_id
      and lower(trim(player_name))=lower(trim(p.player_offered))
    for update;
  if not found then raise exception 'Il giocatore offerto non è più nella rosa del mittente.'; end if;

  select count(*) into n from public.roster_entries
    where league_id=p.league_id and team_id=p.to_team_id
      and lower(trim(player_name))=lower(trim(p.player_requested));
  if n <> 1 then raise exception 'Il giocatore richiesto non è presente una sola volta nella rosa del destinatario.'; end if;
  select * into requested from public.roster_entries
    where league_id=p.league_id and team_id=p.to_team_id
      and lower(trim(player_name))=lower(trim(p.player_requested))
    for update;
  if not found then raise exception 'Il giocatore richiesto non è più nella rosa del destinatario.'; end if;

  if exists(select 1 from public.roster_entries
    where league_id=p.league_id and team_id=p.to_team_id
      and lower(trim(player_name))=lower(trim(offered.player_name))) then
    raise exception 'La squadra destinataria possiede già il giocatore offerto.';
  end if;
  if exists(select 1 from public.roster_entries
    where league_id=p.league_id and team_id=p.from_team_id
      and lower(trim(player_name))=lower(trim(requested.player_name))) then
    raise exception 'La squadra mittente possiede già il giocatore richiesto.';
  end if;

  -- Non spostare giocatori già inseriti in formazioni inviate per giornate ancora programmate.
  if exists(
    select 1
    from public.lineups l
    join public.matches m on m.league_id=l.league_id and m.matchday=l.matchday
      and (m.home_team_id=l.team_id or m.away_team_id=l.team_id)
    where l.league_id=p.league_id
      and l.team_id in (p.from_team_id,p.to_team_id)
      and l.submitted_at is not null
      and m.status='scheduled'
      and (
        coalesce(l.lineup->'starters','[]'::jsonb) ? offered.id::text
        or coalesce(l.lineup->'bench','[]'::jsonb) ? offered.id::text
        or coalesce(l.lineup->'starters','[]'::jsonb) ? requested.id::text
        or coalesce(l.lineup->'bench','[]'::jsonb) ? requested.id::text
      )
  ) then
    raise exception 'Uno dei giocatori è già in una formazione inviata per una giornata programmata. Modificate prima la formazione.';
  end if;

  update public.roster_entries set team_id=p.to_team_id where id=offered.id;
  update public.roster_entries set team_id=p.from_team_id where id=requested.id;
  update public.trade_proposals set status='accepted',updated_at=now() where id=p.id;

  return jsonb_build_object(
    'success',true,
    'proposal_id',p.id,
    'from_team_id',p.from_team_id,
    'to_team_id',p.to_team_id,
    'player_from',offered.player_name,
    'player_to',requested.player_name
  );
end;
$$;

revoke all on function public.complete_trade_proposal(uuid) from public, anon;
grant execute on function public.complete_trade_proposal(uuid) to authenticated;

commit;
