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
