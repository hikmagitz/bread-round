-- Messages between a customer and the driver who delivers to them.
-- Run after 021_passes.sql. Safe to run twice. Messages are deleted three months after they are sent, for everyone.
-- The customer and their driver read and write. Administrators read every conversation. Coordinators and accountants see nothing.
create table if not exists public.bread_messages(
  id text primary key check(length(id) between 8 and 40), customer text not null references public.bread_customers(id) on delete cascade,
  driver uuid not null references public.bread_people(uid) on delete cascade, sender uuid not null references public.bread_people(uid) on delete cascade,
  body text not null check(length(btrim(body)) between 1 and 1000), at timestamptz not null default clock_timestamp(), seen timestamptz);
create index if not exists bread_messages_chat on public.bread_messages(customer,at);
create index if not exists bread_messages_sender on public.bread_messages(sender,at);
create index if not exists bread_messages_driver on public.bread_messages(driver);
create index if not exists bread_messages_at on public.bread_messages(at);
alter table public.bread_messages enable row level security;
revoke all on public.bread_messages from public,anon,authenticated;
grant all on public.bread_messages to service_role;

-- What the signed-in person is in the messages: admin, driver, client, or nothing.
create or replace function bread.chat_role() returns text language sql stable security definer set search_path='' as $$
  select case when p.customer is not null then 'client' when p.admin then 'admin' when p.accountant or p.coordinator then null else 'driver' end
  from public.bread_people p where p.uid=auth.uid() and p.active$$;
revoke execute on function bread.chat_role() from public;

-- Three months after it was sent, a message is gone for everyone, administrators included. Done each time the messages are used, so an old one is never shown,
-- and once a night by the clock of the database, for the days when nobody opens them.
create or replace function bread.old_messages() returns void language sql security definer set search_path='' as $$
  delete from public.bread_messages where at<now()-interval '3 months'$$;
revoke execute on function bread.old_messages() from public;
do $$ begin
  create extension if not exists pg_cron;
  perform cron.schedule('bread-old-messages','17 3 * * *','select bread.old_messages()');
exception when others then raise notice 'No clock in this database: old messages are deleted when the messages are used.';
end $$;

-- The list of conversations, latest first. A driver has the customers with an account who belong to them, and the ones they wrote with before.
-- "reach" says if a message can be sent: the customer has an account and this driver.
create or replace function public.bread_chats() returns jsonb language plpgsql security definer set search_path='' as $$
declare r text=bread.chat_role(); shop text=bread.my_shop();
begin
  if r is null then raise exception 'not allowed' using errcode='42501'; end if;
  perform bread.old_messages();
  return coalesce((select jsonb_agg(jsonb_build_object('customer',c.id,'name',c.name,'driver',c.driver,'reach',case when r='client' then d.uid is not null else c.driver=auth.uid() and c.active and a.ok end,
      'last',l.body,'at',l.at,'from',l.side,'new',n.n) order by l.at desc nulls last,c.name)
    from public.bread_customers c
    left join public.bread_people d on d.uid=c.driver and d.active
    cross join lateral(select exists(select 1 from public.bread_people x where x.customer=c.id and x.active) ok) a
    left join lateral(select m.body,m.at,case when m.sender=m.driver then 'driver' else 'client' end side from public.bread_messages m
      where m.customer=c.id and (r<>'driver' or m.driver=auth.uid()) order by m.at desc limit 1) l on true
    cross join lateral(select count(*) n from public.bread_messages m where r<>'admin' and m.customer=c.id and m.seen is null
      and case when r='client' then m.sender=m.driver else m.driver=auth.uid() and m.sender<>m.driver end) n
    where case r when 'client' then c.id=shop when 'driver' then l.at is not null or (c.driver=auth.uid() and c.active and a.ok) else l.at is not null end),'[]');
end$$;
-- One conversation, its latest 200 messages. Opening it marks what the other side wrote as read. An administrator leaves no mark.
create or replace function public.bread_chat(shop text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r text=bread.chat_role();
begin
  if r is null or (r='client' and shop is distinct from bread.my_shop()) then raise exception 'not allowed' using errcode='42501'; end if;
  perform bread.old_messages();
  if r='client' then update public.bread_messages m set seen=now() where m.customer=shop and m.seen is null and m.sender=m.driver;
  elsif r='driver' then update public.bread_messages m set seen=now() where m.customer=shop and m.seen is null and m.driver=auth.uid() and m.sender<>m.driver; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'body',m.body,'at',m.at,'from',case when m.sender=m.driver then 'driver' else 'client' end,'name',p.name,'seen',m.seen is not null) order by m.at)
    from (select * from public.bread_messages x where x.customer=shop and (r<>'driver' or x.driver=auth.uid()) order by x.at desc limit 200) m join public.bread_people p on p.uid=m.sender),'[]');
end$$;
-- Sends one message. The same id twice is one message, so a phone can try again. Forty messages in ten minutes at most.
create or replace function public.bread_say(message text,shop text,words text) returns void language plpgsql security definer set search_path='' as $$
declare r text=bread.chat_role(); d uuid;
begin
  select c.driver into d from public.bread_customers c join public.bread_people p on p.uid=c.driver and p.active where c.id=shop and c.active;
  if r is null or r='admin' or (r='client' and shop is distinct from bread.my_shop()) or (r='driver' and d is distinct from auth.uid()) then raise exception 'not allowed' using errcode='42501'; end if;
  if d is null or (r='driver' and not exists(select 1 from public.bread_people x where x.customer=shop and x.active)) then raise exception 'nobody to write to' using errcode='22023'; end if;
  if (select count(*) from public.bread_messages m where m.sender=auth.uid() and m.at>now()-interval '10 minutes')>=40 then raise exception 'too many messages' using errcode='22023'; end if;
  insert into public.bread_messages(id,customer,driver,sender,body) values(message,shop,d,auth.uid(),btrim(words)) on conflict(id) do nothing;
end$$;
revoke execute on function public.bread_chats(),public.bread_chat(text),public.bread_say(text,text,text) from public,anon;
grant execute on function public.bread_chats(),public.bread_chat(text),public.bread_say(text,text,text) to authenticated;

-- A deleted account takes its messages with it. The last account of a customer takes the whole conversation.
create or replace function bread.drop_messages() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='UPDATE' then delete from public.bread_messages m where m.sender=new.uid;
  elsif old.customer is not null and not exists(select 1 from public.bread_people x where x.customer=old.customer) then delete from public.bread_messages m where m.customer=old.customer; end if;
  return null;
end$$;
revoke execute on function bread.drop_messages() from public;
drop trigger if exists messages_closed on public.bread_people;
create trigger messages_closed after update of closed on public.bread_people for each row when(new.closed is not null and old.closed is null) execute function bread.drop_messages();
drop trigger if exists messages_gone on public.bread_people;
create trigger messages_gone after delete on public.bread_people for each row execute function bread.drop_messages();
notify pgrst,'reload schema';
