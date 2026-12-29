// Talks to App Store Connect with the same key that sends the app. `probe` only reads. The log is public: print no personal data.
import {createSign,createHash} from 'node:crypto';import {readFileSync,readdirSync} from 'node:fs';
const {ASC_KEY_ID:kid,ASC_ISSUER_ID:iss,ASC_KEY_P8:p8}=process.env,b=o=>Buffer.from(JSON.stringify(o)).toString('base64url');
function token(){const n=Math.floor(Date.now()/1000),t=b({alg:'ES256',kid,typ:'JWT'})+'.'+b({iss,iat:n,exp:n+900,aud:'appstoreconnect-v1'});return t+'.'+createSign('SHA256').update(t).sign({key:p8,dsaEncoding:'ieee-p1363'}).toString('base64url')}
export async function api(method,path,body){
  const r=await fetch('https://api.appstoreconnect.apple.com'+path,{method,headers:{authorization:'Bearer '+token(),'content-type':'application/json'},body:body&&JSON.stringify(body)}),t=await r.text(),j=t?JSON.parse(t):{};
  if(!r.ok)throw Error(`${method} ${path.split('?')[0]} ${r.status} `+(j.errors||[]).map(e=>e.code+': '+e.detail).join(' | '));
  return j;
}
const get=p=>api('GET',p);
const app=(await get('/v1/apps?filter[bundleId]=io.github.hikmagitz.amadrive')).data[0];
const version=(await get(`/v1/apps/${app.id}/appStoreVersions?filter[platform]=IOS`)).data[0],info=(await get(`/v1/apps/${app.id}/appInfos`)).data[0];
if(process.argv[2]==='probe'){
  const show=(n,x)=>console.log(n,JSON.stringify(x)),safe=async(n,f)=>{try{show(n,await f())}catch(e){console.log(n,'ERROR',e.message)}};
  show('app',{locale:app.attributes.primaryLocale,name:app.attributes.name,rights:app.attributes.contentRightsDeclaration});
  show('version',version&&{state:version.attributes.appVersionState,v:version.attributes.versionString,release:version.attributes.releaseType,copyright:!!version.attributes.copyright});
  await safe('versionTexts',async()=>(await get(`/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`)).data.map(x=>[x.attributes.locale,!!x.attributes.description]));
  await safe('infoTexts',async()=>(await get(`/v1/appInfos/${info.id}/appInfoLocalizations`)).data.map(x=>[x.attributes.locale,x.attributes.name,x.attributes.subtitle,x.attributes.privacyPolicyUrl]));
  await safe('category',async()=>(await get(`/v1/appInfos/${info.id}/primaryCategory`)).data?.id);
  await safe('age',async()=>(await get(`/v1/appInfos/${info.id}/ageRatingDeclaration`)).data.attributes);
  await safe('builds',async()=>(await get(`/v1/builds?filter[app]=${app.id}&sort=-uploadedDate&limit=6`)).data.map(x=>[x.attributes.version,x.attributes.processingState,x.attributes.usesNonExemptEncryption]));
  await safe('review',async()=>{const a=(await get(`/v1/appStoreVersions/${version.id}/appStoreReviewDetail`)).data?.attributes;return a&&Object.fromEntries(Object.entries(a).map(([k,v])=>[k,!!v]))});
  await safe('price',async()=>!!(await get(`/v1/apps/${app.id}/appPriceSchedule`)).data);
  await safe('availability',async()=>(await get(`/v1/apps/${app.id}/appAvailabilityV2`)).data?.attributes);
  await safe('uploads',async()=>(await get(`/v1/apps/${app.id}/buildUploads?limit=10`)).data.map(x=>[x.attributes.cfBundleVersion,x.attributes.uploadedDate,JSON.stringify(x.attributes.state)]));
  process.exit();
}
