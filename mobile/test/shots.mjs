// Prints small copies of the screenshots and the received lines into the log, for readers who can only open the log.
import sharp from 'sharp';import {readdirSync,readFileSync} from 'node:fs';
const dir=new URL('out/',import.meta.url).pathname;
for(const f of readdirSync(dir)){
  if(f.endsWith('.png'))console.log('SHOT',f,(await sharp(dir+f).resize({width:360}).jpeg({quality:55}).toBuffer()).toString('base64'));
  if(f==='points.log')console.log(readFileSync(dir+f,'utf8').split('\n').filter(l=>l.includes('"log"')).slice(0,40).join('\n'));
}
