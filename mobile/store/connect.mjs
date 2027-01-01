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
if(process.argv[2]==='fill'){
  const L=JSON.parse(readFileSync(new URL('listing.json',import.meta.url),'utf8')),set=(type,id,attributes,relationships)=>api('PATCH',`/v1/${type}/${id}`,{data:{type,id,...(attributes&&{attributes}),...(relationships&&{relationships})}});
  let bad=0;const step=async(n,f)=>{try{console.log('OK',n,(await f())??'')}catch(e){bad++;console.log('FAILED',n,e.message)}};
  // Released by hand, so the app never appears in the store before Apple has made it unlisted.
  await step('version',()=>set('appStoreVersions',version.id,{versionString:L.version,copyright:L.copyright,releaseType:'MANUAL'}).then(()=>{}));
  const text=(await get(`/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`)).data.find(x=>x.attributes.locale==='fr-FR');
  await step('texts',()=>set('appStoreVersionLocalizations',text.id,{description:L.description.join('\n'),keywords:L.keywords,promotionalText:L.promo,supportUrl:L.support}).then(()=>{}));
  const it=(await get(`/v1/appInfos/${info.id}/appInfoLocalizations`)).data.find(x=>x.attributes.locale==='fr-FR');
  await step('name and privacy page',()=>set('appInfoLocalizations',it.id,{subtitle:L.subtitle,privacyPolicyUrl:L.privacy}).then(()=>{}));
  await step('category',()=>set('appInfos',info.id,null,{primaryCategory:{data:{type:'appCategories',id:L.category}}}).then(()=>{}));
  await step('price',async()=>{
    const free=(await get(`/v1/apps/${app.id}/appPricePoints?filter[territory]=FRA&limit=5`)).data.find(x=>+x.attributes.customerPrice===0);
    await api('POST','/v1/appPriceSchedules',{data:{type:'appPriceSchedules',relationships:{app:{data:{type:'apps',id:app.id}},baseTerritory:{data:{type:'territories',id:'FRA'}},manualPrices:{data:[{type:'appPrices',id:'${free}'}]}}},included:[{type:'appPrices',id:'${free}',attributes:{startDate:null},relationships:{appPricePoint:{data:{type:'appPricePoints',id:free.id}}}}]});return 'free'});
  await step('countries',async()=>{
    const had=await get(`/v1/apps/${app.id}/appAvailabilityV2`).catch(()=>null);if(had?.data)return 'already set';const all=(await get('/v1/territories?limit=200')).data.map(x=>x.id);
    await api('POST','/v2/appAvailabilities',{data:{type:'appAvailabilities',attributes:{availableInNewTerritories:false},relationships:{app:{data:{type:'apps',id:app.id}},territoryAvailabilities:{data:all.map(c=>({type:'territoryAvailabilities',id:'${'+c+'}'}))}}},included:all.map(c=>({type:'territoryAvailabilities',id:'${'+c+'}',attributes:{available:L.countries.includes(c)},relationships:{territory:{data:{type:'territories',id:c}}}}))});return L.countries.join()});
  await step('age questions',async()=>{
    // A work tool: nothing violent, sexual, gambling or social. It does share a person's location, with their own company.
    const a=(await get(`/v1/appInfos/${info.id}/ageRatingDeclaration`)).data,none=/^(alcohol|contests|gamblingSim|guns|medical|profanity|sexual|horror|mature|violence)/,no=/^(advertising|gambling|health|lootBox|messaging|parental|ageAssurance|socialMedia|unrestricted|userGenerated|dating)/;
    const v=Object.fromEntries(Object.keys(a.attributes).filter(k=>a.attributes[k]===null).map(k=>[k,k==='sharedLocation'?true:none.test(k)?'NONE':no.test(k)?false:undefined]).filter(x=>x[1]!==undefined));
    if(Object.keys(v).length)await set('ageRatingDeclarations',a.id,v);return Object.keys(v).length+' answers'});
  await step('review notes',async()=>{
    const old=(await get(`/v1/appStoreVersions/${version.id}/appStoreReviewDetail`).catch(()=>({}))).data,{DEMO_DRIVER:d,DEMO_OFFICE:o,DEMO_CLIENT:c}=process.env;
    // The publisher types the passwords and the contact by hand: the sentence about the accounts stays as they wrote it.
    if(old&&!d){
      const was=old.attributes.notes||'',mark='The driver account is in the sign-in fields. ',kept=was.split('\n').find(l=>l.includes(mark))?.split(mark)[1];
      if(kept===undefined)return 'left as they are: rewritten by hand';
      const now=L.notes.join('\n').replace('{{OFFICE}}',()=>kept);if(now===was)return 'already up to date';
      if(!old.attributes.contactFirstName)return 'waiting: Apple needs the contact details first';
      await set('appStoreReviewDetails',old.id,{notes:now});return 'updated, the accounts as typed by hand'}
    const a={notes:L.notes.join('\n').replace('{{OFFICE}}',o&&c?`Administrator account: demo.bureau / ${o} Customer account: demo.client / ${c}`:'The administrator account is demo.bureau and the customer account is demo.client.'),demoAccountRequired:true,demoAccountName:'demo.chauffeur',...(d&&{demoAccountPassword:d})};
    old?await set('appStoreReviewDetails',old.id,a):await api('POST','/v1/appStoreReviewDetails',{data:{type:'appStoreReviewDetails',attributes:a,relationships:{appStoreVersion:{data:{type:'appStoreVersions',id:version.id}}}}});return d&&o?'with both passwords':'passwords missing'});
  if(process.argv[3]!=='texts')await step('images',async()=>{
    const dir=new URL('out/',import.meta.url),files=readdirSync(dir).filter(f=>f.endsWith('.jpg')).sort((a,b)=>parseInt(a)-parseInt(b));
    for(const s of (await get(`/v1/appStoreVersionLocalizations/${text.id}/appScreenshotSets`)).data)await api('DELETE',`/v1/appScreenshotSets/${s.id}`);
    const box=(await api('POST','/v1/appScreenshotSets',{data:{type:'appScreenshotSets',attributes:{screenshotDisplayType:'APP_IPHONE_67'},relationships:{appStoreVersionLocalization:{data:{type:'appStoreVersionLocalizations',id:text.id}}}}})).data,ids=[];
    for(const f of files){
      const bytes=readFileSync(new URL(f,dir)),shot=(await api('POST','/v1/appScreenshots',{data:{type:'appScreenshots',attributes:{fileName:f,fileSize:bytes.length},relationships:{appScreenshotSet:{data:{type:'appScreenshotSets',id:box.id}}}}})).data;ids.push(shot.id);
      for(const u of shot.attributes.uploadOperations){const r=await fetch(u.url,{method:u.method,headers:Object.fromEntries(u.requestHeaders.map(x=>[x.name,x.value])),body:bytes.subarray(u.offset,u.offset+u.length)});if(!r.ok)throw Error('upload '+f+' '+r.status)}
      await set('appScreenshots',shot.id,{uploaded:true,sourceFileChecksum:createHash('md5').update(bytes).digest('hex')});
    }
    for(let i=0;i<24;i++){await new Promise(r=>setTimeout(r,5000));const l=(await get(`/v1/appScreenshotSets/${box.id}/appScreenshots`)).data.map(x=>x.attributes.assetDeliveryState);if(l.some(x=>x.state==='FAILED'))throw Error(JSON.stringify(l));if(l.every(x=>x.state==='COMPLETE'))return l.length+' images ready'}
    throw Error('images still being checked');
  });
  process.exit(bad?1:0);
}
// `build 11` chooses the build of the version. `submit 11` does the same, then sends the version to App Review. Only when the publisher asks.
if(/^(build|submit)$/.test(process.argv[2])){
  const n=process.argv[3],build=(await get(`/v1/builds?filter[app]=${app.id}&filter[version]=${n}&limit=1`)).data[0];
  if(build?.attributes.processingState!=='VALID')throw Error('build '+n+' is not ready');
  await api('PATCH',`/v1/appStoreVersions/${version.id}/relationships/build`,{data:{type:'builds',id:build.id}});console.log('OK build',n);
  if(process.argv[2]==='submit'){
    const r=(await get(`/v1/appStoreVersions/${version.id}/appStoreReviewDetail`)).data.attributes,blank=['contactFirstName','contactLastName','contactPhone','contactEmail','demoAccountName','demoAccountPassword','notes'].filter(k=>!r[k]);
    if(blank.length)throw Error('still blank: '+blank.join(', '));
    const open=(await get(`/v1/reviewSubmissions?filter[app]=${app.id}&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW`)).data[0];
    const sub=open||(await api('POST','/v1/reviewSubmissions',{data:{type:'reviewSubmissions',attributes:{platform:'IOS'},relationships:{app:{data:{type:'apps',id:app.id}}}}})).data;
    if(!(await get(`/v1/reviewSubmissions/${sub.id}/items`)).data.length)await api('POST','/v1/reviewSubmissionItems',{data:{type:'reviewSubmissionItems',relationships:{reviewSubmission:{data:{type:'reviewSubmissions',id:sub.id}},appStoreVersion:{data:{type:'appStoreVersions',id:version.id}}}}});
    const done=(await api('PATCH',`/v1/reviewSubmissions/${sub.id}`,{data:{type:'reviewSubmissions',id:sub.id,attributes:{submitted:true}}})).data;console.log('OK sent to App Review',done.attributes.state);
  }
}
