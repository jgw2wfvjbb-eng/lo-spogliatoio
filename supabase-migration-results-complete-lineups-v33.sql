-- LO SPOGLIATOIO · risultati automatici solo con 11 fantapunti validi (v33)
-- Eseguire dopo le migrazioni globali v12 e risultati v27.
-- Una squadra senza voto per uno o più titolari dopo al massimo 3 sostituzioni
-- non riceve un punteggio parziale: il risultato automatico resta/non diventa valido.

begin;

create or replace function public.global_fantasy_team_points(
  p_league_id uuid,
  p_team_id uuid,
  p_season text,
  p_matchday integer
) returns numeric
language plpgsql
security definer
set search_path = public
as $$
declare
  v_lineup jsonb;
  v_starters jsonb;
  v_bench jsonb;
  v_starter_id uuid;
  v_candidate_id uuid;
  v_role text;
  v_points numeric;
  v_total numeric := 0;
  v_subs integer := 0;
  v_count integer := 0;
  v_scored integer := 0;
  v_used uuid[] := '{}';
begin
  select lineup into v_lineup
  from public.lineups
  where league_id = p_league_id
    and team_id = p_team_id
    and matchday = p_matchday
  limit 1;

  if v_lineup is null
     or jsonb_typeof(v_lineup->'starters') <> 'array'
     or jsonb_typeof(v_lineup->'bench') <> 'array' then
    return null;
  end if;

  v_starters := v_lineup->'starters';
  v_bench := v_lineup->'bench';

  if jsonb_array_length(v_starters) <> 11 then
    return null;
  end if;

  for v_starter_id in
    select value::uuid from jsonb_array_elements_text(v_starters)
  loop
    v_count := v_count + 1;
    v_role := null;
    v_points := null;

    select re.player_role, g.vote + coalesce(g.bonus,0) - coalesce(g.malus,0)
      into v_role, v_points
    from public.roster_entries re
    left join public.global_player_performances g
      on g.player_id = re.player_id
     and g.season = p_season
     and g.matchday = p_matchday
    where re.id = v_starter_id
      and re.team_id = p_team_id
      and re.league_id = p_league_id;

    if not found then
      return null;
    end if;

    if v_points is null and v_subs < 3 and v_role is not null then
      for v_candidate_id in
        select value::uuid from jsonb_array_elements_text(v_bench)
      loop
        if not (v_candidate_id = any(v_used)) and exists (
          select 1
          from public.roster_entries re
          join public.global_player_performances g
            on g.player_id = re.player_id
           and g.season = p_season
           and g.matchday = p_matchday
          where re.id = v_candidate_id
            and re.team_id = p_team_id
            and re.league_id = p_league_id
            and re.player_role = v_role
            and g.vote is not null
        ) then
          select g.vote + coalesce(g.bonus,0) - coalesce(g.malus,0)
            into v_points
          from public.roster_entries re
          join public.global_player_performances g
            on g.player_id = re.player_id
           and g.season = p_season
           and g.matchday = p_matchday
          where re.id = v_candidate_id
            and re.team_id = p_team_id
            and re.league_id = p_league_id
            and re.player_role = v_role
            and g.vote is not null;

          v_used := array_append(v_used, v_candidate_id);
          v_subs := v_subs + 1;
          exit;
        end if;
      end loop;
    end if;

    if v_points is null then
      return null;
    end if;

    v_total := v_total + v_points;
    v_scored := v_scored + 1;
  end loop;

  if v_count <> 11 or v_scored <> 11 then
    return null;
  end if;

  return round(v_total, 2);
end;
$$;

revoke all on function public.global_fantasy_team_points(uuid,uuid,text,integer)
from public, anon, authenticated;

-- Ricalcola tutte le partite automatiche interessate, mantenendo intatti i risultati manuali.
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
