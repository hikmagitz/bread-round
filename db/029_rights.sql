-- Drivers read their customers and change nothing on them; an administrator can send a driver the customers of someone else;
-- categories for customers and for drivers; a description for every article in stock.
-- Run after 028_vat_number.sql. Safe to run twice. It deletes nothing.

-- 1. Only an administrator adds or changes a customer, also from an older copy of the app.
drop policy if exists "members add" on public.bread_customers;
drop policy if exists "members send again" on public.bread_customers;
create policy "members add" on public.bread_customers for insert to authenticated with check((select bread.is_admin()));
create policy "members send again" on public.bread_customers for update to authenticated using((select bread.is_admin())) with check((select bread.is_admin()));
create or replace function public.bread_place(shop text,lat double precision,lon double precision) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_customers c set lat=bread_place.lat,lon=bread_place.lon where c.id=shop;
end$$;

-- 2. Customers sent to a driver who is not their usual one. It lasts until the administrator takes it back.
create table if not exists public.bread_shared(
  customer text not null references public.bread_customers(id) on delete cascade, driver uuid not null references public.bread_people(uid) on delete cascade,
  made_by uuid references public.bread_people(uid) on delete set null, at timestamptz not null default now(), primary key(customer,driver));
create index if not exists bread_shared_driver on public.bread_shared(driver);
alter table public.bread_shared enable row level security;
revoke all on public.bread_shared from public,anon,authenticated;
grant all on public.bread_shared to service_role;
create or replace function bread.covering() returns setof text language sql stable security definer set search_path='' as $$
  select k.customer from public.bread_cover k where k.driver=auth.uid() and k.date>=(now() at time zone 'Europe/Paris')::date
  union select o.customer from public.bread_orders o where o.driver=auth.uid() and o.state in('new','going')
  union select s.customer from public.bread_shared s where s.driver=auth.uid()$$;
create or replace function public.bread_share(person uuid,shops text[],seen boolean) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  if coalesce(cardinality(shops),0) not between 1 and 5000 or not exists(select 1 from public.bread_people p where p.uid=person and p.active and not p.accountant and not p.coordinator and p.customer is null) then raise exception 'bad choice' using errcode='22023'; end if;
  if seen then insert into public.bread_shared(customer,driver,made_by) select c.id,person,auth.uid() from public.bread_customers c where c.id=any(shops) on conflict do nothing;
  else delete from public.bread_shared s where s.driver=person and s.customer=any(shops); end if;
end$$;

-- A driver may order for a customer sent to them, and delivers that order.
create or replace function bread.order_driver() returns trigger language plpgsql security definer set search_path='' as $$
declare own uuid; h text;
begin
  if tg_op='UPDATE' and new.customer=old.customer and new.date=old.date and (new.driver is not distinct from old.driver or (new.driver is null and new.hand is not null)) then return new; end if;
  select k.driver,k.hand into own,h from public.bread_cover k where k.customer=new.customer and k.date=new.date;
  if h is not null then new.driver=null; new.hand=h; return new; end if;
  if own is null and new.driver=auth.uid() and exists(select 1 from public.bread_shared s where s.customer=new.customer and s.driver=new.driver) then new.hand=null; return new; end if;
  if own is null then select c.driver into own from public.bread_customers c where c.id=new.customer; end if;
  if own is not null then new.driver=own;
  elsif new.driver is not null then
    if auth.uid() is not null and not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_customers c set driver=new.driver where c.id=new.customer;
  end if;
  if new.driver is not null then new.hand=null; end if;
  return new;
end$$;
-- The accepted orders of the customers sent to me, still with their usual driver. Taking one makes me the driver of that customer for that day.
create or replace function public.bread_sent_orders() returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'shop',o.customer,'name',c.name,'date',o.date,'q',o.q,'items',o.items,'driver',p.name) order by o.date,c.name),'[]')
  from public.bread_shared s join public.bread_orders o on o.customer=s.customer join public.bread_customers c on c.id=s.customer left join public.bread_people p on p.uid=o.driver
  where s.driver=auth.uid() and bread.can_write() and o.state='new' and o.accepted is not null and o.driver is distinct from auth.uid() and o.date between (now() at time zone 'Europe/Paris')::date and (now() at time zone 'Europe/Paris')::date+7
    and not exists(select 1 from public.bread_cover k where k.customer=o.customer and k.date=o.date)$$;
