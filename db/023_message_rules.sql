-- What the phone stores ask for in messages: rules to accept first, a filter of insults and threats, reports for the administrators, and blocking.
-- Run after 022_messages.sql. Safe to run twice. Running 022 again puts the older functions back: run this file after it each time.
create table if not exists public.bread_chat_terms(uid uuid primary key references public.bread_people(uid) on delete cascade, at timestamptz not null default now());
-- One line per person who blocked. The conversation is closed for both while a line is there.
create table if not exists public.bread_chat_blocks(
  customer text not null references public.bread_customers(id) on delete cascade, driver uuid not null references public.bread_people(uid) on delete cascade,
  by_uid uuid not null references public.bread_people(uid) on delete cascade, at timestamptz not null default now(), primary key(customer,driver,by_uid));
-- A report points at the message and keeps no copy of it, so the message is still gone after three months. The report goes then too.
create table if not exists public.bread_chat_reports(
  id text primary key check(length(id) between 8 and 40), customer text not null references public.bread_customers(id) on delete cascade,
  driver uuid not null references public.bread_people(uid) on delete cascade, reporter uuid not null references public.bread_people(uid) on delete cascade,
  message text references public.bread_messages(id) on delete set null, reason text not null check(reason in('insult','threat','unwanted','other')),
  note text not null default '' check(length(note)<=300), at timestamptz not null default now(), settled timestamptz, settled_by uuid references public.bread_people(uid) on delete set null);
create index if not exists bread_chat_reports_shop on public.bread_chat_reports(customer);
create index if not exists bread_chat_reports_message on public.bread_chat_reports(message);
create table if not exists bread.bad_words(words text primary key);
do $$ declare t text; begin
  foreach t in array array['bread_chat_terms','bread_chat_blocks','bread_chat_reports'] loop
    execute format('alter table public.%I enable row level security',t);execute format('revoke all on public.%I from public,anon,authenticated',t);execute format('grant all on public.%I to service_role',t);
  end loop;
end $$;
revoke all on bread.bad_words from public;

-- Plain insults and threats in the five languages. Words with an ordinary meaning are left out: a "bâtard" is also a loaf.
insert into bread.bad_words(words) select unnest(array[
 'connard','connards','connasse','salope','salopes','enculé','enculés','pute','putes','fils de pute','fdp','ntm','nique ta mère','nique ta race','ta gueule','pédé','tapette','bougnoule','négro','je vais te tuer','je vais te buter','je te tue','va crever',
 'fuck','fucking','fuck you','motherfucker','asshole','bitch','bitches','cunt','whore','nigger','faggot','i will kill you','i ll kill you','kill yourself',
 'arschloch','hurensohn','fotze','wichser','schlampe','missgeburt','fick dich','kanake','ich bring dich um','ich bringe dich um','ich töte dich',
 'klootzak','hoer','hoerenzoon','kankerlijer','kankerhoer','teringlijer','kutwijf','flikker','ik maak je dood','ik vermoord je',
 'شرموطة','شرموط','قحبة','كس امك','كسمك','ابن الكلب','ابن الشرموطة','منيوك','عاهرة','ساقتلك','سوف اقتلك'])
on conflict do nothing;
-- Small letters, no accents or Arabic vowel signs, one space between words: "Fils  de PUTE !" and "fils de pute" are the same.
create or replace function bread.plain_words(t text) returns text language sql immutable set search_path='' as $$
  select ' '||btrim(regexp_replace(translate(regexp_replace(lower(t),'[\u064b-\u0652\u0640]','','g'),'àâäáãçéèêëíìîïñóòôöõúùûüÿأإآ','aaaaaceeeeiiiinooooouuuuyااا'),'[^a-z0-9\u0621-\u064a]+',' ','g'))||' '$$;
create or replace function bread.rude(t text) returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from bread.bad_words b where strpos(bread.plain_words(t),bread.plain_words(b.words))>0)$$;
revoke execute on function bread.plain_words(text),bread.rude(text) from public;

create or replace function bread.old_messages() returns void language sql security definer set search_path='' as $$
  delete from public.bread_messages where at<now()-interval '3 months';
  delete from public.bread_chat_reports where at<now()-interval '3 months'$$;
revoke execute on function bread.old_messages() from public;

