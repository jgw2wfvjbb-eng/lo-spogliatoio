-- LO SPOGLIATOIO · notifiche attività lega (migrazione v6)
-- Eseguire una sola volta nel SQL Editor di Supabase.
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  event_type text not null check (event_type in ('post','comment','reaction','article')),
  entity_id uuid not null,
  message text not null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists notifications_recipient_created_idx
  on public.notifications(recipient_id, created_at desc);
alter table public.notifications enable row level security;
drop policy if exists "notifications read own" on public.notifications;
create policy "notifications read own" on public.notifications
for select to authenticated using (recipient_id = auth.uid());
drop policy if exists "notifications update own" on public.notifications;
create policy "notifications update own" on public.notifications
for update to authenticated using (recipient_id = auth.uid())
with check (recipient_id = auth.uid());
grant select, update on public.notifications to authenticated;

create or replace function public.notify_league_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_league uuid;
  v_actor uuid;
  v_entity uuid;
  v_type text;
  v_message text;
begin
  v_league := new.league_id;
  v_entity := new.id;
  if tg_table_name = 'posts' then
    v_actor := new.author_id; v_type := 'post'; v_message := 'ha pubblicato un nuovo post';
  elsif tg_table_name = 'comments' then
    v_actor := new.author_id; v_type := 'comment'; v_message := 'ha commentato un post';
  elsif tg_table_name = 'reactions' then
    v_actor := new.user_id; v_type := 'reaction'; v_message := 'ha reagito a un post';
  elsif tg_table_name = 'news_articles' then
    v_actor := new.author_id; v_type := 'article'; v_message := 'ha pubblicato un articolo';
  else
    return new;
  end if;

  insert into public.notifications(league_id, recipient_id, actor_id, event_type, entity_id, message)
  select v_league, m.user_id, v_actor, v_type, v_entity, v_message
  from public.memberships m
  where m.league_id = v_league and m.status = 'active' and m.user_id <> v_actor;

  return new;
end;
$$;

drop trigger if exists notify_post_activity on public.posts;
create trigger notify_post_activity after insert on public.posts
for each row execute function public.notify_league_activity();
drop trigger if exists notify_comment_activity on public.comments;
create trigger notify_comment_activity after insert on public.comments
for each row execute function public.notify_league_activity();
drop trigger if exists notify_reaction_activity on public.reactions;
create trigger notify_reaction_activity after insert on public.reactions
for each row execute function public.notify_league_activity();
drop trigger if exists notify_article_activity on public.news_articles;
create trigger notify_article_activity after insert on public.news_articles
for each row execute function public.notify_league_activity();
