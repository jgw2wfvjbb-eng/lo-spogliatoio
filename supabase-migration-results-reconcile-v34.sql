-- LO SPOGLIATOIO · riallineamento risultati automatici dopo v33 (v34)
-- Eseguire dopo supabase-migration-results-complete-lineups-v33.sql.
-- Ricalcola immediatamente tutti i risultati automatici già presenti.

begin;

do $$
declare
  item record;
begin
  for item in
    select distinct season, matchday
    from public.matches
    where result_source = 'automatic'
    order by season, matchday
  loop
    perform public.refresh_global_score_results(item.season, item.matchday);
  end loop;
end;
$$;

commit;