create or replace function public.bread_chat_agree() returns void language plpgsql security definer set search_path='' as $$
begin
  if coalesce(bread.chat_role(),'admin')='admin' then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_chat_terms(uid) values(auth.uid()) on conflict do nothing;
end$$;
-- "blocked" is who closed the conversation: me, other, office, or nothing. "agreed" is for the person asking. "reports" is for administrators.
create or replace function public.bread_chats() returns jsonb language plpgsql security definer set search_path='' as $$
declare r text=bread.chat_role(); shop text=bread.my_shop(); ok_ boolean=exists(select 1 from public.bread_chat_terms t where t.uid=auth.uid());
begin
  if r is null then raise exception 'not allowed' using errcode='42501'; end if;
  perform bread.old_messages();
  return coalesce((select jsonb_agg(jsonb_build_object('customer',c.id,'name',c.name,'driver',c.driver,'reach',case when r='client' then d.uid is not null else c.driver=auth.uid() and c.active and a.ok end,
      'last',l.body,'at',l.at,'from',l.side,'new',n.n,'agreed',ok_,'blocked',k.who,'reports',p.n) order by p.n desc,l.at desc nulls last,c.name)
    from public.bread_customers c
    left join public.bread_people d on d.uid=c.driver and d.active
    cross join lateral(select exists(select 1 from public.bread_people x where x.customer=c.id and x.active) ok) a
    left join lateral(select m.body,m.at,case when m.sender=m.driver then 'driver' else 'client' end side from public.bread_messages m
      where m.customer=c.id and (r<>'driver' or m.driver=auth.uid()) order by m.at desc limit 1) l on true
    cross join lateral(select count(*) n from public.bread_messages m where r<>'admin' and m.customer=c.id and m.seen is null
      and case when r='client' then m.sender=m.driver else m.driver=auth.uid() and m.sender<>m.driver end) n
    cross join lateral(select case when bool_or(b.by_uid=auth.uid()) then 'me' when bool_or(x.admin) then 'office' when bool_or(b.by_uid=b.driver) then case r when 'admin' then 'driver' else 'other' end
        when count(*)>0 then case when r='admin' then 'client' when r='client' then 'me' else 'other' end end who
      from public.bread_chat_blocks b join public.bread_people x on x.uid=b.by_uid where b.customer=c.id and b.driver=case when r='driver' then auth.uid() else c.driver end) k
    cross join lateral(select count(*) n from public.bread_chat_reports x where r='admin' and x.customer=c.id and x.settled is null) p
    where case r when 'client' then c.id=shop when 'driver' then l.at is not null or (c.driver=auth.uid() and c.active and a.ok) else l.at is not null or p.n>0 or k.who is not null end),'[]');
end$$;
create or replace function public.bread_say(message text,shop text,words text) returns void language plpgsql security definer set search_path='' as $$
declare r text=bread.chat_role(); d uuid;
begin
  select c.driver into d from public.bread_customers c join public.bread_people p on p.uid=c.driver and p.active where c.id=shop and c.active;
  if r is null or r='admin' or (r='client' and shop is distinct from bread.my_shop()) or (r='driver' and d is distinct from auth.uid()) then raise exception 'not allowed' using errcode='42501'; end if;
  if d is null or (r='driver' and not exists(select 1 from public.bread_people x where x.customer=shop and x.active)) then raise exception 'nobody to write to' using errcode='22023'; end if;
  if not exists(select 1 from public.bread_chat_terms t where t.uid=auth.uid()) then raise exception 'rules not accepted' using errcode='22023'; end if;
  if exists(select 1 from public.bread_chat_blocks b where b.customer=shop and b.driver=d) then raise exception 'blocked' using errcode='22023'; end if;
  if bread.rude(words) then raise exception 'forbidden words' using errcode='22023'; end if;
  if (select count(*) from public.bread_messages m where m.sender=auth.uid() and m.at>now()-interval '10 minutes')>=40 then raise exception 'too many messages' using errcode='22023'; end if;
  insert into public.bread_messages(id,customer,driver,sender,body) values(message,shop,d,auth.uid(),btrim(words)) on conflict(id) do nothing;
