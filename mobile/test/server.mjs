// A stand-in for the real database, for tests only. It accepts one made-up driver and writes down every position it gets.
import http from 'node:http';import {appendFileSync,existsSync} from 'node:fs';import {dirname} from 'node:path';
const uid='11111111-1111-4111-8111-111111111111',out=process.argv[2]||'points.log',b=o=>Buffer.from(JSON.stringify(o)).toString('base64url');
const user={id:uid,aud:'authenticated',role:'authenticated',email:'test@bread-round.hikmagitz.github.io',app_metadata:{},user_metadata:{},created_at:'2026-01-01T00:00:00Z'};
// The sign-in lasts two minutes, so the test also proves that it is renewed in the background.
const session=()=>{const exp=Math.floor(Date.now()/1000)+120;return{access_token:`${b({alg:'HS256',typ:'JWT'})}.${b({sub:uid,exp,role:'authenticated'})}.x`,token_type:'bearer',expires_in:120,expires_at:exp,refresh_token:'r'+exp,user}};
http.createServer((q,r)=>{
  let s='';q.on('data',d=>s+=d);q.on('end',()=>{
    const u=new URL(q.url,'http://x'),say=(o,c=200)=>{r.writeHead(c,{'content-type':'application/json','access-control-allow-origin':'*','access-control-allow-headers':q.headers['access-control-request-headers']||'*','access-control-allow-methods':'*'});r.end(o===null?'':JSON.stringify(o))};
    const line=o=>{const t=JSON.stringify({now:Date.now(),...o});appendFileSync(out,t+'\n');console.log(t)};
    if(q.method==='OPTIONS')return say(null,204);
    if(u.pathname==='/log'){line({log:s});return say({stop:existsSync(dirname(out)+'/stop')})}
    if(u.pathname==='/auth/v1/token'){line({auth:u.search});return say(session())}
    if(u.pathname==='/auth/v1/user')return say(user);
    if(u.pathname==='/rest/v1/rpc/bread_send_points'){line({points:JSON.parse(s).points});return say(null,204)}
    if(u.pathname==='/rest/v1/rpc/bread_stop_sharing'){line({told:'stop'});return say(null,204)}
    if(u.pathname==='/rest/v1/bread_people')return say([{uid,name:'Test driver',login:'test',admin:false,acc:false,accountant:false,active:true,updated:'2026-01-01T00:00:00Z'}]);
    if(u.pathname==='/functions/v1/echo')return say({error:'nope'},400);
    if(q.method!=='GET'&&u.pathname==='/rest/v1/bread_days')line({write:q.method,url:q.url,prefer:q.headers.prefer,type:q.headers['content-type'],body:s});
    if(u.searchParams.has('updated'))line({read:q.url});
    if(q.method==='GET'||u.pathname==='/rest/v1/rpc/bread_balances')return say([]);
    say(null,204);
  });
}).listen(8787);
