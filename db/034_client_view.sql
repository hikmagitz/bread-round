-- An administrator can look at the app as one customer sees it. Reading only: nothing can be ordered or written this way.
-- Run after 033_coordinator_contacts.sql. Safe to run twice. It changes no data.
-- The customer's home page, for a given shop. Only the two functions below can call it.
create or replace function bread.client_home(me text,who uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r jsonb;
begin
  select jsonb_build_object('name',c.name,'address',c.address,'active',c.active,'price',c.price,'per',(select s.per from public.bread_settings s),
    'money',c.start+coalesce((select sum(round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)+s.extra-s.paid) from public.bread_sales s where s.customer=me and not s.gone),0),
    'boxes',coalesce((select b.n from bread.shop_boxes() b where b.customer=me),0),
    'orders',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'date',o.date,'q',o.q,'items',o.items,'note',o.note,'state',o.state,'done_at',o.done_at,'mine',o.made_by=who,'accepted',o.accepted is not null,'refused',o.refused is not null,
        'oven',o.accepted is not null and exists(select 1 from public.bread_batches t where t.date=o.date and t.state<>'todo'),
        'eta',case when o.state='going' then n.at+make_interval(secs=>n.left_s) end) order by o.date,o.id)
      from public.bread_orders o left join public.bread_now n on n.driver=o.driver and n.order_id=o.id and n.left_s is not null and n.at>now()-interval '3 minutes'
      where o.customer=me and (o.date>=current_date-30) and (o.state<>'off' or o.updated>now()-interval '3 days')),'[]')
  ,'cover',coalesce((select jsonb_agg(jsonb_build_object('date',k.date,'name',coalesce(p.name,k.hand),'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,'')) order by k.date)
      from public.bread_cover k left join public.bread_people p on p.uid=k.driver and p.active left join public.bread_profiles f on f.person=p.uid where k.customer=me and (p.uid is not null or k.hand is not null) and k.date>=(now() at time zone 'Europe/Paris')::date),'[]'))
  into r from public.bread_customers c where c.id=me;
  return r;
end$$;
revoke execute on function bread.client_home(text,uuid) from public,anon,authenticated;
create or replace function public.bread_client_home() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me text=bread.my_shop();
begin
  if me is null then raise exception 'not allowed' using errcode='42501'; end if;
  return bread.client_home(me,auth.uid());
end$$;
create or replace function public.bread_client_view(shop text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r jsonb;
begin
  if not bread.is_admin() then raise exception 'not allowed' using errcode='42501'; end if;
  r=bread.client_home(shop,(select p.uid from public.bread_people p where p.customer=shop order by p.active desc limit 1));
  if r is null then raise exception 'unknown customer' using errcode='22023'; end if;
  return jsonb_build_object('home',r,'profile',(select jsonb_build_object('name',c.name,'contact',c.contact,'phone',c.phone,'email',c.email,'address',c.address,'country',c.country,
      'driver',(select jsonb_build_object('name',p.name,'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,''))
        from public.bread_people p left join public.bread_profiles f on f.person=p.uid where p.uid=c.driver and p.active and p.customer is null))
    from public.bread_customers c where c.id=shop));
end$$;
revoke execute on function public.bread_client_view(text) from public,anon;
grant execute on function public.bread_client_view(text) to authenticated;
notify pgrst,'reload schema';
