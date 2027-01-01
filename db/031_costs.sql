-- What the company spends: raw materials, production and the rest, for administrators and accountants.
-- Run after 030_invoices.sql. Safe to run twice. It deletes nothing.
create table if not exists public.bread_costs(
  id text primary key check(length(id) between 3 and 80), source text not null check(source in('hand','file','sellsy')),
  date date not null, supplier text not null default '' check(length(supplier)<=120), label text not null default '' check(length(label)<=200),
  kind text not null default 'other' check(kind in('material','production','other')), amount numeric(12,2) not null check(abs(amount)<=100000000), currency text not null default 'EUR',
  gone boolean not null default false, made_by uuid references public.bread_people(uid) on delete set null, at timestamptz not null default now());
create index if not exists bread_costs_day on public.bread_costs(date);
create table if not exists public.bread_cost_sync(source text primary key, at timestamptz not null, n int not null);
alter table public.bread_costs enable row level security;
alter table public.bread_cost_sync enable row level security;
revoke all on public.bread_costs,public.bread_cost_sync from public,anon,authenticated;
grant all on public.bread_costs,public.bread_cost_sync to service_role;

-- New rows only: what was already there keeps its kind, and a row taken out stays out. A supplier keeps the kind chosen for them last time.
create or replace function bread.take_costs(rows jsonb,source text,who uuid) returns int language plpgsql security definer set search_path='' as $$
declare n int;
begin
  insert into public.bread_costs as x(id,source,date,supplier,label,kind,amount,currency,made_by)
    select r.id,take_costs.source,r.date,left(btrim(coalesce(r.supplier,'')),120),left(btrim(coalesce(r.label,'')),200),
      coalesce(r.kind,(select c.kind from public.bread_costs c where c.supplier<>'' and lower(c.supplier)=lower(left(btrim(coalesce(r.supplier,'')),120)) order by c.at desc limit 1),'other'),r.amount,coalesce(nullif(r.currency,''),'EUR'),who
    from jsonb_to_recordset(rows) as r(id text,date date,supplier text,label text,kind text,amount numeric,currency text) where r.amount is not null and r.date is not null
  on conflict(id) do nothing;
  get diagnostics n=row_count; return n;
end$$;
revoke execute on function bread.take_costs(jsonb,text,uuid) from public;
create or replace function public.bread_costs_list(month date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a date=date_trunc('month',month); z date=(date_trunc('month',month)+interval '1 month')::date;
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object(
    'rows',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'source',c.source,'date',c.date,'supplier',c.supplier,'label',c.label,'kind',c.kind,'amount',c.amount,'currency',c.currency) order by c.date desc,c.at desc) from public.bread_costs c where not c.gone and c.date>=a and c.date<z),'[]'),
    'bags',(select coalesce(sum(b.value::numeric),0) from public.bread_sales s cross join lateral jsonb_each_text(s.q) b where not s.gone and s.date>=a and s.date<z),
    'money',(select coalesce(sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)+s.extra),0) from public.bread_sales s where not s.gone and s.date>=a and s.date<z),
    'sync',(select jsonb_object_agg(y.source,y.at) from public.bread_cost_sync y));
end$$;
create or replace function public.bread_costs_add(rows jsonb,source text) returns int language plpgsql security definer set search_path='' as $$
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  if bread_costs_add.source not in('hand','file') or jsonb_array_length(rows)>5000 or exists(select 1 from jsonb_array_elements(rows) r where r->>'id' like 'sellsy%') then raise exception 'bad rows' using errcode='22023'; end if;
  return bread.take_costs(rows,bread_costs_add.source,auth.uid());
end$$;
create or replace function public.bread_cost_edit(cost text,day date,supplier text,label text,kind text,amount numeric,gone boolean default false) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  -- The figures of Sellsy stay those of Sellsy: only the kind can be chosen here.
  update public.bread_costs c set kind=bread_cost_edit.kind,gone=bread_cost_edit.gone,at=now(),
    date=case when c.source='sellsy' then c.date else day end,supplier=case when c.source='sellsy' then c.supplier else btrim(bread_cost_edit.supplier) end,label=case when c.source='sellsy' then c.label else btrim(bread_cost_edit.label) end,amount=case when c.source='sellsy' then c.amount else bread_cost_edit.amount end where c.id=cost;
end$$;
-- For the function that talks to Sellsy, with the service key only.
create or replace function public.bread_costs_take(rows jsonb,who uuid) returns int language plpgsql security definer set search_path='' as $$
declare n int;
begin
  n=bread.take_costs(rows,'sellsy',who);
  insert into public.bread_cost_sync values('sellsy',now(),n) on conflict(source) do update set at=excluded.at,n=excluded.n; return n;
end$$;
revoke execute on function public.bread_costs_list(date),public.bread_costs_add(jsonb,text),public.bread_cost_edit(text,date,text,text,text,numeric,boolean),public.bread_costs_take(jsonb,uuid) from public,anon,authenticated;
grant execute on function public.bread_costs_list(date),public.bread_costs_add(jsonb,text),public.bread_cost_edit(text,date,text,text,text,numeric,boolean) to authenticated;
grant execute on function public.bread_costs_take(jsonb,uuid) to service_role;
notify pgrst,'reload schema';
