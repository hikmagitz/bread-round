-- Another driver delivers to a customer on one day, the history of orders, and deleting an order from it.
-- Run after 024_remove_account.sql. Safe to run twice. Running it deletes nothing and changes no customer, order or sale.

/* ---- A stand-in: who delivers to a customer on one day, in place of their usual driver ---- */
create table if not exists public.bread_cover(
  customer text not null references public.bread_customers(id) on delete cascade, date date not null, driver uuid not null references public.bread_people(uid) on delete cascade,
  made_by uuid references public.bread_people(uid) on delete set null, at timestamptz not null default now(), primary key(customer,date));
create index if not exists bread_cover_driver on public.bread_cover(driver,date);
-- Nobody reaches the table directly: only the functions below do.
alter table public.bread_cover enable row level security;
revoke all on public.bread_cover from public,anon,authenticated;
grant all on public.bread_cover to service_role;

-- The customers the signed-in driver stands in for: until the end of the day, or until the order of that day is delivered.
create or replace function bread.covering() returns setof text language sql stable security definer set search_path='' as $$
  select k.customer from public.bread_cover k where k.driver=auth.uid() and k.date>=(now() at time zone 'Europe/Paris')::date
  union select o.customer from public.bread_orders o where o.driver=auth.uid() and o.state in('new','going')$$;
revoke execute on function bread.covering() from public;
grant execute on function bread.covering() to authenticated,service_role;
alter policy "members read" on public.bread_customers
  using((select bread.sees_all()) or ((select bread.is_member()) and (driver=(select auth.uid()) or id in(select bread.covering()))));

-- An order goes to the stand-in of its day, and otherwise to the customer's own driver, as before.
create or replace function bread.order_driver() returns trigger language plpgsql security definer set search_path='' as $$
declare own uuid;
begin
  if tg_op='UPDATE' and new.customer=old.customer and new.date=old.date and new.driver is not distinct from old.driver then return new; end if;
  select k.driver into own from public.bread_cover k where k.customer=new.customer and k.date=new.date;
  if own is null then select c.driver into own from public.bread_customers c where c.id=new.customer; end if;
  if own is not null then new.driver=own;
  elsif new.driver is not null then
    if auth.uid() is not null and not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_customers c set driver=new.driver where c.id=new.customer;
  end if;
  return new;
end$$;
create or replace function bread.move_orders() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.driver is distinct from old.driver then
    update public.bread_orders o set driver=new.driver,state='new' where o.customer=new.id and o.state in('new','going') and o.driver is distinct from new.driver
      and not exists(select 1 from public.bread_cover k where k.customer=o.customer and k.date=o.date);
  end if;
  return null;
end$$;
-- A stand-in who is chosen, changed or taken back: the open orders of that day follow.
create or replace function bread.cover_orders() returns trigger language plpgsql security definer set search_path='' as $$
declare shop text=case when tg_op='DELETE' then old.customer else new.customer end; day date=case when tg_op='DELETE' then old.date else new.date end; d uuid;
begin
  select coalesce((select k.driver from public.bread_cover k where k.customer=shop and k.date=day),(select c.driver from public.bread_customers c where c.id=shop)) into d;
  update public.bread_orders o set driver=d,state='new' where o.customer=shop and o.date=day and o.state in('new','going') and o.driver is distinct from d;
  return null;
end$$;
drop trigger if exists orders on public.bread_cover;
create trigger orders after insert or update or delete on public.bread_cover for each row execute function bread.cover_orders();
-- Someone who can no longer drive stands in for nobody.
create or replace function bread.drop_cover() returns trigger language plpgsql security definer set search_path='' as $$
begin
  delete from public.bread_cover k where k.driver=new.uid and k.date>=(now() at time zone 'Europe/Paris')::date; return null;
end$$;
drop trigger if exists no_cover on public.bread_people;
create trigger no_cover after update on public.bread_people for each row when(not new.active or new.accountant or new.coordinator or new.customer is not null) execute function bread.drop_cover();
revoke execute on function bread.order_driver(),bread.move_orders(),bread.cover_orders(),bread.drop_cover() from public;

