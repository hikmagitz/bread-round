// Draws the App Store images from the real app, in French, with made-up names and numbers.
// Usage: npm run -s web && node store/screens.mjs [output folder]. Never talks to the real database.
import {createRequire} from 'node:module';import {readFileSync,mkdirSync} from 'node:fs';import {extname} from 'node:path';
const {chromium}=createRequire(import.meta.url)(process.env.PLAYWRIGHT||'playwright');
const out=process.argv[2]||'store/out',www=new URL('../www/',import.meta.url);mkdirSync(out,{recursive:true});
if(readFileSync(new URL('config.js',www),'utf8').includes("key:'test'"))throw Error('www is a test build: run npm run -s web first');
process.env.TZ='Europe/Paris';
const iso=d=>new Date(+d-d.getTimezoneOffset()*6e4).toISOString().slice(0,10),T=new Date();if(T.getDate()<18)T.setDate(0);T.setDate(Math.min(T.getDate(),24));T.setHours(11,41,0,0); // late in a month, so the charts are full
const U=i=>`${String(i).repeat(8)}-${String(i).repeat(4)}-4${String(i).repeat(3)}-8${String(i).repeat(3)}-${String(i).repeat(12)}`;
const P=[['Bureau','bureau',1],['Karim','karim'],['Lucas','lucas'],['Sofia','sofia'],['Yanis','yanis']].map(([name,login,a],i)=>({uid:U(i+1),name,login,admin:!!a,accountant:false,active:true,price:a?null:.55,updated:T.toISOString()}));
const C=[['Épicerie du Marché','shop','12 rue du Marché, Metz','FR',.9,46.8],['Restaurant Le Cèdre','restaurant','4 place de la Gare, Thionville','FR',.85,0],['Primeur Bellevue','shop','27 avenue Bellevue, Nancy','FR',.9,112.5],['Snack Riviera','restaurant','8 rue des Lilas, Esch-sur-Alzette','LU',.95,0],['Alimentation Soleil','shop','31 Hauptstraße, Trèves','DE',.88,63.4],['Grill Oasis','restaurant','5 rue Haute, Arlon','BE',.9,18]]
  .map(([name,kind,address,country,price,m],i)=>({id:'client-000'+i,name,kind,address,country,price,m,price_fixed:false,start:0,active:true,contact:'',phone:'',email:'',note:'',added_by:null,updated:T.toISOString()}));
