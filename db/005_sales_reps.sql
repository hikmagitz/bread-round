-- Fuller customer files, and drivers who can complete the customers they added. Run after 004_positions.sql.
-- Safe to run twice, and it deletes nothing.
alter table public.bread_customers add column if not exists contact text not null default '' check(length(contact)<=60);
alter table public.bread_customers add column if not exists email text not null default '' check(length(email)<=120);
alter table public.bread_customers add column if not exists kind text not null default '' check(kind in('','shop','restaurant','other'));
alter table public.bread_customers add column if not exists note text not null default '' check(length(note)<=500);
alter table public.bread_customers add column if not exists added_by uuid references public.bread_people(uid) on delete set null;

-- A driver can add a customer and correct the ones they added. Anyone else's stays as it is.
-- Only an administrator sets what was owed at the start, or removes a customer.
create or replace function bread.guard_customer() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='INSERT' then
    new.added_by=auth.uid();
    if auth.uid() is not null and not bread.is_admin() then new.start=0; new.active=true; end if;
  elsif auth.uid() is not null then
    new.added_by=old.added_by;
    if not bread.is_admin() then
      if old.added_by is distinct from auth.uid() then return old; end if;
      new.start=old.start; new.active=old.active;
    end if;
  end if;
  new.updated=clock_timestamp(); return new;
end$$;
notify pgrst,'reload schema';
