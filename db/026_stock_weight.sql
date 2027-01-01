-- The weight of one piece of a stock item, in grams. The app shows the total weight from it. It is optional.
-- Run after 025_cover.sql. Safe to run twice. It deletes nothing. Running 019 again puts the older functions back: run this file after it each time.
alter table public.bread_stock add column if not exists weight numeric(12,2);
alter table public.bread_stock drop constraint if exists sane_weight;
alter table public.bread_stock add constraint sane_weight check(weight>0 and weight<=10000000);
-- The same rights as before: administrators and coordinators change an item, accountants read.
drop function if exists public.bread_stock_item(text,text,text,text,numeric,boolean);
-- No weight given: it stays as it is. Zero takes it away. An item counted in kg needs none, and a bag of bread has the one of its size.
create or replace function public.bread_stock_item(item text,kind text,name text,unit text,low numeric,gone boolean default false,weight numeric default null) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  -- Bread keeps its name and unit, only the alert changes.
  update public.bread_stock s set low=bread_stock_item.low,updated=now() where s.id=item and s.size is not null;
  if found then return; end if;
  if bread_stock_item.kind='bread' then raise exception 'bad item' using errcode='22023'; end if;
  insert into public.bread_stock as s(id,kind,name,unit,low,gone,weight) values(item,bread_stock_item.kind,btrim(bread_stock_item.name),bread_stock_item.unit,bread_stock_item.low,bread_stock_item.gone,
      case when bread_stock_item.unit<>'kg' then nullif(bread_stock_item.weight,0) end)
    on conflict(id) do update set kind=excluded.kind,name=excluded.name,unit=excluded.unit,low=excluded.low,gone=excluded.gone,updated=now(),
      weight=case when excluded.unit='kg' then null when bread_stock_item.weight is null then s.weight else excluded.weight end;
end$$;
create or replace function public.bread_stock_list() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not bread.sees_boxes() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object('weights',true,
    'items',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'kind',s.kind,'name',s.name,'unit',s.unit,'size',s.size,'low',s.low,'weight',coalesce(s.weight,s.size::numeric),'started',s.started,
        'n',coalesce((select sum(m.delta) from public.bread_stock_moves m where m.item=s.id and not m.gone),0)) order by s.size desc nulls last,lower(s.name)) from public.bread_stock s where not s.gone),'[]'),
    'log',coalesce((select jsonb_agg(l order by l.at desc) from(select m.id,m.item,m.at,m.kind,m.delta,m.n,m.note,m.made_by who from public.bread_stock_moves m join public.bread_stock s on s.id=m.item
        where not m.gone and not s.gone and m.at>now()-interval '31 days' order by m.at desc limit 100) l),'[]'));
end$$;
revoke execute on function public.bread_stock_item(text,text,text,text,numeric,boolean,numeric),public.bread_stock_list() from public,anon;
grant execute on function public.bread_stock_item(text,text,text,text,numeric,boolean,numeric),public.bread_stock_list() to authenticated;
notify pgrst,'reload schema';
