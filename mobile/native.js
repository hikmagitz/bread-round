// The phone layer. It runs before the app and swaps browser features for the phone's own.
// The app itself is not changed: it still calls navigator.geolocation, and gets positions with the screen locked.
(()=>{
const C=window.Capacitor;
if(!C?.isNativePlatform())return;
// The administrator's look at the app as a customer is this same page in a frame. Nothing of the phone is used there.
if(self!==self.top){
  for(const k of['geolocation','wakeLock'])try{Object.defineProperty(navigator,k,{configurable:true,value:undefined})}catch{}
  try{delete Navigator.prototype.serviceWorker}catch{}
  return;
}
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
const ID={'User-Agent':'AMAdrive/1.0 (+https://amadrive-app.com/)',Referer:'https://amadrive-app.com/'};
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
  const v=document.getElementById('asview');if(v?.open)return v.close();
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
