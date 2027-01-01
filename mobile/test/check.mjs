// node check.mjs points.log <time the app left the screen, in ms> <minutes in the background>
import {readFileSync} from 'node:fs';
const [,,f,at,min]=process.argv,t0=Number(at),end=t0+min*60000,l=readFileSync(f,'utf8').trim().split('\n').map(s=>JSON.parse(s));
const pts=l.filter(x=>x.points).flatMap(x=>x.points.map(p=>({at:Date.parse(p.at),got:x.now,lat:p.lat}))).filter(p=>p.at>t0+5000&&p.at<end);
const late=Math.max(0,...pts.map(p=>p.got-p.at)),gaps=[t0,...pts.map(p=>p.at),end].map((v,i,a)=>i?v-a[i-1]:0),gap=Math.max(...gaps);
console.log({backgroundPoints:pts.length,places:new Set(pts.map(p=>p.lat)).size,longestGapSec:gap/1000,slowestSendSec:late/1000,renewals:l.filter(x=>x.auth?.includes('refresh')).length});
if(pts.length<min*1.5||gap>90000||late>90000){console.error('FAILED: positions did not keep arriving in the background');process.exit(1)}
// The live position: while the van moves it must leave the phone every few seconds, also behind another app or a locked screen.
const spots=l.filter(x=>x.spot).map(x=>({at:Date.parse(x.spot),got:x.now,left:x.left})),moving=t0+(min-4)*60000,on=spots.filter(p=>p.got>t0+5000&&p.got<moving),quietest=Math.max(...[t0,...on.map(p=>p.got),moving].map((v,i,a)=>i?v-a[i-1]:0)),slow=Math.max(0,...on.map(p=>p.got-p.at)),mid=on.map((p,i)=>i?p.got-on[i-1].got:0).slice(1).sort((a,b)=>a-b)[on.length>>1];
console.log({livePositions:on.length,usualGapSec:mid/1000,longestLiveGapSec:quietest/1000,slowestLiveSec:slow/1000,metresLeft:[on[0]?.left,on.at(-1)?.left]});
if(on.length<(min-4)*4||quietest>45000||slow>45000){console.error('FAILED: the live position is held back in the background');process.exit(1)}
{const n=l.filter(x=>x.log?.startsWith('network write')).length;if(n!==1){console.error('FAILED: the page started '+n+' times in one app');process.exit(1)}}
if(!l.some(x=>x.log==='map tiles shown')||l.filter(x=>x.log?.startsWith('service 200')).length!==2){console.error('FAILED: OpenStreetMap did not accept the app');process.exit(1)}
const stop=l.find(x=>x.log==='stopped')?.now,after=stop?l.filter(x=>x.points&&x.points.some(p=>Date.parse(p.at)>stop+2000)).length:-1,quiet=stop?(l.at(-1).now-stop)/1000:0;
const lateSpots=spots.filter(p=>stop&&p.got>stop+3000).length;
const told=l.some(x=>x.told&&x.now>=stop-1000);
console.log({stopPressed:!!stop,serverTold:told,positionsAfterStop:after,livePositionsAfterStop:lateSpots,secondsWatched:quiet});
if(after!==0||lateSpots||quiet<60||!told){console.error('FAILED: sharing did not stop');process.exit(1)}
console.log('PASSED');
