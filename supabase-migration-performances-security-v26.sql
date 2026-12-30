-- LO SPOGLIATOIO · hardening voti per lega (v26)
-- Eseguire dopo supabase-migration-scores-v10.sql.
-- Impedisce di associare una prestazione locale a una voce di rosa di un'altra lega.

begin;

create or replace function public.guard_league_performance_roster()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  roster_league_id uuid;
  roster_player_id uuid;
  roster_role text;
begin
  if new.roster_entry_id is null then
    return new;
  end if;

  select re.league_id, re.player_id, re.player_role
    into roster_league_id, roster_player_id, roster_role
  from public.roster_entries re
  where re.id = new.roster_entry_id;

  if not found then
    raise exception 'La voce di rosa collegata alla prestazione non esiste.';
  end if;

  if roster_league_id <> new.league_id then
    raise exception 'La prestazione e la voce di rosa devono appartenere alla stessa lega.';
  end if;

  if new.player_id is not null and roster_player_id is not null
     and new.player_id <> roster_player_id then
    raise exception 'Il giocatore della prestazione non corrisponde alla voce di rosa selezionata.';
  end if;

  if new.player_role is not null and roster_role is not null
     and new.player_role <> roster_role then
    raise exception 'Il ruolo della prestazione non corrisponde alla voce di rosa.';
  end if;

  return new;
end;
$$;

drop trigger if exists player_match_performances_guard_roster
on public.player_match_performances;

create trigger player_match_performances_guard_roster
before insert or update of league_id, roster_entry_id, player_id, player_role
on public.player_match_performances
for each row execute function public.guard_league_performance_roster();

revoke all on function public.guard_league_performance_roster()
from public, anon, authenticated;

commit;
