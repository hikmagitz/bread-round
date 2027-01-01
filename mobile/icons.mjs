// Redraws every phone icon and launch screen from ../icon.svg. Run it after the icon changes: npm run icons
import sharp from 'sharp';import {readFileSync} from 'node:fs';
const svg=readFileSync(new URL('../icon.svg',import.meta.url),'utf8'),back=/<rect width="512" height="512" fill="(#[0-9a-f]{6})"\/>/i.exec(svg);
if(!back)throw Error('icon.svg changed: expected a plain background <rect width="512" height="512">');
const mark=Buffer.from(svg.replace(back[0],'')),out=n=>new URL('assets/'+n+'.png',import.meta.url).pathname;
const draw=async(size,part)=>{const m=Math.round(size*part);return sharp({create:{width:size,height:size,channels:4,background:back[1]}}).composite([{input:await sharp(mark,{density:72*m/512}).resize(m,m).png().toBuffer()}])};
await(await draw(1024,1)).flatten({background:back[1]}).png().toFile(out('icon-only'));
await sharp(mark,{density:144}).resize(1024,1024).png().toFile(out('icon-foreground'));
await sharp({create:{width:1024,height:1024,channels:3,background:back[1]}}).png().toFile(out('icon-background'));
// The start screen is plain: the logo is only the icon.
for(const n of ['splash','splash-dark'])await sharp({create:{width:2732,height:2732,channels:3,background:back[1]}}).png().toFile(out(n));
