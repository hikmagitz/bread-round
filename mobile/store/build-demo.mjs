// node store/build-demo.mjs <output.sql> <office password> <driver password>
// One file for the SQL editor of the demo project: all of db/, then the made-up data. The output holds passwords: never commit it.
import {readdirSync,readFileSync,writeFileSync} from 'node:fs';
const [,,out,office,driver]=process.argv;if(!driver)throw Error('usage: build-demo.mjs out.sql officePassword driverPassword');
const db=new URL('../../db/',import.meta.url),read=u=>readFileSync(u,'utf8');
writeFileSync(out,`-- AMAdrive démo : à coller une seule fois dans l'éditeur SQL du projet de DÉMONSTRATION.
-- Comptes pour Apple :  demo.bureau / ${office}   et   demo.chauffeur / ${driver}
begin;
do $$ begin
  if to_regclass('public.bread_people') is not null then
    raise exception 'STOP : ce projet contient déjà AMAdrive. Ce fichier est seulement pour un projet de démonstration vide. Rien n''a été changé.';
  end if;
end $$;
${readdirSync(db).filter(f=>/^\d+.*\.sql$/.test(f)).sort().map(f=>`-- ${f}\n`+read(new URL(f,db))).join('\n')}
${read(new URL('demo.sql',import.meta.url)).replace('{{OFFICE}}',office).replace('{{DRIVER}}',driver)}
commit;
select 'AMAdrive démo est prêt' as resultat,(select count(*) from public.bread_customers) as clients,(select count(*) from public.bread_sales) as ventes;
`);
