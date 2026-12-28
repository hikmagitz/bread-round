-- Customers, what they paid, and what they owe. Run after 001_bread.sql. Safe to run twice, and it deletes nothing.
create table if not exists public.bread_customers(
  id text primary key check(length(id) between 8 and 40),
  name text not null check(length(name) between 1 and 60),
  phone text not null default '' check(length(phone)<=30),
  address text not null default '' check(length(address)<=200),
  start numeric not null default 0, -- owed before the app was used
  active boolean not null default true,
  updated timestamptz not null default now());

-- Sales saved before this update have no customer, so they count in no balance.
alter table public.bread_sales add column if not exists customer text references public.bread_customers(id);
alter table public.bread_sales add column if not exists paid numeric not null default 0 check(paid>=0);
create index if not exists bread_sales_customer on public.bread_sales(customer);

-- Drivers can add a customer. Only the office can change one or set what was owed at the start.
-- A driver's phone may send the same new customer twice, so the second time is ignored instead of refused.
create or replace function bread.guard_customer() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is not null and not bread.is_admin() then
    if tg_op='UPDATE' then return old; end if;
    new.start=0; new.active=true;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;
revoke execute on function bread.guard_customer() from public;
drop trigger if exists guard on public.bread_customers;
create trigger guard before insert or update on public.bread_customers for each row execute function bread.guard_customer();

alter table public.bread_customers enable row level security;
revoke all on public.bread_customers from anon,authenticated;
grant select,insert,update on public.bread_customers to authenticated;
grant all on public.bread_customers to service_role;
drop policy if exists "members read" on public.bread_customers;
drop policy if exists "members add" on public.bread_customers;
drop policy if exists "members send again" on public.bread_customers;
create policy "members read" on public.bread_customers for select to authenticated using((select bread.is_member()));
create policy "members add" on public.bread_customers for insert to authenticated with check((select bread.is_member()));
create policy "members send again" on public.bread_customers for update to authenticated
  using((select bread.is_member())) with check((select bread.is_member()));

-- What each customer owes, over all drivers. A driver cannot read another driver's sales, only this total.
create or replace function public.bread_balances() returns table(customer text,money numeric,boxes bigint)
language sql stable security definer set search_path='' as $$
  select c.id,
    c.start+coalesce(sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)-s.paid),0),
    coalesce(sum(s.out-s.back),0)
  from public.bread_customers c left join public.bread_sales s on s.customer=c.id and not s.gone
  where (select bread.is_member()) group by c.id$$;
revoke execute on function public.bread_balances() from public,anon;
grant execute on function public.bread_balances() to authenticated;
notify pgrst,'reload schema';
