-- Delivery notes, invoices and credit notes, for administrators and accountants.
-- Run after 029_rights.sql. Safe to run twice. It deletes nothing and changes no customer, order or sale.
-- A document is a copy of everything it says. Once it has a number nobody can change or delete it, whatever happens later to the order or the sale.

-- The company, as it stands on the documents. One row.
create table if not exists public.bread_company(
  id text primary key default 'main' check(id='main'),
  name text not null default '', form text not null default '', capital text not null default '', address text not null default '',
  siren text not null default '', vat text not null default '', phone text not null default '', email text not null default '', iban text not null default '',
  days int not null default 30 check(days between 0 and 60), no_vat boolean not null default false, updated timestamptz not null default now(),
  check(length(name)<=100 and length(form)<=60 and length(capital)<=40 and length(address)<=200 and length(siren)<=20 and length(vat)<=30 and length(phone)<=30 and length(email)<=120 and length(iban)<=60));
insert into public.bread_company default values on conflict do nothing;
-- The VAT rate of the bread and of a product, in percent. Bread is at 5.5 in France.
alter table public.bread_company add column if not exists rate numeric(5,2) not null default 5.5 check(rate>=0 and rate<=30);
-- Whether the prices in the app include VAT, and who makes the invoices: this app, or another program that keeps its own numbers. No invoice before the first choice.
alter table public.bread_company add column if not exists prices text not null default '' check(prices in('','ttc','ht'));
alter table public.bread_company add column if not exists maker text not null default 'here' check(maker in('here','other'));
alter table public.bread_products add column if not exists vat numeric(5,2) check(vat>=0 and vat<=30);

create table if not exists public.bread_documents(
  id text primary key check(length(id) between 8 and 40),
  kind text not null check(kind in('note','invoice','credit')),
  number text not null unique, date date not null, due date,
  customer text not null, name text not null, -- no link to the customer: the document stays when they go
  seller jsonb not null, buyer jsonb not null, lines jsonb not null, taxes jsonb not null default '[]',
  net numeric(12,2) not null default 0, vat numeric(12,2) not null default 0, total numeric(12,2) not null default 0,
  regime text not null default '' check(regime in('','fr','eu','export','none')),
  first date, last date, cancels text references public.bread_documents(id), source text,
  made_by uuid, made_name text not null default '', at timestamptz not null default now());
create unique index if not exists bread_documents_once on public.bread_documents(cancels) where cancels is not null;
create index if not exists bread_documents_day on public.bread_documents(date);
create index if not exists bread_documents_source on public.bread_documents(source) where source is not null;
-- The last number of each series and year. It moves in the same step as the document, so no number is ever missing.
create table if not exists public.bread_numbers(series text not null, year int not null, n int not null, primary key(series,year));
-- Which sale is on which invoice, with its amount that day.
create table if not exists public.bread_billed(sale text not null, document text not null references public.bread_documents(id), amount numeric(12,2) not null, primary key(sale,document));
create index if not exists bread_billed_document on public.bread_billed(document);
alter table public.bread_company enable row level security;
alter table public.bread_documents enable row level security;
alter table public.bread_numbers enable row level security;
alter table public.bread_billed enable row level security;
revoke all on public.bread_company,public.bread_documents,public.bread_numbers,public.bread_billed from public,anon,authenticated;
grant all on public.bread_company,public.bread_numbers to service_role;
grant select,insert on public.bread_documents,public.bread_billed to service_role;

create or replace function bread.sealed() returns trigger language plpgsql set search_path='' as $$
begin raise exception 'a document with a number never changes' using errcode='42501'; end$$;
drop trigger if exists sealed on public.bread_documents;
create trigger sealed before update or delete on public.bread_documents for each row execute function bread.sealed();
drop trigger if exists sealed_all on public.bread_documents;
create trigger sealed_all before truncate on public.bread_documents for each statement execute function bread.sealed();

