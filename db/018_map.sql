-- The map with every driver and every customer is for administrators only. A coordinator no longer gets a position, and a driver keeps their own customers.
-- Run after 017_box_price.sql. Safe to run twice. It deletes no order, sale or position.
alter policy "administrators read" on public.bread_now using((select bread.is_admin()));
create or replace function public.bread_live(day date) returns table(driver uuid,at timestamptz,lat double precision,lon double precision,stopped boolean)
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  delete from public.bread_points b where b.at<now()-interval '2 months';
  return query select distinct on(b.driver) b.driver,b.at,b.lat,b.lon,coalesce(t.stopped,false) from public.bread_points b
    left join public.bread_trips t on t.driver=b.driver and t.date=b.date where b.date=day order by b.driver,b.at desc;
end$$;
create or replace function public.bread_place(shop text,lat double precision,lon double precision) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not(bread.is_admin() or (bread.can_write() and exists(select 1 from public.bread_customers c where c.id=shop and c.driver=auth.uid())))
    then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_customers c set lat=bread_place.lat,lon=bread_place.lon where c.id=shop;
end$$;
create or replace function public.bread_board() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare today date=(now() at time zone 'Europe/Paris')::date;
begin
  if not bread.is_coordinator() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object(
    'box_kg',(select s.box_kg from public.bread_settings s limit 1),'per',(select s.per-'bag' from public.bread_settings s limit 1),
    'people',coalesce((select jsonb_agg(jsonb_build_object('uid',p.uid,'name',p.name,'admin',p.admin,'accountant',p.accountant,'coordinator',p.coordinator,'active',p.active,
        'client',p.customer,'phone',case when p.customer is null and not p.admin and not p.accountant then f.phone end))
      from public.bread_people p left join public.bread_profiles f on f.person=p.uid),'[]'),
    'customers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'phone',c.phone,'address',c.address,'country',c.country,'driver',c.driver,'active',c.active)) from public.bread_customers c),'[]'),
    'days',coalesce((select jsonb_agg(jsonb_build_object('driver',coalesce(d.driver,s.driver),'date',coalesce(d.date,s.date),'load',coalesce(d.load,'{}'),'sold',coalesce(s.sold,'{}')))
      from(select x.driver,x.date,x.load from public.bread_days x where x.date>=today-8) d
      full join(select g.driver,g.date,jsonb_object_agg(g.k,g.n) sold from(select x.driver,x.date,b.key k,sum(b.value::numeric) n from public.bread_sales x cross join lateral jsonb_each_text(x.q) b
        where not x.gone and x.date>=today-8 group by 1,2,3) g group by 1,2) s on s.driver=d.driver and s.date=d.date),'[]'));
end$$;

-- The way of a delivery starts where the truck was, so it moves out of the orders, which a coordinator reads.
create table if not exists public.bread_ways(order_id text primary key references public.bread_orders(id) on delete cascade, path text not null check(length(path)<=300000));
alter table public.bread_ways enable row level security;
revoke all on public.bread_ways from public,anon,authenticated;
grant select on public.bread_ways to authenticated;
grant all on public.bread_ways to service_role;
drop policy if exists "administrators read" on public.bread_ways;
create policy "administrators read" on public.bread_ways for select to authenticated using((select bread.is_admin()));
insert into public.bread_ways select o.id,o.path from public.bread_orders o where o.path<>'' on conflict do nothing;
create or replace function bread.keep_way() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.state in('new','off') then delete from public.bread_ways w where w.order_id=new.id;
  elsif new.path<>'' then insert into public.bread_ways as w values(new.id,new.path) on conflict(order_id) do update set path=excluded.path; end if;
  new.path=''; return new;
end$$;
revoke execute on function bread.keep_way() from public;
drop trigger if exists way on public.bread_orders;
create trigger way before update on public.bread_orders for each row execute function bread.keep_way();
update public.bread_orders set path='' where path<>'';
notify pgrst,'reload schema';
