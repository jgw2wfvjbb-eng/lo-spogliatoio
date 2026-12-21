-- INSTALLAZIONE ATOMICA: in caso di errore, PostgreSQL annulla tutte le modifiche.
-- Incollare l'intero file nel SQL Editor ed eseguire una sola volta.
-- Non interrompere l'esecuzione mentre è in corso.

begin;

-- ============================================================
-- 1/12: supabase-schema.sql
-- ============================================================

-- LO SPOGLIATOIO · Supabase schema v1
-- Eseguire nel SQL Editor del progetto Supabase.
-- Le tabelle sono multi-lega: ogni dato di gioco è associato a league_id.
-- Le funzioni di punteggio e le regole del fantacalcio si migrano separatamente,
-- dopo aver verificato il codice originale: questo schema non calcola risultati.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  avatar_url text,
  created_at timestamptz not null default now()
);

create table if not exists public.leagues (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  invite_code text not null unique,
  owner_id uuid not null references auth.users(id) on delete restrict,
  season text not null default '2026/27',
  max_members integer not null default 8 check (max_members between 2 and 100),
  created_at timestamptz not null default now()
);

create table if not exists public.teams (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  name text not null,
  manager_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (league_id, name)
);

create table if not exists public.memberships (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  team_id uuid references public.teams(id) on delete set null,
  role text not null default 'player' check (role in ('commissioner','player','fan')),
  status text not null default 'active' check (status in ('pending','active','removed')),
  created_at timestamptz not null default now(),
  unique (league_id, user_id)
);

create table if not exists public.players (
  id uuid primary key default gen_random_uuid(),
  external_id text unique,
  name text not null,
  club text,
  role text check (role in ('P','D','C','A')),
  photo_url text,
  created_at timestamptz not null default now()
);

create table if not exists public.roster_entries (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete restrict,
  purchase_price integer not null default 0 check (purchase_price >= 0),
  created_at timestamptz not null default now(),
  unique (team_id, player_id)
);

create table if not exists public.matches (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  season text not null default '2026/27',
  matchday integer not null,
  home_team_id uuid not null references public.teams(id) on delete cascade,
  away_team_id uuid not null references public.teams(id) on delete cascade,
  home_goals integer,
  away_goals integer,
  status text not null default 'scheduled',
  created_at timestamptz not null default now(),
  check (home_team_id <> away_team_id)
);

create table if not exists public.lineups (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  matchday integer not null,
  team_id uuid not null references public.teams(id) on delete cascade,
  formation text not null default '4-3-3',
  lineup jsonb not null default '{}'::jsonb,
  submitted_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (league_id, matchday, team_id)
);

create table if not exists public.player_match_performances (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  matchday integer not null,
  player_id uuid not null references public.players(id) on delete cascade,
  vote numeric(4,2),
  bonus numeric(5,2) not null default 0,
  malus numeric(5,2) not null default 0,
  fantasy_points numeric(6,2),
  source text,
  updated_at timestamptz not null default now(),
  unique (league_id, matchday, player_id)
);

create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  post_type text not null default 'post',
  content text not null default '',
  image_url text,
  created_at timestamptz not null default now(),
  hidden_at timestamptz
);