const day=n=>{const d=new Date(T);d.setDate(d.getDate()-n);return d},days=[],sales=[];
for(let n=0;n<6;n++)for(let p=1;p<5;p++){
  const date=iso(day(n)),k=n*3+p;days.push({date,driver:P[p].uid,load:{400:240+k%3*30,350:180+k%4*30,300:90+k%2*30},updated:T.toISOString()});
  for(let s=0;s<(n?6:4);s++){const c=C[(s+p-1)%6],q={400:20+(k*7+s*10)%4*10,350:15+(k+s)%3*15,300:s%2?15:0},t=q[400]+q[350]+q[300],at=day(n);at.setHours(7+s,(k*13+s*17)%60);
    sales.push({id:`sale-${n}-${p}-${s}`,date,driver:P[p].uid,name:c.name,customer:c.id,q,out:Math.ceil(t/15),back:(k+s)%4,paid:s%3===2?0:Math.round(t*c.price*100)/100,rate:c.price,base:.55,gone:false,at:at.toISOString(),updated:T.toISOString()})}
}
const month=P.slice(1).map((p,i)=>({driver:p.uid,days:21-i%2,loaded:10900-i*640,bags:10240-i*610,deliveries:126-i*7,customers:34-i*3,money:9133.6-i*548.3,paid:8720.4-i*530.1,km:2184-i*173,hours:149.5-i*6.25,cost:5632-i*335}));
// The same sales, added up the way the database does.
const rows=(k,l)=>Object.entries(Object.groupBy(l,k)).sort(([a],[b])=>a<b?-1:1).map(([k,l])=>({k,bags:l.reduce((t,x)=>t+x.n,0),money:l.reduce((t,x)=>t+x.m,0),paid:l.reduce((t,x)=>t+x.p,0)}));
const made=Array.from({length:T.getDate()},(_,i)=>{const d=new Date(T);d.setDate(i+1);const n=d.getDay()?1180+i*137%420:0;return{k:iso(d),n,m:n*.89,p:n*.89*(.84+i%4*.05)}}).filter(x=>x.n);
const report={series:rows(x=>x.k,made),shops:C.map((c,i)=>({id:c.id,name:c.name,bags:6900-i*820,money:(6900-i*820)*c.price})),sizes:{400:19400,350:11800,300:4300},served:42,drivers:month};
const statement={before:31.5,rows:Array.from({length:9},(_,i)=>({date:iso(T).slice(0,8)+String(2+i*3).padStart(2,'0'),at:iso(T)+'T08:00:00Z',q:{400:30,350:15},rate:.85,money:38.25,paid:i%4===3?0:38.25,out:4,back:3})),months:Array.from({length:12},(_,i)=>{const b=610+i*97%260;return{k:iso(new Date(T.getFullYear(),T.getMonth()-11+i,1)).slice(0,7),bags:b,money:b*.85,paid:b*.85}})};
const home={name:C[1].name,address:C[1].address,active:true,price:.85,per:{400:10,350:15,300:15},money:38.25,boxes:5,orders:[{id:'order-0001',date:iso(T),q:{400:30,350:15},note:'',state:'going',done_at:null,mine:true,accepted:true,eta:new Date(+T+18*6e4).toISOString()},{id:'order-0002',date:iso(new Date(+T+864e5)),q:{400:20,350:30},note:'',state:'new',done_at:null,mine:true,accepted:true,eta:null},...[2,4,7].map(n=>({id:'order-010'+n,date:iso(day(n)),q:{400:30,350:15},note:'',state:'done',done_at:day(n).toISOString(),mine:true,accepted:true,eta:null}))]};
// The day of the bakery, and where the boxes are.
const bake=Object.entries({400:[100,'done',40,'oven'],350:[90,'oven'],300:[30,'todo']}).flatMap(([size,l])=>l.flatMap((n,i)=>i%2?[]:[{id:'batch-'+size+i,date:iso(T),size,n,state:l[i+1],pos:i,started:l[i+1]==='todo'?null:new Date(+T-40*6e4).toISOString(),ended:l[i+1]==='done'?new Date(+T-15*6e4).toISOString():null}]));
const asked=C.slice(0,5).map((c,i)=>({id:'order-020'+i,date:iso(T),driver:P[1+i%4].uid,customer:c.id,q:{400:20+i%2*10,350:15,300:i%2?15:0},note:'',state:'new',accepted:T.toISOString(),refused:null,made_by:P[0].uid,updated:T.toISOString()}));
const boxes={bought:900,lost:12,trucks:P.slice(1).map((p,i)=>({driver:p.uid,n:31-i*4})),shops:C.map((c,i)=>({customer:c.id,n:38-i*5,since:day(i*3).toISOString()})),count:{at:day(3).toISOString(),n:590,expected:592},log:[]};
const goods=[['product-0001','Houmous maison','Pot de 250 g',2.9],['product-0002','Manakish au zaatar','Lot de 4',5.5],['product-0003','Baklava assortis','Boîte de 500 g',9.5]].map(([id,name,detail,price])=>({id,name,detail,price,base:price*.6,active:true,priced:true}));
home.orders[1].items={'product-0001':6,'product-0003':2};
const stock={items:[['bread400','bread','400 g','piece',80,30,'400'],['bread350','bread','350 g','piece',45,30,'350'],['bread300','bread','300 g','piece',60,30,'300'],['stock-0001','ingredient','Farine de blé','sack',34,10],['stock-0002','ingredient','Levure','kg',5,8],['stock-0003','ingredient','Sel fin','kg',26,10],['stock-0004','packaging','Sachets vides','piece',11800,4000]].map(([id,kind,name,unit,n,low,size=null])=>({id,kind,name,unit,n,low,size,started:day(3).toISOString()})),log:[]};
const type={'.html':'text/html','.js':'text/javascript','.css':'text/css','.woff2':'font/woff2','.png':'image/png'};
// The phone's plugins are replaced by one that agrees and gives a position, so the app shows its phone wording.
const phone=`const net=fetch.bind(window),P=n=>new Proxy({},{get:(t,k)=>k==='get'?async o=>{const a=await net(o.url),blob=o.responseType==='blob';if(!blob)return{status:a.status,data:await a.json()};const b=new Uint8Array(await a.arrayBuffer());let t='';for(const c of b)t+=String.fromCharCode(c);return{status:a.status,data:btoa(t)}}:k==='addWatcher'?async(o,f)=>{setTimeout(()=>f({latitude:49.1193,longitude:6.1757,accuracy:5,speed:9,time:Date.now()}),50);return'w'}:k==='then'?undefined:async()=>({})});
window.capacitorExports={SystemBars:P()};window.Capacitor={isNativePlatform:()=>true,getPlatform:()=>'ios',registerPlugin:P};`;
const W=378,H=700; // the app's own screen inside the drawn phone, status bar not counted
const b=await chromium.launch();
async function app(p,go,order){
  const x=await b.newContext({userAgent:'Mozilla/5.0 (iPhone) AMAdrive/1.0',viewport:{width:W,height:H},deviceScaleFactor:3,locale:'fr-FR',timezoneId:'Europe/Paris',colorScheme:'light',hasTouch:true}),g=await x.newPage(),errs=[];
  g.on('pageerror',e=>errs.push(e.message));await g.clock.install({time:T});
  const b64=o=>Buffer.from(JSON.stringify(o)).toString('base64url'),exp=Math.floor(T/1000)+3600,user={id:p.uid,aud:'authenticated',role:'authenticated',email:'x@example.com',app_metadata:{},user_metadata:{},created_at:T.toISOString()};
  await x.addInitScript(([s,me])=>{localStorage.setItem('bread-auth',s);localStorage.setItem('bread-me',me);localStorage.setItem('bread-lang','fr')},
    [JSON.stringify({access_token:`${b64({alg:'HS256',typ:'JWT'})}.${b64({sub:p.uid,exp,role:'authenticated'})}.x`,token_type:'bearer',expires_in:3600,expires_at:exp,refresh_token:'r',user}),JSON.stringify({uid:p.uid,name:p.name,admin:p.admin,acc:false,price:p.price})]);
  await x.route('**/*',async r=>{
    const u=new URL(r.request().url());
    // The map and the way are real. These services ask every app to say who it is.
    if(/(^|\.)openstreetmap\.(org|de)$/.test(u.hostname))try{const a=await r.fetch({headers:{'user-agent':'AMAdrive/1.0 (+https://amadrive-app.com/)',referer:'https://amadrive-app.com/'}});return await r.fulfill({response:a,headers:{...a.headers(),'access-control-allow-origin':'*'}})}catch(e){console.log('no '+u.hostname);return r.abort()}
    const n=u.pathname.split('/').pop(),mine=l=>p.admin?l:l.filter(o=>o.driver===p.uid);
    if(u.hostname==='app.test'){const f=n||'index.html';if(f==='capacitor.js')return r.fulfill({contentType:'text/javascript',body:phone});try{return r.fulfill({contentType:type[extname(f)]||'text/plain',body:readFileSync(new URL(f,www))})}catch{return r.fulfill({status:404,body:''})}}
    const a={bread_my_pass:{gate:false},bread_covers:[],bread_chats:[{customer:C[1].id,name:C[1].name,driver:P[1].uid,reach:true,last:'Entrez par la cour.',at:T.toISOString(),from:p.customer?'driver':'client',new:0,agreed:true,blocked:null,reports:0}],bread_people:(p.admin?P:[p]).map(x=>({customer:null,...x})),bread_settings:[],bread_days:mine(days),bread_sales:mine(sales),bread_customers:C.map(({m,...c},i)=>({...c,driver:P[1+i%4].uid,...(i===1?{lat:49.3545,lon:6.1690}:{})})),bread_orders:order==='9-production'?asked:order!=='4-trajet'?[]:[{id:'order-0001',date:iso(T),driver:p.uid,customer:C[1].id,q:{400:30,350:15},note:'Livrer avant 12 h',state:'new',made_by:P[0].uid,updated:T.toISOString()}],bread_balances:C.map(c=>({customer:c.id,money:c.m,boxes:4+c.name.length%5})),bread_report:report,bread_statement:statement,bread_client_home:home,bread_boxes:p.admin?boxes:{before:0},bread_batches:bake,bread_catalog:goods,bread_stock_list:stock,bread_ways:[],bread_plans:[{date:iso(T),extra:{400:20},ready:[]}],user}[n];
    if(a===undefined&&u.pathname.includes('/rpc/')&&r.request().method()!=='OPTIONS')return r.fulfill({status:404,headers:{'access-control-allow-origin':'*'},contentType:'application/json',body:'{"code":"PGRST202"}'});
    return r.fulfill({status:r.request().method()==='OPTIONS'||a!==undefined?200:204,headers:{'access-control-allow-origin':'*','access-control-allow-headers':'*','content-type':'application/json'},body:a===undefined?'':JSON.stringify(u.searchParams.get('offset')>0?[]:a)});
  });
  await g.goto('https://app.test/index.html');await g.waitForSelector('#nav:not([hidden]) button[data-tab]',{state:'attached'});await g.waitForTimeout(400);await g.clock.runFor(1000);await go(g);await g.waitForTimeout(700);await g.clock.runFor(1000);
  if(errs.length)throw Error(errs.join());const s=await g.screenshot();await x.close();return s.toString('base64');
}
const tab=k=>g=>g.evaluate(k=>document.querySelector(`nav [data-tab=${k}]`).click(),k),K=P[1],font=f=>readFileSync(new URL(f,www)).toString('base64');
const share=async g=>{await g.click('[data-do=geoAsk]');await g.click('#ok');await g.waitForTimeout(400);await g.clock.runFor(500);await g.waitForSelector('.geo.live')};
const all=[
 ['1-camion','Votre camion en un coup d’œil','Sachets, caisses et poids restants, à jour après chaque vente.',K,async()=>{}],
 ['2-vente','Une vente en quelques secondes','Prix, stock et montant à payer se calculent tout seuls.',K,async g=>{await g.click('[data-do=sale]');await g.waitForTimeout(300);await g.fill('#f-name','Épicerie');await g.click('[data-hit]');await g.click('[data-step=b400][data-by="1"]');await g.click('[data-step=b400][data-by="1"]');await g.click('[data-step=b350][data-by="1"]');await g.evaluate(()=>{document.activeElement.blur();document.getElementById('sheet').scrollTop=0})}],
 ['3-position','La position suit la tournée','Même téléphone verrouillé ou avec le GPS ouvert. Le livreur décide.',K,async g=>{await share(g);await g.evaluate(()=>{const c=document.querySelector('.geo');document.getElementById('scroll').scrollTop+=c.getBoundingClientRect().top-150})}],
 ['4-trajet','Le trajet jusqu’au prochain client','Temps et kilomètres restants, mis à jour en roulant.',K,async g=>{await share(g);await g.click('[data-go]');for(let i=0;i<30&&!await g.locator('#goinfo .eta').count();i++){await g.waitForTimeout(500);await g.clock.runFor(500)}await g.waitForLoadState('networkidle');await g.clock.runFor(2000);await g.waitForTimeout(3000);await g.clock.runFor(1000)}],
 ['5-clients','Chaque compte client est clair','Ce qu’il doit et les caisses qu’il a encore.',P[0],tab('shops')],
 ['6-equipe','Tous vos chiffres sur un écran','Par jour, semaine, mois ou année.',P[0],async()=>{}],
 ['7-client','Vos clients commandent ici','Ils voient le temps restant avant la livraison.',{...P[1],name:C[1].name,customer:C[1].id,price:null},async()=>{}],
 ['9-production','La production, étape par étape','Les besoins du jour, les fournées, puis le chargement.',P[0],async g=>{await tab('prod')(g);await g.waitForSelector('[data-step3=bake]');await g.click('[data-step3=bake]');await g.waitForTimeout(300)}],
 ['8-stock','Le stock toujours à jour','Ingrédients, emballages et pains prêts.',P[0],async g=>{await g.waitForSelector('nav [data-tab=stock]',{state:'attached'});await tab('stock')(g)}],
 ['10-caisses','Chaque caisse est suivie','Au dépôt, dans les camions ou chez les clients.',P[0],async g=>{await g.waitForSelector('nav [data-tab=boxes]',{state:'attached'});await tab('boxes')(g)}]];