create or replace function bread.next_number(series text) returns text language plpgsql security definer set search_path='' as $$
declare y int=extract(year from now() at time zone 'Europe/Paris'); k int;
begin
  insert into public.bread_numbers as x values(series,y,1) on conflict on constraint bread_numbers_pkey do update set n=x.n+1 returning x.n into k;
  return series||y||'-'||lpad(k::text,greatest(4,length(k::text)),'0');
end$$;
-- What a sale comes to, as everywhere in the app.
create or replace function bread.sale_total(s public.bread_sales) returns numeric language sql immutable set search_path='' as
  $$select round(s.rate*(select coalesce(sum(b.value::numeric),0) from jsonb_each_text(s.q) b),2)+s.extra$$;
create or replace function bread.seller() returns jsonb language sql stable security definer set search_path='' as
  $$select to_jsonb(c)-'id'-'updated' from public.bread_company c$$;
create or replace function bread.buyer(shop text) returns jsonb language sql stable security definer set search_path='' as
  $$select jsonb_build_object('name',c.name,'contact',c.contact,'address',c.address,'country',c.country,'vat',c.vat) from public.bread_customers c where c.id=shop$$;
-- Sales that stand on an invoice which no credit note cancels.
create or replace function bread.is_billed(s text) returns boolean language sql stable security definer set search_path='' as
  $$select exists(select 1 from public.bread_billed b where b.sale=s and not exists(select 1 from public.bread_documents c where c.cancels=b.document))$$;
revoke execute on function bread.sealed(),bread.next_number(text),bread.sale_total(public.bread_sales),bread.seller(),bread.buyer(text),bread.is_billed(text) from public;

create or replace function public.bread_company_get() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  return bread.seller();
end$$;
create or replace function public.bread_company_set(c jsonb) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_company x set name=btrim(coalesce(c->>'name','')),form=btrim(coalesce(c->>'form','')),capital=btrim(coalesce(c->>'capital','')),address=btrim(coalesce(c->>'address','')),
    siren=regexp_replace(coalesce(c->>'siren',''),'\s','','g'),vat=upper(regexp_replace(coalesce(c->>'vat',''),'\s','','g')),phone=btrim(coalesce(c->>'phone','')),email=btrim(coalesce(c->>'email','')),iban=btrim(coalesce(c->>'iban','')),
    days=(c->>'days')::int,no_vat=(c->>'no_vat')::boolean,rate=(c->>'rate')::numeric,prices=coalesce(c->>'prices',''),maker=coalesce(c->>'maker','here'),updated=now() where x.id='main'; -- Supabase refuses an update without a condition
end$$;
create or replace function public.bread_product_vat(product text,vat numeric) returns void language plpgsql security definer set search_path='' as $$
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  update public.bread_products p set vat=bread_product_vat.vat where p.id=product;
end$$;

-- One month: what is still to invoice, the documents made, and the deliveries.
create or replace function public.bread_papers(month date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a date=date_trunc('month',month); z date=(date_trunc('month',month)+interval '1 month')::date;
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  return jsonb_build_object('company',bread.seller(),
    'vats',coalesce((select jsonb_object_agg(p.id,p.vat) from public.bread_products p where p.vat is not null),'{}'),
    'open',coalesce((select jsonb_agg(jsonb_build_object('customer',g.customer,'name',c.name,'country',c.country,'vat',c.vat,'address',c.address,'n',g.n,'total',g.total,'first',g.first,'last',g.last) order by c.name)
      from(select s.customer,count(*) n,sum(bread.sale_total(s)) total,min(s.date) first,max(s.date) last from public.bread_sales s
        where not s.gone and s.customer is not null and s.date>=a and s.date<z and bread.sale_total(s)>0 and not bread.is_billed(s.id) group by s.customer) g join public.bread_customers c on c.id=g.customer),'[]'),
    'documents',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'kind',d.kind,'number',d.number,'date',d.date,'due',d.due,'customer',d.customer,'name',d.name,'net',d.net,'vat',d.vat,'total',d.total,'regime',d.regime,'cancels',d.cancels,
        'cancelled',(select c.number from public.bread_documents c where c.cancels=d.id),
        -- A sale of this invoice was changed or deleted afterwards.
        'moved',d.kind='invoice' and exists(select 1 from public.bread_billed b left join public.bread_sales s on s.id=b.sale where b.document=d.id and (s.id is null or s.gone or bread.sale_total(s)<>b.amount))) order by d.date desc,d.number desc)
      from public.bread_documents d where d.date>=a and d.date<z),'[]'),
    'deliveries',coalesce((select jsonb_agg(x order by x.date desc,x.name) from(
      select s.id,'sale' what,s.date,c.name,s.q,s.items,s.out,s.back,(select d.number from public.bread_documents d where d.source='sale:'||s.id order by d.at desc limit 1) number
        from public.bread_sales s join public.bread_customers c on c.id=s.customer where not s.gone and s.date>=a and s.date<z and (s.items<>'{}' or exists(select 1 from jsonb_each_text(s.q) b where b.value::numeric>0))
      union all select o.id,'order',o.date,c.name,o.q,o.items,0,0,(select d.number from public.bread_documents d where d.source='order:'||o.id order by d.at desc limit 1)
        from public.bread_orders o join public.bread_customers c on c.id=o.customer where o.state in('new','going') and o.accepted is not null and o.date>=a and o.date<z) x),'[]'));
