// node check.mjs points.log <time the app left the screen, in ms> <minutes in the background>
import {readFileSync} from 'node:fs';
const [,,f,at,min]=process.argv,t0=Number(at),end=t0+min*60000,l=readFileSync(f,'utf8').trim().split('\n').map(s=>JSON.parse(s));
const pts=l.filter(x=>x.points).flatMap(x=>x.points.map(p=>({at:Date.parse(p.at),got:x.now,lat:p.lat}))).filter(p=>p.at>t0+5000&&p.at<end);
const late=Math.max(0,...pts.map(p=>p.got-p.at)),gaps=[t0,...pts.map(p=>p.at),end].map((v,i,a)=>i?v-a[i-1]:0),gap=Math.max(...gaps);
console.log({backgroundPoints:pts.length,places:new Set(pts.map(p=>p.lat)).size,longestGapSec:gap/1000,slowestSendSec:late/1000,renewals:l.filter(x=>x.auth?.includes('refresh')).length});
if(pts.length<min*1.5||gap>90000||late>90000){console.error('FAILED: positions did not keep arriving in the background');process.exit(1)}
const stop=l.find(x=>x.log==='stopped')?.now,after=stop?l.filter(x=>x.points&&x.points.some(p=>Date.parse(p.at)>stop+2000)).length:-1,quiet=stop?(l.at(-1).now-stop)/1000:0;
const told=l.some(x=>x.told&&x.now>=stop-1000);
console.log({stopPressed:!!stop,serverTold:told,positionsAfterStop:after,secondsWatched:quiet});
if(after!==0||quiet<60||!told){console.error('FAILED: sharing did not stop');process.exit(1)}
console.log('PASSED');
