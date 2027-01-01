-- The demo data for the people who review the app at Apple and Google. Every name, address and number is made up.
-- build-demo.mjs puts this after the files in db/. It must never run on the real database: the first lines of the built file check that.
-- It can also run on a demo project made from an older version: accounts that exist keep their password.
create schema if not exists demo;
revoke all on schema demo from public;
create table if not exists demo.accounts(uid uuid primary key,login text not null,name text not null,admin boolean not null,price numeric,pass text not null);
alter table demo.accounts add column if not exists customer text;
alter table demo.accounts add column if not exists coordinator boolean not null default false;
insert into demo.accounts(uid,login,name,admin,price,pass,customer)
  select uid::uuid,login,name,admin,price,extensions.crypt(pass,extensions.gen_salt('bf')),customer from(values
  ('d0000000-0000-4000-8000-000000000001','demo.bureau','Bureau démo',true,null,'{{OFFICE}}',null),
  ('d0000000-0000-4000-8000-000000000002','demo.chauffeur','Livreur démo',false,.55,'{{DRIVER}}',null),
  ('d0000000-0000-4000-8000-000000000003','demo.lucas','Lucas',false,.55,gen_random_uuid()::text,null),
  ('d0000000-0000-4000-8000-000000000004','demo.sofia','Sofia',false,.6,gen_random_uuid()::text,null),
  ('d0000000-0000-4000-8000-000000000005','demo.client','Restaurant Le Cèdre',false,null,'{{CLIENT}}','demo-client-2')) a(uid,login,name,admin,price,pass,customer)
  on conflict do nothing;
update demo.accounts set name='Livreur démo' where login='demo.chauffeur';
-- The coordinator has the same password as the customer.
insert into demo.accounts(uid,login,name,admin,pass,coordinator)
  select 'd0000000-0000-4000-8000-000000000006','demo.coordinateur','Coordinateur démo',false,pass,true from demo.accounts where login='demo.client' on conflict do nothing;

-- A second customer, for the messages of demo.chauffeur. Nobody knows this password.
insert into demo.accounts(uid,login,name,admin,pass,customer)
  values('d0000000-0000-4000-8000-000000000007','demo.epicerie','Épicerie du Marché',false,extensions.crypt(gen_random_uuid()::text,extensions.gen_salt('bf')),'demo-client-1') on conflict do nothing;

