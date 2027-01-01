// A stand-in for the real database, for tests only. It accepts one made-up driver and writes down every position it gets.
import http from 'node:http';import {appendFileSync,existsSync} from 'node:fs';import {dirname} from 'node:path';
const uid='11111111-1111-4111-8111-111111111111',out=process.argv[2]||'points.log',b=o=>Buffer.from(JSON.stringify(o)).toString('base64url');
const user={id:uid,aud:'authenticated',role:'authenticated',email:'test@bread-round.hikmagitz.github.io',app_metadata:{},user_metadata:{},created_at:'2026-01-01T00:00:00Z'};
// The sign-in lasts two minutes, so the test also proves that it is renewed in the background.
const session=()=>{const exp=Math.floor(Date.now()/1000)+120;return{access_token:`${b({alg:'HS256',typ:'JWT'})}.${b({sub:uid,exp,role:'authenticated'})}.x`,token_type:'bearer',expires_in:120,expires_at:exp,refresh_token:'r'+exp,user}};
const shop={id:'client-0001',name:'Test shop',address:'1 Test street',country:'DE',lat:49.35,lon:7.15,active:true,start:0,driver:uid,price:.9,contact:'',phone:'',email:'',kind:'shop',note:''};
const enc=v=>{let n=v<0?~(v<<1):v<<1,t='';while(n>=32){t+=String.fromCharCode((32|n&31)+63);n>>=5}return t+String.fromCharCode(n+63)};
function road([a,b]){
  const n=50,m=Math.hypot((b[0]-a[0])*72600,(b[1]-a[1])*110540),fix=(v)=>Math.round(v*1e5);let t='',y=0,x=0;
  for(let i=0;i<=n;i++){const v=fix(a[1]+(b[1]-a[1])*i/n),w=fix(a[0]+(b[0]-a[0])*i/n);t+=enc(v-y)+enc(w-x);y=v;x=w}
  return{code:'Ok',routes:[{geometry:t,duration:m/12,distance:m,legs:[{annotation:{duration:Array(n).fill(m/12/n),distance:Array(n).fill(m/n)},steps:[{distance:m*.4,name:'Test road',maneuver:{type:'depart'}},{distance:m*.6,name:'Second road',maneuver:{type:'turn',modifier:'right'}},{distance:0,name:'',maneuver:{type:'arrive'}}]}]}]};
}
http.createServer((q,r)=>{
  let s='';q.on('data',d=>s+=d);q.on('end',()=>{
    const u=new URL(q.url,'http://x'),say=(o,c=200)=>{r.writeHead(c,{'content-type':'application/json','access-control-allow-origin':'*','access-control-allow-headers':q.headers['access-control-request-headers']||'*','access-control-allow-methods':'*'});r.end(o===null?'':JSON.stringify(o))};
    const line=o=>{const t=JSON.stringify({now:Date.now(),...o});appendFileSync(out,t+'\n');console.log(t)};
    if(q.method==='OPTIONS')return say(null,204);
    if(u.pathname==='/log'){line({log:s});return say({stop:existsSync(dirname(out)+'/stop')})}
    if(u.pathname==='/auth/v1/token'){line({auth:u.search});return say(session())}
    if(u.pathname==='/auth/v1/user')return say(user);
    if(u.pathname==='/rest/v1/rpc/bread_send_points'){line({points:JSON.parse(s).points});return say(null,204)}
    if(u.pathname==='/rest/v1/rpc/bread_send_now'){const b=JSON.parse(s);line({spot:b.at,left:b.left_m,lat:b.lat});return say(null,204)}
    if(u.pathname==='/rest/v1/rpc/bread_order_go'){line({going:JSON.parse(s).order_id});return say(null,204)}
    if(u.pathname==='/rest/v1/rpc/bread_stop_sharing'){line({told:'stop'});return say(null,204)}
    if(u.pathname==='/rest/v1/bread_people')return say([{uid,name:'Test driver',login:'test',admin:false,acc:false,accountant:false,customer:process.env.CLIENT?shop.id:null,active:true,updated:'2026-01-01T00:00:00Z'}]);
    // One order, and a made-up straight road to it, so that the real routing service is not used for a whole test.
    if(q.method==='GET'&&u.pathname==='/rest/v1/bread_settings')return say([{id:'main',box_kg:1.5,box_price:5,per:{400:10,350:15,300:15,router:`http://${q.headers.host}/route/`}}]);
    if(q.method==='GET'&&u.pathname==='/rest/v1/bread_customers')return say([{...shop,updated:'2026-01-01T00:00:00Z'}]);
    if(q.method==='GET'&&u.pathname==='/rest/v1/bread_orders')return say([{id:'order-0001',date:new Date().toISOString().slice(0,10),driver:uid,customer:shop.id,q:{400:20},note:'',state:'new',made_by:uid,updated:'2026-01-01T00:00:00Z'}]);
    if(process.env.LOADED&&q.method==='GET'&&u.pathname==='/rest/v1/bread_days'&&!u.searchParams.has('note'))return say(+u.searchParams.get('offset')>0?[]:[{date:new Date().toISOString().slice(0,10),driver:uid,load:{400:240,350:180,300:90},updated:'2026-01-01T00:00:00Z'}]);
    const day=n=>new Date(Date.now()+n*864e5).toISOString().slice(0,10);
    if(u.pathname==='/rest/v1/rpc/bread_client_home')return say({name:shop.name,address:shop.address,active:true,price:.9,per:{400:10,350:15,300:15},money:46.8,boxes:7,orders:[{id:'order-0001',date:day(0),q:{400:20},note:'',state:'going',done_at:null,mine:true,eta:new Date(Date.now()+15e5).toISOString()},{id:'order-0002',date:day(1),q:{350:30},note:'',state:'new',done_at:null,mine:true,eta:null}]});
    if(u.pathname==='/rest/v1/rpc/bread_boxes')return say({before:12});
    if(u.pathname==='/rest/v1/rpc/bread_catalog')return say([{id:'product-0001',name:'Test hummus',detail:'250 g',active:true,priced:true,price:2.9}]);
    if(u.pathname==='/rest/v1/rpc/bread_my_pass')return say({gate:false});
    if(/rpc\/bread_(chats|covers)$/.test(u.pathname))return say([]);
    if(u.pathname==='/rest/v1/rpc/bread_dues_list')return say({subs:[],dues:[]});
    if(u.pathname==='/rest/v1/rpc/bread_ask_deletion')return say(new Date().toISOString());
    if(u.pathname==='/rest/v1/rpc/bread_profile')return say({name:shop.name,login:'test',phone:'+33 6 39 98 00 12',vehicle:'White van',about:'',contact:'',email:'',address:shop.address,country:'DE',driver:{name:'Test driver',phone:'+33 6 39 98 00 12',vehicle:'White van',about:'Before 11'}});
    if(u.pathname==='/rest/v1/rpc/bread_statement')return say({before:20,rows:[{date:day(0).slice(0,8)+'01',at:day(0)+'T08:00:00Z',q:{400:30},rate:.9,money:27,paid:0,out:3,back:1}],months:[{k:day(0).slice(0,7),bags:30,money:27,paid:0}]});
    if(u.pathname==='/rest/v1/rpc/bread_report')return say({series:[{k:day(0),bags:60,money:54,paid:27}],shops:[{id:shop.id,name:shop.name,bags:60,money:54}],sizes:{400:60,350:0,300:0},served:1,drivers:[{driver:uid,days:1,loaded:510,bags:60,deliveries:2,customers:1,money:54,paid:27,km:12,hours:2,cost:33}]});
    if(u.pathname.startsWith('/route/'))return say(road(decodeURIComponent(u.pathname.slice(7)).split(';').map(p=>p.split(',').map(Number))));
    if(u.pathname==='/functions/v1/echo')return say({error:'nope'},400);
    if(q.method!=='GET'&&u.pathname==='/rest/v1/bread_days')line({write:q.method,url:q.url,prefer:q.headers.prefer,type:q.headers['content-type'],body:s});
    if(u.searchParams.has('updated'))line({read:q.url});
    if(q.method==='GET'||u.pathname==='/rest/v1/rpc/bread_balances')return say([]);
    // Like a database that does not have this function yet: the app must do without.
    if(u.pathname.startsWith('/rest/v1/rpc/'))return say({code:'PGRST202',message:'not in this test'},404);
    say(null,204);
  });
}).listen(8787);