const pg=await b.newPage({viewport:{width:440,height:956},deviceScaleFactor:3});
await Promise.all(all.map(async a=>{a.push(await app(a[3],a[4],a[0]))}));
for(const[n,t,s,,,img]of all){
  await pg.setContent(`<style>@font-face{font-family:F;src:url(data:font/woff2;base64,${font('figtree.woff2')});font-weight:300 900}@font-face{font-family:P;src:url(data:font/woff2;base64,${font('playfair.woff2')});font-weight:400 900}*{box-sizing:border-box;margin:0}body{width:440px;height:956px;overflow:hidden;background:linear-gradient(#0a0f33,#111a4c 60%,#1b2663);color:#fff;font-family:F;text-align:center}
  h1{font:600 38px/1.1 P;padding:36px 26px 0;text-wrap:balance}p{font-size:18px;line-height:1.35;font-weight:500;padding:12px 34px 0;text-wrap:balance}
  .ph{position:absolute;left:21px;top:204px;width:398px;height:826px;background:#0d0f1e;border-radius:54px;padding:10px}.in{border-radius:44px;overflow:hidden;background:#111a4c;height:806px}
  .st{height:42px;display:flex;justify-content:space-between;align-items:center;padding:4px 26px 0 34px;font-weight:700;font-size:15px}.st i{width:25px;height:12px;border:1.5px solid #fff;border-radius:4px;padding:1.5px}.st i::after{content:'';display:block;height:100%;width:85%;background:#fff;border-radius:1.5px}img{display:block;width:378px}</style>
  <h1>${t}</h1><p>${s}</p><div class="ph"><div class="in"><div class="st"><span>11:41</span><i></i></div><img src="data:image/png;base64,${img}"></div></div>`);
  await pg.evaluate(()=>document.fonts.ready);await pg.screenshot({path:`${out}/${n}.jpg`,type:'jpeg',quality:94});
}
await b.close();console.log(all.length+' images in '+out);
