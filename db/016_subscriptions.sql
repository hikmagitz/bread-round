-- The monthly subscription of drivers who work as independents: what is due, paid or late.
-- Run after 015_production.sql. Safe to run twice. It deletes nothing, starts no subscription by itself, and never blocks an account.
create table if not exists public.bread_subs(
  driver uuid primary key references public.bread_people(uid) on delete cascade, amount numeric(10,2) not null check(amount>0 and amount<=10000), since date not null, until date);
create table if not exists public.bread_dues(
  driver uuid not null references public.bread_people(uid) on delete cascade, month date not null check(month=date_trunc('month',month)), amount numeric(10,2) not null,
  paid_on date, how text check(how in('transfer','cash','card','other')), made_by uuid references public.bread_people(uid) on delete set null, updated timestamptz not null default now(), primary key(driver,month));
alter table public.bread_subs enable row level security;
alter table public.bread_dues enable row level security;
revoke all on public.bread_subs,public.bread_dues from public,anon,authenticated;
grant all on public.bread_subs,public.bread_dues to service_role;

-- The administrator and the accountant see everyone. A driver sees their own months. The coordinator sees nothing.
create or replace function public.bread_dues_list() returns jsonb language plpgsql security definer set search_path='' as $$
declare office boolean=bread.sees_all(); this date=date_trunc('month',now() at time zone 'Europe/Paris')::date;
begin
  if not bread.is_member() then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_dues(driver,month,amount) select s.driver,m::date,s.amount from public.bread_subs s
    cross join lateral generate_series(s.since::timestamp,least(this,coalesce(s.until,this))::timestamp,interval '1 month') m on conflict do nothing;
  return jsonb_build_object(
    'subs',coalesce((select jsonb_agg(jsonb_build_object('driver',s.driver,'amount',s.amount,'since',s.since,'until',s.until)) from public.bread_subs s where office or s.driver=auth.uid()),'[]'),
    'dues',coalesce((select jsonb_agg(jsonb_build_object('driver',d.driver,'month',to_char(d.month,'YYYY-MM'),'amount',d.amount,'paid_on',d.paid_on,'how',d.how) order by d.month desc) from public.bread_dues d where office or d.driver=auth.uid()),'[]'));
end$$;
-- A new amount counts for the months not written yet. Stopping keeps the months already due.
create or replace function public.bread_set_sub(person uuid,amount numeric,first date default null) returns void language plpgsql security definer set search_path='' as $$
declare this date=date_trunc('month',now() at time zone 'Europe/Paris')::date;
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  if amount is null then update public.bread_subs s set until=this where s.driver=person; return; end if;
  if not exists(select 1 from public.bread_people p where p.uid=person and p.customer is null and not p.admin and not p.accountant and not p.coordinator) then raise exception 'not a driver' using errcode='22023'; end if;
  perform public.bread_dues_list();
  insert into public.bread_subs as s values(person,bread_set_sub.amount,date_trunc('month',coalesce(first,this))::date,null)
    on conflict(driver) do update set amount=excluded.amount,since=case when s.until is null then s.since else excluded.since end,until=null;
end$$;
create or replace function public.bread_set_due(person uuid,month date,paid_on date,how text default null) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_dues d set paid_on=bread_set_due.paid_on,how=case when bread_set_due.paid_on is null then null else coalesce(bread_set_due.how,'other') end,made_by=auth.uid(),updated=now() where d.driver=person and d.month=bread_set_due.month;
  if not found then raise exception 'unknown month' using errcode='22023'; end if;
end$$;
revoke execute on function public.bread_dues_list(),public.bread_set_sub(uuid,numeric,date),public.bread_set_due(uuid,date,date,text) from public,anon;
grant execute on function public.bread_dues_list(),public.bread_set_sub(uuid,numeric,date),public.bread_set_due(uuid,date,date,text) to authenticated;
notify pgrst,'reload schema';