-- An administrator or a coordinator chooses. Nobody, or the usual driver, takes the choice back.
create or replace function public.bread_cover_set(shops text[],day date,person uuid default null) returns void language plpgsql security definer set search_path='' as $$
declare today date=(now() at time zone 'Europe/Paris')::date;
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  if day is null or day not between today and today+60 or coalesce(cardinality(shops),0) not between 1 and 1000
    or (person is not null and not exists(select 1 from public.bread_people p where p.uid=person and p.active and not p.accountant and not p.coordinator and p.customer is null)) then raise exception 'bad choice' using errcode='22023'; end if;
  delete from public.bread_cover k using public.bread_customers c where c.id=k.customer and k.customer=any(shops) and k.date=day and (person is null or c.driver=person);
  if person is not null then
    insert into public.bread_cover as k(customer,date,driver,made_by) select c.id,day,person,auth.uid() from public.bread_customers c where c.id=any(shops) and c.driver is distinct from person
      on conflict on constraint bread_cover_pkey do update set driver=excluded.driver,made_by=excluded.made_by,at=now() where k.driver<>excluded.driver;
  end if;
end$$;
-- The office and the coordinator get all of them. A driver gets their own, and who stands in with their customers.
create or replace function public.bread_covers() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare all_ boolean=bread.sees_all() or bread.runs_day();
begin
  if not all_ and not bread.is_member() then raise exception 'not allowed' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('shop',k.customer,'date',k.date,'driver',k.driver,'name',p.name) order by k.date,c.name)
    from public.bread_cover k join public.bread_people p on p.uid=k.driver join public.bread_customers c on c.id=k.customer
    where k.date>=(now() at time zone 'Europe/Paris')::date and (all_ or k.driver=auth.uid() or c.driver=auth.uid())),'[]');
end$$;
revoke execute on function public.bread_cover_set(text[],date,uuid),public.bread_covers() from public,anon;
grant execute on function public.bread_cover_set(text[],date,uuid),public.bread_covers() to authenticated;

-- A stand-in sees what the customer owes, to take a payment. The monthly account stays with the usual driver and the office.
create or replace function public.bread_balances() returns table(customer text,money numeric,boxes bigint)
language sql stable security definer set search_path='' as $$
  select c.id,
    c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)+s.extra-s.paid) from public.bread_sales s where s.customer=c.id and not s.gone),0),
    b.n from public.bread_customers c join bread.shop_boxes() b on b.customer=c.id
  where (select bread.sees_all()) or ((select bread.is_member()) and (c.driver=(select auth.uid()) or c.id in(select bread.covering())))$$;
create or replace function public.bread_place(shop text,lat double precision,lon double precision) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not(bread.is_admin() or (bread.can_write() and (shop in(select bread.covering()) or exists(select 1 from public.bread_customers c where c.id=shop and c.driver=auth.uid()))))
    then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_customers c set lat=bread_place.lat,lon=bread_place.lon where c.id=shop;
end$$;
create or replace function bread.guard_customer() returns trigger language plpgsql security definer set search_path='' as $$
declare y double precision; x double precision; d uuid;
begin
  if tg_op='INSERT' then
    new.added_by=auth.uid();
    if auth.uid() is not null and not bread.is_admin() then new.start=0; new.active=true; new.price_fixed=false; new.driver=auth.uid(); end if;
  elsif auth.uid() is not null then
    new.added_by=old.added_by;
    if bread.is_coordinator() then y=new.lat; x=new.lon; d=coalesce(old.driver,new.driver); new=old; new.lat=y; new.lon=x; new.driver=d;
    elsif not bread.is_admin() then
      -- A stand-in may place the customer on the map, and changes nothing else.
      if old.driver is distinct from auth.uid() then
        if old.id not in(select bread.covering()) then return old; end if;
        y=new.lat; x=new.lon; new=old; new.lat=y; new.lon=x; new.updated=clock_timestamp(); return new;
      end if;
      if old.price_fixed then new.price=old.price; end if;
      new.start=old.start; new.active=old.active; new.price_fixed=old.price_fixed; new.driver=old.driver;
    end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;
