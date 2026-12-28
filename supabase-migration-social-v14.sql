-- LO SPOGLIATOIO · interviste e paparazzi (migrazione v14)
-- Eseguire una sola volta nel SQL Editor di Supabase.

create table if not exists public.interview_requests (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  from_user_id uuid not null references auth.users(id) on delete cascade,
  to_user_id uuid not null references auth.users(id) on delete cascade,
  from_team_id uuid not null references public.teams(id) on delete cascade,
  to_team_id uuid not null references public.teams(id) on delete cascade,
  question text not null check (length(trim(question)) between 5 and 500),
  answer text check (answer is null or length(trim(answer)) between 1 and 1500),
  status text not null default 'pending' check (status in ('pending','answered','declined')),
  created_at timestamptz not null default now(),
  answered_at timestamptz,
  constraint interview_different_teams check (from_team_id <> to_team_id)
);
create index if not exists interview_requests_league_created_idx
  on public.interview_requests(league_id, created_at desc);
alter table public.interview_requests enable row level security;
drop policy if exists "interviews read league members" on public.interview_requests;
create policy "interviews read league members" on public.interview_requests
  for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "interviews send from own team" on public.interview_requests;
create policy "interviews send from own team" on public.interview_requests
  for insert to authenticated with check (
    from_user_id = auth.uid()
    and public.is_league_member(league_id)
    and exists (select 1 from public.teams t where t.id=from_team_id and t.league_id=league_id and t.manager_id=auth.uid())
    and exists (select 1 from public.teams t where t.id=to_team_id and t.league_id=league_id and t.manager_id=to_user_id)
  );
drop policy if exists "interviews answer recipient" on public.interview_requests;
create policy "interviews answer recipient" on public.interview_requests
  for update to authenticated using (to_user_id=auth.uid() and status='pending')
  with check (to_user_id=auth.uid() and status in ('answered','declined'));
grant select,insert,update on public.interview_requests to authenticated;

create table if not exists public.league_social_events (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  event_type text not null check (event_type in ('paparazzi','market_rumour')),
  headline text not null check (length(trim(headline)) between 5 and 180),
  body text not null check (length(trim(body)) between 5 and 1200),
  created_at timestamptz not null default now()
);
create index if not exists league_social_events_created_idx
  on public.league_social_events(league_id,created_at desc);
alter table public.league_social_events enable row level security;
drop policy if exists "social events read league members" on public.league_social_events;
create policy "social events read league members" on public.league_social_events
  for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "social events insert league members" on public.league_social_events;
create policy "social events insert league members" on public.league_social_events
  for insert to authenticated with check (actor_id=auth.uid() and public.is_league_member(league_id));
grant select,insert on public.league_social_events to authenticated;

-- Notifiche: avvisa il presidente quando riceve una domanda e il giornalista quando arriva la risposta.
create or replace function public.notify_interview_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.notifications(league_id,recipient_id,actor_id,event_type,entity_id,message)
    values (new.league_id,new.to_user_id,new.from_user_id,'interview',new.id,'Hai ricevuto una domanda da un giornalista della lega');
    return new;
  elsif tg_op = 'UPDATE' and old.status='pending' and new.status in ('answered','declined') then
    insert into public.notifications(league_id,recipient_id,actor_id,event_type,entity_id,message)
    values (new.league_id,new.from_user_id,new.to_user_id,'interview',new.id,
      case when new.status='answered' then 'Il presidente ha risposto alla tua intervista' else 'Il presidente ha declinato la tua intervista' end);
    return new;
  end if;
  return new;
end;
$$;
drop trigger if exists interview_request_notify on public.interview_requests;
create trigger interview_request_notify after insert or update on public.interview_requests
for each row execute function public.notify_interview_activity();
revoke all on function public.notify_interview_activity() from public,anon,authenticated;
