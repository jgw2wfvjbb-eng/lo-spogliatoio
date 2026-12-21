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
