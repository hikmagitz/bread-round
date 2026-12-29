-- A profile for each member (phone, vehicle, a few words). A customer sees the profile of their own driver only.
-- Run after 010_clients.sql. Safe to run twice. It deletes nothing.

create table if not exists public.bread_profiles(
  person uuid primary key references public.bread_people(uid) on delete cascade,
  phone text not null default '' check(phone ~ '^[0-9+() ./-]{0,30}$'),
  vehicle text not null default '' check(length(vehicle)<=60),
  about text not null default '' check(length(about)<=200),
  updated timestamptz not null default now()
);
-- Nobody reaches the table directly: only the two functions below do.
alter table public.bread_profiles enable row level security;
revoke all on public.bread_profiles from public,anon,authenticated;

-- A member gets their own profile, or anyone's when they see everything. A customer gets their own details and their driver's profile:
-- a name, a phone, a vehicle and a few words. Never a position, a sale, a price or a login name.
create or replace function public.bread_profile(who uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare me text=bread.my_shop(); r jsonb;
begin
  if me is not null then
    if who is not null and who<>auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
    select jsonb_build_object('name',c.name,'contact',c.contact,'phone',c.phone,'email',c.email,'address',c.address,'country',c.country,
      'driver',(select jsonb_build_object('name',p.name,'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,''))
        from public.bread_people p left join public.bread_profiles f on f.person=p.uid where p.uid=c.driver and p.active and p.customer is null))
    into r from public.bread_customers c where c.id=me;
    return r;
  end if;
  if not bread.is_member() or (who is not null and who<>auth.uid() and not bread.sees_all()) then raise exception 'not allowed' using errcode='42501'; end if;
  select jsonb_build_object('name',p.name,'login',p.login,'phone',coalesce(f.phone,''),'vehicle',coalesce(f.vehicle,''),'about',coalesce(f.about,''))
  into r from public.bread_people p left join public.bread_profiles f on f.person=p.uid where p.uid=coalesce(who,auth.uid()) and p.customer is null;
  return r;
end$$;

-- Everyone writes their own profile. An administrator can correct any of them.
create or replace function public.bread_set_profile(person uuid,phone text,vehicle text,about text) returns void
language plpgsql security definer set search_path='' as $$
begin
  if not bread.is_member() or person is null or (person<>auth.uid() and not bread.is_admin())
    or not exists(select 1 from public.bread_people p where p.uid=bread_set_profile.person and p.customer is null) then raise exception 'not allowed' using errcode='42501'; end if;
  insert into public.bread_profiles as f(person,phone,vehicle,about) values(bread_set_profile.person,btrim(coalesce(bread_set_profile.phone,'')),btrim(coalesce(bread_set_profile.vehicle,'')),btrim(coalesce(bread_set_profile.about,'')))
    on conflict on constraint bread_profiles_pkey do update set phone=excluded.phone,vehicle=excluded.vehicle,about=excluded.about,updated=now();
end$$;
revoke execute on function public.bread_profile(uuid),public.bread_set_profile(uuid,text,text,text) from public,anon;
grant execute on function public.bread_profile(uuid),public.bread_set_profile(uuid,text,text,text) to authenticated;
notify pgrst,'reload schema';
