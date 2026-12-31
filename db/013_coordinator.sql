-- A coordinator: accepts the orders, sees where every truck is now and how much bread the day needs. Never a price, a debt or a payment.
-- Run after 012_delete_account.sql. Safe to run twice. It deletes nothing and changes no existing account.

alter table public.bread_people add column if not exists coordinator boolean not null default false;
alter table public.bread_people drop constraint if exists one_role;
alter table public.bread_people add constraint one_role check(admin::int+accountant::int+coordinator::int<=1);
alter table public.bread_people drop constraint if exists client_only;
alter table public.bread_people add constraint client_only check(customer is null or not(admin or accountant or coordinator));

-- Like a customer, a coordinator is not a member: every rule written before this file refuses them. Only what is below opens a door.
create or replace function bread.is_member() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and customer is null and not coordinator)$$;
create or replace function bread.can_write() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and not accountant and not coordinator and customer is null)$$;
create or replace function bread.is_coordinator() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and coordinator)$$;
-- Whoever runs the day: an administrator or a coordinator.
create or replace function bread.runs_day() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and (admin or coordinator))$$;
revoke execute on function bread.is_coordinator(),bread.runs_day() from public;
grant execute on function bread.is_coordinator(),bread.runs_day() to authenticated,service_role;

create or replace function public.bread_set_role(person uuid,role text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() or person=auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
  if role is null or role not in('driver','accountant','coordinator','admin') then raise exception 'unknown role' using errcode='22023'; end if;
  update public.bread_people set admin=(role='admin'),accountant=(role='accountant'),coordinator=(role='coordinator'),customer=null,updated=now() where uid=person;
  if not found then raise exception 'unknown person' using errcode='22023'; end if;
end$$;

/* ---- Accepting an order ---- */
-- An order from a customer waits for an answer. One written by the company is accepted at once.
do $$
begin
  if not exists(select 1 from information_schema.columns where table_schema='public' and table_name='bread_orders' and column_name='accepted') then
    alter table public.bread_orders add column accepted timestamptz, add column accepted_by uuid references public.bread_people(uid) on delete set null, add column refused timestamptz;
    update public.bread_orders o set accepted=now() where o.state<>'off' and (o.state<>'new' or not exists(select 1 from public.bread_people p where p.uid=o.made_by and p.customer is not null));
  end if;
end$$;
create or replace function bread.accept_own() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from public.bread_people p where p.uid=auth.uid() and p.customer is null) then new.accepted=now(); new.accepted_by=auth.uid(); end if;
  return new;
