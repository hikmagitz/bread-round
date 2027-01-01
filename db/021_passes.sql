-- One subscription per driver, paid on the web site (Stripe), on the App Store or on Google Play, and what happens without one.
-- Run after 020_catalog.sql. Safe to run twice. It deletes nothing, and blocks nobody until an administrator switches it on.
create table if not exists public.bread_passes(
  source text not null check(source in('stripe','apple','google')), ref text not null check(length(ref) between 1 and 200),
  driver uuid not null references public.bread_people(uid) on delete cascade,
  starts timestamptz not null, until timestamptz not null, state text not null check(state in('paid','paying','failed','ended')),
  renews boolean not null default true, failed timestamptz, at timestamptz not null, updated timestamptz not null default now(), primary key(source,ref));
create index if not exists bread_passes_driver on public.bread_passes(driver);
-- The Stripe customer of each driver, so that a driver never gets two.
create table if not exists public.bread_payers(driver uuid primary key references public.bread_people(uid) on delete cascade, customer text not null unique);
alter table public.bread_passes enable row level security;
alter table public.bread_payers enable row level security;
revoke all on public.bread_passes,public.bread_payers from public,anon,authenticated;
grant all on public.bread_passes,public.bread_payers to service_role;
-- When the rule was switched on. Empty: it is off. "made" is when this subscription was set.
alter table public.bread_settings add column if not exists gate_on timestamptz;
revoke insert,update,delete on public.bread_settings from anon;
alter table public.bread_subs add column if not exists made timestamptz not null default now();
alter table public.bread_dues drop constraint if exists bread_dues_how_check;
alter table public.bread_dues add constraint bread_dues_how_check check(how in('transfer','cash','card','other','stripe','apple','google'));

-- Marks one month as paid by a store or by Stripe, or opens it again. A month marked by hand is never touched.
create or replace function public.bread_pass_due(source text,driver uuid,starts timestamptz,paid boolean) returns void language plpgsql security definer set search_path='' as $$
declare m date=date_trunc('month',bread_pass_due.starts at time zone 'Europe/Paris')::date; price numeric;
begin
  select s.amount into price from public.bread_subs s where s.driver=bread_pass_due.driver;
  if paid then
    insert into public.bread_dues as d(driver,month,amount,paid_on,how) select bread_pass_due.driver,m,price,(now() at time zone 'Europe/Paris')::date,bread_pass_due.source where price is not null
      on conflict on constraint bread_dues_pkey do update set paid_on=excluded.paid_on,how=excluded.how,made_by=null,updated=now() where d.paid_on is null;
    if price is null then update public.bread_dues d set paid_on=(now() at time zone 'Europe/Paris')::date,how=bread_pass_due.source,made_by=null,updated=now() where d.driver=bread_pass_due.driver and d.month=m and d.paid_on is null; end if;
  else
    update public.bread_dues d set paid_on=null,how=null,made_by=null,updated=now() where d.driver=bread_pass_due.driver and d.month=m and d.how=bread_pass_due.source;
  end if;
end$$;
-- The only way to write a pass. "at" is when the sender knew it: older news than the last one is ignored, and the same news twice changes nothing.
-- starts and until are the period being paid. state: paid, paying (a debit on its way), failed (refused or returned), ended.
-- due=false when nothing was charged for this period (a free start, because the month was already paid by hand).
create or replace function public.bread_pass_set(source text,ref text,driver uuid,starts timestamptz,until timestamptz,state text,at timestamptz,renews boolean default true,due boolean default true) returns boolean language plpgsql security definer set search_path='' as $$
declare n integer;
begin
  if not exists(select 1 from public.bread_people p where p.uid=bread_pass_set.driver) then return false; end if;
  insert into public.bread_passes as p(source,ref,driver,starts,until,state,renews,failed,at)
    values(bread_pass_set.source,bread_pass_set.ref,bread_pass_set.driver,bread_pass_set.starts,bread_pass_set.until,bread_pass_set.state,bread_pass_set.renews,case when bread_pass_set.state='failed' then bread_pass_set.at end,bread_pass_set.at)
    on conflict on constraint bread_passes_pkey do update set driver=excluded.driver,starts=excluded.starts,until=excluded.until,state=excluded.state,renews=excluded.renews,
      failed=case when excluded.state='failed' then case when p.state='failed' then p.failed else excluded.at end end,at=excluded.at,updated=now() where excluded.at>=p.at;
  get diagnostics n=row_count;
  if n>0 and due and bread_pass_set.state in('paid','failed') then perform public.bread_pass_due(bread_pass_set.source,bread_pass_set.driver,bread_pass_set.starts,bread_pass_set.state='paid'); end if;
  return n>0;
end$$;
revoke execute on function public.bread_pass_due(text,uuid,timestamptz,boolean),public.bread_pass_set(text,text,uuid,timestamptz,timestamptz,text,timestamptz,boolean,boolean) from public,anon,authenticated;
grant execute on function public.bread_pass_due(text,uuid,timestamptz,boolean),public.bread_pass_set(text,text,uuid,timestamptz,timestamptz,text,timestamptz,boolean,boolean) to service_role;

