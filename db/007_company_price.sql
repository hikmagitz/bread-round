-- The driver's price is what the driver pays the company for each bag sold. It is never a selling price.
-- Run after 006_prices.sql. Safe to run twice, and it deletes no data.
create or replace function bread.stamp_sale() returns trigger language plpgsql security definer set search_path='' as $$
declare c public.bread_customers; own numeric;
begin
  select * into c from public.bread_customers where id=new.customer;
  select p.price into own from public.bread_people p where p.uid=new.driver;
  if tg_op='INSERT' then
    new.base=own;
    if c.price_fixed and c.price is not null and not coalesce(bread.is_admin(),false) then new.rate=c.price;
    elsif coalesce(new.rate,0)=0 then new.rate=coalesce(c.price,0); end if;
  else
    new.base=coalesce(old.base,own); new.at=old.at; -- keeps the price of the day it was sold, once there is one
    if coalesce(new.rate,0)=0 or (c.price_fixed and not coalesce(bread.is_admin(),false)) then new.rate=old.rate; end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;

-- A driver's first price also counts for the sales saved before it. A later price counts for new sales only.
create or replace function public.bread_set_price(person uuid,price numeric) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_people p set price=bread_set_price.price,updated=now() where p.uid=person;
  if not found then raise exception 'unknown person' using errcode='22023'; end if;
  if bread_set_price.price is not null then
    update public.bread_sales s set base=bread_set_price.price where s.driver=person and s.base is null;
  end if;
end$$;
update public.bread_sales s set base=p.price from public.bread_people p where p.uid=s.driver and s.base is null and p.price is not null;

-- The monthly report, with what each driver has to pay the company (empty while the driver has no price).
drop function if exists public.bread_month(date);
create or replace function public.bread_month(first date)
returns table(driver uuid,days bigint,loaded numeric,bags numeric,deliveries bigint,customers bigint,money numeric,paid numeric,km numeric,hours numeric,cost numeric)
language sql stable security definer set search_path='' as $$
  with span as(select date_trunc('month',first)::date a,(date_trunc('month',first)+interval '1 month')::date z),
  s as(select x.driver,x.date,x.at,x.paid,coalesce(x.customer,lower(trim(x.name))) who,b.n,round(x.rate*b.n,2) m,round(x.base*b.n,2) c from public.bread_sales x
    cross join lateral(select coalesce(sum(value::numeric),0) n from jsonb_each_text(x.q)) b,span
    where not x.gone and x.date>=span.a and x.date<span.z),
  l as(select d.driver,d.date,d.started,b.n from public.bread_days d
    cross join lateral(select coalesce(sum(value::numeric),0) n from jsonb_each_text(d.load)) b,span
    where d.date>=span.a and d.date<span.z and b.n>0),
  e as(select s.driver,s.date,min(s.at) f,max(s.at) t from s group by s.driver,s.date),
  w as(select e.driver,extract(epoch from e.t-case when l.started<e.f and l.started>e.f-interval '12 hours' then l.started else e.f end)/3600 h
    from e left join l on l.driver=e.driver and l.date=e.date where e.t-e.f<interval '18 hours')
  select p.uid,
    (select count(*) from(select date from l where l.driver=p.uid union select date from s where s.driver=p.uid and s.n>0) u),
    (select coalesce(sum(n),0) from l where l.driver=p.uid),
    (select coalesce(sum(n),0) from s where s.driver=p.uid),
    (select count(*) from s where s.driver=p.uid and s.n>0),
    (select count(distinct who) from s where s.driver=p.uid and s.n>0),
    (select coalesce(sum(m),0) from s where s.driver=p.uid),
    (select coalesce(sum(s.paid),0) from s where s.driver=p.uid),
    (select coalesce(sum(r.km),0) from public.bread_trips r,span where r.driver=p.uid and r.date>=span.a and r.date<span.z),
    (select round(coalesce(sum(h),0)::numeric,2) from w where w.driver=p.uid),
    (select sum(c) from s where s.driver=p.uid and s.n>0)
  from public.bread_people p where (select bread.is_admin())$$;
revoke execute on function public.bread_month(date) from public,anon;
grant execute on function public.bread_month(date) to authenticated;
notify pgrst,'reload schema';
