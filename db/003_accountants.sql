-- Three roles: driver, accountant (sees everything, changes nothing) and administrator.
-- Run after 002_customers.sql. Safe to run twice, and it deletes nothing. Existing accounts keep their role.
alter table public.bread_people add column if not exists accountant boolean not null default false;
alter table public.bread_people drop constraint if exists one_role;
alter table public.bread_people add constraint one_role check(not(admin and accountant));

create or replace function bread.sees_all() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and (admin or accountant))$$;
create or replace function bread.can_write() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and not accountant)$$;
revoke execute on function bread.sees_all(),bread.can_write() from public;
grant execute on function bread.sees_all(),bread.can_write() to authenticated,service_role;

alter policy "own row, office all" on public.bread_people using(uid=(select auth.uid()) or (select bread.sees_all()));
alter policy "own days read" on public.bread_days
  using((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.sees_all()));
alter policy "own sales read" on public.bread_sales
  using((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.sees_all()));

alter policy "own days add" on public.bread_days
  with check((driver=(select auth.uid()) and (select bread.can_write())) or (select bread.is_admin()));
alter policy "own days change" on public.bread_days
  using((driver=(select auth.uid()) and (select bread.can_write())) or (select bread.is_admin()))
  with check((driver=(select auth.uid()) and (select bread.can_write())) or (select bread.is_admin()));
alter policy "own sales add" on public.bread_sales
  with check((driver=(select auth.uid()) and (select bread.can_write())) or (select bread.is_admin()));
alter policy "own sales change" on public.bread_sales
  using((driver=(select auth.uid()) and (select bread.can_write())) or (select bread.is_admin()))
  with check((driver=(select auth.uid()) and (select bread.can_write())) or (select bread.is_admin()));
alter policy "members add" on public.bread_customers with check((select bread.can_write()));
alter policy "members send again" on public.bread_customers
  using((select bread.can_write())) with check((select bread.can_write()));

-- Only an administrator gives a role, and never to themselves, so one administrator always remains.
create or replace function public.bread_set_role(person uuid,role text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() or person=auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
  if role is null or role not in('driver','accountant','admin') then raise exception 'unknown role' using errcode='22023'; end if;
  update public.bread_people set admin=(role='admin'),accountant=(role='accountant'),updated=now() where uid=person;
  if not found then raise exception 'unknown person' using errcode='22023'; end if;
end$$;
revoke execute on function public.bread_set_role(uuid,text) from public,anon;
grant execute on function public.bread_set_role(uuid,text) to authenticated;
notify pgrst,'reload schema';
