-- Plastic boxes belong to the company. Where each one is: depot, trucks, customers, and what is lost.
-- Run after 013_coordinator.sql. Safe to run twice. It deletes nothing.

-- A driver records the boxes taken from the depot with the load, and those brought back.
alter table public.bread_days add column if not exists boxes_out int not null default 0 check(boxes_out between 0 and 100000);
alter table public.bread_days add column if not exists boxes_back int not null default 0 check(boxes_back between 0 and 100000);

-- What the office records: boxes bought, lost (a negative number is boxes found again), and counts of the depot.
create table if not exists public.bread_box_moves(
  id text primary key check(length(id) between 8 and 40), at timestamptz not null default now(),
  kind text not null check(kind in('buy','lost','count')), place text not null check(place in('depot','driver','customer')),
  driver uuid references public.bread_people(uid), customer text references public.bread_customers(id),
  n int not null check(n between -100000 and 100000), expected int, note text not null default '' check(length(note)<=200),
  made_by uuid references public.bread_people(uid) on delete set null, gone boolean not null default false,
  check((place='driver')=(driver is not null) and (place='customer')=(customer is not null)), check(kind='lost' or (place='depot' and n>=0)));
alter table public.bread_box_moves enable row level security;
revoke all on public.bread_box_moves from public,anon,authenticated;
grant all on public.bread_box_moves to service_role;

create or replace function bread.sees_boxes() returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_people where uid=auth.uid() and active and (admin or accountant or coordinator))$$;
revoke execute on function bread.sees_boxes() from public;
grant execute on function bread.sees_boxes() to authenticated,service_role;

-- A truck is followed from the first day its driver records boxes taken.
create or replace function bread.truck_boxes(before date default null) returns table(driver uuid,n bigint,first date) language sql stable security definer set search_path='' as $$
  select f.driver,
    coalesce((select sum(d.boxes_out-d.boxes_back) from public.bread_days d where d.driver=f.driver and (before is null or d.date<before)),0)
    -coalesce((select sum(s.out-s.back) from public.bread_sales s where s.driver=f.driver and not s.gone and s.date>=f.first and (before is null or s.date<before)),0)
    -coalesce((select sum(m.n) from public.bread_box_moves m where m.driver=f.driver and m.kind='lost' and not m.gone),0),f.first
  from(select d.driver,min(d.date) first from public.bread_days d where d.boxes_out>0 group by d.driver) f$$;
create or replace function bread.shop_boxes() returns table(customer text,n bigint,since timestamptz) language sql stable security definer set search_path='' as $$
  select c.id,coalesce(s.n,0)-coalesce((select sum(m.n) from public.bread_box_moves m where m.customer=c.id and m.kind='lost' and not m.gone),0),coalesce(s.b,s.f)
  from public.bread_customers c left join(select x.customer,sum(x.out-x.back) n,max(x.at) filter(where x.back>0) b,min(x.at) filter(where x.out>0) f
    from public.bread_sales x where not x.gone and x.customer is not null group by x.customer) s on s.customer=c.id$$;
revoke execute on function bread.truck_boxes(date),bread.shop_boxes() from public;

-- The office and the coordinator get everything. A driver gets their own truck, as it was at the start of that day.
create or replace function public.bread_boxes(day date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare total bigint; lost bigint;
begin
  if not bread.sees_boxes() then
    if not bread.can_write() then raise exception 'not allowed' using errcode='42501'; end if;
    return jsonb_build_object('before',coalesce((select t.n from bread.truck_boxes(day) t where t.driver=auth.uid()),0));
  end if;
  select coalesce(sum(m.n) filter(where m.kind='buy'),0),coalesce(sum(m.n) filter(where m.kind='lost'),0) into total,lost from public.bread_box_moves m where not m.gone;
  return jsonb_build_object('bought',total,'lost',lost,
    'trucks',coalesce((select jsonb_agg(jsonb_build_object('driver',t.driver,'n',t.n)) from bread.truck_boxes() t where t.n<>0 or exists(select 1 from public.bread_people p where p.uid=t.driver and p.active)),'[]'),
    'shops',coalesce((select jsonb_agg(jsonb_build_object('customer',s.customer,'n',s.n,'since',s.since)) from bread.shop_boxes() s where s.n<>0),'[]'),
    'count',(select jsonb_build_object('at',m.at,'n',m.n,'expected',m.expected) from public.bread_box_moves m where m.kind='count' and not m.gone order by m.at desc limit 1),
    'log',coalesce((select jsonb_agg(l order by l.at desc) from(select * from(
        select x.at,'sale' kind,x.driver,x.customer,coalesce(c.name,x.name) name,x.out a,x.back b,'' note,null::text id from public.bread_sales x left join public.bread_customers c on c.id=x.customer where not x.gone and x.date>=day-31 and x.out+x.back>0
        union all select greatest(d.started,d.date::timestamptz),'day',d.driver,null,null,d.boxes_out,d.boxes_back,'',null from public.bread_days d where d.date>=day-31 and d.boxes_out+d.boxes_back>0
        union all select m.at,m.kind,m.driver,m.customer,c.name,m.n,m.expected,m.note,m.id from public.bread_box_moves m left join public.bread_customers c on c.id=m.customer where not m.gone and m.at>=day-31
      ) u order by u.at desc limit 100) l),'[]'));
end$$;
create or replace function public.bread_box_move(move text,kind text,place text,n int,driver uuid default null,customer text default null,expected int default null,note text default '') returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_box_moves(id,kind,place,n,driver,customer,expected,note,made_by) values(move,bread_box_move.kind,bread_box_move.place,bread_box_move.n,bread_box_move.driver,bread_box_move.customer,bread_box_move.expected,btrim(coalesce(bread_box_move.note,'')),auth.uid()) on conflict(id) do nothing;
end$$;
create or replace function public.bread_box_undo(move text) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.runs_day() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_box_moves m set gone=true where m.id=move;
end$$;

-- As in 010_clients.sql, and boxes recorded as lost at a customer are no longer theirs to return.
create or replace function public.bread_balances() returns table(customer text,money numeric,boxes bigint)
language sql stable security definer set search_path='' as $$
  select c.id,
    c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)-s.paid) from public.bread_sales s where s.customer=c.id and not s.gone),0),
    b.n from public.bread_customers c join bread.shop_boxes() b on b.customer=c.id
  where (select bread.sees_all()) or (c.driver=(select auth.uid()) and (select bread.is_member()))$$;
revoke execute on function public.bread_boxes(date),public.bread_box_move(text,text,text,int,uuid,text,int,text),public.bread_box_undo(text) from public,anon;
grant execute on function public.bread_boxes(date),public.bread_box_move(text,text,text,int,uuid,text,int,text),public.bread_box_undo(text) to authenticated;
notify pgrst,'reload schema';
