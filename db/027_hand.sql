-- A delivery made by someone who does not use the app: only their name is written. The office finishes it for them.
-- Run after 026_stock_weight.sql. Safe to run twice. It deletes nothing and changes no customer, order or sale.

-- "hand" is that name. An order, a sale or a replacement then has no driver account behind it.
alter table public.bread_orders add column if not exists hand text;
alter table public.bread_sales add column if not exists hand text;
alter table public.bread_cover add column if not exists hand text;
alter table public.bread_orders alter column driver drop not null;
alter table public.bread_sales alter column driver drop not null;
alter table public.bread_cover alter column driver drop not null;
alter table public.bread_orders drop constraint if exists one_hand;
-- An order can also wait for a driver, with neither.
alter table public.bread_orders add constraint one_hand check((driver is null or hand is null) and (hand is null or length(btrim(hand)) between 2 and 40));
alter table public.bread_sales drop constraint if exists one_hand;
alter table public.bread_sales add constraint one_hand check((driver is null)=(hand is not null) and (hand is null or length(btrim(hand)) between 2 and 40));
alter table public.bread_cover drop constraint if exists one_hand;
alter table public.bread_cover add constraint one_hand check((driver is null)=(hand is not null) and (hand is null or length(btrim(hand)) between 2 and 40));

-- As in 025_cover.sql, and an order can go to a name.
create or replace function bread.order_driver() returns trigger language plpgsql security definer set search_path='' as $$
declare own uuid; h text;
begin
  if tg_op='UPDATE' and new.customer=old.customer and new.date=old.date and (new.driver is not distinct from old.driver or (new.driver is null and new.hand is not null)) then return new; end if;
  select k.driver,k.hand into own,h from public.bread_cover k where k.customer=new.customer and k.date=new.date;
  if h is not null then new.driver=null; new.hand=h; return new; end if;
  if own is null then select c.driver into own from public.bread_customers c where c.id=new.customer; end if;
  if own is not null then new.driver=own;
  elsif new.driver is not null then
    if auth.uid() is not null and not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_customers c set driver=new.driver where c.id=new.customer;
  end if;
  if new.driver is not null then new.hand=null; end if;
  return new;
end$$;
create or replace function bread.cover_orders() returns trigger language plpgsql security definer set search_path='' as $$
declare shop text=case when tg_op='DELETE' then old.customer else new.customer end; day date=case when tg_op='DELETE' then old.date else new.date end; d uuid; h text;
begin
  select k.driver,k.hand into d,h from public.bread_cover k where k.customer=shop and k.date=day;
  if d is null and h is null then select c.driver into d from public.bread_customers c where c.id=shop; end if;
  update public.bread_orders o set driver=d,hand=h,state='new' where o.customer=shop and o.date=day and o.state in('new','going') and (o.driver is distinct from d or o.hand is distinct from h);
  return null;
end$$;
create or replace function bread.close_order() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.order_id is null then return null; end if;
  if new.gone then update public.bread_orders o set state='new',done_at=null where o.id=new.order_id and o.driver is not distinct from new.driver and o.state='done';
  else update public.bread_orders o set state='done',done_at=new.at where o.id=new.order_id and o.driver is not distinct from new.driver and o.state in('new','going'); end if;
  return null;
end$$;
-- Nobody records a load for them, so their sale takes the bread out of the stock.
create or replace function bread.stock_hand() returns trigger language plpgsql security definer set search_path='' as $$
declare k text; a numeric; b numeric;
begin
  foreach k in array array['300','350','400'] loop
    a=0; if tg_op='UPDATE' then if old.hand is not null and not old.gone then a=coalesce((old.q->>k)::numeric,0); end if; end if;
    b=case when new.hand is not null and not new.gone then coalesce((new.q->>k)::numeric,0) else 0 end;
    perform bread.stock_bread(k,'loaded',a-b);
  end loop;
  return null;
