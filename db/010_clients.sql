-- Each customer belongs to one driver, customers can sign in to order and follow, and figures for the dashboard.
-- Run after 009_orders.sql. Safe to run twice. It deletes no customer, no sale and no order.

-- A fourth kind of account: a customer. It is not a member: every rule written before this file refuses it.
alter table public.bread_people add column if not exists customer text references public.bread_customers(id);
alter table public.bread_people drop constraint if exists client_only;
alter table public.bread_people add constraint client_only check(customer is null or not(admin or accountant));
create or replace function bread.is_member() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and customer is null)$$;
create or replace function bread.can_write() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and not accountant and customer is null)$$;
create or replace function bread.my_shop() returns text language sql stable security definer set search_path='' as
  $$select p.customer from public.bread_people p where p.uid=auth.uid() and p.active$$;
revoke execute on function bread.my_shop() from public;

create or replace function public.bread_set_role(person uuid,role text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() or person=auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
  if role is null or role not in('driver','accountant','admin') then raise exception 'unknown role' using errcode='22023'; end if;
  update public.bread_people set admin=(role='admin'),accountant=(role='accountant'),customer=null,updated=now() where uid=person;
  if not found then raise exception 'unknown person' using errcode='22023'; end if;
end$$;
-- Turns a new account into the access of one customer. An account that already worked as a driver is refused.
create or replace function public.bread_set_client(person uuid,shop text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() or person=auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
  if exists(select 1 from public.bread_sales s where s.driver=person) or exists(select 1 from public.bread_days d where d.driver=person)
    then raise exception 'this account is a driver' using errcode='22023'; end if;
  update public.bread_people p set customer=shop,admin=false,accountant=false,price=null,updated=now() where p.uid=person;
  if not found then raise exception 'unknown person' using errcode='22023'; end if;
end$$;

-- Whose customer it is. Existing customers go to the driver who added them, or else to the last one who sold to them.
-- With one driver only, they get all the others. This is done once, when the column is added.
do $$
begin
  if not exists(select 1 from information_schema.columns where table_schema='public' and table_name='bread_customers' and column_name='driver') then
    alter table public.bread_customers add column driver uuid references public.bread_people(uid) on delete set null;
    alter table public.bread_customers disable trigger guard;
    update public.bread_customers c set driver=coalesce(
      (select p.uid from public.bread_people p where p.uid=c.added_by and not p.admin and not p.accountant and p.active),
      (select s.driver from public.bread_sales s join public.bread_people p on p.uid=s.driver where s.customer=c.id and not s.gone and not p.admin and p.active order by s.at desc limit 1),
      (select min(p.uid::text)::uuid from public.bread_people p where p.active and not p.admin and not p.accountant and p.customer is null having count(*)=1));
    alter table public.bread_customers enable trigger guard;
  end if;
end$$;
create index if not exists bread_customers_driver on public.bread_customers(driver);

-- As in 009_orders.sql, and now a driver corrects the customers that are theirs. Only an administrator gives a customer to a driver.
create or replace function bread.guard_customer() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='INSERT' then
    new.added_by=auth.uid();
    if auth.uid() is not null and not bread.is_admin() then new.start=0; new.active=true; new.price_fixed=false; new.driver=auth.uid(); end if;
  elsif auth.uid() is not null then
    new.added_by=old.added_by;
    if not bread.is_admin() then
      if old.driver is distinct from auth.uid() then return old; end if;
      if old.price_fixed then new.price=old.price; end if;
      new.start=old.start; new.active=old.active; new.price_fixed=old.price_fixed; new.driver=old.driver;
    end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;
alter policy "members read" on public.bread_customers using((select bread.sees_all()) or (driver=(select auth.uid()) and (select bread.is_member())));
alter policy "members add" on public.bread_customers with check((select bread.is_admin()) or (driver=(select auth.uid()) and (select bread.can_write())));
alter policy "members send again" on public.bread_customers
  using((select bread.is_admin()) or (driver=(select auth.uid()) and (select bread.can_write())))
  with check((select bread.is_admin()) or (driver=(select auth.uid()) and (select bread.can_write())));

create or replace function public.bread_balances() returns table(customer text,money numeric,boxes bigint)
language sql stable security definer set search_path='' as $$
  select c.id,
    c.start+coalesce(sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)-s.paid),0),
    coalesce(sum(s.out-s.back),0)
  from public.bread_customers c left join public.bread_sales s on s.customer=c.id and not s.gone
  where (select bread.sees_all()) or (c.driver=(select auth.uid()) and (select bread.is_member())) group by c.id$$;

create or replace function public.bread_place(shop text,lat double precision,lon double precision) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.can_write() or not(bread.is_admin() or exists(select 1 from public.bread_customers c where c.id=shop and c.driver=auth.uid()))
    then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_customers c set lat=bread_place.lat,lon=bread_place.lon where c.id=shop;
end$$;

