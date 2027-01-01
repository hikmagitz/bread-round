-- What an empty plastic box costs, to show the value of the boxes that are out or lost. Nobody is charged.
-- Run after 016_subscriptions.sql. Safe to run twice, and it keeps a price changed since.
alter table public.bread_settings add column if not exists box_price numeric(10,2) not null default 5 check(box_price between 0 and 10000);
notify pgrst,'reload schema';
