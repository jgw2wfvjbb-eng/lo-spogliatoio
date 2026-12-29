-- Lo Spogliatoio · Collection v18
-- Collezione puramente cosmetica: non modifica rose, crediti, formazioni o risultati.
begin;

create table if not exists public.collection_wallets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  points integer not null default 0 check (points >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.collection_stickers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  rarity text not null check (rarity in ('common','uncommon','rare','epic','legendary')),
  source text not null default 'pack' check (source in ('pack','event','trade','admin')),
  acquired_at timestamptz not null default now()
);
create index if not exists collection_stickers_user_idx on public.collection_stickers(user_id, acquired_at desc);
create index if not exists collection_stickers_player_idx on public.collection_stickers(player_id);

create table if not exists public.collection_daily_claims (
  user_id uuid not null references auth.users(id) on delete cascade,
  claim_date date not null default (timezone('utc', now())::date),
  points_awarded integer not null default 10 check (points_awarded > 0),
  created_at timestamptz not null default now(),
  primary key(user_id, claim_date)
);

create table if not exists public.collection_pack_openings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  pack_type text not null check (pack_type in ('base','premium','special')),
  points_spent integer not null check (points_spent >= 0),
  stickers_received integer not null check (stickers_received > 0),
  created_at timestamptz not null default now()
);

alter table public.collection_wallets enable row level security;
alter table public.collection_stickers enable row level security;
alter table public.collection_daily_claims enable row level security;
alter table public.collection_pack_openings enable row level security;

drop policy if exists "collection wallet own read" on public.collection_wallets;
create policy "collection wallet own read" on public.collection_wallets for select to authenticated using (user_id = auth.uid());
drop policy if exists "collection stickers own read" on public.collection_stickers;
create policy "collection stickers own read" on public.collection_stickers for select to authenticated using (user_id = auth.uid());
drop policy if exists "collection daily own read" on public.collection_daily_claims;
create policy "collection daily own read" on public.collection_daily_claims for select to authenticated using (user_id = auth.uid());
drop policy if exists "collection pack own read" on public.collection_pack_openings;
create policy "collection pack own read" on public.collection_pack_openings for select to authenticated using (user_id = auth.uid());

create or replace function public.collection_claim_daily()
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare uid uuid := auth.uid(); today date := timezone('utc', now())::date; awarded integer := 10;
begin
  if uid is null then raise exception 'Devi accedere per ritirare la ricompensa.'; end if;
  insert into collection_wallets(user_id, points) values(uid,0) on conflict(user_id) do nothing;
  insert into collection_daily_claims(user_id,claim_date,points_awarded)
  values(uid,today,awarded) on conflict do nothing;
  if not found then return jsonb_build_object('claimed',false,'message','Ricompensa giornaliera già ritirata.'); end if;
  update collection_wallets set points=points+awarded,updated_at=now() where user_id=uid returning points into awarded;
  return jsonb_build_object('claimed',true,'points_added',10,'balance',awarded);
end $$;

create or replace function public.collection_open_pack(p_pack_type text)
returns jsonb language plpgsql security definer set search_path = public, auth
as $$
declare uid uuid := auth.uid(); cost integer; card_count integer; i integer; roll numeric; rarity_name text; chosen_id uuid; result jsonb := '[]'::jsonb; balance integer;
begin
  if uid is null then raise exception 'Devi accedere per aprire un pacchetto.'; end if;
  if p_pack_type='base' then cost:=30; card_count:=3;
  elsif p_pack_type='premium' then cost:=50; card_count:=5;
  elsif p_pack_type='special' then cost:=80; card_count:=5;
  else raise exception 'Pacchetto non valido.'; end if;
  insert into collection_wallets(user_id,points) values(uid,0) on conflict(user_id) do nothing;
  update collection_wallets set points=points-cost,updated_at=now()
    where user_id=uid and points>=cost returning points into balance;
  if not found then raise exception 'Punti insufficienti.'; end if;
  insert into collection_pack_openings(user_id,pack_type,points_spent,stickers_received)
    values(uid,p_pack_type,cost,card_count);
  for i in 1..card_count loop
    roll:=random();
    if p_pack_type='special' then
      rarity_name:=case when roll<0.005 then 'legendary' when roll<0.045 then 'epic' when roll<0.18 then 'rare' when roll<0.50 then 'uncommon' else 'common' end;
    elsif p_pack_type='premium' then
      rarity_name:=case when roll<0.001 then 'legendary' when roll<0.015 then 'epic' when roll<0.09 then 'rare' when roll<0.38 then 'uncommon' else 'common' end;
    else
      rarity_name:=case when roll<0.0005 then 'legendary' when roll<0.005 then 'epic' when roll<0.04 then 'rare' when roll<0.22 then 'uncommon' else 'common' end;
    end if;
    select id into chosen_id from players order by random() limit 1;
    if chosen_id is null then raise exception 'Il catalogo giocatori è vuoto.'; end if;
    insert into collection_stickers(user_id,player_id,rarity,source) values(uid,chosen_id,rarity_name,'pack')
      returning jsonb_build_object('sticker_id',id,'player_id',player_id,'rarity',rarity) into result;
    result := (result - 'sticker_id') || jsonb_build_array(jsonb_build_object('sticker_id',(select id from collection_stickers where user_id=uid order by acquired_at desc limit 1),'player_id',chosen_id,'rarity',rarity_name));
  end loop;
  return jsonb_build_object('pack_type',p_pack_type,'points_spent',cost,'balance',balance,'stickers',result);
end $$;

revoke all on function public.collection_claim_daily() from public;
revoke all on function public.collection_open_pack(text) from public;
grant execute on function public.collection_claim_daily() to authenticated;
grant execute on function public.collection_open_pack(text) to authenticated;

commit;