create or replace function public.bread_order_take(ref text) returns void language plpgsql security definer set search_path='' as $$
declare o public.bread_orders;
begin
  select * into o from public.bread_orders x where x.id=ref for update;
  if o.driver=auth.uid() and o.state in('new','going') then return; end if;
  if not exists(select 1 from jsonb_array_elements(public.bread_sent_orders()) x where x->>'id'=ref) then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_cover(customer,date,driver,made_by) values(o.customer,o.date,auth.uid(),auth.uid());
end$$;

-- 3. Categories, one list for customers and one for drivers. Taking a category out leaves every customer and driver in place.
create table if not exists public.bread_categories(id text primary key check(length(id) between 4 and 40), kind text not null check(kind in('shop','driver')), name text not null check(length(name) between 1 and 40), at timestamptz not null default now());
create unique index if not exists bread_categories_name on public.bread_categories(kind,lower(name));
create table if not exists public.bread_classed(kind text not null, ref text not null, category text not null references public.bread_categories(id) on delete cascade, primary key(kind,ref));
alter table public.bread_categories enable row level security;
alter table public.bread_classed enable row level security;
revoke all on public.bread_categories,public.bread_classed from public,anon,authenticated;
grant all on public.bread_categories,public.bread_classed to service_role;
create or replace function public.bread_sorting() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not(bread.runs_day() or bread.sees_all()) then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object(
    'list',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'kind',g.kind,'name',g.name) order by lower(g.name)) from public.bread_categories g),'[]'),
    'of',coalesce((select jsonb_object_agg(x.ref,x.category) from public.bread_classed x),'{}'),
    'sent',case when bread.is_admin() then coalesce((select jsonb_agg(jsonb_build_object('shop',s.customer,'driver',s.driver)) from public.bread_shared s),'[]') else '[]' end);
end$$;
create or replace function public.bread_category(category text,kind text,name text,gone boolean default false) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  if gone then delete from public.bread_categories g where g.id=category; return; end if;
  insert into public.bread_categories as g(id,kind,name) values(category,bread_category.kind,btrim(bread_category.name)) on conflict(id) do update set name=excluded.name;
end$$;
create or replace function public.bread_classify(kind text,refs text[],category text) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  if coalesce(cardinality(refs),0) not between 1 and 5000 or (category is not null and not exists(select 1 from public.bread_categories g where g.id=category and g.kind=bread_classify.kind)) then raise exception 'bad choice' using errcode='22023'; end if;
  if category is null then delete from public.bread_classed x where x.kind=bread_classify.kind and x.ref=any(refs);
  else insert into public.bread_classed as x(kind,ref,category) select bread_classify.kind,r,bread_classify.category from unnest(refs) r group by r on conflict on constraint bread_classed_pkey do update set category=excluded.category; end if;
end$$;
-- 4. A description for every article in stock. Products already have one.
alter table public.bread_stock add column if not exists detail text not null default '' check(length(detail)<=200);
CREATE OR REPLACE FUNCTION public.bread_stock_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
begin
  if not bread.sees_boxes() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object('weights',true,'words',true,
    'items',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'kind',s.kind,'name',s.name,'detail',s.detail,'unit',s.unit,'size',s.size,'low',s.low,'weight',coalesce(s.weight,s.size::numeric),'started',s.started,
        'n',coalesce((select sum(m.delta) from public.bread_stock_moves m where m.item=s.id and not m.gone),0)) order by s.size desc nulls last,lower(s.name)) from public.bread_stock s where not s.gone),'[]'),
    'log',coalesce((select jsonb_agg(l order by l.at desc) from(select m.id,m.item,m.at,m.kind,m.delta,m.n,m.note,m.made_by who from public.bread_stock_moves m join public.bread_stock s on s.id=m.item
        where not m.gone and not s.gone and m.at>now()-interval '31 days' order by m.at desc limit 100) l),'[]'));
end$$;
create or replace function public.bread_stock_detail(item text,words text) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_stock s set detail=left(btrim(coalesce(words,'')),200),updated=now() where s.id=item;
end$$;
revoke execute on function public.bread_share(uuid,text[],boolean),public.bread_sent_orders(),public.bread_order_take(text),public.bread_sorting(),public.bread_category(text,text,text,boolean),public.bread_classify(text,text[],text),public.bread_stock_detail(text,text) from public,anon;
grant execute on function public.bread_share(uuid,text[],boolean),public.bread_sent_orders(),public.bread_order_take(text),public.bread_sorting(),public.bread_category(text,text,text,boolean),public.bread_classify(text,text[],text),public.bread_stock_detail(text,text) to authenticated;
notify pgrst,'reload schema';
