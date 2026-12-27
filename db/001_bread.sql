-- Bread round: tables, access rules and server-side checks.
create schema if not exists bread;

create table public.bread_people(
  uid uuid primary key references auth.users(id) on delete cascade,
  name text not null check(length(name) between 1 and 40),
  login text not null unique,
  admin boolean not null default false,
  active boolean not null default true,
  updated timestamptz not null default now());

create table public.bread_settings(
  id text primary key default 'main' check(id='main'),
  rate numeric not null default 0.35 check(rate>=0),
  box_kg numeric not null default 1.5 check(box_kg>=0),
  day_limit int not null default 1000 check(day_limit>0),
  per jsonb not null default '{"400":10,"350":15,"300":15}');
insert into public.bread_settings default values;

create function bread.ok_bags(q jsonb) returns boolean language sql immutable set search_path='' as $$
  select jsonb_typeof(q)='object' and not exists(
    select 1 from jsonb_each(q) e where e.key not in('400','350','300')
      or jsonb_typeof(e.value)<>'number' or (e.value::text)::numeric<0 or (e.value::text)::numeric<>trunc((e.value::text)::numeric))$$;

create table public.bread_days(
  date date not null, driver uuid not null references public.bread_people(uid),
  load jsonb not null default '{}' check(bread.ok_bags(load)),
  updated timestamptz not null default now(),
  primary key(date,driver));

create table public.bread_sales(
  id text primary key check(length(id) between 8 and 40),
  date date not null, driver uuid not null references public.bread_people(uid),
  name text not null check(length(name) between 1 and 60),
  q jsonb not null check(bread.ok_bags(q)),
  out int not null default 0 check(out>=0), back int not null default 0 check(back>=0),
  at timestamptz not null default now(), rate numeric not null default 0,
  gone boolean not null default false, updated timestamptz not null default now());
create index on public.bread_sales(driver,date);
create index on public.bread_sales(updated);
create index on public.bread_days(driver);

-- One-time code that creates the first office account. This file adds no code: insert the SHA-256 hash of one yourself.
create table bread.setup(hash text primary key);

create function bread.is_member() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active)$$;
create function bread.is_admin() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and admin)$$;

-- The price comes from the settings when a sale is first saved, and never changes after.
create function bread.stamp_sale() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='INSERT' then select s.rate into new.rate from public.bread_settings s;
  else new.rate=old.rate; new.at=old.at; end if;
  new.updated=clock_timestamp(); return new;
end$$;
create function bread.touch() returns trigger language plpgsql set search_path='' as
  $$begin new.updated=clock_timestamp(); return new; end$$;
create trigger stamp before insert or update on public.bread_sales for each row execute function bread.stamp_sale();
create trigger touch before insert or update on public.bread_days for each row execute function bread.touch();

alter table public.bread_people enable row level security;
alter table public.bread_settings enable row level security;
alter table public.bread_days enable row level security;
alter table public.bread_sales enable row level security;
alter table bread.setup enable row level security;

revoke all on public.bread_people,public.bread_settings,public.bread_days,public.bread_sales from anon,authenticated;
grant select on public.bread_people to authenticated;
grant select,update on public.bread_settings to authenticated;
grant select,insert,update on public.bread_days,public.bread_sales to authenticated;
grant all on public.bread_people,public.bread_settings,public.bread_days,public.bread_sales to service_role;
grant usage on schema bread to authenticated,service_role;
revoke execute on all functions in schema bread from public;
grant execute on function bread.is_member(),bread.is_admin(),bread.ok_bags(jsonb) to authenticated,service_role;

create policy "own row, office all" on public.bread_people for select to authenticated
  using(uid=(select auth.uid()) or (select bread.is_admin()));
create policy "members read" on public.bread_settings for select to authenticated using((select bread.is_member()));
create policy "office changes" on public.bread_settings for update to authenticated
  using((select bread.is_admin())) with check((select bread.is_admin()));
create policy "own days read" on public.bread_days for select to authenticated
  using((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()));
create policy "own days add" on public.bread_days for insert to authenticated
  with check((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()));
create policy "own days change" on public.bread_days for update to authenticated
  using((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()))
  with check((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()));
create policy "own sales read" on public.bread_sales for select to authenticated
  using((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()));
create policy "own sales add" on public.bread_sales for insert to authenticated
  with check((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()));
create policy "own sales change" on public.bread_sales for update to authenticated
  using((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()))
  with check((driver=(select auth.uid()) and (select bread.is_member())) or (select bread.is_admin()));

-- Used only by the account function (service role).
create function public.bread_use_setup(code text) returns boolean language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from public.bread_people where admin) then return false; end if;
  delete from bread.setup where hash=encode(sha256(convert_to(code,'utf8')),'hex');
  return found;
end$$;
create function public.bread_restore_setup(code text) returns void language sql security definer set search_path='' as
  $$insert into bread.setup values(encode(sha256(convert_to(code,'utf8')),'hex')) on conflict do nothing$$;
revoke execute on function public.bread_use_setup(text),public.bread_restore_setup(text) from public,anon,authenticated;
grant execute on function public.bread_use_setup(text),public.bread_restore_setup(text) to service_role;
