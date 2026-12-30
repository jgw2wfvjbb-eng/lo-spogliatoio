-- LO SPOGLIATOIO · hardening formazioni (v25)
-- Eseguire dopo supabase-migration-lineups-v9.sql e supabase-migration-rosters-v7.sql.
-- Valida lato database titolari, panchina, modulo e appartenenza dei giocatori alla rosa.

begin;

create or replace function public.guard_lineup_payload()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  starters jsonb;
  bench jsonb;
  item jsonb;
  entry_id uuid;
  entry_role text;
  seen_ids uuid[] := '{}';
  starter_count integer := 0;
  bench_count integer := 0;
  role_p integer := 0;
  role_d integer := 0;
  role_c integer := 0;
  role_a integer := 0;
  expected_d integer;
  expected_c integer;
  expected_a integer;
begin
  if new.formation not in ('4-3-3','3-4-3','3-5-2','4-4-2','4-5-1','5-3-2','5-4-1') then
    raise exception 'Modulo non valido.';
  end if;

  if jsonb_typeof(new.lineup) <> 'object'
     or jsonb_typeof(new.lineup->'starters') <> 'array'
     or jsonb_typeof(new.lineup->'bench') <> 'array' then
    raise exception 'La formazione deve contenere gli array titolari e panchina.';
  end if;

  starters := new.lineup->'starters';
  bench := new.lineup->'bench';

  if jsonb_array_length(starters) <> 11 then
    raise exception 'La formazione deve contenere esattamente 11 titolari.';
  end if;

  if jsonb_array_length(bench) > 15 then
    raise exception 'La panchina non può superare 15 giocatori.';
  end if;

  expected_d := split_part(new.formation, '-', 1)::integer;
  expected_c := split_part(new.formation, '-', 2)::integer;
  expected_a := split_part(new.formation, '-', 3)::integer;

  for item in select value from jsonb_array_elements(starters)
  loop
    if jsonb_typeof(item) <> 'string' then
      raise exception 'Identificativo titolare non valido.';
    end if;
    entry_id := (item #>> '{}')::uuid;

    if entry_id = any(seen_ids) then
      raise exception 'Un giocatore non può comparire più di una volta nella formazione.';
    end if;
    seen_ids := array_append(seen_ids, entry_id);

    select re.player_role into entry_role
    from public.roster_entries re
    where re.id = entry_id
      and re.team_id = new.team_id
      and re.league_id = new.league_id;

    if not found then
      raise exception 'Ogni titolare deve appartenere alla rosa della squadra.';
    end if;

    case entry_role
      when 'P' then role_p := role_p + 1;
      when 'D' then role_d := role_d + 1;
      when 'C' then role_c := role_c + 1;
      when 'A' then role_a := role_a + 1;
      else raise exception 'Ruolo non valido per un titolare.';
    end case;
    starter_count := starter_count + 1;
  end loop;

  if role_p <> 1 or role_d <> expected_d or role_c <> expected_c or role_a <> expected_a then
    raise exception 'I ruoli dei titolari non corrispondono al modulo selezionato.';
  end if;

  for item in select value from jsonb_array_elements(bench)
  loop
    if jsonb_typeof(item) <> 'string' then
      raise exception 'Identificativo panchinaro non valido.';
    end if;
    entry_id := (item #>> '{}')::uuid;

    if entry_id = any(seen_ids) then
      raise exception 'Un giocatore non può essere sia titolare sia riserva, né comparire due volte.';
    end if;
    seen_ids := array_append(seen_ids, entry_id);

    if not exists (
      select 1 from public.roster_entries re
      where re.id = entry_id
        and re.team_id = new.team_id
        and re.league_id = new.league_id
    ) then
      raise exception 'Ogni riserva deve appartenere alla rosa della squadra.';
    end if;
    bench_count := bench_count + 1;
  end loop;

  return new;
end;
$$;

drop trigger if exists lineups_guard_payload on public.lineups;
create trigger lineups_guard_payload
before insert or update of league_id, team_id, formation, lineup
on public.lineups
for each row execute function public.guard_lineup_payload();

revoke all on function public.guard_lineup_payload() from public, anon, authenticated;

commit;
