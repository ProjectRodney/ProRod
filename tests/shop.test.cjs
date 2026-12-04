// Purchases in the phone app (4 December 2026), run for real with a pretend store: mobile/shop.js decides, the store's
// services are stand-ins. What matters: the purchase is always made for the account that is open, one at a time, and
// the phone never claims more than « the store accepted ».
const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const {shopRequest,reset,PRODUCTS}=require('../mobile/shop.js');
const A='11111111-2222-4333-8444-555555555555',B='99999999-2222-4333-8444-555555555555';
const fast=(fn)=>{setImmediate(fn);};

function store({packages=[['upzone_venue_pass','2,99 €'],['upzone_pro_evening','9,99 €']],buy=async()=>({}),hang=null,stuck=false}={}){
 const log=[];let who=null;const never=new Promise(()=>{});
 return {log,Purchases:{
  configure(o){log.push('configure:'+o.appUserID+':'+o.apiKey);who=o.appUserID;},
  getAppUserID:async()=>who,
  logIn:async(u)=>{log.push('login:'+u);if(!stuck)who=u;return {};},
  getOfferings:()=>hang==='offerings'?never:Promise.resolve({current:{availablePackages:packages.map(([identifier,priceString])=>({product:{identifier,priceString}}))}}),
  purchasePackage:(p)=>{log.push('buy:'+p.product.identifier);return buy(p);},
 }};
}
const ask=(s,o)=>shopRequest({Purchases:s.Purchases,key:'goog_pretend',wait:fast,...o});

