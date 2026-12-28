-- LO SPOGLIATOIO · provenienza catalogo calciatori (migrazione v17)
-- Metadati di attribuzione per le rose importate da fonti CC BY-SA.

alter table public.players
  add column if not exists catalog_season text,
  add column if not exists catalog_source_url text,
  add column if not exists catalog_source_license text,
  add column if not exists catalog_verified_at timestamptz;

create index if not exists players_catalog_season_club_idx
  on public.players(catalog_season,club);
