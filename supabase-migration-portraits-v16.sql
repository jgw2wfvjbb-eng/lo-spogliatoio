-- LO SPOGLIATOIO · archivio centrale figurine (migrazione v16)
-- Una coda per il catalogo globale: non dipende dalle rose delle leghe.

create table if not exists public.player_portrait_queue (
  id uuid primary key default gen_random_uuid(),
  player_id uuid not null unique references public.players(id) on delete cascade,
  player_name text not null,
  player_club text,
  player_role text check (player_role is null or player_role in ('P','D','C','A')),
  status text not null default 'pending' check (status in ('pending','processing','completed','needs_review','error')),
  attempts integer not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists player_portrait_queue_status_idx
  on public.player_portrait_queue(status,created_at);

alter table public.player_portrait_queue enable row level security;
revoke all on public.player_portrait_queue from anon,authenticated;
grant all on public.player_portrait_queue to service_role;

-- Inserisce tutto il catalogo già presente, non soltanto i calciatori acquistati.
insert into public.player_portrait_queue(player_id,player_name,player_club,player_role)
select p.id,p.name,p.club,p.role
from public.players p
on conflict(player_id) do update set
  player_name=excluded.player_name,
  player_club=excluded.player_club,
  player_role=excluded.player_role,
  updated_at=now()
where public.player_portrait_queue.status in ('pending','needs_review','error');

-- Le figurine già pronte e coerenti con lo stile corrente non vengono rimesse in coda.
update public.player_portrait_queue q
set status='completed',last_error=null,updated_at=now()
from public.player_profiles pp
where pp.player_id=q.player_id
  and pp.portrait_url is not null
  and pp.portrait_style_version='comic-realistic-bust-black-green-v3';

-- Ogni nuovo calciatore inserito nel catalogo entra automaticamente nella coda figurine.
create or replace function public.enqueue_player_portrait()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into public.player_portrait_queue(player_id,player_name,player_club,player_role)
  values(new.id,new.name,new.club,new.role)
  on conflict(player_id) do update set
    player_name=excluded.player_name,
    player_club=excluded.player_club,
    player_role=excluded.player_role,
    updated_at=now()
  where public.player_portrait_queue.status in ('pending','needs_review','error');
  return new;
end; $$;
drop trigger if exists players_enqueue_portrait on public.players;
create trigger players_enqueue_portrait after insert or update of name,club,role
on public.players for each row execute function public.enqueue_player_portrait();
revoke all on function public.enqueue_player_portrait() from public,anon,authenticated;
