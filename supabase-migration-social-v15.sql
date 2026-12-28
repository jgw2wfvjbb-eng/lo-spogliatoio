-- LO SPOGLIATOIO · chat private e trattative tra presidenti (migrazione v15)
-- Eseguire una sola volta nel SQL Editor di Supabase.

-- Le notifiche v6 non prevedevano ancora interviste: estendiamo i tipi ammessi.
alter table public.notifications drop constraint if exists notifications_event_type_check;
alter table public.notifications add constraint notifications_event_type_check
  check (event_type in ('post','comment','reaction','article','interview','message','trade'));

create table if not exists public.direct_messages (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  sender_team_id uuid not null references public.teams(id) on delete cascade,
  recipient_team_id uuid not null references public.teams(id) on delete cascade,
  content text not null check (length(trim(content)) between 1 and 2000),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  constraint direct_message_different_people check (sender_id <> recipient_id)
);
create index if not exists direct_messages_inbox_idx
  on public.direct_messages(league_id,recipient_id,created_at desc);
create index if not exists direct_messages_sent_idx
  on public.direct_messages(league_id,sender_id,created_at desc);
alter table public.direct_messages enable row level security;
drop policy if exists "direct messages read participants" on public.direct_messages;
create policy "direct messages read participants" on public.direct_messages
  for select to authenticated using (
    public.is_league_member(league_id) and auth.uid() in (sender_id,recipient_id)
  );
drop policy if exists "direct messages send own team" on public.direct_messages;
create policy "direct messages send own team" on public.direct_messages
  for insert to authenticated with check (
    sender_id=auth.uid() and sender_id<>recipient_id and public.is_league_member(league_id)
    and exists(select 1 from public.teams t where t.id=sender_team_id and t.league_id=league_id and t.manager_id=auth.uid())
    and exists(select 1 from public.teams t where t.id=recipient_team_id and t.league_id=league_id and t.manager_id=recipient_id)
  );
drop policy if exists "direct messages recipient marks read" on public.direct_messages;
create policy "direct messages recipient marks read" on public.direct_messages
  for update to authenticated using (recipient_id=auth.uid())
  with check (recipient_id=auth.uid());
grant select,insert,update on public.direct_messages to authenticated;

