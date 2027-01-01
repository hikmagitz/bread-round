-- The VAT number of a customer, for delivery notes and invoices, and customers from any country.
-- Run after 027_hand.sql. Safe to run twice. It deletes nothing.
alter table public.bread_customers add column if not exists vat text not null default '';
alter table public.bread_customers drop constraint if exists sane_vat;
alter table public.bread_customers add constraint sane_vat check(length(vat)<=30);
alter table public.bread_customers drop constraint if exists bread_customers_country_check;
alter table public.bread_customers add constraint bread_customers_country_check check(country ~ '^([A-Z]{2})?$');
notify pgrst,'reload schema';
