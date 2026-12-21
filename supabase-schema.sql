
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