test('the two products are the ones created in the stores and known by the server function',()=>{
 assert.deepEqual(PRODUCTS,{venue_pass:'upzone_venue_pass',pro_evening:'upzone_pro_evening'});
 const hook=fs.readFileSync('supabase/functions/revenuecat-webhook/index.ts','utf8');
 for(const id of Object.values(PRODUCTS))assert.ok(hook.includes(id+':'),'the server function knows '+id);
});
test('status: the store is set up for the account that is open and its prices come back as the store writes them',async()=>{
 reset();const s=store(),r=await ask(s,{action:'status',user:A,id:'q1'});
 assert.deepEqual(s.log,['configure:'+A+':goog_pretend']);
 assert.deepEqual(r,{id:'q1',platform:'android',action:'status',ready:true,user:A,prices:{venue_pass:'2,99 €',pro_evening:'9,99 €'}});
});
test('another account is opened on the same phone: the store is told before anything is bought',async()=>{
 reset();const s=store();await ask(s,{action:'status',user:A});
 const r=await ask(s,{action:'buy',user:B,product:'pro_evening'});
 assert.deepEqual(s.log.slice(1),['login:'+B,'buy:upzone_pro_evening']);
 assert.equal(r.bought,true);assert.equal(r.user,B);assert.equal(r.product,'pro_evening');
});
test('the store keeps another account than the one open: nothing is bought',async()=>{
 reset();const s=store({stuck:true});await ask(s,{action:'status',user:A});
 const r=await ask(s,{action:'buy',user:B,product:'venue_pass'});
 assert.ok(!s.log.some(l=>l.startsWith('buy:')));assert.equal(r.ready,false);assert.equal(r.why,'store');assert.equal(r.detail,'user_mismatch');
});
test('not an account id, an unknown product or action: refused before the store is touched',async()=>{
 reset();const s=store();
 assert.equal((await ask(s,{action:'buy',user:'someone',product:'venue_pass'})).why,'no_user');
 assert.equal((await ask(s,{action:'buy',user:A,product:'free_pass'})).why,'product');
 assert.equal((await ask(s,{action:'grant',user:A,product:'venue_pass'})).why,'action');
 assert.equal((await shopRequest({Purchases:s.Purchases,key:'',action:'status',user:A})).why,'no_store');
 assert.deepEqual(s.log,[]);
});
test('the member closes the store window: « cancelled », and the next purchase is possible',async()=>{
 reset();const s=store({buy:async()=>{const e=new Error('cancelled');e.userCancelled=true;throw e;}});
 const r=await ask(s,{action:'buy',user:A,product:'venue_pass'});
 assert.equal(r.bought,false);assert.equal(r.why,'cancelled');
 assert.equal((await ask(store(),{action:'buy',user:A,product:'venue_pass'})).bought,true);
});
test('the store refuses: « refused » with a short code, never a pass',async()=>{
 reset();const s=store({buy:async()=>{const e=new Error('The payment is pending.');e.code='20';throw e;}});
 const r=await ask(s,{action:'buy',user:A,product:'venue_pass'});
 assert.equal(r.bought,false);assert.equal(r.why,'refused');assert.equal(r.detail,'20');
});
test('a product missing from the store: said « unavailable », no price, no window',async()=>{
 reset();const s=store({packages:[['upzone_venue_pass','2,99 €']]});
 const r=await ask(s,{action:'buy',user:A,product:'pro_evening'});
 assert.equal(r.why,'unavailable');assert.ok(!('pro_evening' in r.prices));assert.ok(!s.log.some(l=>l.startsWith('buy:')));
});
test('one purchase at a time: a second request while the store window is open is answered « busy »',async()=>{
 reset();let finish;const s=store({buy:()=>new Promise(r=>{finish=r;})});
 const first=ask(s,{action:'buy',user:A,product:'venue_pass'});await new Promise(r=>setTimeout(r,20));
 const second=await ask(s,{action:'buy',user:A,product:'venue_pass'});
 assert.equal(second.why,'busy');assert.equal(s.log.filter(l=>l.startsWith('buy:')).length,1);
 finish({});assert.equal((await first).bought,true);
});
test('a store that does not answer: the page is told within the time limit instead of waiting for ever',async()=>{
 reset();const r=await ask(store({hang:'offerings'}),{action:'status',user:A});
 assert.equal(r.ready,false);assert.equal(r.why,'store');assert.equal(r.detail,'timeout_offerings');
});
test('Google writes some products « identifier:plan »: still recognised',async()=>{
 reset();const r=await ask(store({packages:[['upzone_venue_pass:base','2,99 €']]}),{action:'status',user:A});
 assert.equal(r.prices.venue_pass,'2,99 €');
});
test('the phone app grants nothing: it holds no server key and calls no UPZONE function',()=>{
 const shop=fs.readFileSync('mobile/shop.js','utf8'),app=fs.readFileSync('mobile/App.js','utf8');
 for(const src of [shop,app]){assert.ok(!/record_purchase|service_role|supabase\.co\/rest|fetch\(/.test(src));}
 const id=JSON.parse(fs.readFileSync('mobile/identity.json','utf8'));
 assert.match(id.revenueCatAndroidKey,/^goog_[A-Za-z0-9]+$/,'the public Android key (made to be inside the app)');
 assert.match(id.revenueCatIosKey,/^appl_[A-Za-z0-9]+$/,'the public iPhone key, same kind');
 assert.ok(!/^sk_/.test(id.revenueCatAndroidKey)&&!/sk_[A-Za-z0-9]{10,}/.test(JSON.stringify(id)),'never a secret RevenueCat key');
});
// 4 Dec 2026: the first iPhone build failed (« Compatible versions of some pods could not be resolved »). Version 12 of
// the library asks for an iPhone part (PurchasesHybridCommon 21.x) that is not published in the registry Expo's build
// reads (CocoaPods; latest there: 20.16.0). 11.1.1 asks for 20.16.0, which is. Pinned exactly: raise it only after
// checking that the part it names is published there.
test('the purchase library is pinned to a version whose iPhone part can be downloaded by the build',()=>{
 const pkg=JSON.parse(fs.readFileSync('mobile/package.json','utf8'));
 assert.equal(pkg.dependencies['react-native-purchases'],'11.1.1');
 const lock=JSON.parse(fs.readFileSync('mobile/package-lock.json','utf8'));
 assert.equal(lock.packages['node_modules/react-native-purchases'].version,'11.1.1');
});
