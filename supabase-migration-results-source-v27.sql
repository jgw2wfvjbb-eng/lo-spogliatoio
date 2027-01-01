-- LO SPOGLIATOIO · risultati manuali e automatici (v27)
-- Eseguire dopo supabase-migration-global-results-v12.sql e calendario v8.
-- I risultati già presenti vengono conservati come manuali per evitare sovrascritture.

begin;

alter table public.matches
  add column if not exists result_source text not null default 'manual';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.matches'::regclass
      and conname = 'matches_result_source_check'
  ) then
    alter table public.matches
      add constraint matches_result_source_check
      check (result_source in ('manual','automatic'));
  end if;
end;
$$;

create or replace function public.refresh_global_score_results(
  p_season text,
  p_matchday integer
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  m record;
  v_home numeric;
  v_away numeric;
  v_home_goals integer;
  v_away_goals integer;
begin
  for m in
    select id, league_id, home_team_id, away_team_id
    from public.matches
    where season = p_season
      and matchday = p_matchday
      and result_source = 'automatic'
  loop
    v_home := public.global_fantasy_team_points(m.league_id,m.home_team_id,p_season,p_matchday);
    v_away := public.global_fantasy_team_points(m.league_id,m.away_team_id,p_season,p_matchday);

    -- Se i dati necessari non sono più disponibili, rimuove solo il risultato
    -- automatico: le partite con risultato manuale non vengono mai toccate.
    if v_home is null or v_away is null then
      update public.matches
      set home_goals = null,
          away_goals = null,
          status = 'scheduled'
      where id = m.id
        and result_source = 'automatic';
      continue;
    end if;

    v_home_goals := case when v_home < 66 then 0 else 1 + floor((v_home - 66) / 6)::integer end;
    v_away_goals := case when v_away < 66 then 0 else 1 + floor((v_away - 66) / 6)::integer end;

    update public.matches
    set home_goals = v_home_goals,
        away_goals = v_away_goals,
        status = 'played'
    where id = m.id
      and result_source = 'automatic';
  end loop;
end;
$$;

revoke all on function public.refresh_global_score_results(text,integer)
from public, anon, authenticated;

commit;
