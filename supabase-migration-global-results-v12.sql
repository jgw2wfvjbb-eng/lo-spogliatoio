-- LO SPOGLIATOIO · MIGRAZIONE v12
-- Ricalcolo automatico dei risultati di TUTTE le leghe quando cambia un voto centrale.
-- Eseguire dopo supabase-migration-global-scores-v11.sql.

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
  v_bench_id uuid;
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

  if v_lineup is null then return null; end if;
  v_starters := coalesce(v_lineup->'starters', '[]'::jsonb);
  v_bench := coalesce(v_lineup->'bench', '[]'::jsonb);

  for v_starter_id in
    select value::uuid from jsonb_array_elements_text(v_starters)
  loop
    v_count := v_count + 1;
    select re.player_role, g.vote + g.bonus - g.malus
      into v_role, v_points
    from public.roster_entries re
    left join public.global_player_performances g
      on g.player_id = re.player_id
     and g.season = p_season
     and g.matchday = p_matchday
    where re.id = v_starter_id
      and re.team_id = p_team_id
      and re.league_id = p_league_id;

    if v_points is null and v_subs < 3 and v_role is not null then
      v_bench_id := null;
      for v_bench_id in
        select value::uuid from jsonb_array_elements_text(v_bench)
      loop
        exit when v_bench_id is null;
        if not (v_bench_id = any(v_used)) then
          if exists (
            select 1
            from public.roster_entries re
            join public.global_player_performances g
              on g.player_id = re.player_id
             and g.season = p_season
             and g.matchday = p_matchday
            where re.id = v_bench_id
              and re.team_id = p_team_id
              and re.league_id = p_league_id
              and re.player_role = v_role
              and g.vote is not null
          ) then
            select g.vote + g.bonus - g.malus into v_points
            from public.roster_entries re
            join public.global_player_performances g
              on g.player_id = re.player_id
             and g.season = p_season
             and g.matchday = p_matchday
            where re.id = v_bench_id
              and re.team_id = p_team_id
              and re.league_id = p_league_id;
            v_used := array_append(v_used, v_bench_id);
            v_subs := v_subs + 1;
            exit;
          end if;
        end if;
      end loop;
    end if;

    if v_points is not null then v_total := v_total + v_points; v_scored := v_scored + 1; end if;
    v_points := null;
    v_role := null;
  end loop;

  if(v_count <> 11 or v_scored = 0 then return null; end if;
  return round(v_total, 2);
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
    where season = p_season and matchday = p_matchday
  loop
    v_home := public.global_fantasy_team_points(m.league_id,m.home_team_id,p_season,p_matchday);
    v_away := public.global_fantasy_team_points(m.league_id,m.away_team_id,p_season,p_matchday);
    if v_home is null or v_away is null then continue; end if;

    v_home_goals := case when v_home < 66 then 0 else 1 + floor((v_home - 66) / 6)::integer end;
    v_away_goals := case when v_away < 66 then 0 else 1 + floor((v_away - 66) / 6)::integer end;

    update public.matches
    set home_goals = v_home_goals,
        away_goals = v_away_goals,
        status = 'played'
    where id = m.id;
  end loop;
end;
$$;

create or replace function public.on_global_player_performance_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    perform public.refresh_global_score_results(old.season, old.matchday);
    return old;
  elsif tg_op = 'UPDATE' then
    if old.season is distinct from new.season or old.matchday is distinct from new.matchday then
      perform public.refresh_global_score_results(old.season, old.matchday);
    end if;
    perform public.refresh_global_score_results(new.season, new.matchday);
    return new;
  else
    perform public.refresh_global_score_results(new.season, new.matchday);
    return new;
  end if;
end;
$$;

drop trigger if exists global_performance_recalculate_results on public.global_player_performances;
create trigger global_performance_recalculate_results
after insert or update or delete on public.global_player_performances
for each row execute function public.on_global_player_performance_change();

revoke all on function public.global_fantasy_team_points(uuid,uuid,text,integer) from public, anon, authenticated;
revoke all on function public.refresh_global_score_results(text,integer) from public, anon, authenticated;
revoke all on function public.on_global_player_performance_change() from public, anon, authenticated;

-- Se una formazione viene modificata dopo la pubblicazione dei voti, aggiorna subito il risultato.
create or replace function public.on_lineup_change_recalculate_results()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_league uuid;
  v_round integer;
  v_season text;
begin
  if tg_op = 'DELETE' then
    v_league := old.league_id;
    v_round := old.matchday;
  else
    v_league := new.league_id;
    v_round := new.matchday;
  end if;
  for v_season in
    select distinct season from public.matches
    where league_id = v_league and matchday = v_round
  loop
    perform public.refresh_global_score_results(v_season, v_round);
  end loop;
  if tg_op = 'UPDATE' and
     (old.league_id is distinct from new.league_id or old.matchday is distinct from new.matchday) then
    for v_season in
      select distinct season from public.matches
      where league_id = old.league_id and matchday = old.matchday
    loop
      perform public.refresh_global_score_results(v_season, old.matchday);
    end loop;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
drop trigger if exists lineup_recalculate_global_results on public.lineups;
create trigger lineup_recalculate_global_results
after insert or update or delete on public.lineups
for each row execute function public.on_lineup_change_recalculate_results();
revoke all on function public.on_lineup_change_recalculate_results() from public, anon, authenticated;
