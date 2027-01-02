-- The name and the description of a product in each language of the app, and its photo, so that customers can order it.
-- Run after 031_costs.sql. Safe to run twice. It deletes nothing.
-- "name" and "detail" stay the French ones: the invoices use them. The other languages are in "words", and a missing one falls back to French.
create or replace function bread.ok_words(j jsonb) returns boolean language sql immutable set search_path='' as $$
  select case when jsonb_typeof(j)<>'object' then false else not exists(select 1 from jsonb_each(j) e where e.key not in('en','de','ar','nl') or jsonb_typeof(e.value)<>'object'
    or length(coalesce(e.value->>'name',''))>60 or length(coalesce(e.value->>'detail',''))>120) end$$;
alter table public.bread_products add column if not exists words jsonb not null default '{}';
alter table public.bread_products drop constraint if exists sane_words;
alter table public.bread_products add constraint sane_words check(bread.ok_words(words));
-- The app makes every photo small (720 pixels) before it sends it.
create table if not exists public.bread_product_photos(
  product text primary key references public.bread_products(id) on delete cascade,
  data text not null check(length(data)<=400000 and data ~ '^data:image/jpeg;base64,[A-Za-z0-9+/=]+$'), at timestamptz not null default now());
alter table public.bread_product_photos enable row level security;
revoke all on public.bread_product_photos from public,anon,authenticated;
grant all on public.bread_product_photos to service_role;

create or replace function public.bread_catalog() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare office boolean=bread.sees_all(); staff boolean=bread.is_member(); coord boolean=bread.is_coordinator(); shop text=bread.my_shop();
begin
  if not(staff or coord or shop is not null) then raise exception 'not allowed' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'detail',p.detail,'words',p.words,'photo',(select (extract(epoch from f.at)*1000)::bigint from public.bread_product_photos f where f.product=p.id),'active',p.active,'priced',p.price is not null)
      ||case when coord then '{}'::jsonb else jsonb_build_object('price',p.price) end||case when office or staff then jsonb_build_object('base',p.base) else '{}'::jsonb end order by lower(p.name))
    from public.bread_products p where staff or coord or (p.active and p.price is not null)),'[]');
end$$;
create or replace function public.bread_product_words(product text,words jsonb) returns void language plpgsql security definer set search_path='' as $$
begin
  if not(bread.sees_all() or bread.is_coordinator()) then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_products p set words=bread_product_words.words,updated=now() where p.id=product;
end$$;
-- A photo, or nothing to take it away.
create or replace function public.bread_product_photo_set(product text,data text) returns void language plpgsql security definer set search_path='' as $$
begin
  if not(bread.sees_all() or bread.is_coordinator()) then raise exception 'not allowed' using errcode='42501'; end if;
  if data is null then delete from public.bread_product_photos f where f.product=bread_product_photo_set.product;
  else insert into public.bread_product_photos as f(product,data) values(bread_product_photo_set.product,bread_product_photo_set.data) on conflict on constraint bread_product_photos_pkey do update set data=excluded.data,at=clock_timestamp(); end if;
end$$;
-- Whoever sees a product sees its photo.
create or replace function public.bread_product_photo(product text) returns text language plpgsql stable security definer set search_path='' as $$
declare staff boolean=bread.is_member() or bread.is_coordinator();
begin
  if not(staff or bread.my_shop() is not null) then raise exception 'not allowed' using errcode='42501'; end if;
  return(select f.data from public.bread_product_photos f join public.bread_products p on p.id=f.product where f.product=bread_product_photo.product and (staff or (p.active and p.price is not null)));
end$$;
revoke execute on function public.bread_product_words(text,jsonb),public.bread_product_photo_set(text,text),public.bread_product_photo(text) from public,anon;
grant execute on function public.bread_product_words(text,jsonb),public.bread_product_photo_set(text,text),public.bread_product_photo(text) to authenticated;
notify pgrst,'reload schema';
