// node store/build-demo.mjs new <output.sql> <office password> <driver password> <customer password>
//   One file for the SQL editor of an empty demo project: all of db/, then the made-up data.
// node store/build-demo.mjs update <output.sql> <customer password> <first file of db/, such as 010>
//   Brings an existing demo project up to date. The office and driver passwords stay as they are.
// The output holds passwords: never commit it.
import {readdirSync,readFileSync,writeFileSync} from 'node:fs';import {randomUUID} from 'node:crypto';
const [,,kind,out,...a]=process.argv,fresh=kind==='new';if(a.length!==(fresh?3:2)||!/^(new|update)$/.test(kind))throw Error('see the first lines of this file');
const [office,driver,client]=fresh?a:[randomUUID(),randomUUID(),a[0]],from=fresh?'':a[1];
const db=new URL('../../db/',import.meta.url),read=u=>readFileSync(u,'utf8');
const stop=(test,why)=>`do $$ begin
  if ${test} then
    raise exception 'STOP : ${why} Rien n''a été changé.';
  end if;
end $$;`;
writeFileSync(out,`-- AMAdrive démo : à coller une seule fois dans l'éditeur SQL du projet de DÉMONSTRATION.
-- ${fresh?`Comptes pour Apple :  demo.bureau / ${office}   demo.chauffeur / ${driver}   demo.client / ${client}   demo.coordinateur / ${client}`:`Nouveaux comptes pour Apple :  demo.client / ${client}   demo.coordinateur / ${client}`}
begin;
${fresh?stop("to_regclass('public.bread_people') is not null","ce projet contient déjà AMAdrive. Ce fichier est seulement pour un projet de démonstration vide."):stop("to_regclass('demo.accounts') is null","ce projet n''est pas la base de démonstration.")}
${readdirSync(db).filter(f=>/^\d+.*\.sql$/.test(f)&&f>=from).sort().map(f=>`-- ${f}\n`+read(new URL(f,db))).join('\n')}
${read(new URL('demo.sql',import.meta.url)).replace('{{OFFICE}}',()=>office).replace('{{DRIVER}}',()=>driver).replace('{{CLIENT}}',()=>client)}
commit;
select 'AMAdrive démo est prêt' as resultat,(select count(*) from public.bread_customers) as clients,(select count(*) from public.bread_sales) as ventes,(select count(*) from public.bread_people where customer is not null) as comptes_clients;
`);
