-- LO SPOGLIATOIO · iscrizioni concorrenti sicure (v32)
-- Serializza le iscrizioni alla stessa lega per rispettare max_members
-- anche quando più utenti tentano di occupare contemporaneamente l'ultimo posto.

begin;

create or replace function public.join_league_with_code(p_code text, p_team_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_league public.leagues%rowtype;
  v_team_id uuid;
  v_count integer;
begin
  if auth.uid() is null then
    raise exception 'Devi accedere prima di entrare in una lega';
  end if;

  if length(trim(coalesce(p_team_name,''))) < 2 then
    raise exception 'Inserisci un nome squadra valido';
  end if;

  -- Il lock sulla riga della lega serializza tutte le iscrizioni
  -- che usano questo codice invito.
  select *
    into v_league
  from public.leagues
  where invite_code = upper(trim(coalesce(p_code,'')))
  for update;

  if not found then
    raise exception 'Codice invito non valido';
  end if;

  if exists (
    select 1
    from public.memberships
    where league_id = v_league.id
      and user_id = auth.uid()
  ) then
    raise exception 'Sei già registrato in questa lega';
  end if;

  select count(*)
    into v_count
  from public.memberships
  where league_id = v_league.id
    and status = 'active';

  if v_count >= v_league.max_members then
    raise exception 'La lega ha già raggiunto il numero massimo di partecipanti';
  end if;

  insert into public.teams(league_id,name,manager_id)
  values(v_league.id,trim(p_team_name),auth.uid())
  returning id into v_team_id;

  insert into public.memberships(league_id,user_id,team_id,role,status)
  values(v_league.id,auth.uid(),v_team_id,'player','active');

  return jsonb_build_object(
    'league_id',v_league.id,
    'team_id',v_team_id,
    'league_name',v_league.name
  );
end;
$$;

revoke all on function public.join_league_with_code(text,text)
from public, anon, authenticated;

grant execute on function public.join_league_with_code(text,text)
to authenticated;

commit;
