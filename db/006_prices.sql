-- Prices per driver and per customer, and the customer's country. Run after 005_sales_reps.sql.
-- Safe to run twice, and it deletes nothing. Saved sales keep the price they have.
alter table public.bread_people add column if not exists price numeric check(price>0 and price<=100);
alter table public.bread_customers add column if not exists price numeric check(price>0 and price<=100);
alter table public.bread_customers add column if not exists price_fixed boolean not null default false; -- set by an administrator, drivers cannot change it
alter table public.bread_customers add column if not exists country text not null default '' check(country in('','FR','DE','LU','BE'));
alter table public.bread_sales add column if not exists base numeric; -- the driver's own price when the sale was saved

-- A driver can add a customer, correct the ones they added, and set the price of any customer
-- unless an administrator fixed it. Only an administrator sets what was owed at the start, or removes a customer.
create or replace function bread.guard_customer() returns trigger language plpgsql security definer set search_path='' as $$
declare wanted numeric;
begin
  if tg_op='INSERT' then
    new.added_by=auth.uid();
    if auth.uid() is not null and not bread.is_admin() then new.start=0; new.active=true; new.price_fixed=false; end if;
  elsif auth.uid() is not null then
    new.added_by=old.added_by;
    if not bread.is_admin() then
      wanted=case when old.price_fixed then old.price else new.price end;
      if old.added_by is distinct from auth.uid() then wanted=coalesce(wanted,old.price); new=old; end if;
      new.start=old.start; new.active=old.active; new.price_fixed=old.price_fixed; new.price=wanted;
    end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;

-- The price of a sale is the one entered. A price fixed by an administrator always wins for new sales.
create or replace function bread.stamp_sale() returns trigger language plpgsql security definer set search_path='' as $$
declare c public.bread_customers; own numeric;
begin
  select * into c from public.bread_customers where id=new.customer;
  select p.price into own from public.bread_people p where p.uid=new.driver;
  if tg_op='INSERT' then
    new.base=own;
    if c.price_fixed and c.price is not null and not coalesce(bread.is_admin(),false) then new.rate=c.price;
    elsif coalesce(new.rate,0)=0 then new.rate=coalesce(c.price,own,0); end if;
  else
    new.base=old.base; new.at=old.at;
    if coalesce(new.rate,0)=0 or (c.price_fixed and not coalesce(bread.is_admin(),false)) then new.rate=old.rate; end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;
alter table public.bread_sales drop constraint if exists sane_rate;
alter table public.bread_sales add constraint sane_rate check(rate>=0 and rate<=100);

create or replace function public.bread_set_price(person uuid,price numeric) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_people p set price=bread_set_price.price,updated=now() where p.uid=person;
  if not found then raise exception 'unknown person' using errcode='22023'; end if;
end$$;
revoke execute on function public.bread_set_price(uuid,numeric) from public,anon;
grant execute on function public.bread_set_price(uuid,numeric) to authenticated;
notify pgrst,'reload schema';
