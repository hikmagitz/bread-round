// Prints small copies of the screenshots and the received lines into the log, for readers who can only open the log.
import sharp from 'sharp';import {readdirSync,readFileSync} from 'node:fs';
const dir=new URL('out/',import.meta.url).pathname;
for(const f of readdirSync(dir)){
  if(f.endsWith('.png'))console.log('SHOT',f,(await sharp(dir+f).resize({width:360}).jpeg({quality:55}).toBuffer()).toString('base64'));
  if(f.startsWith('edge')&&f.endsWith('.png')){const{width:w}=await sharp(dir+f).metadata();console.log('SHOT',f.replace('.png','-top.png'),(await sharp(dir+f).extract({left:0,top:0,width:w,height:480}).resize({width:900}).jpeg({quality:80}).toBuffer()).toString('base64'))}
  if(f.startsWith('look')&&f.endsWith('.png')){const i=sharp(dir+f),{width:w,height:h}=await i.metadata();console.log('SHOT',f.replace('.png','-foot.png'),(await sharp(dir+f).extract({left:0,top:h-600,width:w,height:600}).resize({width:800}).jpeg({quality:75}).toBuffer()).toString('base64'))}
  if(f==='points.log')console.log(readFileSync(dir+f,'utf8').split('\n').map(l=>l.slice(0,160)).join('\n'));
  if(f==='android.log')console.log(readFileSync(dir+f,'utf8').split('\n').slice(-60).map(l=>l.slice(0,200)).join('\n'));
}