-- Is this driver covered, until when, and when does the app close? Seven days are always left after the last paid day, a refused payment, a new subscription or the day the rule is switched on.
create or replace function bread.pass(person uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s public.bread_subs; p public.bread_passes; gate timestamptz; hand timestamptz; cover timestamptz; shut timestamptz;
begin
  select * into s from public.bread_subs x where x.driver=person and x.until is null;
  select x.gate_on into gate from public.bread_settings x where x.gate_on is not null limit 1;
  -- The pass that matters: one that still runs first, then the longest.
  select * into p from public.bread_passes x where x.driver=person order by (x.state<>'ended') desc,x.state='failed',x.until desc limit 1;
  select ((max(d.month)+interval '1 month')::timestamp at time zone 'Europe/Paris') into hand from public.bread_dues d where d.driver=person and d.paid_on is not null and d.how in('transfer','cash','card','other');
  -- A refused or returned payment pays for nothing beyond the start of its period.
  cover=greatest(hand,(select max(case when x.state='failed' then x.starts else x.until end) from public.bread_passes x where x.driver=person));
  shut=greatest(s.made,gate,cover,(select max(x.failed) from public.bread_passes x where x.driver=person))+interval '7 days';
  return jsonb_build_object('gate',gate is not null,'amount',s.amount,'open',s.driver is null or gate is null or now()<shut,'paid',coalesce(now()<cover,false),'until',cover,'shut',case when s.driver is not null and gate is not null then shut end,
    'source',p.source,'state',p.state,'renews',p.renews,'running',case when p.state<>'ended' and (p.state='failed' or now()<p.until+interval '3 days') then p.source end);
end$$;
revoke execute on function bread.pass(uuid) from public;

-- What the web site and the phone apps read. Drivers only; anyone else is simply not concerned.
create or replace function public.bread_my_pass() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not bread.is_member() then raise exception 'not allowed' using errcode='42501'; end if;
  return bread.pass(auth.uid());
end$$;
-- Switches the rule on or off. Administrators only. Nobody is closed out before seven days have passed.
create or replace function public.bread_gate(on_ boolean) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_settings set gate_on=case when on_ then coalesce(gate_on,now()) end where id is not null;
end$$;
revoke execute on function public.bread_my_pass(),public.bread_gate(boolean) from public,anon;
grant execute on function public.bread_my_pass(),public.bread_gate(boolean) to authenticated;

-- Without a valid subscription a driver cannot start a new round. A round already loaded goes on, and sales are always accepted.
create or replace function bread.pass_day() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if auth.uid()=new.driver and new.date>=(now() at time zone 'Europe/Paris')::date
    and not exists(select 1 from public.bread_days d where d.date=new.date and d.driver=new.driver)
    and not (bread.pass(new.driver)->>'open')::boolean then raise exception 'no subscription' using errcode='42501'; end if;
  return new;
end$$;
revoke execute on function bread.pass_day() from public;
drop trigger if exists pass on public.bread_days;
create trigger pass before insert on public.bread_days for each row execute function bread.pass_day();

-- As in 016, with where each driver pays.
create or replace function public.bread_dues_list() returns jsonb language plpgsql security definer set search_path='' as $$
declare office boolean=bread.sees_all(); this date=date_trunc('month',now() at time zone 'Europe/Paris')::date;
begin
  if not bread.is_member() then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_dues(driver,month,amount) select s.driver,m::date,s.amount from public.bread_subs s
    cross join lateral generate_series(s.since::timestamp,least(this,coalesce(s.until,this))::timestamp,interval '1 month') m on conflict do nothing;
  return jsonb_build_object(
    'subs',coalesce((select jsonb_agg(jsonb_build_object('driver',s.driver,'amount',s.amount,'since',s.since,'until',s.until,'pass',bread.pass(s.driver))) from public.bread_subs s where office or s.driver=auth.uid()),'[]'),
    'dues',coalesce((select jsonb_agg(jsonb_build_object('driver',d.driver,'month',to_char(d.month,'YYYY-MM'),'amount',d.amount,'paid_on',d.paid_on,'how',d.how) order by d.month desc) from public.bread_dues d where office or d.driver=auth.uid()),'[]'),
    'gate',(select max(x.gate_on) from public.bread_settings x));
end$$;
create or replace function public.bread_set_sub(person uuid,amount numeric,first date default null) returns void language plpgsql security definer set search_path='' as $$
declare this date=date_trunc('month',now() at time zone 'Europe/Paris')::date;
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  if amount is null then update public.bread_subs s set until=this where s.driver=person; return; end if;
  if not exists(select 1 from public.bread_people p where p.uid=person and p.customer is null and not p.admin and not p.accountant and not p.coordinator) then raise exception 'not a driver' using errcode='22023'; end if;
  perform public.bread_dues_list();
  insert into public.bread_subs as s(driver,amount,since,until) values(person,bread_set_sub.amount,date_trunc('month',coalesce(first,this))::date,null)
    on conflict(driver) do update set amount=excluded.amount,since=case when s.until is null then s.since else excluded.since end,made=case when s.until is null then s.made else now() end,until=null;
end$$;
notify pgrst,'reload schema';
