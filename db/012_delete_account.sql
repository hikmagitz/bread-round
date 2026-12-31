-- Asking for an account to be deleted, and deleting it. Sales, orders, payments and boxes stay for the company's books.
-- Run after 011_profiles.sql. Safe to run twice. Running it deletes nothing: only an administrator's answer to a request does.

alter table public.bread_people add column if not exists delete_asked timestamptz;
alter table public.bread_people add column if not exists closed timestamptz;
alter table public.bread_people drop constraint if exists closed_stays_off;
alter table public.bread_people add constraint closed_stays_off check(closed is null or not active);
-- The line of a deleted driver stays, with the name only, so that the sales keep their driver. The sign-in behind it goes, so the link to it goes too.
alter table public.bread_people drop constraint if exists bread_people_uid_fkey;

-- Everyone, customers included, asks for their own account, and can change their mind until it is done.
create or replace function public.bread_ask_deletion(ask boolean default true) returns timestamptz
language plpgsql security definer set search_path='' as $$
declare r timestamptz;
begin
  update public.bread_people p set delete_asked=case when ask then coalesce(p.delete_asked,now()) end,updated=now() where p.uid=auth.uid() and p.active returning p.delete_asked into r;
  if not found then raise exception 'not allowed' using errcode='42501'; end if;
  return r;
end$$;

-- An administrator carries out a request. Never on their own account, so one administrator always remains.
create or replace function public.bread_close_account(person uuid) returns void
language plpgsql security definer set search_path='' as $$
declare p public.bread_people;
begin
  if not bread.is_admin() or person is null or person=auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
  select * into p from public.bread_people x where x.uid=person for update;
  if not found or p.closed is not null then raise exception 'unknown person' using errcode='22023'; end if;
  if p.delete_asked is null then raise exception 'nobody asked' using errcode='22023'; end if;
  delete from public.bread_profiles f where f.person=p.uid;
  delete from public.bread_now n where n.driver=p.uid;
  delete from public.bread_points t where t.driver=p.uid;
  update public.bread_orders o set path='' where o.driver=p.uid and o.path<>'';
  if p.customer is not null then
    -- The last access of a customer: their contact details go too. The name, address and account of the shop stay for the books.
    if not exists(select 1 from public.bread_people x where x.customer=p.customer and x.uid<>p.uid and x.closed is null) then
      update public.bread_customers c set contact='',phone='',email='',note='' where c.id=p.customer;
    end if;
    delete from public.bread_people x where x.uid=p.uid;
  else
    -- Their customers and open orders wait for another driver.
    update public.bread_customers c set driver=null where c.driver=p.uid;
    update public.bread_people x set active=false,admin=false,accountant=false,login='deleted-'||x.uid,price=null,delete_asked=null,closed=now(),updated=now() where x.uid=p.uid;
  end if;
  delete from auth.users u where u.id=p.uid;
end$$;
revoke execute on function public.bread_ask_deletion(boolean),public.bread_close_account(uuid) from public,anon;
grant execute on function public.bread_ask_deletion(boolean),public.bread_close_account(uuid) to authenticated;
notify pgrst,'reload schema';