create table if not exists public.trade_proposals (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  from_user_id uuid not null references auth.users(id) on delete cascade,
  to_user_id uuid not null references auth.users(id) on delete cascade,
  from_team_id uuid not null references public.teams(id) on delete cascade,
  to_team_id uuid not null references public.teams(id) on delete cascade,
  player_offered text not null check (length(trim(player_offered)) between 1 and 100),
  player_requested text not null check (length(trim(player_requested)) between 1 and 100),
  credits_offered integer not null default 0 check (credits_offered between 0 and 500),
  message text check (message is null or length(trim(message)) <= 1000),
  status text not null default 'pending' check (status in ('pending','accepted','rejected','countered')),
  parent_id uuid references public.trade_proposals(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint trade_different_teams check (from_team_id <> to_team_id)
);
create index if not exists trade_proposals_inbox_idx
  on public.trade_proposals(league_id,to_user_id,status,created_at desc);
alter table public.trade_proposals enable row level security;
drop policy if exists "trade proposals read participants" on public.trade_proposals;
create policy "trade proposals read participants" on public.trade_proposals
  for select to authenticated using (
    public.is_league_member(league_id) and auth.uid() in (from_user_id,to_user_id)
  );
drop policy if exists "trade proposals send own team" on public.trade_proposals;
create policy "trade proposals send own team" on public.trade_proposals
  for insert to authenticated with check (
    from_user_id=auth.uid() and from_user_id<>to_user_id and public.is_league_member(league_id)
    and exists(select 1 from public.teams t where t.id=from_team_id and t.league_id=league_id and t.manager_id=auth.uid())
    and exists(select 1 from public.teams t where t.id=to_team_id and t.league_id=league_id and t.manager_id=to_user_id)
    and (parent_id is null or exists(select 1 from public.trade_proposals p where p.id=parent_id and p.league_id=league_id and auth.uid() in (p.from_user_id,p.to_user_id)))
  );
drop policy if exists "trade proposals recipient decision" on public.trade_proposals;
create policy "trade proposals recipient decision" on public.trade_proposals
  for update to authenticated using (to_user_id=auth.uid() and status='pending')
  with check (to_user_id=auth.uid() and status in ('accepted','rejected','countered'));
grant select,insert,update on public.trade_proposals to authenticated;

create table if not exists public.trade_messages (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null references public.trade_proposals(id) on delete cascade,
  league_id uuid not null references public.leagues(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  content text not null check (length(trim(content)) between 1 and 1500),
  created_at timestamptz not null default now()
);
create index if not exists trade_messages_thread_idx on public.trade_messages(proposal_id,created_at);
alter table public.trade_messages enable row level security;
drop policy if exists "trade messages read participants" on public.trade_messages;
create policy "trade messages read participants" on public.trade_messages
  for select to authenticated using (
    public.is_league_member(league_id) and exists(
      select 1 from public.trade_proposals p where p.id=proposal_id and auth.uid() in (p.from_user_id,p.to_user_id)
    )
  );
drop policy if exists "trade messages send participants" on public.trade_messages;
create policy "trade messages send participants" on public.trade_messages
  for insert to authenticated with check (
    author_id=auth.uid() and public.is_league_member(league_id) and exists(
      select 1 from public.trade_proposals p where p.id=proposal_id and p.league_id=league_id and auth.uid() in (p.from_user_id,p.to_user_id)
    )
  );
grant select,insert on public.trade_messages to authenticated;

create or replace function public.notify_direct_message()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into public.notifications(league_id,recipient_id,actor_id,event_type,entity_id,message)
  values(new.league_id,new.recipient_id,new.sender_id,'message',new.id,'Hai ricevuto un messaggio privato');
  return new;
end; $$;
drop trigger if exists direct_message_notify on public.direct_messages;
create trigger direct_message_notify after insert on public.direct_messages
for each row execute function public.notify_direct_message();
revoke all on function public.notify_direct_message() from public,anon,authenticated;

create or replace function public.notify_trade_proposal()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  if tg_op='INSERT' then
    insert into public.notifications(league_id,recipient_id,actor_id,event_type,entity_id,message)
    values(new.league_id,new.to_user_id,new.from_user_id,'trade',new.id,'Hai ricevuto una proposta di scambio');
  elsif tg_op='UPDATE' and old.status='pending' and new.status in ('accepted','rejected','countered') then
    insert into public.notifications(league_id,recipient_id,actor_id,event_type,entity_id,message)
    values(new.league_id,new.from_user_id,new.to_user_id,'trade',new.id,
      case when new.status='accepted' then 'La tua proposta è stata accettata'
           when new.status='rejected' then 'La tua proposta è stata rifiutata'
           else 'Hai ricevuto una controproposta' end);
  end if;
  return new;
end; $$;
drop trigger if exists trade_proposal_notify on public.trade_proposals;
create trigger trade_proposal_notify after insert or update on public.trade_proposals
for each row execute function public.notify_trade_proposal();
revoke all on function public.notify_trade_proposal() from public,anon,authenticated;

-- Impedisce di modificare il contenuto dei messaggi o i dettagli delle offerte dopo l'invio.
create or replace function public.guard_social_updates()
returns trigger language plpgsql set search_path=public as $$
begin
  if tg_table_name='direct_messages' then
    if new.id<>old.id or new.league_id<>old.league_id or new.sender_id<>old.sender_id
       or new.recipient_id<>old.recipient_id or new.sender_team_id<>old.sender_team_id
       or new.recipient_team_id<>old.recipient_team_id or new.content<>old.content
       or new.created_at<>old.created_at then
      raise exception 'I messaggi inviati non possono essere modificati';
    end if;
  elsif tg_table_name='trade_proposals' then
    if new.id<>old.id or new.league_id<>old.league_id or new.from_user_id<>old.from_user_id
       or new.to_user_id<>old.to_user_id or new.from_team_id<>old.from_team_id
       or new.to_team_id<>old.to_team_id or new.player_offered<>old.player_offered
       or new.player_requested<>old.player_requested or new.credits_offered<>old.credits_offered
       or coalesce(new.message,'')<>coalesce(old.message,'') or new.parent_id is distinct from old.parent_id
       or new.created_at<>old.created_at then
      raise exception 'Per modificare una proposta invia una controproposta';
    end if;
  end if;
  return new;
end; $$;
drop trigger if exists direct_messages_guard_update on public.direct_messages;
create trigger direct_messages_guard_update before update on public.direct_messages
for each row execute function public.guard_social_updates();
drop trigger if exists trade_proposals_guard_update on public.trade_proposals;
create trigger trade_proposals_guard_update before update on public.trade_proposals
for each row execute function public.guard_social_updates();
revoke all on function public.guard_social_updates() from public,anon,authenticated;
