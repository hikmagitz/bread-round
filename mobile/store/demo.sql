-- The demo data for the people who review the app at Apple and Google. Every name, address and number is made up.
-- build-demo.mjs puts this after the files in db/. It must never run on the real database: the first lines of the built file check that.
create schema demo;
revoke all on schema demo from public;
create table demo.accounts(uid uuid primary key,login text not null,name text not null,admin boolean not null,price numeric,pass text not null);
insert into demo.accounts values
  ('d0000000-0000-4000-8000-000000000001','demo.bureau','Bureau démo',true,null,'{{OFFICE}}'),
  ('d0000000-0000-4000-8000-000000000002','demo.chauffeur','Chauffeur démo',false,.55,'{{DRIVER}}'),
  ('d0000000-0000-4000-8000-000000000003','demo.lucas','Lucas',false,.55,gen_random_uuid()::text),
  ('d0000000-0000-4000-8000-000000000004','demo.sofia','Sofia',false,.6,gen_random_uuid()::text);
update demo.accounts set pass=extensions.crypt(pass,extensions.gen_salt('bf'));

insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,recovery_token,email_change,email_change_token_new)
  select '00000000-0000-0000-0000-000000000000',uid,'authenticated','authenticated',login||'@bread-round.hikmagitz.github.io',pass,now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','','' from demo.accounts;
insert into auth.identities(id,user_id,provider_id,provider,identity_data,last_sign_in_at,created_at,updated_at)
  select gen_random_uuid(),uid,uid::text,'email',jsonb_build_object('sub',uid,'email',login||'@bread-round.hikmagitz.github.io','email_verified',true),now(),now(),now() from demo.accounts;
insert into public.bread_people(uid,name,login,admin,price) select uid,name,login,admin,price from demo.accounts;

-- Puts everything back as it was, with dates that end today. It runs once a day, so a reviewer never finds an empty or broken app.
create function demo.refill() returns void language plpgsql security definer set search_path='' as $$
declare today date=(now() at time zone 'UTC')::date;
begin
  delete from public.bread_sales where true; delete from public.bread_orders where true; delete from public.bread_days where true;
  delete from public.bread_points where true; delete from public.bread_trips where true; delete from public.bread_now where true;
  delete from public.bread_customers where true;
  update auth.users u set encrypted_password=a.pass from demo.accounts a where a.uid=u.id;
  update public.bread_people p set name=a.name,admin=a.admin,accountant=false,active=true,price=a.price,updated=now() from demo.accounts a where a.uid=p.uid;
  update public.bread_settings set box_kg=1.5,per='{"400":10,"350":15,"300":15}' where id='main';
  insert into public.bread_customers(id,name,contact,phone,email,address,country,kind,note,price,start,lat,lon) values
    ('demo-client-1','Épicerie du Marché','Mme Exemple','01 99 00 11 22','epicerie@example.com','Place Saint-Louis, Metz','FR','shop','',.9,40,49.1160,6.1800),
    ('demo-client-2','Restaurant Le Cèdre','','','','Place de la Gare, Thionville','FR','restaurant','Livrer avant 11 h',.85,0,49.3545,6.1690),
    ('demo-client-3','Primeur Bellevue','','','','Rue Saint-Jean, Nancy','FR','shop','',.9,85,48.6900,6.1800),
    ('demo-client-4','Snack Riviera','','','','Rue de l’Alzette, Esch-sur-Alzette','LU','restaurant','',.95,0,49.4950,5.9820),
    ('demo-client-5','Lebensmittel Sonne','','','','Bahnhofstraße, Saarbrücken','DE','shop','',.88,25,49.2370,6.9910),
    ('demo-client-6','Grill Oasis','','','','Rue de Diekirch, Arlon','BE','restaurant','',.9,0,49.6850,5.8170),
    ('demo-client-7','Cupertino Bakery Café','','','','Stevens Creek Boulevard, Cupertino, California','','restaurant','For a route test in California',.95,0,37.3230,-122.0320);
  insert into public.bread_days(date,driver,load)
    select today-n,a.uid,jsonb_build_object('400',180+(n+k)%3*30,'350',120+(n+k)%4*30,'300',60+(n+k)%2*30)
    from generate_series(0,27) n,(select uid,row_number() over(order by uid) k from demo.accounts where not admin) a where extract(isodow from today-n)<7 or n=0;
  insert into public.bread_sales(id,date,driver,name,customer,q,out,back,paid,rate,at)
    select format('demo-%s-%s-%s',n,k,s),today-n,x.uid,c.name,c.id,jsonb_build_object('400',b4,'350',b3),ceil(b4/10.0)::int+ceil(b3/15.0)::int,(n+s)%4+2,
      case when (n+s)%4=3 then 0 else round((b4+b3)*c.price,2) end,c.price,
      least(((today-n)+make_time(6+s,(n*13+s*17+k*7)%60,0)) at time zone 'Europe/Paris',now()-make_interval(mins=>(6-s)*9))
    from generate_series(0,27) n cross join (select uid,row_number() over(order by uid)::int k from demo.accounts where not admin) x cross join generate_series(0,4) s
      cross join lateral(select 20+(n+s)%3*10 b4,15+(n+s+x.k)%2*15 b3) q
      join public.bread_customers c on c.id='demo-client-'||(1+(s+x.k+n)%6)
    where (extract(isodow from today-n)<7 or n=0) and (n>0 or s<3);
  insert into public.bread_trips(date,driver,km)
    select d.date,d.driver,round((70+(extract(day from d.date)::int*7+ascii(right(d.driver::text,1))*11)%60)::numeric,1) from public.bread_days d;
  insert into public.bread_orders(id,date,driver,customer,q,note,made_by) values
    ('demo-order-1',today,'d0000000-0000-4000-8000-000000000002','demo-client-7','{"400":20}','For a route test in California','d0000000-0000-4000-8000-000000000001'),
    ('demo-order-2',today,'d0000000-0000-4000-8000-000000000002','demo-client-2','{"400":30,"350":15}','','d0000000-0000-4000-8000-000000000001'),
    ('demo-order-3',today,'d0000000-0000-4000-8000-000000000003','demo-client-4','{"350":45}','','d0000000-0000-4000-8000-000000000001');
end$$;

-- Two made-up trucks drive up and down between Metz and Thionville, one step a minute, so the map shows something live.
create function demo.move() returns void language plpgsql security definer set search_path='' as $$
declare lats float8[]=array[49.1190,49.1560,49.2120,49.2520,49.3030,49.3580]; lons float8[]=array[6.1760,6.1740,6.1600,6.1660,6.1510,6.1680];
  a record; f float8; i int; y float8; x float8; d date;
begin
  for a in select uid,row_number() over(order by uid) k from demo.accounts where login in('demo.lucas','demo.sofia') loop
    f=(floor(extract(epoch from now())/60)::bigint+a.k*17)%60; f=(case when f>30 then 60-f else f end)/30*5; i=least(floor(f)::int,4);
    y=lats[i+1]+(lats[i+2]-lats[i+1])*(f-i); x=lons[i+1]+(lons[i+2]-lons[i+1])*(f-i);
    insert into public.bread_now(driver,at,lat,lon) values(a.uid,now(),y,x) on conflict(driver) do update set at=excluded.at,lat=excluded.lat,lon=excluded.lon;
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
