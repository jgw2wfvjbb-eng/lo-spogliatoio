-- LO SPOGLIATOIO · editoria responsabile (migrazione v13)
-- Eseguire una sola volta nel SQL Editor di Supabase.
-- Distingue notizie verificate, opinioni, satira e contenuti di fantasia.
-- Le fonti sono link esterni: non copiare articoli o fotografie protette.

alter table public.news_articles
  add column if not exists article_type text not null default 'news',
  add column if not exists source_url text;

alter table public.news_articles
  drop constraint if exists news_articles_article_type_check;

alter table public.news_articles
  add constraint news_articles_article_type_check
  check (article_type in ('news','opinion','satire','fiction'));

alter table public.news_articles
  drop constraint if exists news_articles_source_url_check;

alter table public.news_articles
  add constraint news_articles_source_url_check
  check (source_url is null or source_url ~* '^https://');

grant select, insert, delete on public.news_articles to authenticated;

-- La policy RLS già installata continua a limitare lettura e pubblicazione
-- ai membri della lega. Questa migrazione non rende gli articoli pubblici.