-- Puts everything back as it was, with dates that end today. It runs once a day, so a reviewer never finds an empty or broken app.
create or replace function demo.refill() returns void language plpgsql security definer set search_path='' as $$
declare today date=(now() at time zone 'UTC')::date;
begin
  delete from public.bread_stock_moves where true; update public.bread_stock set started=null where started is not null;
  delete from public.bread_box_moves where true; delete from public.bread_batches where true; delete from public.bread_plans where true;
  delete from public.bread_subs where true; delete from public.bread_dues where true;
  delete from public.bread_sales where true; delete from public.bread_orders where true; delete from public.bread_days where true;
  delete from public.bread_points where true; delete from public.bread_trips where true; delete from public.bread_now where true;
  update public.bread_people set customer=null where customer is not null; delete from public.bread_customers where true;
  -- An account that a reviewer had deleted comes back with its first password.
  insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,recovery_token,email_change,email_change_token_new)
    select '00000000-0000-0000-0000-000000000000',uid,'authenticated','authenticated',login||'@bread-round.hikmagitz.github.io',pass,now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','','' from demo.accounts a
    where not exists(select 1 from auth.users u where u.id=a.uid);
  insert into auth.identities(id,user_id,provider_id,provider,identity_data,last_sign_in_at,created_at,updated_at)
    select gen_random_uuid(),uid,uid::text,'email',jsonb_build_object('sub',uid,'email',login||'@bread-round.hikmagitz.github.io','email_verified',true),now(),now(),now() from demo.accounts a
    where not exists(select 1 from auth.identities i where i.user_id=a.uid);
  insert into public.bread_people(uid,name,login,admin,price) select uid,name,login,admin,price from demo.accounts on conflict(uid) do update set login=excluded.login,closed=null,delete_asked=null;
  update auth.users u set encrypted_password=a.pass from demo.accounts a where a.uid=u.id;
  update public.bread_people p set name=a.name,admin=a.admin,accountant=false,coordinator=a.coordinator,active=true,price=a.price,updated=now() from demo.accounts a where a.uid=p.uid;
  update public.bread_settings set box_kg=1.5,per='{"400":10,"350":15,"300":15}' where id='main';
  -- Each customer has their own driver.
  insert into public.bread_customers(id,name,contact,phone,email,address,country,kind,note,price,start,lat,lon,driver)
    select id,name,contact,phone,email,address,country,kind,note,price,start,lat,lon,('d0000000-0000-4000-8000-00000000000'||d)::uuid from(values
    ('demo-client-1','Épicerie du Marché','Mme Exemple','01 99 00 11 22','epicerie@example.com','Place Saint-Louis, Metz','FR','shop','',.9,40,49.1160,6.1800,2),
    ('demo-client-2','Restaurant Le Cèdre','','','','Place de la Gare, Thionville','FR','restaurant','Livrer avant 11 h',.85,0,49.3580,6.1680,3),
    ('demo-client-3','Primeur Bellevue','','','','Rue Saint-Jean, Nancy','FR','shop','',.9,85,48.6900,6.1800,2),
    ('demo-client-4','Snack Riviera','','','','Rue de l’Alzette, Esch-sur-Alzette','LU','restaurant','',.95,0,49.4950,5.9820,3),
    ('demo-client-5','Lebensmittel Sonne','','','','Bahnhofstraße, Saarbrücken','DE','shop','',.88,25,49.2370,6.9910,4),
    ('demo-client-6','Grill Oasis','','','','Rue de Diekirch, Arlon','BE','restaurant','',.9,0,49.6850,5.8170,4),
    ('demo-client-7','Cupertino Bakery Café','','','','Stevens Creek Boulevard, Cupertino, California','','restaurant','For a route test in California',.95,0,37.3230,-122.0320,2),
    ('demo-client-8','Alimentation du Pont','','','','Place Duroc, Pont-à-Mousson','FR','shop','',.9,0,48.9040,6.0540,2),
    ('demo-client-9','Cantine des Halles','','','','Rue Serpenoise, Metz','FR','restaurant','',.86,0,49.1170,6.1740,2),
    ('demo-client-10','Marché Lumière','','','','Rue de Metz, Hagondange','FR','shop','',.9,0,49.2520,6.1660,3),
    ('demo-client-11','Brasserie du Fer','','','','Avenue de la Liberté, Dudelange','LU','restaurant','',.95,0,49.4800,6.0870,3),
    ('demo-client-12','Kiosk am Markt','','','','Kleiner Markt, Saarlouis','DE','shop','',.88,0,49.3140,6.7520,4),
    ('demo-client-13','Le Four d’Or','','','','Grand-Rue, Longwy','FR','shop','',.9,0,49.5200,5.7600,4)) c(id,name,contact,phone,email,address,country,kind,note,price,start,lat,lon,d);
  update public.bread_people p set customer=a.customer,updated=now() from demo.accounts a where a.uid=p.uid and a.customer is not null;
  -- A customer sees the profile of their driver.
  insert into public.bread_profiles as f(person,phone,vehicle,about) values
    ('d0000000-0000-4000-8000-000000000002','06 39 98 00 12','Renault Master blanc','Je passe le matin, avant 11 h.'),
    ('d0000000-0000-4000-8000-000000000003','06 39 98 00 13','Peugeot Boxer bleu','Appelez-moi si votre rideau est fermé.'),
    ('d0000000-0000-4000-8000-000000000004','06 39 98 00 14','Citroën Jumper gris','')
    on conflict(person) do update set phone=excluded.phone,vehicle=excluded.vehicle,about=excluded.about,updated=now();
  insert into public.bread_days(date,driver,load)
    select today-n,a.uid,jsonb_build_object('400',180+(n+k)%3*30,'350',120+(n+k)%4*30,'300',60+(n+k)%2*30)
    from generate_series(0,89) n,(select uid,row_number() over(order by uid) k from demo.accounts where price is not null) a where extract(isodow from today-n)<7 or n=0;
  -- Three months of sales. Only the last weeks still have unpaid deliveries and boxes to collect.
  insert into public.bread_sales(id,date,driver,name,customer,q,out,back,paid,rate,at)
    select format('demo-%s-%s-%s',n,x.k,s),today-n,x.uid,c.name,c.id,jsonb_build_object('400',b4,'350',b3,'300',10),o,case when n>9 then o else (n+s)%4+2 end,
      case when n<28 and (n+s)%4=3 then 0 else round((b4+b3+10)*c.price,2) end,c.price,
      least(((today-n)+make_time(6+s,(n*13+s*17+x.k*7)%60,0)) at time zone 'Europe/Paris',now()-make_interval(mins=>(6-s)*9))
    from generate_series(0,89) n cross join (select uid,row_number() over(order by uid)::int k from demo.accounts where price is not null) x cross join generate_series(0,4) s
      cross join lateral(select 20+(n+s)%3*10 b4,15+(n+s+x.k)%2*15 b3) q cross join lateral(select ceil(b4/10.0)::int+b3/15+1 o) z
      join (select *,row_number() over(partition by driver order by id)::int-1 i from public.bread_customers where id<>'demo-client-7') c on c.driver=x.uid and c.i=(s+2*n+x.k)%4
    where (extract(isodow from today-n)<7 or n=0) and (n>0 or s<3);
  -- Every evening a truck brings back what it did not leave at a customer.
  update public.bread_days d set boxes_out=x.o+4,boxes_back=case when d.date<today then x.b+4 else 0 end
    from(select s.driver,s.date,sum(s.out)::int o,sum(s.back)::int b from public.bread_sales s group by 1,2) x where x.driver=d.driver and x.date=d.date;
  insert into public.bread_box_moves(id,at,kind,place,customer,n,note) values
    ('demo-move-1',now()-interval '80 days','buy','depot',null,900,''),
    ('demo-move-2',now()-interval '6 days','lost','customer','demo-client-4',1,'Cassée');
  insert into public.bread_trips(date,driver,km)
    select d.date,d.driver,round((70+(extract(day from d.date)::int*7+ascii(right(d.driver::text,1))*11)%60)::numeric,1) from public.bread_days d;
  delete from public.bread_products where true;
  insert into public.bread_products(id,name,detail,price,base) values
    ('demo-product-1','Houmous maison','Pot de 250 g',2.9,1.6),('demo-product-2','Manakish au zaatar','Lot de 4',5.5,3.2),('demo-product-3','Baklava assortis','Boîte de 500 g',9.5,6);
  insert into public.bread_orders(id,date,driver,customer,q,note,state,made_by) values
    ('demo-order-1',today,null,'demo-client-7','{"400":20}','For a route test in California','new','d0000000-0000-4000-8000-000000000001'),
    ('demo-order-2',today,null,'demo-client-1','{"400":30,"350":15}','','new','d0000000-0000-4000-8000-000000000001'),
    ('demo-order-3',today,null,'demo-client-4','{"350":45}','','new','d0000000-0000-4000-8000-000000000001'),
    ('demo-order-4',today,null,'demo-client-2','{"400":30,"300":15}','','going','d0000000-0000-4000-8000-000000000005'),
    ('demo-order-5',today+1,null,'demo-client-2','{"400":20,"350":30}','','new','d0000000-0000-4000-8000-000000000005');
  update public.bread_orders set items='{"demo-product-1":6,"demo-product-3":2}' where id='demo-order-5';
  update public.bread_orders set items='{"demo-product-2":4}' where id='demo-order-2';
  insert into public.bread_batches(id,date,size,n,state,pos) values
    ('demo-batch-1',today,'400',100,'done',0),('demo-batch-2',today,'350',60,'oven',1),('demo-batch-3',today,'300',15,'todo',2);
  insert into public.bread_plans(date,extra,ready) values(today,'{"400":20}',array['d0000000-0000-4000-8000-000000000003']::uuid[]);
  -- The last one waits: the coordinator or the administrator accepts it.
  update public.bread_orders set accepted=now(),accepted_by='d0000000-0000-4000-8000-000000000001' where id<>'demo-order-5';
  -- The stock, counted this morning. Only the yeast is low.
  delete from public.bread_stock where size is null;
  insert into public.bread_stock(id,kind,name,unit,low) values('demo-stock-1','ingredient','Farine de blé','sack',10),('demo-stock-2','ingredient','Levure','kg',8),('demo-stock-3','ingredient','Sel fin','kg',10),
    ('demo-stock-4','packaging','Sachets vides','piece',4000),('demo-stock-5','packaging','Étiquettes','carton',3);
  update public.bread_stock set started=now()-interval '3 hours',gone=false,low=case when size is null then low else 30 end where true;
  insert into public.bread_stock_moves(id,item,at,kind,delta,n,made_by) select 'demo-count-'||item,item,now()-interval '3 hours','count',n,n,'d0000000-0000-4000-8000-000000000001'::uuid
    from(values('bread400',80),('bread350',45),('bread300',60),('demo-stock-1',34),('demo-stock-2',5),('demo-stock-3',26),('demo-stock-4',11800),('demo-stock-5',7)) c(item,n);
  -- Two conversations. Who tries the app accepts the rules first, as everyone does.
  delete from public.bread_chat_reports where true; delete from public.bread_chat_blocks where true; delete from public.bread_chat_terms where true; delete from public.bread_messages where true;
  insert into public.bread_messages(id,customer,driver,sender,body,at,seen)
    select 'demo-message-'||n,'demo-client-'||c,('d0000000-0000-4000-8000-00000000000'||d)::uuid,('d0000000-0000-4000-8000-00000000000'||w)::uuid,body,now()-make_interval(mins=>m),case when m>60 then now()-make_interval(mins=>m-5) end from(values
    (1,2,3,5,'Bonjour, pouvez-vous passer avant 11 h aujourd’hui ?',190),(2,2,3,3,'Bonjour, oui. Je commence par Thionville ce matin.',180),(3,2,3,5,'Merci. Les caisses vides sont prêtes.',170),(4,2,3,3,'Je charge le camion, à tout à l’heure.',25),
    (5,1,2,7,'Bonjour, il me reste 7 caisses vides à vous rendre.',150),(6,1,2,2,'Merci, je les prends à la prochaine livraison.',140),(7,1,2,7,'Entrez par la cour, la rue est en travaux.',20)) x(n,c,d,w,body,m);
