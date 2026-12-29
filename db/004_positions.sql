-- Driver positions during the round, and the monthly report. Run after 003_accountants.sql.
-- Safe to run twice. The only thing it ever deletes is positions older than two months.
create table if not exists public.bread_points(
  driver uuid not null references public.bread_people(uid) on delete cascade,
  at timestamptz not null, date date not null,
  lat double precision not null check(lat between -90 and 90),
  lon double precision not null check(lon between -180 and 180),
  primary key(driver,at));
create index if not exists bread_points_at on public.bread_points(at);
create index if not exists bread_points_day on public.bread_points(driver,date);
-- Distance per day. It stays after the positions are deleted, for the monthly report.
create table if not exists public.bread_trips(
  date date not null, driver uuid not null references public.bread_people(uid) on delete cascade,
  km numeric not null default 0, primary key(date,driver));

alter table public.bread_points enable row level security;
alter table public.bread_trips enable row level security;
revoke all on public.bread_points,public.bread_trips from anon,authenticated;
grant select on public.bread_points,public.bread_trips to authenticated;
grant all on public.bread_points,public.bread_trips to service_role;
drop policy if exists "administrators read" on public.bread_points;
drop policy if exists "administrators read" on public.bread_trips;
create policy "administrators read" on public.bread_points for select to authenticated using((select bread.is_admin()));
create policy "administrators read" on public.bread_trips for select to authenticated using((select bread.is_admin()));

-- When the first load of the day was saved: the start of the round. Positions are never used to count hours.
alter table public.bread_days add column if not exists started timestamptz;
create or replace function bread.stamp_day() returns trigger language plpgsql set search_path='' as $$
begin
  if tg_op='INSERT' then new.started=clock_timestamp(); else new.started=old.started; end if;
  new.updated=clock_timestamp(); return new;
end$$;
revoke execute on function bread.stamp_day() from public;
drop trigger if exists touch on public.bread_days;
create trigger touch before insert or update on public.bread_days for each row execute function bread.stamp_day();

-- A driver's phone sends its own positions: [{"at":..., "lat":..., "lon":...}]. Sending the same ones twice changes nothing.
create or replace function public.bread_send_points(day date,points jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare me uuid=auth.uid();
begin
  if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
  if jsonb_typeof(points)<>'array' or jsonb_array_length(points)>500 then raise exception 'bad positions' using errcode='22023'; end if;
  insert into public.bread_points(driver,at,date,lat,lon)
    select me,p.at,day,p.lat,p.lon from jsonb_to_recordset(points) p(at timestamptz,lat double precision,lon double precision)
    where p.at between now()-interval '3 days' and now()+interval '10 minutes'
      and day between (p.at-interval '1 day')::date and (p.at+interval '1 day')::date
      and p.lat between -90 and 90 and p.lon between -180 and 180
    on conflict do nothing;
  insert into public.bread_trips(date,driver,km)
    select day,me,round(coalesce(sum(12742*asin(least(1,sqrt(power(sin(radians(lat-lat0)/2),2)
      +cos(radians(lat0))*cos(radians(lat))*power(sin(radians(lon-lon0)/2),2))))) filter(where lat0 is not null),0)::numeric,2)
    from(select lat,lon,lag(lat) over w lat0,lag(lon) over w lon0 from public.bread_points b where b.driver=me and b.date=day window w as(order by b.at)) s
    having count(*)>0
    on conflict(date,driver) do update set km=excluded.km;
  delete from public.bread_points where at<now()-interval '2 months';
end$$;

-- Last position of each driver on that day. Administrators only.
drop function if exists public.bread_live(date);
create or replace function public.bread_live(day date) returns table(driver uuid,at timestamptz,lat double precision,lon double precision)
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  delete from public.bread_points b where b.at<now()-interval '2 months';
  return query select distinct on(b.driver) b.driver,b.at,b.lat,b.lon from public.bread_points b where b.date=day order by b.driver,b.at desc;
end$$;

-- One line per driver for a month. Administrators only.
-- Hours go from the first load of the day to the last sale or payment. Without a load time, they start at the first sale.
drop function if exists public.bread_month(date);
create or replace function public.bread_month(first date)
returns table(driver uuid,days bigint,loaded numeric,bags numeric,deliveries bigint,customers bigint,money numeric,paid numeric,km numeric,hours numeric)
language sql stable security definer set search_path='' as $$
  with span as(select date_trunc('month',first)::date a,(date_trunc('month',first)+interval '1 month')::date z),
  s as(select x.driver,x.date,x.at,x.paid,coalesce(x.customer,lower(trim(x.name))) who,b.n,round(x.rate*b.n,2) m from public.bread_sales x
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
    (select round(coalesce(sum(h),0)::numeric,2) from w where w.driver=p.uid)
  from public.bread_people p where (select bread.is_admin())$$;

revoke execute on function public.bread_send_points(date,jsonb),public.bread_live(date),public.bread_month(date) from public,anon;
grant execute on function public.bread_send_points(date,jsonb),public.bread_live(date),public.bread_month(date) to authenticated;
notify pgrst,'reload schema';
