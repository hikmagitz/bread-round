// The phone layer. It runs before the app and swaps browser features for the phone's own.
// The app itself is not changed: it still calls navigator.geolocation, and gets positions with the screen locked.
(()=>{
const C=window.Capacitor;
if(!C?.isNativePlatform())return;
const ios=C.getPlatform()==='ios';
const plug=n=>C.registerPlugin(n),Geo=plug('BackgroundGeolocation'),App=plug('App'),Files=plug('Filesystem'),Share=plug('Share'),Notice=plug('Notice'),Screen=plug('KeepAwake'),Http=plug('CapacitorHttp');

/* ---- Words that differ from the web version ---- */
Object.assign(WORDS,{
  geoOpen:['It continues when the phone is locked or another app is open. Do not force the app to close.','Le partage continue quand le téléphone est verrouillé ou qu’une autre application est ouverte. Ne forcez pas la fermeture de l’application.','Das Teilen läuft weiter, wenn das Handy gesperrt ist oder eine andere App offen ist. Beenden Sie die App nicht vollständig.','تستمر المشاركة عندما يكون الهاتف مقفلًا أو عند فتح تطبيق آخر. لا تغلق التطبيق نهائيًا.'],
  geoI3:['This app collects location data to follow your round even when the app is not in use or the phone is locked. It starts when you press the button and ends when you stop it, or at midnight.','Cette application collecte la localisation pour suivre votre tournée, même quand vous n’utilisez pas l’application ou que le téléphone est verrouillé. Cela commence quand vous appuyez sur le bouton et finit quand vous arrêtez, ou à minuit.','Diese App erfasst Standortdaten, um Ihre Tour zu verfolgen, auch wenn die App nicht benutzt wird oder das Handy gesperrt ist. Das beginnt, wenn Sie auf die Schaltfläche tippen, und endet, wenn Sie es beenden, oder um Mitternacht.','يجمع هذا التطبيق بيانات الموقع لمتابعة جولتك حتى عندما لا تستخدم التطبيق أو يكون الهاتف مقفلًا. يبدأ ذلك عند الضغط على الزر وينتهي عندما توقفه أو عند منتصف الليل.']
});
const NOTE=['Your position is shared with the administrators during the round.','Votre position est partagée avec les administrateurs pendant la tournée.','Ihr Standort wird während der Tour mit den Administratoren geteilt.','تتم مشاركة موقعك مع المديرين أثناء الجولة.','Uw locatie wordt tijdens de ronde gedeeld met de beheerders.'];

/* ---- Position, also with the screen locked ---- */
let ok=null,bad=null,run=0,id=null,off=0,given=0,sent=0,tries=0;
const OK='bread-loc-ok',may=v=>{try{if(v===undefined)return localStorage.getItem(OK)==='1';v?localStorage.setItem(OK,'1'):localStorage.removeItem(OK)}catch{return false}};
const drop=i=>i&&Geo.removeWatcher({id:i}).catch(()=>{});
const awake=on=>{if(!ios)Notice.awake({on}).catch(()=>{})};
function halt(){run++;seen=null;drop(id);id=null;awake(false)}
function got(p,bg){
  // Every second on the screen, for the way to a customer. Every 5 seconds behind it, to spare the battery.
  const now=Date.now();if(!ok||now-given<(document.hidden?4800:900))return;given=now;
  ok({coords:{latitude:p.latitude,longitude:p.longitude,accuracy:p.accuracy??999,speed:p.speed??null,heading:p.bearing??null},timestamp:p.time});
  // In the background the phone slows down the app's own timers, so each position also gives the app its turn to send.
  if(bg&&document.hidden&&now-sent>30000){sent=now;document.dispatchEvent(new Event('visibilitychange'))}
}
// A parked iPhone can stay silent: it reports a position only when something changes. With no news for 45 seconds and
// the last speed near zero, the van is still there, so say so again. While moving, silence means lost signal: say nothing.
let seen=null,heard=0;
setInterval(()=>{if(id&&ok&&seen&&Date.now()-heard>45000&&!(seen.speed>=3))got({...seen,time:Date.now()},true)},20000);
async function start(){
  const mine=++run,live=()=>mine===run;
  if(!ios)await Notice.ask().catch(()=>{});
  if(!live())return;
  // iPhone: ask only for "while using the app". That is enough to go on in the background, with the blue sign shown.
  const ask=ios&&!may(),opts={requestPermissions:ios?ask:true,stale:false,distanceFilter:0};
  if(!ask){opts.backgroundTitle=T('app');opts.backgroundMessage=NOTE[Object.keys(LANGS).indexOf(lang)]}
  let own=null,done=false;
  const end=()=>{done=true;if(own){drop(own);if(id===own)id=null}};
  awake(true);
  own=await Geo.addWatcher(opts,(p,e)=>{
    if(done)return;
    if(!live())return end();
    if(e){
      end();
      if(e.code==='NOT_AUTHORIZED'){may(false);awake(false);bad?.({code:1});return}
      bad?.({code:2});if(tries++<20)setTimeout(()=>live()&&start(),2000);return;
    }
    if(!p)return;
    tries=0;may(true);seen=p;heard=Date.now();got(p,!ask);
    if(ask){end();start()}
  });
  if(done||!live())drop(own);else id=own;
}
Object.defineProperty(navigator,'geolocation',{configurable:true,value:{
  watchPosition(a,b){ok=a;bad=b;given=0;tries=0;if(off){clearTimeout(off);off=0;if(id)return 1}start();return 1},
  // The app stops and starts again each time it comes back to the screen. Wait a moment so sharing is not cut for that.
  clearWatch(){ok=bad=null;clearTimeout(off);off=setTimeout(()=>{off=0;halt()},300)},
  getCurrentPosition(a,b){b?.({code:2})}
}});
// Sharing does not need the screen to stay on, and the app's files are already on the phone.
try{Object.defineProperty(navigator,'wakeLock',{configurable:true,value:undefined})}catch{}
try{delete Navigator.prototype.serviceWorker}catch{}

/* ---- Links that leave the app open in the phone's browser. The app cancels this navigation itself and stays where it is. ---- */
if(ios)document.addEventListener('click',e=>{
  const a=e.target.closest?.('a[target=_blank]');if(!a||!/^https?:/.test(a.href)||a.origin===location.origin)return;
  e.preventDefault();location.href=a.href;
},true);

/* ---- The screen stays on only while the way to a customer is shown ---- */
let lit=false;
setInterval(()=>{const on=!document.hidden&&!!document.getElementById('gomap');if(on!==lit){lit=on;(on?Screen.keepAwake():Screen.allowSleep()).catch(()=>{})}},2000);

/* ---- OpenStreetMap asks every app to say who it is. A web page inside an app cannot, so these requests go through the phone. ---- */
const ID={'User-Agent':'AMAdrive/1.0 (+https://hikmagitz.github.io/bread-round/)',Referer:'https://hikmagitz.github.io/bread-round/'};
const get=(url,more)=>Http.get({url,headers:ID,connectTimeout:12000,readTimeout:12000,...more}),web=window.fetch;
/* ---- Reviewers at Apple and Google sign in with a demo.… name. Those accounts live in a separate database with made-up data,
   so nobody outside the company sees a real customer. The choice is made at sign-in and kept until the next one. Both values are public. ---- */
const DEMO={url:'https://ncydzocfjsgmdtaccbny.supabase.co',key:'sb_publishable_dcCP5DkKvuESV7RbUb4C7A_XqbwPMK7'};
let demo=false;try{demo=localStorage.getItem('bread-demo')==='1'}catch{}
document.addEventListener('submit',e=>{
  if(e.target.id!=='door')return;
  demo=/^demo\./i.test(document.getElementById('d-login').value.trim());
  try{demo?localStorage.setItem('bread-demo','1'):localStorage.removeItem('bread-demo')}catch{}
},true);
window.fetch=function(u,o){
  if(demo&&String(u?.url||u).startsWith(BREAD.url+'/')){
    const h=new Headers(o?.headers||u.headers);h.set('apikey',DEMO.key);if(h.get('authorization')==='Bearer '+BREAD.key)h.set('authorization','Bearer '+DEMO.key);
    return web.call(window,DEMO.url+String(u?.url||u).slice(BREAD.url.length),{...o,headers:h});
  }
  let host='';try{host=new URL(u?.url||u,location.href).hostname}catch{}
  if(!/(^|\.)openstreetmap\.(org|de)$/.test(host))return web.call(window,u,o);
  return get(String(u?.url||u)).then(r=>new Response(typeof r.data==='string'?r.data:JSON.stringify(r.data),{status:r.status}));
};
// Map pictures: Android sends the name with each one by itself (see appendUserAgent in capacitor.config.json).
let lib;
if(ios)Object.defineProperty(window,'L',{configurable:true,get:()=>lib,set(v){lib=v;v.TileLayer.include({createTile(at,done){
  const img=document.createElement('img');img.alt='';img.onload=()=>done(null,img);img.onerror=()=>done(Error('tile'),img);
  get(this.getTileUrl(at),{responseType:'blob'}).then(r=>{if(r.status!==200)throw Error(r.status);img.src='data:image/png;base64,'+r.data}).catch(e=>done(e,img));
  return img;
}})}});

// The top of every screen is blue, so the clock and battery are white.
capacitorExports.SystemBars.setStyle({style:'DARK',bar:'StatusBar'}).catch(()=>{});

/* ---- The driver's monthly subscription, bought in the App Store or on Google Play. The app shows nothing of it until the store sells it
   and the server can check it. functions/bread-store writes down what was bought; the app never decides by itself that it is paid. ---- */
Object.assign(WORDS,{
  st_what:['AMAdrive for one driver, monthly','AMAdrive pour un chauffeur, au mois','AMAdrive für einen Fahrer, monatlich','AMAdrive لسائق واحد، شهريًا','AMAdrive voor één chauffeur, per maand'],
  st_gives:['Load your truck, record sales and follow your routes, each day.','Chargez votre camion, enregistrez vos ventes et suivez vos trajets, chaque jour.','Laden Sie Ihren Wagen, erfassen Sie Verkäufe und folgen Sie Ihren Routen, jeden Tag.','حمّل شاحنتك وسجّل مبيعاتك واتبع مساراتك كل يوم.','Laad uw wagen, noteer verkopen en volg uw routes, elke dag.'],
  st_renew:['It renews each month at the same price until you cancel. You can cancel at any time in your store account, up to one day before the next payment.','Il se renouvelle chaque mois au même prix jusqu’à ce que vous l’arrêtiez. Vous pouvez l’arrêter à tout moment dans votre compte du magasin, au plus tard un jour avant le prochain paiement.','Es verlängert sich monatlich zum gleichen Preis bis zur Kündigung. Sie können jederzeit in Ihrem Store-Konto kündigen, spätestens einen Tag vor der nächsten Zahlung.','يتجدد كل شهر بالسعر نفسه حتى تلغيه. يمكنك الإلغاء في أي وقت من حسابك في المتجر، قبل يوم واحد على الأقل من الدفعة التالية.','Het wordt elke maand tegen dezelfde prijs verlengd tot u opzegt. U kunt op elk moment opzeggen in uw winkelaccount, uiterlijk één dag voor de volgende betaling.'],
  st_on:['Paid. Next payment on {d}.','Payé. Prochain paiement le {d}.','Bezahlt. Nächste Zahlung am {d}.','مدفوع. الدفعة القادمة في {d}.','Betaald. Volgende betaling op {d}.'],
  st_stop:['Cancelled. Valid until {d}.','Résilié. Valable jusqu’au {d}.','Gekündigt. Gültig bis {d}.','أُلغي. صالح حتى {d}.','Opgezegd. Geldig tot {d}.'],
  st_else:['You subscribed somewhere else with the same account. Change or cancel it where you subscribed.','Vous vous êtes abonné ailleurs avec le même compte. Modifiez ou arrêtez l’abonnement là où vous l’avez pris.','Sie haben das Abonnement an anderer Stelle mit demselben Konto abgeschlossen. Ändern oder kündigen Sie es dort.','اشتركت من مكان آخر بالحساب نفسه. غيّر الاشتراك أو ألغه من حيث اشتركت.','U hebt zich elders met hetzelfde account geabonneerd. Wijzig of stop het waar u het afsloot.'],
  st_soon:['You can subscribe here from {d}, so that no day is paid twice.','Vous pourrez vous abonner ici à partir du {d}, pour ne payer aucun jour deux fois.','Sie können hier ab dem {d} abonnieren, damit kein Tag doppelt bezahlt wird.','يمكنك الاشتراك هنا ابتداءً من {d} حتى لا تدفع أي يوم مرتين.','U kunt zich hier vanaf {d} abonneren, zodat geen dag dubbel wordt betaald.'],
  st_manage:['Change or cancel','Modifier ou arrêter','Ändern oder kündigen','تغيير أو إلغاء','Wijzigen of opzeggen'],
  st_again:['Restore a purchase','Restaurer un achat','Kauf wiederherstellen','استعادة عملية شراء','Aankoop herstellen'],
  st_terms:['Terms of use','Conditions d’utilisation','Nutzungsbedingungen','شروط الاستخدام','Gebruiksvoorwaarden'],
  st_wait:['The store is still confirming the payment.','Le magasin confirme encore le paiement.','Der Store bestätigt die Zahlung noch.','لا يزال المتجر يؤكد الدفع.','De winkel bevestigt de betaling nog.'],
  st_none:['No purchase found for this account.','Aucun achat trouvé pour ce compte.','Kein Kauf für dieses Konto gefunden.','لم يُعثر على عملية شراء لهذا الحساب.','Geen aankoop gevonden voor dit account.'],
  st_bad:['The purchase did not go through. Try again.','L’achat n’a pas abouti. Réessayez.','Der Kauf ist fehlgeschlagen. Versuchen Sie es erneut.','لم تكتمل عملية الشراء. حاول مرة أخرى.','De aankoop is niet gelukt. Probeer het opnieuw.'],
  st_late:['Bought. The app will confirm it as soon as it reaches the server.','Achat fait. L’application le confirmera dès qu’elle joindra le serveur.','Gekauft. Die App bestätigt es, sobald der Server erreichbar ist.','تم الشراء. سيؤكده التطبيق فور الاتصال بالخادم.','Gekocht. De app bevestigt het zodra de server bereikbaar is.']
});
const Shop=plug('NativePurchases'),ITEM='io.github.hikmagitz.amadrive.monthly',SUBS={productType:'subs'},MINE=ios?'apple':'google';
let goods=null,looked=0,busy=false,heardShop=false,sb,h,ICON,toast,render,loadPass,dayOnly,me,pass;
const ours=t=>t?.productIdentifier===ITEM&&(ios?t.jwsRepresentation:t.purchaseToken&&t.purchaseState==='1');
// Hands a purchase to the server, and tells the store that it arrived only when the server has it. Until then the store offers it again.
async function hand(t){
  const{error}=await sb.functions.invoke('bread-store',{body:ios?{apple:t.jwsRepresentation}:{google:t.purchaseToken}}).then(x=>x,()=>({error:1}));
  if(error){const why=(await error.context?.json?.().catch(()=>0))?.error;return why==='pending'?'wait':['other','test','refused'].includes(why)?'none':'late'}
  await Shop.finishTransaction({transactionId:t.transactionId}).catch(()=>{});return'ok';
}
async function handAll(open){
  const l=await(open?Shop.getUnfinishedTransactions():Shop.getPurchases({...SUBS,onlyCurrentEntitlements:true})).catch(()=>({})),all=l.transactions??l.purchases??[];
  let r='none';for(const t of all.filter(ours)){const x=await hand(t);if(r!=='ok')r=x}return r;
}
const act=async f=>{if(busy)return;busy=true;render();try{await f()}finally{busy=false;await loadPass();render()}};
window.AMAstore={
  on:()=>!!goods,
  // What this needs from the app.
  link(a){({sb,h,ICON,toast,render,loadPass,dayOnly,me,pass}=a)},
  // Called for a driver who has a subscription to pay.
  async load(){
    if(goods||Date.now()-looked<60000)return;looked=Date.now();
    const{data:r}=await sb.functions.invoke('bread-store',{body:{action:'ready'}}).then(x=>x,()=>({}));if(!r?.[MINE])return;
    await Shop.configure({autoFinishTransactions:false}).catch(()=>{});
    const l=(await Shop.getProducts({productIdentifiers:[ITEM],...SUBS}).catch(()=>({}))).products??[];
    goods=l.find(x=>ios?x.identifier===ITEM:x.identifier==='monthly'&&!x.offerId)??null;if(!goods)return;
    if(!heardShop){heardShop=true;Shop.addListener('transactionUpdated',t=>{if(me()&&ours(t))hand(t).then(()=>loadPass())})}
    render();if(await handAll(true)==='ok')loadPass();
  },
  card(p){
    const until=p.until&&dayOnly(p.until),far=p.paid&&Date.now()<new Date(p.until)-3*864e5,own=p.running===MINE,dis=busy?' disabled':'';
    const text=p.state==='failed'?T('ps_failed'):p.running&&p.state==='paying'?T('ps_paying'):p.running?T(p.renews?'st_on':'st_stop',{d:until}):p.paid?T('ps_hand',{d:until}):T('ps_none');
    return `<div class="card" style="padding-block:16px"><p><b>${T('st_what')}</b><br><b style="font-size:1.3em">${T('subPer',{n:h(goods.priceString)})}</b></p><p class="soft" style="margin:8px 0 12px">${T('st_gives')}</p><p style="margin-bottom:12px">${text}</p>${
      p.running&&!own?`<p class="soft">${T('st_else')}</p>`:own?`<button class="wide${p.state==='failed'?' main':''}" data-store="manage"${dis}>${T('st_manage')}</button>`:far?`<p class="soft">${T('st_soon',{d:dayOnly(new Date(p.until)-3*864e5)})}</p>`:
      `<button class="main wide" data-store="buy"${dis}>${ICON.coin}${T('payStart',{n:h(goods.priceString)})}</button><p class="soft small" style="margin-top:8px">${T('st_renew')}</p>`}${
      p.running?'':`<button class="wide" data-store="again" style="margin-top:10px"${dis}>${T('st_again')}</button>`}<p class="small" style="margin-top:12px"><a href="https://hikmagitz.github.io/bread-round/privacy.html" target="_blank" rel="noopener" style="color:inherit">${T('privacy')}</a>${ios?` · <a href="https://www.apple.com/legal/internet-services/itunes/dev/stdeula/" target="_blank" rel="noopener" style="color:inherit">${T('st_terms')}</a>`:''}</p></div>`;
  }
};
const say={ok:'payThanks',none:'st_none',wait:'st_wait',late:'st_late'};
document.addEventListener('click',e=>{
  const k=e.target.closest?.('[data-store]')?.dataset.store;if(!k)return;
  if(k==='manage')return void Shop.manageSubscriptions().catch(()=>{}).then(()=>setTimeout(loadPass,3000));
  act(async()=>{
    if(k==='again'){await Shop.restorePurchases().catch(()=>{});return toast(T(say[await handAll()]))}
    // Look once more: it may have been paid on the web site or on another phone a moment ago.
    await loadPass();if(pass()?.running)return toast(T('payRuns'));
    let t;try{t=await Shop.purchaseProduct({productIdentifier:ITEM,...SUBS,...(ios?{}:{planIdentifier:'monthly',offerToken:goods.offerToken}),appAccountToken:me().uid,autoAcknowledgePurchases:false})}
    catch(x){if(/cancel/i.test(x?.code+' '+x?.message))return;return toast(T(/pending/i.test(x?.code+' '+x?.message)?'st_wait':'st_bad'))}
    toast(T(ours(t)?say[await hand(t)]:'st_wait'));
  });
});

/* ---- Files: open the phone's share sheet instead of a browser download ---- */
const click=HTMLAnchorElement.prototype.click;
HTMLAnchorElement.prototype.click=function(){
  if(!this.download||!this.href.startsWith('blob:'))return click.call(this);
  const path=this.download;
  fetch(this.href).then(r=>r.blob()).then(b=>new Promise((y,n)=>{const f=new FileReader();f.onload=()=>y(f.result.split(',')[1]);f.onerror=n;f.readAsDataURL(b)}))
    .then(data=>Files.writeFile({path,data,directory:'CACHE'})).then(f=>Share.share({files:[f.uri]})).catch(()=>{});
};

/* ---- Android back button: close the open sheet, or put the app aside without stopping it ---- */
if(!ios)App.addListener('backButton',()=>{
  const s=document.getElementById('sheet');if(s?.open)return s.close();
  const on=c=>document.body.classList.contains(c);
  if(on('menu'))return document.getElementById('shut').click();
  if(on('full')){const g=document.getElementById('grip');if(g)return g.click()}
  const b=document.querySelector('#view :is(.back,.back2,[data-do=goback])');if(b)return b.click();
  App.minimizeApp();
});

/* ---- The office creates every account. The one-time office setup stays on the web version. ---- */
document.head.append(Object.assign(document.createElement('style'),{textContent:'.login [data-door]{display:none!important}'}));
})();