-- The customer reads the name, phone and vehicle of who comes that day, as for their usual driver. Never a position.
create or replace function public.bread_client_home() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me text=bread.my_shop(); r jsonb;
begin
  if me is null then raise exception 'not allowed' using errcode='42501'; end if;
  select jsonb_build_object('name',c.name,'address',c.address,'active',c.active,'price',c.price,'per',(select s.per from public.bread_settings s),
    'money',c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)+s.extra-s.paid) from public.bread_sales s where s.customer=me and not s.gone),0),
    'boxes',coalesce((select b.n from bread.shop_boxes() b where b.customer=me),0),
    'orders',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'date',o.date,'q',o.q,'items',o.items,'note',o.note,'state',o.state,'done_at',o.done_at,'mine',o.made_by=auth.uid(),'accepted',o.accepted is not null,'refused',o.refused is not null,
        'oven',o.accepted is not null and exists(select 1 from public.bread_batches t where t.date=o.date and t.state<>'todo'),
        'eta',case when o.state='going' then n.at+make_interval(secs=>n.left_s) end) order by o.date,o.id)
      from public.bread_orders o left join public.bread_now n on n.driver=o.driver and n.order_id=o.id and n.left_s is not null and n.at>now()-interval '3 minutes'
      where o.customer=me and (o.date>=current_date-30) and (o.state<>'off' or o.updated>now()-interval '3 days')),'[]')
  ,'cover',coalesce((select jsonb_agg(jsonb_build_object('date',k.date,'name',p.name,'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,'')) order by k.date)
      from public.bread_cover k join public.bread_people p on p.uid=k.driver and p.active left join public.bread_profiles f on f.person=p.uid where k.customer=me and k.date>=(now() at time zone 'Europe/Paris')::date),'[]'))
  into r from public.bread_customers c where c.id=me;
  return r;
end$$;

/* ---- The history of orders, for administrators. The owner can delete one, with the sale it became. ---- */
create or replace function public.bread_order_log(first date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a date=date_trunc('month',first);
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'date',o.date,'customer',o.customer,'name',c.name,'driver',p.name,'q',o.q,'items',o.items,'state',o.state,'refused',o.refused is not null,'sales',s.n,'money',s.money,'paid',s.paid)
      order by o.date desc,c.name,o.id) from public.bread_orders o join public.bread_customers c on c.id=o.customer left join public.bread_people p on p.uid=o.driver
    cross join lateral(select count(*) n,coalesce(sum(round(x.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(x.q) b),2)+x.extra),0) money,coalesce(sum(x.paid),0) paid
      from public.bread_sales x where x.order_id=o.id and not x.gone) s where o.date>=a and o.date<a+interval '1 month'),'[]');
end$$;
-- The sale is switched off like one deleted in the app, so that every phone takes it out of its figures. The order itself goes.
create or replace function public.bread_remove_order(order_id text) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_owner() then raise exception 'not allowed' using errcode='42501'; end if;
  perform 1 from public.bread_orders o where o.id=bread_remove_order.order_id for update;
  if not found then raise exception 'unknown order' using errcode='22023'; end if;
  update public.bread_sales s set gone=true where s.order_id=bread_remove_order.order_id and not s.gone;
  delete from public.bread_orders o where o.id=bread_remove_order.order_id;
end$$;
create index if not exists bread_sales_order on public.bread_sales(order_id) where order_id is not null;
revoke execute on function public.bread_order_log(date),public.bread_remove_order(text) from public,anon;
grant execute on function public.bread_order_log(date),public.bread_remove_order(text) to authenticated;
notify pgrst,'reload schema';
