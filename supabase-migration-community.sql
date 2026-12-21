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
