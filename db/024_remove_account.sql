-- Deleting an account directly, without waiting for its person to ask. Only for the administrator marked as owner.
-- Run after 023_message_rules.sql (or 012_delete_account.sql). Safe to run twice. Running it deletes nothing and marks nobody:
--   update public.bread_people set owner=true where login='...' and admin;
alter table public.bread_people add column if not exists owner boolean not null default false;

create or replace function bread.is_owner() returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.bread_people p where p.uid=auth.uid() and p.owner and p.admin and p.active)
$$;

-- An account nothing refers to disappears entirely ('gone'). One with work behind it keeps its name in the reports and disappears from the lists ('kept').
-- with_shop: for a customer's account, its customer file too. A file with orders, sales or boxes is only switched off, without its contact details.
create or replace function public.bread_remove_account(person uuid,with_shop boolean default false) returns text
language plpgsql security definer set search_path='' as $$
declare p public.bread_people; used boolean;
begin
  if not bread.is_owner() or person is null or person=auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
  select * into p from public.bread_people x where x.uid=person for update;
  if not found or p.closed is not null then raise exception 'unknown person' using errcode='22023'; end if;

  if p.customer is not null then
    delete from public.bread_people x where x.uid=p.uid;
    delete from auth.users u where u.id=p.uid;
    if with_shop and not exists(select 1 from public.bread_people x where x.customer=p.customer) then
      used=exists(select 1 from public.bread_sales s where s.customer=p.customer) or exists(select 1 from public.bread_orders o where o.customer=p.customer)
        or exists(select 1 from public.bread_box_moves m where m.customer=p.customer) or exists(select 1 from public.bread_customers c where c.id=p.customer and c.start<>0);
      if not used then delete from public.bread_customers c where c.id=p.customer; return 'gone'; end if;
      update public.bread_customers c set active=false,contact='',phone='',email='',note='' where c.id=p.customer;
      return 'kept';
    end if;
    return 'gone';
  end if;

  used=exists(select 1 from public.bread_sales s where s.driver=p.uid) or exists(select 1 from public.bread_days d where d.driver=p.uid)
    or exists(select 1 from public.bread_orders o where p.uid in(o.driver,o.made_by,o.accepted_by)) or exists(select 1 from public.bread_box_moves m where p.uid in(m.driver,m.made_by))
    or exists(select 1 from public.bread_dues d where p.uid in(d.driver,d.made_by)) or exists(select 1 from public.bread_subs s where s.driver=p.uid)
    or exists(select 1 from public.bread_batches b where b.made_by=p.uid) or exists(select 1 from public.bread_stock_moves m where m.made_by=p.uid)
    or exists(select 1 from public.bread_products x where x.made_by=p.uid) or exists(select 1 from public.bread_customers c where c.added_by=p.uid);
  if not used and to_regclass('public.bread_passes') is not null then
    used=exists(select 1 from public.bread_passes x where x.driver=p.uid) or exists(select 1 from public.bread_payers x where x.driver=p.uid);
  end if;
  if used then
    update public.bread_people x set delete_asked=coalesce(x.delete_asked,now()) where x.uid=p.uid;
    perform public.bread_close_account(p.uid);
    return 'kept';
  end if;
  update public.bread_customers c set driver=null where c.driver=p.uid;
  delete from public.bread_people x where x.uid=p.uid;
  delete from auth.users u where u.id=p.uid;
  return 'gone';
end$$;
revoke execute on function public.bread_remove_account(uuid,boolean) from public,anon;
revoke execute on function bread.is_owner() from public,anon;
grant execute on function public.bread_remove_account(uuid,boolean) to authenticated;
notify pgrst,'reload schema';
