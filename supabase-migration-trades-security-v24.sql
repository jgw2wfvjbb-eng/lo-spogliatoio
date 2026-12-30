-- LO SPOGLIATOIO · hardening sicurezza trattative (v24)
-- Eseguire dopo le migrazioni trades v15 e v19-v22.
-- Aggiunge controlli lato database senza cambiare il flusso legittimo di accettazione/controproposta.

begin;

-- Un trasferimento può essere finalizzato soltanto se entrambi i presidenti
-- risultano ancora membri attivi della stessa lega e mantengono le squadre.
create or replace function public.guard_trade_acceptance()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.status is distinct from new.status and new.status = 'accepted' then
    if not exists (
      select 1
      from public.memberships m
      where m.league_id = new.league_id
        and m.user_id = new.from_user_id
        and m.team_id = new.from_team_id
        and m.status = 'active'
    ) then
      raise exception 'Il presidente mittente non è più attivo nella lega con questa squadra.';
    end if;

    if not exists (
      select 1
      from public.memberships m
      where m.league_id = new.league_id
        and m.user_id = new.to_user_id
        and m.team_id = new.to_team_id
        and m.status = 'active'
    ) then
      raise exception 'Il presidente destinatario non è più attivo nella lega con questa squadra.';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trade_proposals_guard_acceptance on public.trade_proposals;
create trigger trade_proposals_guard_acceptance
before update of status on public.trade_proposals
for each row execute function public.guard_trade_acceptance();

revoke all on function public.guard_trade_acceptance() from public, anon, authenticated;

-- Una controproposta deve essere figlia della proposta appena chiusa come
-- "countered", con squadre e presidenti invertiti. La funzione RPC v21 rispetta
-- già questo ordine; la regola impedisce inserimenti incoerenti via API diretta.
create or replace function public.guard_trade_counterproposal_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  parent public.trade_proposals%rowtype;
begin
  if new.parent_id is null then
    return new;
  end if;

  select * into parent
  from public.trade_proposals
  where id = new.parent_id
  for key share;

  if not found then
    raise exception 'Proposta originale non trovata.';
  end if;

  if parent.status <> 'countered'
     or parent.league_id <> new.league_id
     or parent.from_user_id <> new.to_user_id
     or parent.to_user_id <> new.from_user_id
     or parent.from_team_id <> new.to_team_id
     or parent.to_team_id <> new.from_team_id then
    raise exception 'La controproposta non corrisponde alla trattativa originale.';
  end if;

  return new;
end;
$$;

drop trigger if exists trade_proposals_guard_counterproposal on public.trade_proposals;
create trigger trade_proposals_guard_counterproposal
before insert on public.trade_proposals
for each row execute function public.guard_trade_counterproposal_insert();

revoke all on function public.guard_trade_counterproposal_insert() from public, anon, authenticated;

commit;