end$$;
revoke execute on function bread.order_driver(),bread.cover_orders(),bread.close_order(),bread.stock_hand() from public;
drop trigger if exists stock on public.bread_sales;
create trigger stock after insert or update on public.bread_sales for each row execute function bread.stock_hand();

drop function if exists public.bread_cover_set(text[],date,uuid);
create or replace function public.bread_cover_set(shops text[],day date,person uuid default null,hand text default null) returns void language plpgsql security definer set search_path='' as $$
declare today date=(now() at time zone 'Europe/Paris')::date; h text=nullif(regexp_replace(btrim(coalesce(bread_cover_set.hand,'')),'\s+',' ','g'),'');
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  if day is null or day not between today and today+60 or coalesce(cardinality(shops),0) not between 1 and 1000 or (person is not null and h is not null) or length(h) not between 2 and 40
    or (person is not null and not exists(select 1 from public.bread_people p where p.uid=person and p.active and not p.accountant and not p.coordinator and p.customer is null)) then raise exception 'bad choice' using errcode='22023'; end if;
  delete from public.bread_cover k using public.bread_customers c where c.id=k.customer and k.customer=any(shops) and k.date=day and h is null and (person is null or c.driver=person);
  if person is not null or h is not null then
    insert into public.bread_cover as k(customer,date,driver,hand,made_by) select c.id,day,person,h,auth.uid() from public.bread_customers c where c.id=any(shops) and (h is not null or c.driver is distinct from person)
      on conflict on constraint bread_cover_pkey do update set driver=excluded.driver,hand=excluded.hand,made_by=excluded.made_by,at=now() where k.driver is distinct from excluded.driver or k.hand is distinct from excluded.hand;
  end if;
end$$;

-- The office finishes the delivery: what was left, the boxes, and for an administrator the money. A coordinator never sees or enters an amount.
create or replace function public.bread_hand_done(order_id text,sale text,hand text,q jsonb,items jsonb default '{}',boxes_left int default 0,boxes_back int default 0,paid numeric default 0,rate numeric default null) returns void
language plpgsql security definer set search_path='' as $$
declare o public.bread_orders; c public.bread_customers; h text=regexp_replace(btrim(coalesce(bread_hand_done.hand,'')),'\s+',' ','g'); n numeric; boss boolean=bread.is_admin();
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  select * into o from public.bread_orders x where x.id=bread_hand_done.order_id for update;
  if exists(select 1 from public.bread_sales s where s.id=sale and s.order_id=bread_hand_done.order_id) then return; end if; -- sent twice by a phone that lost the network
  if o.id is null or o.state not in('new','going') then raise exception 'too late' using errcode='22023'; end if;
  if o.date>(now() at time zone 'Europe/Paris')::date then raise exception 'bad day' using errcode='22023'; end if;
  if length(h) not between 2 and 40 then raise exception 'bad name' using errcode='22023'; end if;
  if not bread.ok_bags(bread_hand_done.q) then raise exception 'bad bags' using errcode='22023'; end if;
  select coalesce(sum(b.value::numeric),0) into n from jsonb_each_text(bread_hand_done.q) b;
  if n=0 and coalesce(bread_hand_done.items,'{}')='{}' and coalesce(boxes_left,0)=0 and coalesce(boxes_back,0)=0 then raise exception 'nothing' using errcode='22023'; end if;
  select * into c from public.bread_customers x where x.id=o.customer;
  if n>0 and c.price is null then
    if not boss or coalesce(bread_hand_done.rate,0)<=0 then raise exception 'no price' using errcode='22023'; end if;
    update public.bread_customers x set price=bread_hand_done.rate where x.id=c.id;
  end if;
  update public.bread_orders x set driver=null,hand=h,accepted=coalesce(x.accepted,now()),accepted_by=coalesce(x.accepted_by,auth.uid()) where x.id=o.id;
  insert into public.bread_sales(id,date,driver,hand,name,customer,q,items,out,back,paid,rate,order_id,at)
    values(sale,o.date,null,h,left(c.name,60),c.id,bread_hand_done.q,coalesce(bread_hand_done.items,'{}'),coalesce(boxes_left,0),coalesce(boxes_back,0),case when boss then coalesce(bread_hand_done.paid,0) else 0 end,coalesce(c.price,bread_hand_done.rate,0),o.id,now());
