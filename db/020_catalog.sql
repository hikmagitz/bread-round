-- The catalogue: products beside the bread, which customers can order. Administrators, coordinators and accountants add them.
-- A coordinator never sees or sets a price, and a product without a price waits before customers can order it.
-- Run after 019_stock.sql. Safe to run twice. It deletes nothing.
create table if not exists public.bread_products(
  id text primary key check(length(id) between 8 and 40), name text not null check(length(btrim(name)) between 1 and 60), detail text not null default '' check(length(detail)<=120),
  price numeric(10,2) check(price>0 and price<=10000), base numeric(10,2) check(base>=0 and base<=10000), active boolean not null default true,
  made_by uuid default auth.uid() references public.bread_people(uid) on delete set null, updated timestamptz not null default now());
alter table public.bread_products enable row level security;
revoke all on public.bread_products from public,anon,authenticated;
grant all on public.bread_products to service_role;

-- {"product": 3} in an order, {"product": {"n":3,"price":2.5,"name":"..."}} in a sale.
create or replace function bread.ok_items(j jsonb) returns boolean language sql immutable set search_path='' as $$
  select case when jsonb_typeof(j)<>'object' then false else (select count(*) from jsonb_object_keys(j))<=60 and not exists(
    select 1 from jsonb_each(j) e cross join lateral(select case jsonb_typeof(e.value) when 'object' then e.value->'n' else e.value end v) x
      where x.v is null or jsonb_typeof(x.v)<>'number' or case when jsonb_typeof(x.v)='number' then (x.v::text)::numeric not between 1 and 100000 or (x.v::text)::numeric<>trunc((x.v::text)::numeric) end) end$$;
revoke execute on function bread.ok_items(jsonb) from public;
grant execute on function bread.ok_items(jsonb) to authenticated,service_role;
alter table public.bread_orders add column if not exists items jsonb not null default '{}' check(bread.ok_items(items));
alter table public.bread_sales add column if not exists items jsonb not null default '{}' check(bread.ok_items(items));
alter table public.bread_sales add column if not exists bases jsonb not null default '{}';
alter table public.bread_sales add column if not exists extra numeric(12,2) not null default 0;
alter table public.bread_sales add column if not exists extra_base numeric(12,2) not null default 0;
grant insert(items),update(items) on public.bread_orders to authenticated;

-- The price and the name come from the catalogue when a product is first sold, and stay as they were after that.
create or replace function bread.stamp_items() returns trigger language plpgsql security definer set search_path='' as $$
declare e record; p public.bread_products; was jsonb='{}'; wasb jsonb='{}'; a jsonb='{}'; b jsonb='{}'; n numeric; pr numeric; ba numeric; t numeric=0; u numeric=0;
begin
  if not bread.ok_items(new.items) then raise exception 'bad items' using errcode='22023'; end if;
  if tg_op='UPDATE' then was=old.items; wasb=old.bases; end if;
  for e in select * from jsonb_each(new.items) loop
    n=(case jsonb_typeof(e.value) when 'object' then e.value->>'n' else e.value#>>'{}' end)::numeric;
    select * into p from public.bread_products x where x.id=e.key;
    if p.id is null and not was?e.key then raise exception 'unknown product' using errcode='22023'; end if;
    pr=case when was?e.key then (was->e.key->>'price')::numeric else coalesce(p.price,0) end;
    ba=case when was?e.key then coalesce((wasb->>e.key)::numeric,0) else coalesce(p.base,0) end;
    a=a||jsonb_build_object(e.key,jsonb_build_object('n',n,'price',pr,'name',case when was?e.key then was->e.key->>'name' else p.name end));
    b=b||jsonb_build_object(e.key,ba); t=t+round(n*pr,2); u=u+round(n*ba,2);
  end loop;
  new.items=a; new.bases=b; new.extra=t; new.extra_base=u; return new;
end$$;
revoke execute on function bread.stamp_items() from public;
drop trigger if exists stamp_items on public.bread_sales;
create trigger stamp_items before insert or update on public.bread_sales for each row execute function bread.stamp_items();

-- What each role may know of the catalogue.
create or replace function public.bread_catalog() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare office boolean=bread.sees_all(); staff boolean=bread.is_member(); coord boolean=bread.is_coordinator(); shop text=bread.my_shop();
begin
  if not(staff or coord or shop is not null) then raise exception 'not allowed' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'detail',p.detail,'active',p.active,'priced',p.price is not null)
      ||case when coord then '{}'::jsonb else jsonb_build_object('price',p.price) end||case when office or staff then jsonb_build_object('base',p.base) else '{}'::jsonb end order by lower(p.name))
    from public.bread_products p where staff or coord or (p.active and p.price is not null)),'[]');
end$$;
create or replace function public.bread_product(product text,name text,detail text,price numeric default null,base numeric default null,active boolean default true) returns void language plpgsql security definer set search_path='' as $$
declare office boolean=bread.sees_all();
begin
  if not(office or bread.is_coordinator()) then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_products as p(id,name,detail,price,base,active) values(product,btrim(bread_product.name),btrim(coalesce(bread_product.detail,'')),case when office then bread_product.price end,case when office then bread_product.base end,bread_product.active)
    on conflict(id) do update set name=excluded.name,detail=excluded.detail,active=excluded.active,updated=now(),
      price=case when office then excluded.price else p.price end,base=case when office then excluded.base else p.base end;