-- An order always goes to the customer's own driver. A customer without one gets the driver the administrator chose.
alter table public.bread_orders alter column driver drop not null;
create or replace function bread.order_driver() returns trigger language plpgsql security definer set search_path='' as $$
declare own uuid;
begin
  if tg_op='UPDATE' and new.customer=old.customer and new.driver is not distinct from old.driver then return new; end if;
  select c.driver into own from public.bread_customers c where c.id=new.customer;
  if own is not null then new.driver=own;
  elsif new.driver is not null then
    if auth.uid() is not null and not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_customers c set driver=new.driver where c.id=new.customer;
  end if;
  return new;
end$$;
drop trigger if exists own_driver on public.bread_orders;
create trigger own_driver before insert or update on public.bread_orders for each row execute function bread.order_driver();
-- A customer who changes driver takes the open orders along.
create or replace function bread.move_orders() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.driver is distinct from old.driver then
    update public.bread_orders o set driver=new.driver,state='new' where o.customer=new.id and o.state in('new','going') and o.driver is distinct from new.driver;
  end if;
  return null;
end$$;
drop trigger if exists move_orders on public.bread_customers;
create trigger move_orders after update on public.bread_customers for each row execute function bread.move_orders();
revoke execute on function bread.order_driver(),bread.move_orders() from public;

/* ---- What a customer can do. These functions are the only door: a customer reads no table but their own account line. ---- */
-- The time left comes from the driver's phone. The position, the distance and the way are never sent.
create or replace function public.bread_client_home() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me text=bread.my_shop(); r jsonb;
begin
  if me is null then raise exception 'not allowed' using errcode='42501'; end if;
  select jsonb_build_object('name',c.name,'address',c.address,'active',c.active,'price',c.price,'per',(select s.per from public.bread_settings s),
    'money',c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)-s.paid) from public.bread_sales s where s.customer=me and not s.gone),0),
    'boxes',coalesce((select sum(s.out-s.back) from public.bread_sales s where s.customer=me and not s.gone),0),
    'orders',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'date',o.date,'q',o.q,'note',o.note,'state',o.state,'done_at',o.done_at,'mine',o.made_by=auth.uid(),
        'eta',case when o.state='going' then n.at+make_interval(secs=>n.left_s) end) order by o.date,o.id)
      from public.bread_orders o left join public.bread_now n on n.driver=o.driver and n.order_id=o.id and n.left_s is not null and n.at>now()-interval '3 minutes'
      where o.customer=me and (o.date>=current_date-30) and (o.state<>'off' or o.updated>now()-interval '3 days')),'[]'))
  into r from public.bread_customers c where c.id=me;
  return r;
end$$;
create or replace function public.bread_client_order(order_id text,day date,bags jsonb,words text) returns void
language plpgsql security definer set search_path='' as $$
declare me text=bread.my_shop(); today date=(now() at time zone 'Europe/Paris')::date; old public.bread_orders;
begin
  if me is null or not exists(select 1 from public.bread_customers c where c.id=me and c.active) then raise exception 'not allowed' using errcode='42501'; end if;
  if day is null or day not between today and today+60 or not bread.ok_bags(bags) or not exists(select 1 from jsonb_each_text(bags) b where b.value::numeric>0)
    or (select sum(b.value::numeric) from jsonb_each_text(bags) b)>100000 or length(coalesce(words,''))>300 then raise exception 'bad order' using errcode='22023'; end if;
  select * into old from public.bread_orders o where o.id=order_id for update;
  if found then
    if old.customer<>me or old.state<>'new' or old.made_by is distinct from auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_orders o set date=day,q=bags,note=coalesce(words,'') where o.id=order_id;
  else
    if (select count(*) from public.bread_orders o where o.customer=me and o.state in('new','going'))>=20 then raise exception 'too many' using errcode='54000'; end if;
    insert into public.bread_orders(id,date,driver,customer,q,note) values(order_id,day,null,me,bags,coalesce(words,''));
  end if;
end$$;
create or replace function public.bread_client_cancel(order_id text) returns void language plpgsql security definer set search_path='' as $$
begin
  update public.bread_orders o set state='off' where o.id=order_id and o.customer=bread.my_shop() and o.state='new' and o.made_by=auth.uid();
  if not found then raise exception 'not allowed' using errcode='42501'; end if;
end$$;

