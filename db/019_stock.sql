-- The stock: ingredients, packaging and finished bread. Administrators and coordinators change it, accountants read it. No price is in it.
-- Run after 018_map.sql. Safe to run twice. It deletes nothing.
create table if not exists public.bread_stock(
  id text primary key check(length(id) between 1 and 40), kind text not null check(kind in('ingredient','packaging','bread')), name text not null check(length(btrim(name)) between 1 and 80),
  unit text not null check(unit in('kg','l','piece','sack','carton')), size text unique check(size in('400','350','300')), low numeric(12,2) not null default 0 check(low>=0),
  started timestamptz, gone boolean not null default false, updated timestamptz not null default now(), check((kind='bread')=(size is not null)));
create table if not exists public.bread_stock_moves(
  id text primary key check(length(id) between 8 and 40), item text not null references public.bread_stock(id), at timestamptz not null default now(),
  kind text not null check(kind in('in','out','count','baked','loaded')), delta numeric(12,2) not null, n numeric(12,2) not null, note text not null default '' check(length(note)<=200),
  made_by uuid default auth.uid() references public.bread_people(uid) on delete set null, gone boolean not null default false);
create index if not exists bread_stock_moves_item on public.bread_stock_moves(item,at);
alter table public.bread_stock enable row level security;
alter table public.bread_stock_moves enable row level security;
revoke all on public.bread_stock,public.bread_stock_moves from public,anon,authenticated;
grant all on public.bread_stock,public.bread_stock_moves to service_role;
-- Finished bread is followed from its first count.
insert into public.bread_stock(id,kind,name,unit,size) values('bread400','bread','400 g','piece','400'),('bread350','bread','350 g','piece','350'),('bread300','bread','300 g','piece','300') on conflict do nothing;

create or replace function public.bread_stock_list() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not bread.sees_boxes() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object(
    'items',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'kind',s.kind,'name',s.name,'unit',s.unit,'size',s.size,'low',s.low,'started',s.started,
        'n',coalesce((select sum(m.delta) from public.bread_stock_moves m where m.item=s.id and not m.gone),0)) order by s.size desc nulls last,lower(s.name)) from public.bread_stock s where not s.gone),'[]'),
    'log',coalesce((select jsonb_agg(l order by l.at desc) from(select m.id,m.item,m.at,m.kind,m.delta,m.n,m.note,m.made_by who from public.bread_stock_moves m join public.bread_stock s on s.id=m.item
        where not m.gone and not s.gone and m.at>now()-interval '31 days' order by m.at desc limit 100) l),'[]'));
end$$;
create or replace function public.bread_stock_item(item text,kind text,name text,unit text,low numeric,gone boolean default false) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  -- Bread keeps its name and unit, only the alert changes.
  update public.bread_stock s set low=bread_stock_item.low,updated=now() where s.id=item and s.size is not null;
  if found then return; end if;
  if bread_stock_item.kind='bread' then raise exception 'bad item' using errcode='22023'; end if;
  insert into public.bread_stock as s(id,kind,name,unit,low,gone) values(item,bread_stock_item.kind,btrim(bread_stock_item.name),bread_stock_item.unit,bread_stock_item.low,bread_stock_item.gone)
    on conflict(id) do update set kind=excluded.kind,name=excluded.name,unit=excluded.unit,low=excluded.low,gone=excluded.gone,updated=now();
end$$;
create or replace function public.bread_stock_move(move text,item text,kind text,n numeric,note text default '') returns void language plpgsql security definer set search_path='' as $$
declare now_n numeric;
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  if n is null or n<0 or n>10000000 or bread_stock_move.kind not in('in','out','count') then raise exception 'bad move' using errcode='22023'; end if;
  perform 1 from public.bread_stock s where s.id=bread_stock_move.item for update;
  if exists(select 1 from public.bread_stock_moves m where m.id=move) then return; end if;
  select coalesce(sum(m.delta),0) into now_n from public.bread_stock_moves m where m.item=bread_stock_move.item and not m.gone;
  insert into public.bread_stock_moves(id,item,kind,delta,n,note) values(move,bread_stock_move.item,bread_stock_move.kind,
    case bread_stock_move.kind when 'in' then round(bread_stock_move.n,2) when 'out' then -round(bread_stock_move.n,2) else round(bread_stock_move.n,2)-now_n end,bread_stock_move.n,btrim(coalesce(bread_stock_move.note,'')));
  update public.bread_stock s set started=coalesce(s.started,now()) where s.id=bread_stock_move.item;
end$$;
create or replace function public.bread_stock_undo(move text) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_stock_moves m set gone=true where m.id=move and m.kind in('in','out','count');
end$$;

-- Bread goes in when a batch is ready, and out when a driver records the load. A correction writes the difference.
create or replace function bread.stock_bread(bag text,how text,change numeric) returns void language plpgsql security definer set search_path='' as $$
declare i text;
begin
  if coalesce(change,0)=0 then return; end if;
  select s.id into i from public.bread_stock s where s.size=bag and s.started is not null for update;
  if i is not null then insert into public.bread_stock_moves(id,item,kind,delta,n) values(gen_random_uuid()::text,i,how,change,abs(change)); end if;
end$$;
create or replace function bread.stock_batch() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='UPDATE' and old.size=new.size then
    perform bread.stock_bread(new.size,'baked',(case when new.state='done' then new.n else 0 end)-(case when old.state='done' then old.n else 0 end));
  else
    if tg_op<>'INSERT' and old.state='done' then perform bread.stock_bread(old.size,'baked',-old.n); end if;
    if tg_op<>'DELETE' and new.state='done' then perform bread.stock_bread(new.size,'baked',new.n); end if;
  end if;
  return null;
end$$;
create or replace function bread.stock_load() returns trigger language plpgsql security definer set search_path='' as $$
declare k text;
begin
  foreach k in array array['300','350','400'] loop
    perform bread.stock_bread(k,'loaded',coalesce((case when tg_op='INSERT' then '0' else old.load->>k end)::numeric,0)-coalesce((new.load->>k)::numeric,0));
  end loop;
  return null;
end$$;
drop trigger if exists stock on public.bread_batches;
create trigger stock after insert or update or delete on public.bread_batches for each row execute function bread.stock_batch();
drop trigger if exists stock on public.bread_days;
create trigger stock after insert or update of load on public.bread_days for each row execute function bread.stock_load();
revoke execute on function bread.stock_bread(text,text,numeric),bread.stock_batch(),bread.stock_load() from public;
revoke execute on function public.bread_stock_list(),public.bread_stock_item(text,text,text,text,numeric,boolean),public.bread_stock_move(text,text,text,numeric,text),public.bread_stock_undo(text) from public,anon;
grant execute on function public.bread_stock_list(),public.bread_stock_item(text,text,text,text,numeric,boolean),public.bread_stock_move(text,text,text,numeric,text),public.bread_stock_undo(text) to authenticated;
notify pgrst,'reload schema';
