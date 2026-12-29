-- When a driver stops sharing, the administrators' map shows it at once. Run after 007_company_price.sql.
-- Safe to run twice, and it deletes nothing except positions older than two months, as before.
alter table public.bread_trips add column if not exists stopped boolean not null default false;

-- Same as before, and a new position means that the driver shares again.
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
    on conflict(date,driver) do update set km=excluded.km,stopped=false;
  delete from public.bread_points where at<now()-interval '2 months';
end$$;

create or replace function public.bread_stop_sharing(day date) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_trips t set stopped=true where t.driver=auth.uid() and t.date=day;
end$$;

drop function if exists public.bread_live(date);
create function public.bread_live(day date) returns table(driver uuid,at timestamptz,lat double precision,lon double precision,stopped boolean)
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  delete from public.bread_points b where b.at<now()-interval '2 months';
  return query select distinct on(b.driver) b.driver,b.at,b.lat,b.lon,coalesce(t.stopped,false) from public.bread_points b
    left join public.bread_trips t on t.driver=b.driver and t.date=b.date where b.date=day order by b.driver,b.at desc;
end$$;
revoke execute on function public.bread_stop_sharing(date),public.bread_live(date) from public,anon;
grant execute on function public.bread_stop_sharing(date),public.bread_live(date) to authenticated;
notify pgrst,'reload schema';