end$$;
revoke execute on function bread.accept_own() from public;
drop trigger if exists accept_own on public.bread_orders;
create trigger accept_own before insert on public.bread_orders for each row execute function bread.accept_own();
-- 'yes' accepts, 'no' refuses, 'wait' takes the answer back. Nothing changes once the driver has left.
create or replace function public.bread_order_answer(order_id text,answer text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  if answer is null or answer not in('yes','no','wait') then raise exception 'unknown answer' using errcode='22023'; end if;
  update public.bread_orders o set accepted=case when answer='yes' then now() end,accepted_by=case when answer='yes' then auth.uid() end,
    refused=case when answer='no' then now() end,state=case when answer='no' then 'off' else 'new' end
    where o.id=order_id and (o.state='new' or (o.state='off' and o.refused is not null));
  if not found then raise exception 'too late' using errcode='22023'; end if;
end$$;

alter policy "read orders" on public.bread_orders using((select bread.runs_day()) or (driver=(select auth.uid()) and (select bread.is_member())));
alter policy "add orders" on public.bread_orders with check((select bread.runs_day()) or (driver=(select auth.uid()) and (select bread.can_write())));
alter policy "change orders" on public.bread_orders
  using((select bread.runs_day()) or (driver=(select auth.uid()) and made_by=(select auth.uid()) and (select bread.can_write())))
  with check((select bread.runs_day()) or (driver=(select auth.uid()) and made_by=(select auth.uid()) and (select bread.can_write())));

-- As in 010_clients.sql, and a coordinator can choose the driver of a customer who has none, and place a customer on the map.
create or replace function bread.order_driver() returns trigger language plpgsql security definer set search_path='' as $$
declare own uuid;
begin
  if tg_op='UPDATE' and new.customer=old.customer and new.driver is not distinct from old.driver then return new; end if;
  select c.driver into own from public.bread_customers c where c.id=new.customer;
  if own is not null then new.driver=own;
  elsif new.driver is not null then
    if auth.uid() is not null and not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_customers c set driver=new.driver where c.id=new.customer;
  end if;
  return new;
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
      if old.driver is distinct from auth.uid() then return old; end if;
      if old.price_fixed then new.price=old.price; end if;
      new.start=old.start; new.active=old.active; new.price_fixed=old.price_fixed; new.driver=old.driver;
    end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;
create or replace function public.bread_place(shop text,lat double precision,lon double precision) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not(bread.runs_day() or (bread.can_write() and exists(select 1 from public.bread_customers c where c.id=shop and c.driver=auth.uid())))
    then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_customers c set lat=bread_place.lat,lon=bread_place.lon where c.id=shop;
end$$;

/* ---- Where the trucks are: today only for a coordinator. Past trips stay with the administrators. ---- */
alter policy "administrators read" on public.bread_now using((select bread.runs_day()));
create or replace function public.bread_live(day date) returns table(driver uuid,at timestamptz,lat double precision,lon double precision,stopped boolean)
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() and not(bread.is_coordinator() and coalesce(day=(now() at time zone 'Europe/Paris')::date,false)) then raise exception 'not allowed' using errcode='42501'; end if;
  delete from public.bread_points b where b.at<now()-interval '2 months';
  return query select distinct on(b.driver) b.driver,b.at,b.lat,b.lon,coalesce(t.stopped,false) from public.bread_points b
    left join public.bread_trips t on t.driver=b.driver and t.date=b.date where b.date=day order by b.driver,b.at desc;
end$$;

/* ---- What the coordinator's screens need: names, places, loads and bags sold. No amount of money is in it. ---- */
create or replace function public.bread_board() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare today date=(now() at time zone 'Europe/Paris')::date;
begin
  if not bread.is_coordinator() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object(
    'box_kg',(select s.box_kg from public.bread_settings s limit 1),'per',(select s.per-'bag' from public.bread_settings s limit 1),
    'people',coalesce((select jsonb_agg(jsonb_build_object('uid',p.uid,'name',p.name,'admin',p.admin,'accountant',p.accountant,'coordinator',p.coordinator,'active',p.active,
        'client',p.customer,'phone',case when p.customer is null and not p.admin and not p.accountant then f.phone end))
      from public.bread_people p left join public.bread_profiles f on f.person=p.uid),'[]'),
    'customers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'phone',c.phone,'address',c.address,'country',c.country,'driver',c.driver,'active',c.active,'lat',c.lat,'lon',c.lon)) from public.bread_customers c),'[]'),
    'days',coalesce((select jsonb_agg(jsonb_build_object('driver',coalesce(d.driver,s.driver),'date',coalesce(d.date,s.date),'load',coalesce(d.load,'{}'),'sold',coalesce(s.sold,'{}')))
      from(select x.driver,x.date,x.load from public.bread_days x where x.date>=today-8) d
      full join(select g.driver,g.date,jsonb_object_agg(g.k,g.n) sold from(select x.driver,x.date,b.key k,sum(b.value::numeric) n from public.bread_sales x cross join lateral jsonb_each_text(x.q) b
        where not x.gone and x.date>=today-8 group by 1,2,3) g group by 1,2) s on s.driver=d.driver and s.date=d.date),'[]'));
end$$;

-- As in 011_profiles.sql, and a coordinator reads and writes their own profile.
create or replace function public.bread_profile(who uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare me text=bread.my_shop(); r jsonb;
begin
  if me is not null then
    if who is not null and who<>auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
    select jsonb_build_object('name',c.name,'contact',c.contact,'phone',c.phone,'email',c.email,'address',c.address,'country',c.country,
      'driver',(select jsonb_build_object('name',p.name,'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,''))
        from public.bread_people p left join public.bread_profiles f on f.person=p.uid where p.uid=c.driver and p.active and p.customer is null))
    into r from public.bread_customers c where c.id=me;
    return r;
  end if;
  if not(bread.is_member() or bread.is_coordinator()) or (who is not null and who<>auth.uid() and not bread.sees_all()) then raise exception 'not allowed' using errcode='42501'; end if;
  select jsonb_build_object('name',p.name,'login',p.login,'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,''))
  into r from public.bread_people p left join public.bread_profiles f on f.person=p.uid where p.uid=coalesce(who,auth.uid()) and p.customer is null;
  return r;
end$$;
create or replace function public.bread_set_profile(person uuid,phone text,vehicle text,about text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not(bread.is_member() or bread.is_coordinator()) or person is null or (person<>auth.uid() and not bread.is_admin())
    or not exists(select 1 from public.bread_people p where p.uid=bread_set_profile.person and p.customer is null) then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_profiles as f(person,phone,vehicle,about) values(bread_set_profile.person,btrim(coalesce(bread_set_profile.phone,'')),btrim(coalesce(bread_set_profile.vehicle,'')),btrim(coalesce(bread_set_profile.about,'')))
    on conflict on constraint bread_profiles_pkey do update set phone=excluded.phone,vehicle=excluded.vehicle,about=excluded.about,updated=now();
end$$;

/* ---- The customer's side: they see that the order was accepted, and change it only before that. ---- */
create or replace function public.bread_client_order(order_id text,day date,bags jsonb,words text) returns void
language plpgsql security definer set search_path='' as $$
declare me text=bread.my_shop(); today date=(now() at time zone 'Europe/Paris')::date; old public.bread_orders;
begin
  if me is null or not exists(select 1 from public.bread_customers c where c.id=me and c.active) then raise exception 'not allowed' using errcode='42501'; end if;
  if day is null or day not between today and today+60 or not bread.ok_bags(bags) or not exists(select 1 from jsonb_each_text(bags) b where b.value::numeric>0)
    or (select sum(b.value::numeric) from jsonb_each_text(bags) b)>100000 or length(coalesce(words,''))>300 then raise exception 'bad order' using errcode='22023'; end if;
  select * into old from public.bread_orders o where o.id=order_id for update;
  if found then
    if old.customer<>me or old.state<>'new' or old.accepted is not null or old.made_by is distinct from auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_orders o set date=day,q=bags,note=coalesce(words,'') where o.id=order_id;
  else
    if (select count(*) from public.bread_orders o where o.customer=me and o.state in('new','going'))>=20 then raise exception 'too many' using errcode='54000'; end if;
    insert into public.bread_orders(id,date,driver,customer,q,note) values(order_id,day,null,me,bags,coalesce(words,''));
  end if;
end$$;
create or replace function public.bread_client_cancel(order_id text) returns void language plpgsql security definer set search_path='' as $$
begin
  update public.bread_orders o set state='off' where o.id=order_id and o.customer=bread.my_shop() and o.state='new' and o.accepted is null and o.made_by=auth.uid();
  if not found then raise exception 'not allowed' using errcode='42501'; end if;
end$$;
create or replace function public.bread_client_home() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me text=bread.my_shop(); r jsonb;
begin
  if me is null then raise exception 'not allowed' using errcode='42501'; end if;
  select jsonb_build_object('name',c.name,'address',c.address,'active',c.active,'price',c.price,'per',(select s.per from public.bread_settings s),
    'money',c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)-s.paid) from public.bread_sales s where s.customer=me and not s.gone),0),
    'boxes',coalesce((select sum(s.out-s.back) from public.bread_sales s where s.customer=me and not s.gone),0),
    'orders',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'date',o.date,'q',o.q,'note',o.note,'state',o.state,'done_at',o.done_at,'mine',o.made_by=auth.uid(),'accepted',o.accepted is not null,'refused',o.refused is not null,
        'eta',case when o.state='going' then n.at+make_interval(secs=>n.left_s) end) order by o.date,o.id)
      from public.bread_orders o left join public.bread_now n on n.driver=o.driver and n.order_id=o.id and n.left_s is not null and n.at>now()-interval '3 minutes'
      where o.customer=me and (o.date>=current_date-30) and (o.state<>'off' or o.updated>now()-interval '3 days')),'[]'))
  into r from public.bread_customers c where c.id=me;
  return r;
end$$;
revoke execute on function public.bread_order_answer(text,text),public.bread_board() from public,anon;
grant execute on function public.bread_order_answer(text,text),public.bread_board() to authenticated;
notify pgrst,'reload schema';
