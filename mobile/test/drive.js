// Test builds only: signs the made-up driver in and starts sharing, the way a person would.
(async()=>{
  const say=m=>fetch(BREAD.url+'/log',{method:'POST',body:String(m)}).catch(()=>{}),wait=async f=>{for(let i=0;i<120;i++){const x=f();if(x)return x;await new Promise(r=>setTimeout(r,500))}throw Error('gave up: '+f)};
  addEventListener('error',e=>say('error '+e.message));addEventListener('unhandledrejection',e=>say('rejection '+(e.reason?.message||e.reason)));
  document.addEventListener('visibilitychange',e=>e.isTrusted&&say('hidden '+document.hidden));
  // A line every 30 seconds shows whether the page is still running, apart from the positions.
  setInterval(()=>say('alive hidden='+document.hidden),30000);
  try{
    const $=s=>document.querySelector(s);
    if(await wait(()=>$('#d-login')||$('[data-do=geoAsk],[data-do=geoStop]'))===$('#d-login')&&$('#d-login')){
      $('#d-login').value='test';$('#d-pass').value='test-test';$('#door .go').click();
    }
    const go=await wait(()=>$('[data-do=geoAsk],[data-do=geoStop]'));
    if(go.dataset.do==='geoAsk'){go.click();(await wait(()=>$('#sheet #ok'))).click()}
    await wait(()=>$('.geo.live'));say('sharing on '+Capacitor.getPlatform());
  }catch(e){say('failed '+e.message+' '+document.body.innerText.slice(0,300))}
})();
