// Test builds only: signs the made-up driver in and starts sharing, the way a person would.
(async()=>{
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
    const go=await wait(()=>$('[data-do=geoAsk],[data-do=geoStop]'));
    if(go.dataset.do==='geoAsk'){go.click();(await wait(()=>$('#sheet #ok'))).click()}
    // The phone's own network layer must carry reads, writes and error answers exactly as a browser does.
    const db=supabase.createClient(BREAD.url,BREAD.key,{auth:{persistSession:false,storageKey:'probe'}});
    const w=await db.from('bread_days').upsert({date:'2026-01-02',note:'été + 10 %'}),r=await db.from('bread_days').select('*').gte('updated','2026-01-02T03:04:05.000Z').order('date'),f=await db.functions.invoke('echo',{body:{a:1}});
    say('network write='+(w.error?.message||w.status)+' read='+(r.error?.message||JSON.stringify(r.data))+' refusal='+(await f.error?.context.json())?.error);
    await wait(()=>$('.geo.live'));say('sharing on '+Capacitor.getPlatform());
  }catch(e){say('failed '+e.message+' '+document.body.innerText.slice(0,300))}
})();