-- A customer's month: what was owed before, each delivery and payment, and the last 12 months.
-- For the customer, for their driver, and for the office.
create or replace function public.bread_statement(shop text,first date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a date=date_trunc('month',first); z date=date_trunc('month',first)+interval '1 month';
begin
  if not(coalesce(bread.my_shop()=shop,false) or bread.sees_all() or (bread.is_member() and exists(select 1 from public.bread_customers c where c.id=shop and c.driver=auth.uid())))
    then raise exception 'not allowed' using errcode='42501'; end if;
  return(with s as(select x.date,x.at,x.q,x.rate,x.paid,x.out,x.back,b.n,round(x.rate*b.n,2) m from public.bread_sales x
      cross join lateral(select coalesce(sum(value::numeric),0) n from jsonb_each_text(x.q)) b where x.customer=shop and not x.gone)
    select jsonb_build_object(
      'before',(select c.start from public.bread_customers c where c.id=shop)+coalesce((select sum(m-paid) from s where date<a),0),
      'rows',coalesce((select jsonb_agg(jsonb_build_object('date',date,'at',at,'q',q,'rate',rate,'money',m,'paid',paid,'out',out,'back',back) order by date,at) from s where date>=a and date<z),'[]'),
      'months',coalesce((select jsonb_agg(jsonb_build_object('k',k,'bags',bags,'money',money,'paid',paid) order by k) from(
        select to_char(date,'YYYY-MM') k,sum(n) bags,sum(m) money,sum(s.paid) paid from s where date>=a-interval '11 months' and date<z group by 1) g),'[]')));
end$$;

/* ---- Figures for the dashboard and the reports, over any days. The whole company for the office, their own for a driver. ---- */
create or replace function public.bread_report(first date,last date,step text,who uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare office boolean=bread.sees_all(); boss boolean=bread.is_admin(); f text;
begin
  if not office then
    if not bread.is_member() then raise exception 'not allowed' using errcode='42501'; end if;
    who=auth.uid();
  end if;
  if last<first or last-first>400 then raise exception 'too long' using errcode='22023'; end if;
  f=case step when 'hour' then 'HH24' when 'month' then 'YYYY-MM' else 'YYYY-MM-DD' end;
  return(with
    s as(select x.driver,x.date,x.at,x.paid,x.q,coalesce(x.customer,lower(trim(x.name))) shop,x.customer,x.name,b.n,round(x.rate*b.n,2) m,round(x.base*b.n,2) c,
        case when step='hour' then to_char(x.at at time zone 'Europe/Paris',f) else to_char(x.date,f) end k
      from public.bread_sales x cross join lateral(select coalesce(sum(value::numeric),0) n from jsonb_each_text(x.q)) b
      where not x.gone and x.date between first and last and (who is null or x.driver=who)),
    l as(select d.driver,d.date,d.started,b.n from public.bread_days d cross join lateral(select coalesce(sum(value::numeric),0) n from jsonb_each_text(d.load)) b
      where d.date between first and last and b.n>0 and (who is null or d.driver=who)),
    e as(select s.driver,s.date,min(s.at) f,max(s.at) t from s group by s.driver,s.date),
    w as(select e.driver,extract(epoch from e.t-case when l.started<e.f and l.started>e.f-interval '12 hours' then l.started else e.f end)/3600 h
      from e left join l on l.driver=e.driver and l.date=e.date where e.t-e.f<interval '18 hours')
    select jsonb_build_object(
      'series',coalesce((select jsonb_agg(jsonb_build_object('k',k,'bags',bags,'money',money,'paid',paid) order by k) from(select k,sum(n) bags,sum(m) money,sum(s.paid) paid from s group by k) g),'[]'),
      'shops',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'bags',bags,'money',money) order by money desc,name) from(
        select max(s.customer) id,coalesce(max(c.name),max(s.name)) name,sum(n) bags,sum(m) money from s left join public.bread_customers c on c.id=s.customer where n>0 group by shop order by 4 desc limit 8) g),'[]'),
      'sizes',jsonb_build_object('400',(select coalesce(sum((q->>'400')::numeric),0) from s),'350',(select coalesce(sum((q->>'350')::numeric),0) from s),'300',(select coalesce(sum((q->>'300')::numeric),0) from s)),
      'served',(select count(distinct shop) from s where n>0),
      'drivers',coalesce((select jsonb_agg(r) from(select p.uid driver,
        (select count(*) from(select date from l where l.driver=p.uid union select date from s where s.driver=p.uid and s.n>0) u) days,
        (select coalesce(sum(n),0) from l where l.driver=p.uid) loaded,
        (select coalesce(sum(n),0) from s where s.driver=p.uid) bags,
        (select count(*) from s where s.driver=p.uid and s.n>0) deliveries,
        (select count(distinct shop) from s where s.driver=p.uid and s.n>0) customers,
        (select coalesce(sum(m),0) from s where s.driver=p.uid) money,
        (select coalesce(sum(s.paid),0) from s where s.driver=p.uid) paid,
        case when boss or who=auth.uid() then (select coalesce(sum(r.km),0) from public.bread_trips r where r.driver=p.uid and r.date between first and last) end km,
        case when boss or who=auth.uid() then (select round(coalesce(sum(h),0)::numeric,2) from w where w.driver=p.uid) end hours,
        (select sum(c) from s where s.driver=p.uid and s.n>0) cost
        from public.bread_people p where p.customer is null and (who is null or p.uid=who)) r),'[]')));
end$$;

revoke execute on function public.bread_set_client(uuid,text),public.bread_client_home(),public.bread_client_order(text,date,jsonb,text),public.bread_client_cancel(text),
  public.bread_statement(text,date),public.bread_report(date,date,text,uuid) from public,anon;
grant execute on function public.bread_set_client(uuid,text),public.bread_client_home(),public.bread_client_order(text,date,jsonb,text),public.bread_client_cancel(text),
  public.bread_statement(text,date),public.bread_report(date,date,text,uuid) to authenticated;
notify pgrst,'reload schema';
