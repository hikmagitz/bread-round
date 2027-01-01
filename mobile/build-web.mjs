// Copies the web app into www/ and adds the phone layer. The web app in the parent folder stays the only source.
// TEST=1 builds a copy that talks to test/server.mjs instead of the real database, and signs in by itself.
import {cpSync,mkdirSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
const root=new URL('../',import.meta.url),here=new URL('./',import.meta.url),www=new URL('www/',here),test=process.env.TEST==='1';
rmSync(www,{recursive:true,force:true});mkdirSync(www);
for(const f of ['supabase.js','config.js','lang.js','leaflet.js','leaflet.css','figtree.woff2','playfair.woff2','readex-arabic.woff2','icon-192.png','icon-512.png'])cpSync(new URL(f,root),new URL(f,www));
cpSync(new URL('node_modules/@capacitor/core/dist/capacitor.js',here),new URL('capacitor.js',www));
cpSync(new URL('native.js',here),new URL('native.js',www));
if(test){
  writeFileSync(new URL('config.js',www),`const BREAD={url:'${process.env.TEST_URL||'http://10.0.2.2:8787'}',key:'test'};`);
  cpSync(new URL('test/drive.js',here),new URL('drive.js',www));
}
const swap=(s,a,b)=>{if(s.split(a).length!==2)throw Error('index.html changed, expected exactly one: '+a);return s.replace(a,()=>b)};
let page=readFileSync(new URL('index.html',root),'utf8');
page=swap(page,'<link rel="manifest" href="manifest.webmanifest">','');
page=swap(page,'<script src="config.js"></script>','<script src="config.js"></script><script src="capacitor.js"></script><script src="native.js"></script>');
if(test)page=swap(page,'</body>','<script src="drive.js"></script></body>');
writeFileSync(new URL('index.html',www),page);
