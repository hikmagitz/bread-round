// Keeps the app's own files on the phone so it opens with no signal. Sales data never goes through here.
const CACHE='bread-round-v59',FILES=['./','supabase.js','config.js','lang.js','readex-arabic.woff2','figtree.woff2','playfair.woff2','manifest.webmanifest','icon-192.png'];
self.addEventListener('install',e=>{self.skipWaiting();e.waitUntil(caches.open(CACHE).then(c=>c.addAll(FILES)))});
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(n=>n.startsWith('bread-round-')&&n!==CACHE).map(n=>caches.delete(n)))).then(()=>clients.claim())));
self.addEventListener('fetch',e=>{
  const u=new URL(e.request.url);
  if(e.request.method!=='GET'||u.origin!==location.origin)return;
  e.respondWith((async()=>{
    const c=await caches.open(CACHE),ctl=new AbortController(),t=setTimeout(()=>ctl.abort(),4000);
    try{const r=await fetch(e.request.url,{signal:ctl.signal,cache:'no-cache'});if(r.ok)c.put(e.request.url,r.clone());return r}
    catch(x){const hit=await c.match(e.request.url)||(e.request.mode==='navigate'&&await c.match('./'));if(hit)return hit;throw x}
    finally{clearTimeout(t)}
  })());
});