end$$;
revoke execute on function public.bread_cover_set(text[],date,uuid,text),public.bread_hand_done(text,text,text,jsonb,jsonb,int,int,numeric,numeric) from public,anon;
grant execute on function public.bread_cover_set(text[],date,uuid,text),public.bread_hand_done(text,text,text,jsonb,jsonb,int,int,numeric,numeric) to authenticated;

-- The functions below are as before, and give the name where there is no account.
create or replace function public.bread_covers() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare all_ boolean=bread.sees_all() or bread.runs_day();
begin
  if not all_ and not bread.is_member() then raise exception 'not allowed' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('shop',k.customer,'date',k.date,'driver',k.driver,'hand',k.hand,'name',coalesce(p.name,k.hand)) order by k.date,c.name)
    from public.bread_cover k left join public.bread_people p on p.uid=k.driver join public.bread_customers c on c.id=k.customer
    where k.date>=(now() at time zone 'Europe/Paris')::date and (all_ or k.driver=auth.uid() or c.driver=auth.uid())),'[]');
end$$;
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
  ,'cover',coalesce((select jsonb_agg(jsonb_build_object('date',k.date,'name',coalesce(p.name,k.hand),'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,'')) order by k.date)
      from public.bread_cover k left join public.bread_people p on p.uid=k.driver and p.active left join public.bread_profiles f on f.person=p.uid where k.customer=me and (p.uid is not null or k.hand is not null) and k.date>=(now() at time zone 'Europe/Paris')::date),'[]'))
  into r from public.bread_customers c where c.id=me;
  return r;
end$$;
create or replace function public.bread_order_log(first date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a date=date_trunc('month',first);
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'date',o.date,'customer',o.customer,'name',c.name,'driver',coalesce(p.name,o.hand),'q',o.q,'items',o.items,'state',o.state,'refused',o.refused is not null,'sales',s.n,'money',s.money,'paid',s.paid)
      order by o.date desc,c.name,o.id) from public.bread_orders o join public.bread_customers c on c.id=o.customer left join public.bread_people p on p.uid=o.driver
    cross join lateral(select count(*) n,coalesce(sum(round(x.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(x.q) b),2)+x.extra),0) money,coalesce(sum(x.paid),0) paid
      from public.bread_sales x where x.order_id=o.id and not x.gone) s where o.date>=a and o.date<a+interval '1 month'),'[]');
