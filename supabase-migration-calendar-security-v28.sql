-- LO SPOGLIATOIO · protezione calendario (v28)
-- Eseguire dopo supabase-migration-calendar-v8.sql.
-- Impedisce che una squadra compaia in più di una partita nella stessa giornata,
-- anche se le richieste arrivano contemporaneamente o bypassano l'interfaccia.

begin;

create or replace function public.guard_match_team_schedule()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.home_team_id = new.away_team_id then
    raise exception 'Una squadra non può giocare contro sé stessa.';
  end if;

  -- Verifica l'appartenenza di entrambe le squadre alla lega della partita.
  if not exists (
    select 1 from public.teams t
    where t.id = new.home_team_id
      and t.league_id = new.league_id
  ) or not exists (
    select 1 from public.teams t
    where t.id = new.away_team_id
      and t.league_id = new.league_id
  ) then
    raise exception 'Entrambe le squadre devono appartenere alla lega della partita.';
  end if;

  -- Serializza le modifiche della stessa lega/giornata: evita doppie partite
  -- create nello stesso istante da due richieste concorrenti.
  perform pg_advisory_xact_lock(
    hashtext(new.league_id::text),
    hashtext(new.matchday::text)
  );

  if exists (
    select 1
    from public.matches m
    where m.league_id = new.league_id
      and m.matchday = new.matchday
      and m.id is distinct from new.id
      and (
        new.home_team_id in (m.home_team_id, m.away_team_id)
        or new.away_team_id in (m.home_team_id, m.away_team_id)
      )
  ) then
    raise exception 'Una delle squadre selezionate ha già una partita in questa giornata.';
  end if;

  return new;
end;
$$;

drop trigger if exists matches_guard_team_schedule on public.matches;
create trigger matches_guard_team_schedule
before insert or update of league_id, matchday, home_team_id, away_team_id
on public.matches
for each row execute function public.guard_match_team_schedule();

revoke all on function public.guard_match_team_schedule()
from public, anon, authenticated;

commit;
