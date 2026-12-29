-- Orders to deliver, the way to the customer, and the driver's position every few seconds. Run after 008_stop_sharing.sql.
-- Safe to run twice. It deletes no customer, no sale and no order.
alter table public.bread_customers add column if not exists lat double precision check(lat between -90 and 90);
alter table public.bread_customers add column if not exists lon double precision check(lon between -180 and 180);
-- As in 006_prices.sql, and a driver can also put any customer on the map.
create or replace function bread.guard_customer() returns trigger language plpgsql security definer set search_path='' as $$
declare wanted numeric; y double precision; x double precision;
begin
  if tg_op='INSERT' then
    new.added_by=auth.uid();
    if auth.uid() is not null and not bread.is_admin() then new.start=0; new.active=true; new.price_fixed=false; end if;
  elsif auth.uid() is not null then
    new.added_by=old.added_by;
    if not bread.is_admin() then
      y=new.lat; x=new.lon;
      wanted=case when old.price_fixed then old.price else new.price end;
      if old.added_by is distinct from auth.uid() then wanted=coalesce(wanted,old.price); new=old; end if;
      new.start=old.start; new.active=old.active; new.price_fixed=old.price_fixed; new.price=wanted;
      new.lat=y; new.lon=x;
    end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;
-- A new address needs a new place on the map.
create or replace function bread.new_address() returns trigger language plpgsql set search_path='' as $$
begin
  if (new.address,new.country) is distinct from (old.address,old.country) and (new.lat,new.lon) is not distinct from (old.lat,old.lon) then new.lat=null; new.lon=null; end if;
  return new;
end$$;
revoke execute on function bread.new_address() from public;
drop trigger if exists place on public.bread_customers;
create trigger place before update on public.bread_customers for each row execute function bread.new_address(); -- runs after "guard"

create table if not exists public.bread_orders(
  id text primary key check(length(id) between 8 and 40),
  date date not null,
  driver uuid not null references public.bread_people(uid),
  customer text not null references public.bread_customers(id),
  q jsonb not null default '{}' check(bread.ok_bags(q)),
  note text not null default '' check(length(note)<=300),
  state text not null default 'new' check(state in('new','going','done','off')),
  path text not null default '' check(length(path)<=300000), -- the way, drawn on the administrator's map
  made_by uuid default auth.uid() references public.bread_people(uid) on delete set null,
  started timestamptz, done_at timestamptz,
  updated timestamptz not null default now());
create index if not exists bread_orders_day on public.bread_orders(driver,date);
alter table public.bread_orders enable row level security;
revoke all on public.bread_orders from anon,authenticated;
grant select on public.bread_orders to authenticated;
grant insert(id,date,driver,customer,q,note,state),update(id,date,driver,customer,q,note,state) on public.bread_orders to authenticated;
grant all on public.bread_orders to service_role;
drop policy if exists "read orders" on public.bread_orders;
create policy "read orders" on public.bread_orders for select to authenticated
  using((select bread.is_admin()) or (driver=(select auth.uid()) and (select bread.is_member())));
drop policy if exists "add orders" on public.bread_orders;
drop policy if exists "change orders" on public.bread_orders;
-- An administrator orders for any driver. A driver orders for their own truck, and changes only the orders they made.
create policy "add orders" on public.bread_orders for insert to authenticated
  with check((select bread.is_admin()) or (driver=(select auth.uid()) and (select bread.can_write())));
create policy "change orders" on public.bread_orders for update to authenticated
  using((select bread.is_admin()) or (driver=(select auth.uid()) and made_by=(select auth.uid()) and (select bread.can_write())))
  with check((select bread.is_admin()) or (driver=(select auth.uid()) and made_by=(select auth.uid()) and (select bread.can_write())));
create or replace function bread.touch_order() returns trigger language plpgsql set search_path='' as $$
begin new.updated=clock_timestamp(); if new.state in('new','off') then new.path=''; end if; return new; end$$;
revoke execute on function bread.touch_order() from public;
drop trigger if exists touch on public.bread_orders;
create trigger touch before insert or update on public.bread_orders for each row execute function bread.touch_order();

-- The driver starts or leaves the way to a customer. One at a time.
create or replace function public.bread_order_go(order_id text,way text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.can_write() or not exists(select 1 from public.bread_orders o where o.id=order_id and o.driver=auth.uid() and o.state in('new','going'))
    then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_orders o set state='new' where o.driver=auth.uid() and o.state='going' and o.id<>order_id;
  update public.bread_orders o set state='going',path=way,started=coalesce(o.started,now()) where o.id=order_id;
end$$;
create or replace function public.bread_order_leave(order_id text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_orders o set state='new' where o.id=order_id and o.driver=auth.uid() and o.state='going';
end$$;

-- A sale saved for an order closes it, also when the phone was offline. Deleting the sale opens it again.
alter table public.bread_sales add column if not exists order_id text;
create or replace function bread.close_order() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.order_id is null then return null; end if;
  if new.gone then update public.bread_orders o set state='new',done_at=null where o.id=new.order_id and o.driver=new.driver and o.state='done';
  else update public.bread_orders o set state='done',done_at=new.at where o.id=new.order_id and o.driver=new.driver and o.state in('new','going'); end if;
  return null;
end$$;
revoke execute on function bread.close_order() from public;
drop trigger if exists close_order on public.bread_sales;
create trigger close_order after insert or update on public.bread_sales for each row execute function bread.close_order();

-- Where the customer is on the map.
create or replace function public.bread_place(shop text,lat double precision,lon double precision) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_customers c set lat=bread_place.lat,lon=bread_place.lon where c.id=shop;
end$$;

-- One line per driver: the position right now, replaced every few seconds. The history stays in bread_points.
create table if not exists public.bread_now(
  driver uuid primary key references public.bread_people(uid) on delete cascade,
  at timestamptz not null, lat double precision not null check(lat between -90 and 90), lon double precision not null check(lon between -180 and 180),
  order_id text, left_s int, left_m int);
alter table public.bread_now enable row level security;
revoke all on public.bread_now from anon,authenticated;
grant select on public.bread_now to authenticated;
grant all on public.bread_now to service_role;
drop policy if exists "administrators read" on public.bread_now;
create policy "administrators read" on public.bread_now for select to authenticated using((select bread.is_admin()));
create or replace function public.bread_send_now(at timestamptz,lat double precision,lon double precision,order_id text default null,left_s int default null,left_m int default null) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
  if at not between now()-interval '10 minutes' and now()+interval '10 minutes' then return; end if;
  insert into public.bread_now as n values(auth.uid(),at,lat,lon,order_id,left_s,left_m)
    on conflict(driver) do update set at=excluded.at,lat=excluded.lat,lon=excluded.lon,order_id=excluded.order_id,left_s=excluded.left_s,left_m=excluded.left_m where n.at<excluded.at;
  delete from public.bread_now n where n.at<now()-interval '2 days';
end$$;
create or replace function public.bread_stop_sharing(day date) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_trips t set stopped=true where t.driver=auth.uid() and t.date=day;
  delete from public.bread_now n where n.driver=auth.uid();
end$$;
revoke execute on function public.bread_order_go(text,text),public.bread_order_leave(text),public.bread_place(text,double precision,double precision),
  public.bread_send_now(timestamptz,double precision,double precision,text,int,int),public.bread_stop_sharing(date) from public,anon;
grant execute on function public.bread_order_go(text,text),public.bread_order_leave(text),public.bread_place(text,double precision,double precision),
  public.bread_send_now(timestamptz,double precision,double precision,text,int,int),public.bread_stop_sharing(date) to authenticated;
notify pgrst,'reload schema';
