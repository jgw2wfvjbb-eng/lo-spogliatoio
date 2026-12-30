-- LO SPOGLIATOIO · hardening RLS social/interviste (v23)
-- Migrazione incrementale e idempotente. Eseguire dopo le migrazioni social v14 e v15.
-- Non modifica dati esistenti: rafforza i controlli sulle nuove scritture e sugli aggiornamenti.

begin;

-- 1) Un commento deve riferirsi a un post della stessa lega dichiarata.
drop policy if exists "comments insert members" on public.comments;
create policy "comments insert members" on public.comments
for insert to authenticated
with check (
  author_id = auth.uid()
  and public.is_league_member(league_id)
  and exists (
    select 1
    from public.posts p
    where p.id = post_id
      and p.league_id = comments.league_id
  )
);

-- 2) Una reazione deve riferirsi a un post della stessa lega.
--    Manteniamo il comportamento di inserimento/rimozione della reazione personale.
drop policy if exists "reactions manage own" on public.reactions;
create policy "reactions manage own" on public.reactions
for all to authenticated
using (
  user_id = auth.uid()
  and public.is_league_member(league_id)
  and exists (
    select 1
    from public.posts p
    where p.id = post_id
      and p.league_id = reactions.league_id
  )
)
with check (
  user_id = auth.uid()
  and public.is_league_member(league_id)
  and exists (
    select 1
    from public.posts p
    where p.id = post_id
      and p.league_id = reactions.league_id
  )
);

-- 3) Le interviste possono essere inviate solo a un presidente che risulta
--    ancora membro attivo della stessa lega con la squadra indicata.
drop policy if exists "interviews send from own team" on public.interview_requests;
create policy "interviews send from own team" on public.interview_requests
for insert to authenticated
with check (
  from_user_id = auth.uid()
  and public.is_league_member(league_id)
  and exists (
    select 1 from public.teams t
    where t.id = from_team_id
      and t.league_id = interview_requests.league_id
      and t.manager_id = auth.uid()
  )
  and exists (
    select 1
    from public.teams t
    join public.memberships m
      on m.league_id = t.league_id
     and m.team_id = t.id
     and m.user_id = t.manager_id
     and m.status = 'active'
    where t.id = to_team_id
      and t.league_id = interview_requests.league_id
      and t.manager_id = to_user_id
  )
);

-- 4) Il destinatario può rispondere soltanto mentre l'intervista è pending.
drop policy if exists "interviews answer recipient" on public.interview_requests;
create policy "interviews answer recipient" on public.interview_requests
for update to authenticated
using (
  to_user_id = auth.uid()
  and status = 'pending'
  and public.is_league_member(league_id)
)
with check (
  to_user_id = auth.uid()
  and status in ('answered','declined')
  and public.is_league_member(league_id)
);

-- 5) Limita gli UPDATE alle sole colonne che l'app deve cambiare.
--    Il trigger impedisce comunque di alterare mittente, destinatario,
--    lega, squadre, domanda o data di creazione.
revoke update on table public.interview_requests from authenticated;
grant update (answer, status, answered_at) on table public.interview_requests to authenticated;

create or replace function public.guard_interview_request_update()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.id is distinct from old.id
     or new.league_id is distinct from old.league_id
     or new.from_user_id is distinct from old.from_user_id
     or new.to_user_id is distinct from old.to_user_id
     or new.from_team_id is distinct from old.from_team_id
     or new.to_team_id is distinct from old.to_team_id
     or new.question is distinct from old.question
     or new.created_at is distinct from old.created_at then
    raise exception 'I dati originali dell’intervista non possono essere modificati';
  end if;

  if old.status <> 'pending' then
    raise exception 'Questa intervista ha già ricevuto una risposta';
  end if;

  if new.status not in ('answered','declined') then
    raise exception 'Stato intervista non valido';
  end if;

  if new.status = 'answered' and length(trim(coalesce(new.answer,''))) = 0 then
    raise exception 'Inserisci una risposta prima di confermare';
  end if;

  return new;
end;
$$;

drop trigger if exists interview_requests_guard_update on public.interview_requests;
create trigger interview_requests_guard_update
before update on public.interview_requests
for each row execute function public.guard_interview_request_update();

revoke all on function public.guard_interview_request_update() from public, anon, authenticated;

commit;
