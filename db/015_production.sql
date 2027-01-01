-- The bakery's day: batches to bake, extra bags beyond the orders, and the loads that are ready.
-- Run after 014_boxes.sql. Safe to run twice. It deletes nothing.
create table if not exists public.bread_batches(
  id text primary key check(length(id) between 8 and 40), date date not null, size text not null check(size in('400','350','300')),
  n int not null check(n between 1 and 100000), state text not null default 'todo' check(state in('todo','oven','done')), pos int not null default 0,
  started timestamptz, ended timestamptz, made_by uuid default auth.uid() references public.bread_people(uid) on delete set null, updated timestamptz not null default now());
create index if not exists bread_batches_day on public.bread_batches(date);
create table if not exists public.bread_plans(
  date date primary key, extra jsonb not null default '{}' check(bread.ok_bags(extra)), ready uuid[] not null default '{}', updated timestamptz not null default now());
alter table public.bread_batches enable row level security;
alter table public.bread_plans enable row level security;
revoke all on public.bread_batches,public.bread_plans from public,anon,authenticated;
grant all on public.bread_batches,public.bread_plans to service_role;
grant select,delete on public.bread_batches to authenticated;
grant insert(id,date,size,n,state,pos),update(id,date,size,n,state,pos) on public.bread_batches to authenticated;
grant select on public.bread_plans to authenticated;
grant insert(date,extra,ready),update(date,extra,ready) on public.bread_plans to authenticated;
drop policy if exists "who runs the day" on public.bread_batches;
create policy "who runs the day" on public.bread_batches for all to authenticated using((select bread.runs_day())) with check((select bread.runs_day()));
drop policy if exists "who runs the day" on public.bread_plans;
create policy "who runs the day" on public.bread_plans for all to authenticated using((select bread.runs_day())) with check((select bread.runs_day()));
-- The times of the oven are written by the database, not by the phone.
create or replace function bread.stamp_batch() returns trigger language plpgsql set search_path='' as $$
begin
  new.updated=clock_timestamp();
  if new.state='todo' then new.started=null; new.ended=null;
  elsif new.state='oven' then new.started=coalesce(new.started,clock_timestamp()); new.ended=null;
  else new.started=coalesce(new.started,clock_timestamp()); new.ended=coalesce(new.ended,clock_timestamp()); end if;
  return new;
end$$;
revoke execute on function bread.stamp_batch() from public;
drop trigger if exists stamp on public.bread_batches;
create trigger stamp before insert or update on public.bread_batches for each row execute function bread.stamp_batch();

-- As in 013_coordinator.sql, and the customer sees that the bread of that day is being baked, with the boxes still to return.
create or replace function public.bread_client_home() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me text=bread.my_shop(); r jsonb;
begin
  if me is null then raise exception 'not allowed' using errcode='42501'; end if;
  select jsonb_build_object('name',c.name,'address',c.address,'active',c.active,'price',c.price,'per',(select s.per from public.bread_settings s),
    'money',c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)-s.paid) from public.bread_sales s where s.customer=me and not s.gone),0),
    'boxes',coalesce((select b.n from bread.shop_boxes() b where b.customer=me),0),
    'orders',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'date',o.date,'q',o.q,'note',o.note,'state',o.state,'done_at',o.done_at,'mine',o.made_by=auth.uid(),'accepted',o.accepted is not null,'refused',o.refused is not null,
        'oven',o.accepted is not null and exists(select 1 from public.bread_batches t where t.date=o.date and t.state<>'todo'),
        'eta',case when o.state='going' then n.at+make_interval(secs=>n.left_s) end) order by o.date,o.id)
      from public.bread_orders o left join public.bread_now n on n.driver=o.driver and n.order_id=o.id and n.left_s is not null and n.at>now()-interval '3 minutes'
      where o.customer=me and (o.date>=current_date-30) and (o.state<>'off' or o.updated>now()-interval '3 days')),'[]'))
  into r from public.bread_customers c where c.id=me;
  return r;
end$$;
notify pgrst,'reload schema';