end$$;
create or replace function public.bread_paper(document text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  return(select to_jsonb(d)||jsonb_build_object('cancels_number',(select c.number from public.bread_documents c where c.id=d.cancels),'cancelled',(select c.number from public.bread_documents c where c.cancels=d.id)) from public.bread_documents d where d.id=document);
end$$;

-- An invoice for the deliveries of one customer that are not on an invoice yet, all in the same month. Its date is today.
-- VAT is inside the prices of the app, or comes on top of them, as the company chose. The amount of a line is always the one in the app.
create or replace function public.bread_invoice_make(document text,shop text,first date,last date,regime text) returns text language plpgsql security definer set search_path='' as $$
declare c public.bread_company; b jsonb; today date=(now() at time zone 'Europe/Paris')::date; s public.bread_sales; lines_ jsonb='[]'; taxes_ jsonb; e record; r numeric; k text; num text; total_ numeric; net_ numeric;
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  select d.number into num from public.bread_documents d where d.id=document; if num is not null then return num; end if; -- sent twice
  if first is null or last<first or date_trunc('month',first)<>date_trunc('month',last) or first>today then raise exception 'one month' using errcode='22023'; end if;
  select * into c from public.bread_company for update; -- one document at a time
  if c.name='' or c.address='' or c.siren='' or (c.vat='' and not c.no_vat) then raise exception 'company missing' using errcode='22023'; end if;
  if c.maker='other' then raise exception 'made elsewhere' using errcode='22023'; end if;
  if c.prices='' and not c.no_vat then raise exception 'prices missing' using errcode='22023'; end if;
  b=bread.buyer(shop); if b is null then raise exception 'unknown customer' using errcode='22023'; end if;
  if b->>'address'='' then raise exception 'address missing' using errcode='22023'; end if;
  if bread_invoice_make.regime is null or bread_invoice_make.regime not in('fr','eu','export','none') or (c.no_vat)<>(bread_invoice_make.regime='none') then raise exception 'bad regime' using errcode='22023'; end if;
  if bread_invoice_make.regime='eu' and b->>'vat'='' then raise exception 'vat number missing' using errcode='22023'; end if;
  for s in select x.* from public.bread_sales x where x.customer=shop and not x.gone and x.date between first and last and bread.sale_total(x)>0 and not bread.is_billed(x.id) order by x.date,x.at,x.id for update loop
    r=case when bread_invoice_make.regime='fr' then c.rate else 0 end;
    foreach k in array array['400','350','300'] loop
      if coalesce((s.q->>k)::numeric,0)>0 then lines_=lines_||jsonb_build_object('sale',s.id,'date',s.date,'name','Pain pita '||k||' g, sachet de 5','n',(s.q->>k)::numeric,'price',s.rate,'total',round(s.rate*(s.q->>k)::numeric,2),'rate',r); end if;
    end loop;
    for e in select * from jsonb_each(s.items) loop
      lines_=lines_||jsonb_build_object('sale',s.id,'date',s.date,'name',e.value->>'name','detail',(select nullif(p.detail,'') from public.bread_products p where p.id=e.key),'n',(e.value->>'n')::numeric,'price',(e.value->>'price')::numeric,'total',round((e.value->>'n')::numeric*(e.value->>'price')::numeric,2),
        'rate',case when bread_invoice_make.regime='fr' then coalesce((select p.vat from public.bread_products p where p.id=e.key),c.rate) else 0 end);
    end loop;
  end loop;
  if lines_='[]' then raise exception 'nothing to invoice' using errcode='22023'; end if;
  -- A sale is rounded once for all its bags: a cent can be missing between its lines and its total. It goes to the line with the most.
  for e in select x.id,bread.sale_total(x)-g.t gap from(select l->>'sale' id,sum((l->>'total')::numeric) t from jsonb_array_elements(lines_) l group by 1) g join public.bread_sales x on x.id=g.id where bread.sale_total(x)<>g.t loop
    select jsonb_agg(case when l.ord=(select m.ord from jsonb_array_elements(lines_) with ordinality m(v,ord) where m.v->>'sale'=e.id order by (m.v->>'total')::numeric desc,m.ord limit 1) then l.v||jsonb_build_object('total',(l.v->>'total')::numeric+e.gap) else l.v end order by l.ord)
      into lines_ from jsonb_array_elements(lines_) with ordinality l(v,ord);
  end loop;
  select jsonb_agg(jsonb_build_object('rate',g.rate,'net',g.net,'vat',g.vat,'total',g.net+g.vat) order by g.rate),sum(g.net+g.vat),sum(g.net) into taxes_,total_,net_ from(
    select g.rate,case when c.prices='ht' then g.t else round(g.t/(1+g.rate/100),2) end net,case when c.prices='ht' then round(g.t*g.rate/100,2) else g.t-round(g.t/(1+g.rate/100),2) end vat
    from(select (l->>'rate')::numeric rate,sum((l->>'total')::numeric) t from jsonb_array_elements(lines_) l group by 1) g) g;
  num=bread.next_number('F');
  insert into public.bread_documents(id,kind,number,date,due,customer,name,seller,buyer,lines,taxes,net,vat,total,regime,first,last,made_by,made_name)
    values(document,'invoice',num,today,today+c.days,shop,b->>'name',bread.seller(),b,lines_,taxes_,net_,total_-net_,total_,bread_invoice_make.regime,first,last,auth.uid(),coalesce((select p.name from public.bread_people p where p.uid=auth.uid()),''));
  insert into public.bread_billed select l->>'sale',document,sum((l->>'total')::numeric) from jsonb_array_elements(lines_) l group by 1;
  return num;
end$$;
-- A credit note cancels a whole invoice. Its sales can then go on a new one.
create or replace function public.bread_credit_make(document text,invoice text) returns text language plpgsql security definer set search_path='' as $$
declare d public.bread_documents; num text; today date=(now() at time zone 'Europe/Paris')::date;
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  perform 1 from public.bread_company for update;
  select x.number into num from public.bread_documents x where x.id=document; if num is not null then return num; end if;
  select * into d from public.bread_documents x where x.id=invoice and x.kind='invoice';
  if d.id is null or exists(select 1 from public.bread_documents x where x.cancels=invoice) then raise exception 'already cancelled' using errcode='22023'; end if;
  num=bread.next_number('A');
  insert into public.bread_documents(id,kind,number,date,customer,name,seller,buyer,lines,taxes,net,vat,total,regime,first,last,cancels,made_by,made_name)
    values(document,'credit',num,today,d.customer,d.name,d.seller,d.buyer,
      (select jsonb_agg(l.v||jsonb_build_object('n',-(l.v->>'n')::numeric,'total',-(l.v->>'total')::numeric) order by l.ord) from jsonb_array_elements(d.lines) with ordinality l(v,ord)),
      (select jsonb_agg(l.v||jsonb_build_object('net',-(l.v->>'net')::numeric,'vat',-(l.v->>'vat')::numeric,'total',-(l.v->>'total')::numeric) order by l.ord) from jsonb_array_elements(d.taxes) with ordinality l(v,ord)),
      -d.net,-d.vat,-d.total,d.regime,d.first,d.last,d.id,auth.uid(),coalesce((select p.name from public.bread_people p where p.uid=auth.uid()),''));
  return num;
end$$;
-- A delivery note, without any amount, for a delivery made or for an order that leaves. The same content gives the same note back.
create or replace function public.bread_note_make(document text,what text,ref text) returns text language plpgsql security definer set search_path='' as $$
declare q_ jsonb; i_ jsonb; day date; shop text; o_ int=0; b_ int=0; lines_ jsonb='[]'; e record; k text; was text; c public.bread_company; b jsonb;
begin
  if not bread.sees_all() then raise exception 'not allowed' using errcode='42501'; end if;
  select * into c from public.bread_company for update;
  select d.id into was from public.bread_documents d where d.id=document; if was is not null then return was; end if;
  if c.name='' or c.address='' then raise exception 'company missing' using errcode='22023'; end if;
  if what='sale' then select s.q,s.items,s.date,s.customer,s.out,s.back into q_,i_,day,shop,o_,b_ from public.bread_sales s where s.id=ref and not s.gone;
  elsif what='order' then select o.q,o.items,o.date,o.customer into q_,i_,day,shop from public.bread_orders o where o.id=ref and o.state<>'off'; end if;
  b=bread.buyer(shop); if b is null then raise exception 'unknown delivery' using errcode='22023'; end if;
  foreach k in array array['400','350','300'] loop
    if coalesce((q_->>k)::numeric,0)>0 then lines_=lines_||jsonb_build_object('name','Pain pita '||k||' g, sachet de 5','n',(q_->>k)::numeric); end if;
  end loop;
  for e in select * from jsonb_each(coalesce(i_,'{}')) loop
    lines_=lines_||jsonb_build_object('name',coalesce(case when jsonb_typeof(e.value)='object' then e.value->>'name' end,(select p.name from public.bread_products p where p.id=e.key),'Produit'),'detail',(select nullif(p.detail,'') from public.bread_products p where p.id=e.key),'n',(case jsonb_typeof(e.value) when 'object' then e.value->>'n' else e.value#>>'{}' end)::numeric);
  end loop;
  if o_>0 then lines_=lines_||jsonb_build_object('name','Caisses laissées','n',o_,'box',true); end if;
  if b_>0 then lines_=lines_||jsonb_build_object('name','Caisses vides reprises','n',b_,'box',true); end if;
  if lines_='[]' then raise exception 'nothing' using errcode='22023'; end if;
  select d.id into was from public.bread_documents d where d.source=what||':'||ref and d.lines=lines_ and d.buyer=b and d.first=day order by d.at desc limit 1;
  if was is not null then return was; end if;
  insert into public.bread_documents(id,kind,number,date,customer,name,seller,buyer,lines,first,last,source,made_by,made_name)
    values(document,'note',bread.next_number('BL'),(now() at time zone 'Europe/Paris')::date,shop,b->>'name',bread.seller(),b,lines_,day,day,what||':'||ref,auth.uid(),coalesce((select p.name from public.bread_people p where p.uid=auth.uid()),''));
  return document;
end$$;
revoke execute on function public.bread_company_get(),public.bread_company_set(jsonb),public.bread_product_vat(text,numeric),public.bread_papers(date),public.bread_paper(text),public.bread_invoice_make(text,text,date,date,text),public.bread_credit_make(text,text),public.bread_note_make(text,text,text) from public,anon;
grant execute on function public.bread_company_get(),public.bread_company_set(jsonb),public.bread_product_vat(text,numeric),public.bread_papers(date),public.bread_paper(text),public.bread_invoice_make(text,text,date,date,text),public.bread_credit_make(text,text),public.bread_note_make(text,text,text) to authenticated;
notify pgrst,'reload schema';