end$$;

-- Two made-up trucks drive up and down between Metz and Thionville, one step a minute, so the map shows something live.
-- Lucas is on the way to the demo customer in Thionville, who sees the time left.
create or replace function demo.move() returns void language plpgsql security definer set search_path='' as $$
declare lats float8[]=array[49.1190,49.1560,49.2120,49.2520,49.3030,49.3580]; lons float8[]=array[6.1760,6.1740,6.1600,6.1660,6.1510,6.1680];
  a record; f float8; left_min float8; go text; i int; y float8; x float8; d date;
begin
  for a in select uid,row_number() over(order by uid) k from demo.accounts where login in('demo.lucas','demo.sofia') loop
    f=(floor(extract(epoch from now())/60)::bigint+a.k*17)%60; left_min=greatest(1,case when f<=30 then 30-f else 90-f end); f=(case when f>30 then 60-f else f end)/30*5; i=least(floor(f)::int,4);
    y=lats[i+1]+(lats[i+2]-lats[i+1])*(f-i); x=lons[i+1]+(lons[i+2]-lons[i+1])*(f-i);
    select o.id into go from public.bread_orders o where o.driver=a.uid and o.state='going' limit 1;
    insert into public.bread_now(driver,at,lat,lon,order_id,left_s,left_m) values(a.uid,now(),y,x,go,case when go is not null then left_min*60 end,case when go is not null then left_min*900 end)
      on conflict(driver) do update set at=excluded.at,lat=excluded.lat,lon=excluded.lon,order_id=excluded.order_id,left_s=excluded.left_s,left_m=excluded.left_m;
    i=0;
    -- The day is written for Europe and for California, where it can be another date.
    for d in select distinct (now() at time zone z)::date from unnest(array['Europe/Paris','America/Los_Angeles']) z loop
      insert into public.bread_points(driver,at,date,lat,lon) values(a.uid,now()+make_interval(secs=>i*.001),d,y,x) on conflict do nothing; i=i+1;
    end loop;
  end loop;
end$$;
revoke execute on all functions in schema demo from public;
select demo.refill();
select demo.move();
do $$ begin
  create extension if not exists pg_cron;
  perform cron.schedule('demo-refill','0 10 * * *','select demo.refill()');
  perform cron.schedule('demo-move','* * * * *','select demo.move()');
exception when others then raise notice 'No daily refill: %',sqlerrm; end $$;