end$$;
-- A customer or a driver reports one message of the other side, or the other side as a whole when "about" is empty.
create or replace function public.bread_chat_report(report text,shop text,about text,why text,words text) returns void language plpgsql security definer set search_path='' as $$
declare r text=bread.chat_role(); d uuid;
begin
  if r is null or r='admin' or (r='client' and shop is distinct from bread.my_shop()) then raise exception 'not allowed' using errcode='42501'; end if;
  if about is not null then select m.driver into d from public.bread_messages m where m.id=about and m.customer=shop and (m.sender=m.driver)=(r='client') and (r='client' or m.driver=auth.uid());
  elsif r='client' then select c.driver into d from public.bread_customers c where c.id=shop;
  else select auth.uid() into d where exists(select 1 from public.bread_customers c where c.id=shop and c.driver=auth.uid()) or exists(select 1 from public.bread_messages m where m.customer=shop and m.driver=auth.uid()); end if;
  if d is null then raise exception 'not allowed' using errcode='42501'; end if;
  if (select count(*) from public.bread_chat_reports x where x.reporter=auth.uid() and x.at>now()-interval '1 day')>=20 then raise exception 'too many messages' using errcode='22023'; end if;
  insert into public.bread_chat_reports(id,customer,driver,reporter,message,reason,note) values(report,shop,d,auth.uid(),about,why,btrim(coalesce(words,''))) on conflict(id) do nothing;
end$$;
-- A customer or a driver closes the conversation, and opens again what they closed themselves. An administrator can do both for anyone.
create or replace function public.bread_chat_block(shop text,on_ boolean) returns void language plpgsql security definer set search_path='' as $$
declare r text=bread.chat_role(); d uuid;
begin
  select c.driver into d from public.bread_customers c where c.id=shop;
  if r='driver' and d is distinct from auth.uid() then d:=null; end if;
  if r is null or d is null or (r='client' and shop is distinct from bread.my_shop()) then raise exception 'not allowed' using errcode='42501'; end if;
  if on_ then insert into public.bread_chat_blocks(customer,driver,by_uid) values(shop,d,auth.uid()) on conflict do nothing;
  else delete from public.bread_chat_blocks b where b.customer=shop and b.driver=d and (r='admin' or b.by_uid=auth.uid()
    or (r='client' and exists(select 1 from public.bread_people x where x.uid=b.by_uid and x.customer=shop))); end if;
end$$;
create or replace function public.bread_chat_reports() returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if bread.chat_role() is distinct from 'admin' then raise exception 'not allowed' using errcode='42501'; end if;
  perform bread.old_messages();
  return coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'customer',x.customer,'shop',c.name,'driver',d.name,'by',case when x.reporter=x.driver then 'driver' else 'client' end,'reason',x.reason,'note',x.note,'at',x.at,'message',m.id,'body',m.body) order by x.at)
    from public.bread_chat_reports x join public.bread_customers c on c.id=x.customer join public.bread_people d on d.uid=x.driver left join public.bread_messages m on m.id=x.message where x.settled is null),'[]');
end$$;
create or replace function public.bread_chat_settle(report text,remove boolean) returns void language plpgsql security definer set search_path='' as $$
declare m text;
begin
  if bread.chat_role() is distinct from 'admin' then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_chat_reports x set settled=now(),settled_by=auth.uid() where x.id=report and x.settled is null returning x.message into m;
  if remove and m is not null then delete from public.bread_messages where id=m; end if;
end$$;
revoke execute on function public.bread_chat_agree(),public.bread_chats(),public.bread_say(text,text,text),public.bread_chat_report(text,text,text,text,text),public.bread_chat_block(text,boolean),public.bread_chat_reports(),public.bread_chat_settle(text,boolean) from public,anon;
grant execute on function public.bread_chat_agree(),public.bread_chats(),public.bread_say(text,text,text),public.bread_chat_report(text,text,text,text,text),public.bread_chat_block(text,boolean),public.bread_chat_reports(),public.bread_chat_settle(text,boolean) to authenticated;

-- A closed account also takes its reports, its blocks and its acceptance with it.
create or replace function bread.drop_messages() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='UPDATE' then
    delete from public.bread_messages m where m.sender=new.uid;delete from public.bread_chat_reports x where x.reporter=new.uid;
    delete from public.bread_chat_blocks b where b.by_uid=new.uid;delete from public.bread_chat_terms t where t.uid=new.uid;
  elsif old.customer is not null and not exists(select 1 from public.bread_people x where x.customer=old.customer) then delete from public.bread_messages m where m.customer=old.customer; end if;
  return null;
end$$;
revoke execute on function bread.drop_messages() from public;
notify pgrst,'reload schema';