create table if not exists public.comments (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  content text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.reactions (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  emoji text not null,
  created_at timestamptz not null default now(),
  unique (post_id, user_id)
);

create table if not exists public.news_articles (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  subtitle text,
  body text not null default '',
  cover_url text,
  created_at timestamptz not null default now()
);

create or replace function public.is_league_member(p_league_id uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.memberships m
    where m.league_id = p_league_id
      and m.user_id = auth.uid()
      and m.status = 'active'
  );
$$;

create or replace function public.create_league(p_name text, p_team_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_league_id uuid;
  v_team_id uuid;
  v_code text;
begin
  if auth.uid() is null then raise exception 'Devi accedere prima di creare una lega'; end if;
  if length(trim(coalesce(p_name,''))) < 3 then raise exception 'Il nome della lega è troppo corto'; end if;
  if length(trim(coalesce(p_team_name,''))) < 2 then raise exception 'Il nome della squadra è troppo corto'; end if;

  v_code := upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  insert into public.leagues(name, invite_code, owner_id)
  values (trim(p_name), v_code, auth.uid())
  returning id into v_league_id;

  insert into public.teams(league_id,name,manager_id)
  values (v_league_id,trim(p_team_name),auth.uid())
  returning id into v_team_id;

  insert into public.memberships(league_id,user_id,team_id,role,status)
  values (v_league_id,auth.uid(),v_team_id,'commissioner','active');

  return jsonb_build_object('league_id',v_league_id,'team_id',v_team_id,'invite_code',v_code);
end;
$$;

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
  if auth.uid() is null then raise exception 'Devi accedere prima di entrare in una lega'; end if;
  if length(trim(coalesce(p_team_name,''))) < 2 then raise exception 'Inserisci un nome squadra valido'; end if;

  select * into v_league from public.leagues
  where invite_code = upper(trim(p_code));
  if not found then raise exception 'Codice invito non valido'; end if;

  if exists(select 1 from public.memberships where league_id=v_league.id and user_id=auth.uid()) then
    raise exception 'Sei già registrato in questa lega';
  end if;

  select count(*) into v_count from public.memberships
  where league_id=v_league.id and status='active';
  if v_count >= v_league.max_members then raise exception 'La lega ha già raggiunto il numero massimo di partecipanti'; end if;

  insert into public.teams(league_id,name,manager_id)
  values(v_league.id,trim(p_team_name),auth.uid())
  returning id into v_team_id;

  insert into public.memberships(league_id,user_id,team_id,role,status)
  values(v_league.id,auth.uid(),v_team_id,'player','active');

  return jsonb_build_object('league_id',v_league.id,'team_id',v_team_id,'league_name',v_league.name);
end;
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles(id,display_name)
  values(new.id,coalesce(new.raw_user_meta_data->>'display_name',''))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.leagues enable row level security;
alter table public.teams enable row level security;
alter table public.memberships enable row level security;
alter table public.players enable row level security;
alter table public.roster_entries enable row level security;
alter table public.matches enable row level security;
alter table public.lineups enable row level security;
alter table public.player_match_performances enable row level security;
alter table public.posts enable row level security;
alter table public.comments enable row level security;
alter table public.reactions enable row level security;
alter table public.news_articles enable row level security;

drop policy if exists "profiles read self" on public.profiles;
create policy "profiles read self" on public.profiles for select to authenticated using (id=auth.uid());
drop policy if exists "profiles update self" on public.profiles;
create policy "profiles update self" on public.profiles for update to authenticated using (id=auth.uid()) with check (id=auth.uid());

drop policy if exists "league members read league" on public.leagues;
create policy "league members read league" on public.leagues for select to authenticated using (public.is_league_member(id));
drop policy if exists "teams members read" on public.teams;
create policy "teams members read" on public.teams for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "members read same league" on public.memberships;
create policy "members read same league" on public.memberships for select to authenticated using (public.is_league_member(league_id) or user_id=auth.uid());
drop policy if exists "players read authenticated" on public.players;
create policy "players read authenticated" on public.players for select to authenticated using (true);

drop policy if exists "roster read members" on public.roster_entries;
create policy "roster read members" on public.roster_entries for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "matches read members" on public.matches;
create policy "matches read members" on public.matches for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "lineups read members" on public.lineups;
create policy "lineups read members" on public.lineups for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "performances read members" on public.player_match_performances;
create policy "performances read members" on public.player_match_performances for select to authenticated using (public.is_league_member(league_id));

drop policy if exists "posts read members" on public.posts;
create policy "posts read members" on public.posts for select to authenticated using (public.is_league_member(league_id) and hidden_at is null);
drop policy if exists "posts insert members" on public.posts;
create policy "posts insert members" on public.posts for insert to authenticated with check (author_id=auth.uid() and public.is_league_member(league_id));
drop policy if exists "posts update own" on public.posts;
create policy "posts update own" on public.posts for update to authenticated using (author_id=auth.uid() and public.is_league_member(league_id)) with check (author_id=auth.uid() and public.is_league_member(league_id));

drop policy if exists "comments read members" on public.comments;
create policy "comments read members" on public.comments for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "comments insert members" on public.comments;
create policy "comments insert members" on public.comments for insert to authenticated with check (author_id=auth.uid() and public.is_league_member(league_id));
drop policy if exists "reactions read members" on public.reactions;
create policy "reactions read members" on public.reactions for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "reactions manage own" on public.reactions;
create policy "reactions manage own" on public.reactions for all to authenticated using (user_id=auth.uid() and public.is_league_member(league_id)) with check (user_id=auth.uid() and public.is_league_member(league_id));

drop policy if exists "articles read members" on public.news_articles;
create policy "articles read members" on public.news_articles for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "articles insert members" on public.news_articles;
create policy "articles insert members" on public.news_articles for insert to authenticated with check (author_id=auth.uid() and public.is_league_member(league_id));

revoke all on function public.create_league(text,text) from public, anon;
revoke all on function public.join_league_with_code(text,text) from public, anon;
revoke all on function public.is_league_member(uuid) from public, anon;
grant execute on function public.create_league(text,text) to authenticated;
grant execute on function public.join_league_with_code(text,text) to authenticated;
grant execute on function public.is_league_member(uuid) to authenticated;


-- ============================================================
-- 2/12: supabase-migration-profile-team.sql
-- ============================================================

-- LO SPOGLIATOIO · profilo e identità squadra (migrazione v2)
-- Eseguire una sola volta nel SQL Editor di Supabase.
alter table public.profiles add column if not exists phone text;
alter table public.teams add column if not exists primary_color text not null default '#00e676';
alter table public.teams add column if not exists secondary_color text not null default '#0b7a3b';
alter table public.teams add column if not exists kit_style text not null default 'plain';
alter table public.teams drop constraint if exists teams_kit_style_check;
alter table public.teams add constraint teams_kit_style_check check (kit_style in ('plain','stripes','halves'));
grant select, update on public.profiles to authenticated;
grant select, update on public.teams to authenticated;
drop policy if exists "teams manager update own" on public.teams;
create policy "teams manager update own" on public.teams
for update to authenticated
using (manager_id = auth.uid() and public.is_league_member(league_id))
with check (manager_id = auth.uid() and public.is_league_member(league_id));


-- ============================================================
-- 3/12: supabase-migration-market.sql
-- ============================================================

-- LO SPOGLIATOIO · mercato condiviso (migrazione v3)
-- Eseguire una sola volta nel SQL Editor di Supabase.
create table if not exists public.market_offers (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.leagues(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  player_name text not null check (length(trim(player_name)) between 1 and 100),
  offer_type text not null check (offer_type in ('Cerco','Offro','Scambio')),
  details text not null check (length(trim(details)) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists market_offers_league_created_idx
  on public.market_offers(league_id, created_at desc);
alter table public.market_offers enable row level security;
drop policy if exists "market offers read members" on public.market_offers;
create policy "market offers read members" on public.market_offers
for select to authenticated using (public.is_league_member(league_id));
drop policy if exists "market offers insert own team" on public.market_offers;
create policy "market offers insert own team" on public.market_offers
for insert to authenticated with check (
  author_id = auth.uid()
  and public.is_league_member(league_id)
  and exists (
    select 1 from public.teams t
    where t.id = team_id and t.league_id = league_id and t.manager_id = auth.uid()
  )
);
drop policy if exists "market offers delete own" on public.market_offers;
create policy "market offers delete own" on public.market_offers
for delete to authenticated using (
  author_id = auth.uid() and public.is_league_member(league_id)
);
grant select, insert, delete on public.market_offers to authenticated;


-- ============================================================
-- 4/12: supabase-migration-community.sql
-- ============================================================

-- LO SPOGLIATOIO · community condivisa (migrazione v4)
-- Eseguire una sola volta nel SQL Editor di Supabase.
alter table public.posts add column if not exists author_name text not null default 'Partecipante';
grant select, insert, update, delete on public.posts to authenticated;
drop policy if exists "posts read members" on public.posts;
create policy "posts read members" on public.posts
for select to authenticated using (public.is_league_member(league_id) and hidden_at is null);
drop policy if exists "posts insert members" on public.posts;
create policy "posts insert members" on public.posts
for insert to authenticated with check (
  author_id = auth.uid()
  and public.is_league_member(league_id)
  and length(trim(content)) between 1 and 2000
);
drop policy if exists "posts update own" on public.posts;
create policy "posts update own" on public.posts
for update to authenticated using (
  author_id = auth.uid() and public.is_league_member(league_id)
) with check (
  author_id = auth.uid() and public.is_league_member(league_id)
  and length(trim(content)) between 1 and 2000
);
drop policy if exists "posts delete own" on public.posts;
create policy "posts delete own" on public.posts
for delete to authenticated using (
  author_id = auth.uid() and public.is_league_member(league_id)
);


-- ============================================================
-- 5/12: supabase-migration-social-v5.sql
-- ============================================================

-- LO SPOGLIATOIO · interazioni e giornale condivisi (migrazione v5)
-- Eseguire una sola volta nel SQL Editor di Supabase.
alter table public.comments add column if not exists author_name text not null default 'Partecipante';
alter table public.news_articles add column if not exists author_name text not null default 'Redazione';
grant select, insert, delete on public.comments to authenticated;
grant select, insert, delete on public.reactions to authenticated;
grant select, insert, delete on public.news_articles to authenticated;
drop policy if exists "comments insert members" on public.comments;
create policy "comments insert members" on public.comments
for insert to authenticated with check (
  author_id = auth.uid() and public.is_league_member(league_id)
  and length(trim(content)) between 1 and 1000
  and exists (select 1 from public.posts p where p.id = post_id and p.league_id = comments.league_id)
);
drop policy if exists "comments delete own" on public.comments;
create policy "comments delete own" on public.comments
for delete to authenticated using (author_id = auth.uid() and public.is_league_member(league_id));
drop policy if exists "articles insert members" on public.news_articles;
create policy "articles insert members" on public.news_articles
for insert to authenticated with check (
 author_id = auth.uid() and public.is_league_member(league_id)
 and length(trim(title)) between 1 and 160
 and length(trim(coalesce(subtitle,''))) <= 240
 and length(trim(body)) between 1 and 10000
);
drop policy if exists "articles delete own" on public.news_articles;
create policy "articles delete own" on public.news_articles
for delete to authenticated using (author_id = auth.uid() and public.is_league_member(league_id));


-- ============================================================
-- 6/12: supabase-migration-notifications-v6.sql
-- ============================================================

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


-- ============================================================
-- 7/12: supabase-migration-rosters-v7.sql
-- ============================================================

-- LO SPOGLIATOIO · migration v7 — rose condivise
-- Eseguire dopo schema v1 e migrazioni v2-v6.
alter table public.roster_entries alter column player_id drop not null;
alter table public.roster_entries add column if not exists player_name text;
alter table public.roster_entries add column if not exists player_club text;
alter table public.roster_entries add column if not exists player_role text;
alter table public.roster_entries add column if not exists photo_url text;
update public.roster_entries re
set player_name=p.name, player_club=p.club, player_role=p.role, photo_url=p.photo_url
from public.players p where p.id=re.player_id and re.player_name is null;
alter table public.roster_entries alter column player_name set not null;
alter table public.roster_entries drop constraint if exists roster_entries_role_check;
alter table public.roster_entries add constraint roster_entries_role_check
check (player_role is null or player_role in ('P','D','C','A'));
create index if not exists roster_entries_league_team_idx on public.roster_entries(league_id,team_id);
create or replace function public.is_team_manager(p_team_id uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from public.teams t where t.id=p_team_id and t.manager_id=auth.uid()); $$;
drop policy if exists "roster manager insert own" on public.roster_entries;
create policy "roster manager insert own" on public.roster_entries
for insert to authenticated with check (
  public.is_league_member(league_id) and public.is_team_manager(team_id)
  and exists(select 1 from public.teams t where t.id=team_id and t.league_id=roster_entries.league_id)
);
drop policy if exists "roster manager update own" on public.roster_entries;
create policy "roster manager update own" on public.roster_entries
for update to authenticated using (public.is_team_manager(team_id) and public.is_league_member(league_id))
with check (public.is_team_manager(team_id) and public.is_league_member(league_id)
  and exists(select 1 from public.teams t where t.id=team_id and t.league_id=roster_entries.league_id));
drop policy if exists "roster manager delete own" on public.roster_entries;
create policy "roster manager delete own" on public.roster_entries
for delete to authenticated using (public.is_team_manager(team_id) and public.is_league_member(league_id));
grant select,insert,update,delete on public.roster_entries to authenticated;
revoke all on function public.is_team_manager(uuid) from public,anon;
grant execute on function public.is_team_manager(uuid) to authenticated;


-- ============================================================
-- 8/12: supabase-migration-calendar-v8.sql
-- ============================================================

-- LO SPOGLIATOIO · migration v8 — calendario condiviso
-- Eseguire dopo schema v1 e migrazioni v2-v7.
create index if not exists matches_league_round_idx on public.matches(league_id,matchday);
drop policy if exists "matches commissioner insert" on public.matches;
create policy "matches commissioner insert" on public.matches for insert to authenticated
with check (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
) and exists(select 1 from public.teams t where t.id=home_team_id and t.league_id=matches.league_id)
 and exists(select 1 from public.teams t where t.id=away_team_id and t.league_id=matches.league_id));
drop policy if exists "matches commissioner update" on public.matches;
create policy "matches commissioner update" on public.matches for update to authenticated
using (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
))
with check (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
) and exists(select 1 from public.teams t where t.id=home_team_id and t.league_id=matches.league_id)
 and exists(select 1 from public.teams t where t.id=away_team_id and t.league_id=matches.league_id));
drop policy if exists "matches commissioner delete" on public.matches;
create policy "matches commissioner delete" on public.matches for delete to authenticated
using (public.is_league_member(league_id) and exists(
 select 1 from public.memberships m where m.league_id=matches.league_id and m.user_id=auth.uid() and m.role='commissioner' and m.status='active'
));
grant select,insert,update,delete on public.matches to authenticated;


-- ============================================================
-- 9/12: supabase-migration-lineups-v9.sql
-- ============================================================

-- LO SPOGLIATOIO · migration v9 — formazioni condivise
-- Eseguire dopo schema v1 e migrazioni v2-v8.
create index if not exists lineups_league_round_idx on public.lineups(league_id,matchday);
drop policy if exists "lineups manager insert own" on public.lineups;
create policy "lineups manager insert own" on public.lineups for insert to authenticated
with check (public.is_league_member(league_id) and public.is_team_manager(team_id)
 and exists(select 1 from public.teams t where t.id=team_id and t.league_id=lineups.league_id));
drop policy if exists "lineups manager update own" on public.lineups;
create policy "lineups manager update own" on public.lineups for update to authenticated
using (public.is_league_member(league_id) and public.is_team_manager(team_id))
with check (public.is_league_member(league_id) and public.is_team_manager(team_id)
 and exists(select 1 from public.teams t where t.id=team_id and t.league_id=lineups.league_id));
drop policy if exists "lineups manager delete own" on public.lineups;
create policy "lineups manager delete own" on public.lineups for delete to authenticated
using (public.is_league_member(league_id) and public.is_team_manager(team_id));
grant select,insert,update,delete on public.lineups to authenticated;


-- ============================================================
-- 10/12: supabase-migration-scores-v10.sql
-- ============================================================

-- LO SPOGLIATOIO · MIGRAZIONE v10
-- Voti e fantapunti per singola voce di rosa, incluse rose con giocatori non collegati al catalogo globale.
alter table public.player_match_performances
  alter column player_id drop not null;

alter table public.player_match_performances
  add column if not exists roster_entry_id uuid references public.roster_entries(id) on delete cascade,
  add column if not exists player_name text,
  add column if not exists player_role text;

create unique index if not exists player_match_performances_roster_unique
  on public.player_match_performances(league_id, matchday, roster_entry_id)
  where roster_entry_id is not null;

create index if not exists player_match_performances_round_idx
  on public.player_match_performances(league_id, matchday);

-- Use a SECURITY DEFINER helper to avoid policy recursion and keep policy predicates simple.
create or replace function public.is_league_commissioner(p_league_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.memberships m
    where m.league_id = p_league_id
      and m.user_id = auth.uid()
      and m.status = 'active'
      and m.role = 'commissioner'
  );
$$;

revoke all on function public.is_league_commissioner(uuid) from public, anon;
grant execute on function public.is_league_commissioner(uuid) to authenticated;

drop policy if exists "performances commissioner insert" on public.player_match_performances;
create policy "performances commissioner insert"
  on public.player_match_performances for insert to authenticated
  with check (public.is_league_member(league_id) and public.is_league_commissioner(league_id));

drop policy if exists "performances commissioner update" on public.player_match_performances;
create policy "performances commissioner update"
  on public.player_match_performances for update to authenticated
  using (public.is_league_commissioner(league_id))
  with check (public.is_league_member(league_id) and public.is_league_commissioner(league_id));

drop policy if exists "performances commissioner delete" on public.player_match_performances;
create policy "performances commissioner delete"
  on public.player_match_performances for delete to authenticated
  using (public.is_league_commissioner(league_id));

grant select, insert, update, delete on public.player_match_performances to authenticated;


-- ============================================================
-- 11/12: supabase-migration-global-scores-v11.sql
-- ============================================================

-- LO SPOGLIATOIO · MIGRAZIONE v11
-- Archivio centrale dei voti: un voto per giocatore/stagione/giornata, condiviso da tutte le leghe.
-- Eseguire dopo schema v1 e migrazioni v2-v10.

create table if not exists public.platform_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.platform_admins enable row level security;
drop policy if exists "platform admins read own" on public.platform_admins;
create policy "platform admins read own" on public.platform_admins
  for select to authenticated using (user_id = auth.uid());
grant select on public.platform_admins to authenticated;

create table if not exists public.global_player_performances (
  id uuid primary key default gen_random_uuid(),
  player_id uuid not null references public.players(id) on delete cascade,
  season text not null,
  matchday integer not null check (matchday > 0),
  vote numeric(4,2) check (vote is null or (vote >= 0 and vote <= 10)),
  bonus numeric(5,2) not null default 0,
  malus numeric(5,2) not null default 0,
  source text not null default 'manuale',
  source_reference text,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now(),
  unique (player_id, season, matchday)
);
create index if not exists global_player_performances_round_idx
  on public.global_player_performances(season, matchday);
alter table public.global_player_performances enable row level security;
drop policy if exists "global performances read authenticated" on public.global_player_performances;
create policy "global performances read authenticated" on public.global_player_performances
  for select to authenticated using (true);
drop policy if exists "global performances admin insert" on public.global_player_performances;
create policy "global performances admin insert" on public.global_player_performances
  for insert to authenticated with check (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  );
drop policy if exists "global performances admin update" on public.global_player_performances;
create policy "global performances admin update" on public.global_player_performances
  for update to authenticated using (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  ) with check (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  );
drop policy if exists "global performances admin delete" on public.global_player_performances;
create policy "global performances admin delete" on public.global_player_performances
  for delete to authenticated using (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  );
grant select, insert, update, delete on public.global_player_performances to authenticated;

-- IMPORTANTE: assegnare il primo amministratore globale sostituendo l'UUID
-- con l'ID utente letto da Authentication > Users in Supabase:
-- insert into public.platform_admins(user_id) values ('UUID-UTENTE-ADMIN');

-- Collega automaticamente le rose esistenti al catalogo quando il nome coincide esattamente.
-- Le righe non abbinate restano non collegate e richiedono una verifica manuale.
update public.roster_entries re
set player_id = p.id
from public.players p
where re.player_id is null
  and lower(trim(re.player_name)) = lower(trim(p.name));

-- Solo gli amministratori globali possono ampliare o correggere il catalogo giocatori.
drop policy if exists "global admins insert players" on public.players;
create policy "global admins insert players" on public.players
  for insert to authenticated with check (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  );
drop policy if exists "global admins update players" on public.players;
create policy "global admins update players" on public.players
  for update to authenticated using (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  ) with check (
    exists (select 1 from public.platform_admins a where a.user_id = auth.uid())
  );
grant insert, update on public.players to authenticated;


-- ============================================================
-- 12/12: supabase-migration-global-results-v12.sql
-- ============================================================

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

  if v_count <> 11 or v_scored = 0 then return null; end if;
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

commit;
