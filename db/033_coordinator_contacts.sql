-- The coordinator gets a customer's contact person and e-mail address too. Still no amount, no note and no position.
-- Run after 032_product_words.sql. Safe to run twice. It changes one function and no data.
create or replace function public.bread_board() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare today date=(now() at time zone 'Europe/Paris')::date;
begin
  if not bread.is_coordinator() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object(
    'box_kg',(select s.box_kg from public.bread_settings s limit 1),'per',(select s.per-'bag' from public.bread_settings s limit 1),
    'people',coalesce((select jsonb_agg(jsonb_build_object('uid',p.uid,'name',p.name,'admin',p.admin,'accountant',p.accountant,'coordinator',p.coordinator,'active',p.active,
        'client',p.customer,'phone',case when p.customer is null and not p.admin and not p.accountant then f.phone end))
      from public.bread_people p left join public.bread_profiles f on f.person=p.uid),'[]'),
    'customers',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'phone',c.phone,'contact',c.contact,'email',c.email,'kind',c.kind,'address',c.address,'country',c.country,'driver',c.driver,'active',c.active)) from public.bread_customers c),'[]'),
    'days',coalesce((select jsonb_agg(jsonb_build_object('driver',coalesce(d.driver,s.driver),'date',coalesce(d.date,s.date),'load',coalesce(d.load,'{}'),'sold',coalesce(s.sold,'{}')))
      from(select x.driver,x.date,x.load from public.bread_days x where x.date>=today-8) d
      full join(select g.driver,g.date,jsonb_object_agg(g.k,g.n) sold from(select x.driver,x.date,b.key k,sum(b.value::numeric) n from public.bread_sales x cross join lateral jsonb_each_text(x.q) b
        where not x.gone and x.date>=today-8 group by 1,2,3) g group by 1,2) s on s.driver=d.driver and s.date=d.date),'[]'));
end$$;
notify pgrst,'reload schema';