end$$;
create or replace function public.bread_boxes(day date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare total bigint; lost bigint;
begin
  if not bread.sees_boxes() then
    if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
    return jsonb_build_object('before',coalesce((select t.n from bread.truck_boxes(day) t where t.driver=auth.uid()),0));
  end if;
  select coalesce(sum(m.n) filter(where m.kind='buy'),0),coalesce(sum(m.n) filter(where m.kind='lost'),0) into total,lost from public.bread_box_moves m where not m.gone;
  return jsonb_build_object('bought',total,'lost',lost,
    'trucks',coalesce((select jsonb_agg(jsonb_build_object('driver',t.driver,'n',t.n)) from bread.truck_boxes() t where t.n<>0 or exists(select 1 from public.bread_people p where p.uid=t.driver and p.active)),'[]'),
    'shops',coalesce((select jsonb_agg(jsonb_build_object('customer',s.customer,'n',s.n,'since',s.since)) from bread.shop_boxes() s where s.n<>0),'[]'),
    'count',(select jsonb_build_object('at',m.at,'n',m.n,'expected',m.expected) from public.bread_box_moves m where m.kind='count' and not m.gone order by m.at desc limit 1),
    'log',coalesce((select jsonb_agg(l order by l.at desc) from(select * from(
        select x.at,'sale' kind,x.driver,x.customer,coalesce(c.name,x.name) name,x.out a,x.back b,coalesce(x.hand,'') note,null::text id from public.bread_sales x left join public.bread_customers c on c.id=x.customer where not x.gone and x.date>=day-31 and x.out+x.back>0
        union all select greatest(d.started,d.date::timestamptz),'day',d.driver,null,null,d.boxes_out,d.boxes_back,'',null from public.bread_days d where d.date>=day-31 and d.boxes_out+d.boxes_back>0
        union all select m.at,m.kind,m.driver,m.customer,c.name,m.n,m.expected,m.note,m.id from public.bread_box_moves m left join public.bread_customers c on c.id=m.customer where not m.gone and m.at>=day-31
      ) u order by u.at desc limit 100) l),'[]'));
end$$;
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
    s as(select x.driver,x.hand,x.date,x.at,x.paid,x.q,coalesce(x.customer,lower(trim(x.name))) shop,x.customer,x.name,x.items,b.n,b.n>0 or x.items<>'{}' d,round(x.rate*b.n,2)+x.extra m,case when b.n>0 then round(x.base*b.n,2) else 0 end+x.extra_base c,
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
        select max(s.customer) id,coalesce(max(c.name),max(s.name)) name,sum(n) bags,sum(m) money from s left join public.bread_customers c on c.id=s.customer where d group by shop order by 4 desc limit 8) g),'[]'),
      'sizes',jsonb_build_object('400',(select coalesce(sum((q->>'400')::numeric),0) from s),'350',(select coalesce(sum((q->>'350')::numeric),0) from s),'300',(select coalesce(sum((q->>'300')::numeric),0) from s)),
      'products',coalesce((select jsonb_agg(jsonb_build_object('name',name,'n',n,'money',money) order by money desc,name) from(select max(e.value->>'name') name,sum((e.value->>'n')::numeric) n,sum(round((e.value->>'n')::numeric*(e.value->>'price')::numeric,2)) money from s cross join lateral jsonb_each(s.items) e group by e.key) g),'[]'),
      'served',(select count(distinct shop) from s where d),
      'drivers',coalesce((select jsonb_agg(r) from(select p.uid driver,
        (select count(*) from(select date from l where l.driver=p.uid union select date from s where s.driver=p.uid and s.d) u) days,
        (select coalesce(sum(n),0) from l where l.driver=p.uid) loaded,
        (select coalesce(sum(n),0) from s where s.driver=p.uid) bags,
        (select count(*) from s where s.driver=p.uid and s.d) deliveries,
        (select count(distinct shop) from s where s.driver=p.uid and s.d) customers,
        (select coalesce(sum(m),0) from s where s.driver=p.uid) money,
        (select coalesce(sum(s.paid),0) from s where s.driver=p.uid) paid,
        case when boss or who=auth.uid() then (select coalesce(sum(r.km),0) from public.bread_trips r where r.driver=p.uid and r.date between first and last) end km,
        case when boss or who=auth.uid() then (select round(coalesce(sum(h),0)::numeric,2) from w where w.driver=p.uid) end hours,
        (select sum(c) from s where s.driver=p.uid and s.d) cost
        from public.bread_people p where p.customer is null and (who is null or p.uid=who)) r),'[]')
      ||coalesce((select jsonb_agg(r) from(select null::uuid driver,s.hand,count(distinct s.date) filter(where s.d) days,0 loaded,coalesce(sum(s.n),0) bags,count(*) filter(where s.d) deliveries,count(distinct s.shop) filter(where s.d) customers,
        coalesce(sum(s.m),0) money,coalesce(sum(s.paid),0) paid,null::numeric km,null::numeric hours,null::numeric cost from s where s.hand is not null group by s.hand) r),'[]')));
end$$;
notify pgrst,'reload schema';