end$$;
revoke execute on function public.bread_catalog(),public.bread_product(text,text,text,numeric,numeric,boolean) from public,anon;
grant execute on function public.bread_catalog(),public.bread_product(text,text,text,numeric,numeric,boolean) to authenticated;

-- As before, and the products count in what a customer owes, in the month, and in the reports.
create or replace function public.bread_balances() returns table(customer text,money numeric,boxes bigint)
language sql stable security definer set search_path='' as $$
  select c.id,
    c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)+s.extra-s.paid) from public.bread_sales s where s.customer=c.id and not s.gone),0),
    b.n from public.bread_customers c join bread.shop_boxes() b on b.customer=c.id
  where (select bread.sees_all()) or (c.driver=(select auth.uid()) and (select bread.is_member()))$$;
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
      where o.customer=me and (o.date>=current_date-30) and (o.state<>'off' or o.updated>now()-interval '3 days')),'[]'))
  into r from public.bread_customers c where c.id=me;
  return r;
end$$;
create or replace function public.bread_statement(shop text,first date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a date=date_trunc('month',first); z date=date_trunc('month',first)+interval '1 month';
begin
  if not(coalesce(bread.my_shop()=shop,false) or bread.sees_all() or (bread.is_member() and exists(select 1 from public.bread_customers c where c.id=shop and c.driver=auth.uid())))
    then raise exception 'not allowed' using errcode='42501'; end if;
  return(with s as(select x.date,x.at,x.q,x.items,x.rate,x.paid,x.out,x.back,b.n,round(x.rate*b.n,2)+x.extra m from public.bread_sales x
      cross join lateral(select coalesce(sum(value::numeric),0) n from jsonb_each_text(x.q)) b where x.customer=shop and not x.gone)
    select jsonb_build_object(
      'before',(select c.start from public.bread_customers c where c.id=shop)+coalesce((select sum(m-paid) from s where date<a),0),
      'rows',coalesce((select jsonb_agg(jsonb_build_object('date',date,'at',at,'q',q,'items',items,'rate',rate,'money',m,'paid',paid,'out',out,'back',back) order by date,at) from s where date>=a and date<z),'[]'),
      'months',coalesce((select jsonb_agg(jsonb_build_object('k',k,'bags',bags,'money',money,'paid',paid) order by k) from(
        select to_char(date,'YYYY-MM') k,sum(n) bags,sum(m) money,sum(s.paid) paid from s where date>=a-interval '11 months' and date<z group by 1) g),'[]')));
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
    s as(select x.driver,x.date,x.at,x.paid,x.q,coalesce(x.customer,lower(trim(x.name))) shop,x.customer,x.name,x.items,b.n,b.n>0 or x.items<>'{}' d,round(x.rate*b.n,2)+x.extra m,case when b.n>0 then round(x.base*b.n,2) else 0 end+x.extra_base c,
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
        from public.bread_people p where p.customer is null and (who is null or p.uid=who)) r),'[]')));
end$$;
drop function if exists public.bread_client_order(text,date,jsonb,text);
create or replace function public.bread_client_order(order_id text,day date,bags jsonb,words text,extras jsonb default '{}') returns void
language plpgsql security definer set search_path='' as $$
declare me text=bread.my_shop(); today date=(now() at time zone 'Europe/Paris')::date; old public.bread_orders;
begin
  if me is null or not exists(select 1 from public.bread_customers c where c.id=me and c.active) then raise exception 'not allowed' using errcode='42501'; end if;
  if day is null or day not between today and today+60 or not bread.ok_bags(bags) or not(extras<>'{}' or exists(select 1 from jsonb_each_text(bags) b where b.value::numeric>0))
    or (select sum(b.value::numeric) from jsonb_each_text(bags) b)>100000 or length(coalesce(words,''))>300 then raise exception 'bad order' using errcode='22023'; end if;
  if not bread.ok_items(extras) or exists(select 1 from jsonb_object_keys(extras) k where not exists(select 1 from public.bread_products p where p.id=k and p.active and p.price is not null)) then raise exception 'unknown product' using errcode='22023'; end if;
  select * into old from public.bread_orders o where o.id=order_id for update;
  if found then
    if old.customer<>me or old.state<>'new' or old.accepted is not null or old.made_by is distinct from auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
    update public.bread_orders o set date=day,q=bags,items=extras,note=coalesce(words,'') where o.id=order_id;
  else
    if (select count(*) from public.bread_orders o where o.customer=me and o.state in('new','going'))>=20 then raise exception 'too many' using errcode='54000'; end if;
    insert into public.bread_orders(id,date,driver,customer,q,items,note) values(order_id,day,null,me,bags,extras,coalesce(words,''));
  end if;
end$$;
revoke execute on function public.bread_client_order(text,date,jsonb,text,jsonb) from public,anon;
grant execute on function public.bread_client_order(text,date,jsonb,text,jsonb) to authenticated;
notify pgrst,'reload schema';
