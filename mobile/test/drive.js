// Test builds only: signs the made-up driver in and starts sharing, the way a person would.
(async()=>{
  if(self!==self.top)return;
  const say=m=>fetch(BREAD.url+'/log',{method:'POST',body:String(m)}).catch(()=>{}),wait=async f=>{for(let i=0;i<120;i++){const x=f();if(x)return x;await new Promise(r=>setTimeout(r,500))}throw Error('gave up: '+f)};
  addEventListener('error',e=>say('error '+e.message));addEventListener('unhandledrejection',e=>say('rejection '+(e.reason?.message||e.reason)));
  document.addEventListener('visibilitychange',e=>e.isTrusted&&say('hidden '+document.hidden));
  // A line every 30 seconds shows whether the page is still running, apart from the positions.
  setInterval(async()=>{const r=await say('alive hidden='+document.hidden+' phone dark='+matchMedia('(prefers-color-scheme:dark)').matches+' app='+document.documentElement.dataset.theme);
    // The script asks for the end of the round: press the button the driver would press.
    const b=document.querySelector('[data-do=geoStop]');if(b&&(await r?.json().catch(()=>({})))?.stop){b.click();say('stopped')}
  },20000);
  try{
    const $=s=>document.querySelector(s);
    if(await wait(()=>$('#d-login')||$('[data-do=geoAsk],[data-do=geoStop]'))===$('#d-login')&&$('#d-login')){
      say('door');await new Promise(r=>setTimeout(r,10000)); // time for a screenshot
      $('#d-login').value='test';$('#d-pass').value='test-test';$('#door .go').click();
    }
    const rest=t=>new Promise(r=>setTimeout(r,t)),tabTo=async k=>{$(`nav [data-tab=${k}]`).click();await rest(1500)};
    // A customer: orders and the time left, the month, and never a question about the position.
    if((await wait(()=>$('[data-do=corder],[data-do=geoAsk],[data-do=geoStop]'))).dataset.do==='corder'){
      say('client home eta='+$('.track .eta')?.textContent+' tabs='+document.querySelectorAll('nav button').length+' position='+!!$('.geo'));await rest(9000);
      // The same page in a frame, the way an administrator looks at it as this customer.
      window.amaView={person:{uid:'view',name:'Framed shop',customer:'shop-0001'},ask:async f=>f==='bread_client_home'?{data:await(await fetch(BREAD.url+'/rest/v1/rpc/'+f,{method:'POST',body:'{}'})).json()}:{data:null,error:{message:'view'},status:403}};
      const fr=document.body.appendChild(Object.assign(document.createElement('iframe'),{src:location.pathname+'#as-customer'}));fr.style.cssText='position:fixed;inset:0;width:100%;height:100%;z-index:99;border:0;background:#fff';
      await wait(()=>fr.contentDocument?.querySelector('.track .eta')).then(x=>say('frame eta='+x.textContent+' position='+!!fr.contentWindow.navigator.geolocation),x=>say('frame failed '+(fr.contentDocument?.body?.innerText||x.message).slice(0,200)));await rest(6000);fr.remove();window.amaView=null;
      await tabTo('days');say('client month '+!!$('.bars'));await rest(9000);
      await tabTo('today');$('[data-do=corder]').click();await rest(1000);say('client order '+!!$('#sheet #f-date')+' focus='+document.activeElement.tagName);await rest(9000);
      // A link outside opens the phone's own browser, and the app is still where it was.
      $('#sheet').close();await tabTo('setup');$('a[href$="privacy.html"]').click();await rest(9000);say('outside link, app still open='+!!$('#view .wrap'));await rest(9000);
      while(document.hidden)await rest(500); // a phone refuses a call asked by an app that is not in front
      await tabTo('me');say('driver card '+!!$('.who a[href^="tel:"]'));await rest(9000);await say('call next');$('.who a[href^="tel:"]')?.click();return;
    }
    const go=await wait(()=>$('[data-do=geoAsk],[data-do=geoStop]'));
    if(go.dataset.do==='geoAsk'){go.click();(await wait(()=>$('#sheet #ok'))).click()}
    // The phone's own network layer must carry reads, writes and error answers exactly as a browser does.
    const db=supabase.createClient(BREAD.url,BREAD.key,{auth:{persistSession:false,storageKey:'probe'}});
    const w=await db.from('bread_days').upsert({date:'2026-01-02',note:'été + 10 %'}),r=await db.from('bread_days').select('*').gte('updated','2026-01-02T03:04:05.000Z').order('date'),f=await db.functions.invoke('echo',{body:{a:1}});
    say('network write='+(w.error?.message||w.status)+' read='+(r.error?.message||JSON.stringify(r.data))+' refusal='+(await f.error?.context.json())?.error);
    await wait(()=>$('.geo.live'));say('sharing on '+Capacitor.getPlatform());
    // One real question to each OpenStreetMap service: do they accept the app?
    for(const u of['https://nominatim.openstreetmap.org/search?format=jsonv2&limit=1&q=Saarbr%C3%BCcken','https://routing.openstreetmap.de/routed-car/route/v1/driving/6.99000,49.23000;7.00000,49.24000?overview=false'])
      await fetch(u).then(async r=>say('service '+r.status+' '+(await r.text()).slice(0,60)),e=>say('service failed '+e.message));
    // Open the way to the customer, look at the map, then go back. The way goes on behind the scenes.
    (await wait(()=>$('[data-go]'))).click();
    await wait(()=>$('#goinfo .eta'));await wait(()=>[...document.querySelectorAll('#gomap .leaflet-tile')].filter(i=>i.naturalWidth).length>3).then(()=>say('map tiles shown'),()=>say('no map tiles'));
    say('route '+$('#goinfo .eta').textContent);await rest(12000);
    // The map on the whole screen, and back.
    $('#grip').click();await rest(1500);const m=$('#gomap').getBoundingClientRect(),e=$('#turn').getBoundingClientRect();say('full map='+Math.round(m.top)+'-'+Math.round(m.bottom)+' of '+innerHeight+' turn='+Math.round(e.top)+' grip='+Math.round($('#grip').getBoundingClientRect().top)+' peek='+Math.round($('#peek').getBoundingClientRect().bottom)+' bars='+$('#top').offsetHeight);await rest(10000);
    $('#grip').click();await rest(700);say('bars back='+($('#top').offsetHeight>0));$('[data-do=goback]').click();await rest(800);$('#scroll').scrollTop=220;await rest(500);say('scrolled');await rest(12000);$('#menu').click();await rest(1000);const n=$('nav').getBoundingClientRect();say('menu open='+Math.round(n.left)+'-'+Math.round(n.right));await rest(12000);await tabTo('map');say('own map pins='+document.querySelectorAll('#map .pin').length+' menu closed='+!document.body.classList.contains('menu'));await rest(12000);await tabTo('days');say('figures '+!!$('.bars'));await rest(12000);say('figures still '+!!$('.bars'));await tabTo('today');
  }catch(e){say('failed '+e.message+' '+document.body.innerText.slice(0,300))}
})();
