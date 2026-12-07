// Notifications in the phone app, run for real with a pretend phone (23 Nov 2026; production version 7 Dec 2026: the
// closed-test reminders are gone). No emulator: the phone's services are replaced by stand-ins whose answers each test
// chooses, and the app's own code (mobile/reminders.js, mobile/App.js) runs.
const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs'),path=require('node:path'),Module=require('node:module');
const {openingCheck,notifRequest,TEST_TEXT,CHANNELS}=require('../mobile/reminders.js');

// A pretend phone. `before` / `after`: what it answers before and after the question; `hang`: a step that never answers.
function phone({before={status:'undetermined',granted:false,canAskAgain:true},after={status:'granted',granted:true,canAskAgain:true},hang=null,fail=null}={}){
 const log=[],never=new Promise(()=>{});
 const step=(name,value)=>{log.push(name);if(fail===name)return Promise.reject(new Error('boom '+name));if(hang===name)return never;return Promise.resolve(value);};
 return {log,planned:[],Notifications:{
  AndroidImportance:{DEFAULT:3,HIGH:4},SchedulableTriggerInputTypes:{DATE:'date',TIME_INTERVAL:'interval'},
  cancelAllScheduledNotificationsAsync:()=>step('cancel'),
  deleteNotificationChannelAsync:(id)=>step('delete:'+id),
  setNotificationChannelAsync:(id)=>step('channel:'+id),
  getPermissionsAsync:()=>step('get',before),
  requestPermissionsAsync:()=>step('request',after),
  scheduleNotificationAsync(x){this._p.push(x);return step('plan');},_p:[],
 }};
}
// Timers fire at once in these tests, so a « never answers » step is reported immediately instead of after 5 s.
const fast=(fn)=>{setImmediate(fn);};
const open=(p,os='android')=>openingCheck({Notifications:p.Notifications,os,wait:fast});

test('opening: what a test version left is cleared, the categories are made, the phone is never asked by itself',async()=>{
 const p=phone(),r=await open(p);
 assert.deepEqual(r,{allowed:false});
 assert.deepEqual(p.log,['cancel','delete:rappels',...CHANNELS.map(c=>'channel:'+c[0]),'get']);
 assert.ok(!p.log.includes('request'),'no question at opening: the person chooses from the band');
 assert.equal(p.Notifications._p.length,0,'nothing is planned');
 assert.ok(!CHANNELS.some(c=>c[0]==='rappels'),'the test category is not made again');
});

test('opening with notifications already allowed: allowed, nothing asked',async()=>{
 const p=phone({before:{status:'granted',granted:true,canAskAgain:true}});
 assert.deepEqual(await open(p),{allowed:true});assert.ok(!p.log.includes('request'));
});

test('opening on a phone that never had the test category: carries on',async()=>{
 const p=phone({fail:'delete:rappels',before:{status:'granted',granted:true,canAskAgain:true}});
 assert.deepEqual(await open(p),{allowed:true});
});

test('opening: a step that fails or never answers is reported, never swallowed',async()=>{
 for(const [opt,re] of [[{fail:'channel:meet'},/boom channel:meet/],[{hang:'get'},/timeout:get/],[{hang:'cancel'},/timeout:cancel/]]){
  const r=await open(phone(opt));assert.equal(r.allowed,false);assert.match(r.error,re);
 }
});

test('opening on iPhone: nothing at all',async()=>{
 const p=phone();assert.deepEqual(await open(p,'ios'),{allowed:true});assert.deepEqual(p.log,[]);
});

// --- The app's start-up wiring, run for real: App.js is compiled as the phone would and started with stand-ins. ---
function startApp({before,after,hang,appState='active',store={},shopKey='goog_pretend'}={}){
 // Compiled with the site's own build tool (esbuild), so this runs wherever the tests run, without the phone app's packages.
 const file=path.join(__dirname,'..','mobile','App.js');
 const code=require('esbuild').transformSync(fs.readFileSync(file,'utf8'),{loader:'jsx',format:'cjs',jsx:'automatic',sourcefile:file}).code;
 const p=phone({before,after,hang});
 const seen={injected:[],opened:0,listeners:[]};
 const notif=Object.assign(p.Notifications,{setNotificationHandler(){}});
 // A small stand-in for React: state is kept between renders, effects run once, the screen is a tree of plain objects.
 const states=[];let at=0,effects=[],ran=false,webProps={};
 const el=(type,props)=>{if(type==='W')webProps=props;return {type,props:props||{}};};
 const webRef={current:{injectJavaScript:(js)=>seen.injected.push(js),reload(){},goBack(){}}};
 const React={useRef:(v)=>(v===null?webRef:{current:v}),useCallback:(f)=>f,useEffect:(f)=>{if(!ran)effects.push(f);},
  useState:(v)=>{const k=at++;if(!(k in states))states[k]=v;return [states[k],(x)=>{states[k]=typeof x==='function'?x(states[k]):x;}];}};
 const mocks={
  'react':React,'react/jsx-runtime':{jsx:el,jsxs:el,Fragment:'frag'},
  'react-native':{ActivityIndicator:'A',AppState:{currentState:appState,addEventListener:(e,f)=>{seen.listeners.push(f);return {remove(){}};}},BackHandler:{addEventListener:()=>({remove(){}})},Linking:{openURL:()=>Promise.resolve(),openSettings:()=>{seen.opened++;return Promise.resolve();}},Platform:{OS:'android',Version:34},Pressable:'P',StyleSheet:{create:(x)=>x,absoluteFillObject:{}},Text:'T',View:'V'},
  'expo-status-bar':{StatusBar:'S'},'expo-constants':{__esModule:true,default:{expoConfig:{extra:{appUrl:'https://upzoneapp.fr/account.html',eas:{projectId:'project-1'},shopKeys:{android:shopKey,ios:''}}}}},
  'react-native-safe-area-context':{SafeAreaProvider:'SP',SafeAreaView:'SV'},'react-native-webview':{WebView:'W'},
  'expo-notifications':Object.assign(notif,{getExpoPushTokenAsync:async(o)=>{seen.tokenAsked=o;return {data:'ExponentPushToken[pretendphone00000000]'};}}),'expo-updates':{isEmbeddedLaunch:false,updateId:'01a2080f-ef01'},
  './reminders':require('../mobile/reminders.js'),
  'react-native-purchases':{__esModule:true,default:store},'./shop':require('../mobile/shop.js'),
 };
 const m=new Module(file);m.filename=file;m.paths=Module._nodeModulePaths(path.dirname(file));
 m.require=(id)=>{if(id in mocks)return mocks[id];throw new Error('unexpected import in App.js: '+id);};
 m._compile(code,file);
 const App=m.exports.default;
 const render=()=>{at=0;const tree=App();if(!ran){ran=true;effects.forEach(f=>f());}return tree;};
 render();
 // What is on the screen: every text, and every button with its label.
 const walk=(n,out)=>{if(n==null||n===false)return out;if(Array.isArray(n)){n.forEach(x=>walk(x,out));return out;}if(typeof n==='string'){out.texts.push(n);return out;}
  if(n.type==='P'){const label=walk(n.props.children,{texts:[],buttons:[]}).texts.join(' ');out.buttons.push({label,press:n.props.onPress});}
  return walk(n.props&&n.props.children,out);};
 const screen=()=>{webProps.onLoadEnd();return walk(render(),{texts:[],buttons:[]});};
 const fromPage=(data,url='https://upzoneapp.fr/account.html')=>webProps.onMessage({nativeEvent:{data:typeof data==='string'?data:JSON.stringify(data),url}});
 const comeBack=()=>seen.listeners.forEach(f=>f('active'));
 return {seen,p,fromPage,screen,comeBack,settle:()=>new Promise(r=>setTimeout(r,60))};
}
const BAND=/Active les notifications pour savoir quand quelqu’un te dit bonjour ou t’écrit/;
const band=(sc)=>sc.texts.some(t=>BAND.test(t));

test('app opening, notifications not allowed: a band proposes them; « Activer » asks Android, and opens the settings if it will not ask',async()=>{
 const a=startApp({after:{status:'denied',granted:false,canAskAgain:false}});await a.settle();
 assert.ok(!a.p.log.includes('request'),'the phone is not asked before the person chooses');
 const sc=a.screen();
 assert.ok(band(sc),'the band is on the screen');
 assert.deepEqual(sc.buttons.map(b=>b.label),['Plus tard','Activer']);
 sc.buttons[1].press();await a.settle();
 assert.ok(a.p.log.includes('request'));
 assert.equal(a.seen.opened,1,'Android would not ask: the phone settings for UPZONE open');
 assert.equal(a.p.Notifications._p.length,0,'no reminder is ever planned');
 assert.ok(!a.seen.injected.some(js=>js.includes('window.__upzoneNotif=')),'no test readout is sent to the page');
});

test('app opening, the person allows from the band: the band goes away, nothing is planned',async()=>{
 const a=startApp();await a.settle();
 let sc=a.screen();assert.ok(band(sc));
 sc.buttons[1].press();await a.settle();
 assert.ok(!band(a.screen()));assert.equal(a.p.Notifications._p.length,0);
});

test('notifications already allowed: nothing is proposed',async()=>{
 const a=startApp({before:{status:'granted',granted:true,canAskAgain:true}});await a.settle();
 assert.ok(!band(a.screen()));
});

test('« Plus tard » hides the band until the next opening: a mere return to the app does not show it again',async()=>{
 const a=startApp({after:{status:'denied',granted:false,canAskAgain:false}});await a.settle();
 let sc=a.screen();assert.ok(band(sc));
 sc.buttons[0].press();assert.ok(!band(a.screen()),'hidden');
 a.comeBack();await a.settle();
 assert.ok(!band(a.screen()),'still hidden after a return');
});

test('back from the phone settings with notifications switched on: the band goes away',async()=>{
 const a=startApp({after:{status:'denied',granted:false,canAskAgain:false}});await a.settle();
 assert.ok(band(a.screen()));
 a.p.Notifications.getPermissionsAsync=()=>Promise.resolve({status:'granted',granted:true,canAskAgain:true});
 a.comeBack();await a.settle();
 assert.ok(!band(a.screen()),'no band once allowed');
 assert.equal(a.p.Notifications._p.length,0);
});

// --- UPZONE's settings screen asks the app: status, turn on, send a test ---
const ask=(p,action,extra={})=>notifRequest({Notifications:p.Notifications,action,wait:fast,...extra});

test('settings: « status » says whether notifications are allowed, without asking anything',async()=>{
 const on=phone({before:{status:'granted',granted:true,canAskAgain:true}});
 assert.deepEqual(await ask(on,'status'),{allowed:true,platform:'android'});assert.ok(!on.log.includes('request'));
 const off=phone();assert.deepEqual(await ask(off,'status'),{allowed:false,platform:'android'});assert.ok(!off.log.includes('request'));
});

test('settings: « Envoyer un test » plans one notification five seconds later, only if notifications are allowed',async()=>{
 const on=phone({before:{status:'granted',granted:true,canAskAgain:true}});
 assert.deepEqual(await ask(on,'test'),{allowed:true,test:'sent',platform:'android'});
 const sent=on.Notifications._p;assert.equal(sent.length,1);
 assert.equal(sent[0].content.body,TEST_TEXT);
 assert.deepEqual(sent[0].trigger,{type:'interval',seconds:5,channelId:'account'});
 const off=phone();assert.deepEqual(await ask(off,'test'),{allowed:false,test:'blocked',platform:'android'});assert.equal(off.Notifications._p.length,0);
});

test('settings: « Activer » asks Android; if the answer is no or Android stays silent, the phone settings for UPZONE open',async()=>{
 let opened=0;const open=async()=>{opened++;};
 const yes=phone();assert.deepEqual(await ask(yes,'enable',{openSettings:open}),{allowed:true,platform:'android'});assert.equal(opened,0);
 const no=phone({after:{status:'denied',granted:false,canAskAgain:false}});
 assert.deepEqual(await ask(no,'enable',{openSettings:open}),{allowed:false,opened:true,platform:'android'});assert.equal(opened,1);
 const silent=phone({hang:'request'});
 assert.deepEqual(await ask(silent,'enable',{openSettings:open,isForeground:()=>true}),{allowed:false,opened:true,platform:'android'});assert.equal(opened,2);
});

test('settings: a phone service that fails is reported in the state, never thrown',async()=>{
 const r=await ask(phone({fail:'get'}),'status');assert.equal(r.allowed,false);assert.match(r.error,/boom get/);
});

test('app: a message from UPZONE\'s settings gets an answer in the page; anything else is ignored',async()=>{
 const a=startApp({before:{status:'granted',granted:true,canAskAgain:true}});await a.settle();
 a.seen.injected.length=0;
 a.fromPage({upzone:'notif',action:'test'});await a.settle();
 assert.ok(a.seen.injected.some(js=>js.includes('window.__upzoneNotifState={"allowed":true,"test":"sent","platform":"android","token":"ExponentPushToken[pretendphone00000000]"}')&&js.includes("dispatchEvent(new Event('upzone-notif'))")));
 assert.ok(a.p.Notifications._p.some(x=>x.content.body===TEST_TEXT));
 a.seen.injected.length=0;const before=a.p.Notifications._p.length;
 a.fromPage('not json');a.fromPage({upzone:'notif',action:'delete-everything'});a.fromPage({other:1});
 a.fromPage({upzone:'notif',action:'test'},'https://example.org/evil.html');
 await a.settle();
 assert.equal(a.seen.injected.length,0,'no answer to unknown requests or to a page that is not UPZONE');
 assert.equal(a.p.Notifications._p.length,before);
});

test('website: inside the app the settings show the app\'s own notification row; in a browser nothing changes',()=>{
 const web=fs.readFileSync(path.join(__dirname,'..','src','account.js'),'utf8'),tu=fs.readFileSync(path.join(__dirname,'..','src','tu.js'),'utf8');
 assert.match(web,/const appNotifReady=\(\)=>\/UPZONEApp\/\.test\(navigator\.userAgent\|\|''\)&&!!window\.ReactNativeWebView&&typeof window\.__upzoneNotifState==='object'&&!!window\.__upzoneNotifState;/);
 assert.match(web,/function pushBlock\(\)\{if\(appNotifReady\(\)\)return appNotifBlock\(\);const st=pushSupport\(\);/);
 assert.match(web,/data-action="app-notif-test"/);assert.match(web,/data-action="app-notif-enable"/);
 assert.match(web,/postMessage\(JSON\.stringify\(\{upzone:'notif',action\}\)\)/);
 assert.ok(tu.includes('actives-y les notifications, puis reviens ici'));
});

// --- Notifications sent by UPZONE to the phone: categories, the phone's push address ---

test('the app creates the notification categories the server names, with the same ids',async()=>{
 const p=phone({before:{status:'granted',granted:true,canAskAgain:true}});const made=[];
 p.Notifications.setNotificationChannelAsync=(id,o)=>{made.push([id,o.name]);return Promise.resolve();};
 await ask(p,'status');
 assert.deepEqual(made,[['meet','Rencontres'],['messages','Messages'],['talents','Talents'],['account','Compte']]);
 const sql=fs.readFileSync(path.join(__dirname,'..','db','2026-11-23-app-push.sql'),'utf8'),fn=fs.readFileSync(path.join(__dirname,'..','supabase','functions','send-push','index.ts'),'utf8');
 for(const [id] of CHANNELS){assert.ok(sql.includes(`'${id}'`),'the database knows the group '+id);assert.ok(fn.includes(`"${id}"`),'the server function knows the group '+id);}
});

test('when notifications are allowed the state carries the phone\'s push address; never when they are not',async()=>{
 const on=phone({before:{status:'granted',granted:true,canAskAgain:true}});
 assert.deepEqual(await ask(on,'status',{getToken:async()=>'ExponentPushToken[abcdefghijklmnop]'}),{allowed:true,platform:'android',token:'ExponentPushToken[abcdefghijklmnop]'});
 let asked=0;const off=phone();
 assert.deepEqual(await ask(off,'status',{getToken:async()=>{asked++;return 'x';}}),{allowed:false,platform:'android'});assert.equal(asked,0,'no address is asked for while notifications are off');
});

test('a version of the app built without the push service keeps working: no address, an explanation, notifications still allowed',async()=>{
 const p=phone({before:{status:'granted',granted:true,canAskAgain:true}});
 const r=await ask(p,'status',{getToken:async()=>{throw new Error('Default FirebaseApp is not initialized');}});
 assert.equal(r.allowed,true);assert.equal(r.token,undefined);assert.match(r.tokenError,/FirebaseApp/);
 const hang=await ask(p,'status',{getToken:()=>new Promise(()=>{})});
 assert.equal(hang.allowed,true);assert.match(hang.tokenError,/timeout:token/);
});

test('iPhone: no Android categories are created, the address is still obtained',async()=>{
 const p=phone({before:{status:'granted',granted:true,canAskAgain:true}});
 const r=await ask(p,'status',{platform:'ios',getToken:async()=>'ExponentPushToken[iphoneiphoneiphone]'});
 assert.deepEqual(r,{allowed:true,platform:'ios',token:'ExponentPushToken[iphoneiphoneiphone]'});assert.ok(!p.log.includes('channel'));
});

test('app: the address is asked from Expo for this project and reaches the page',async()=>{
 const a=startApp({before:{status:'granted',granted:true,canAskAgain:true}});await a.settle();a.screen();await a.settle();
 assert.deepEqual(a.seen.tokenAsked,{projectId:'project-1'});
 assert.ok(a.seen.injected.some(js=>js.includes('"token":"ExponentPushToken[pretendphone00000000]"')));
});

// --- The server function: what is sent to Expo, and which phones are forgotten ---
function serverHelpers(){
 const src=fs.readFileSync(path.join(__dirname,'..','supabase','functions','send-push','index.ts'),'utf8');
 const part=src.slice(src.indexOf('const EXPO_URL'),src.indexOf('const json ='));
 const js=require('esbuild').transformSync(part.replace(/export /g,''),{loader:'ts'}).code;
 const out={};new Function('out',js+';out.expoMessages=expoMessages;out.goneTokens=goneTokens;')(out);return out;
}

test('server: one generic message per phone, in the right category, and nothing for a token that is not one',()=>{
 const {expoMessages}=serverHelpers();
 const m=expoMessages(['ExponentPushToken[aaaaaaaaaaaaaaaa]','https://evil.example/x','ExpoPushToken[bbbbbbbbbbbbbbbb]',42],'messages','Nouveau message.',3,'message_received');
 assert.deepEqual(m,[
  {to:'ExponentPushToken[aaaaaaaaaaaaaaaa]',title:'UPZONE',body:'Nouveau message.',badge:3,channelId:'messages',sound:'default',priority:'high',data:{kind:'message_received'}},
  {to:'ExpoPushToken[bbbbbbbbbbbbbbbb]',title:'UPZONE',body:'Nouveau message.',badge:3,channelId:'messages',sound:'default',priority:'high',data:{kind:'message_received'}}]);
 assert.equal(expoMessages(['ExponentPushToken[aaaaaaaaaaaaaaaa]'],'made-up','x',0,'k')[0].channelId,'account','an unknown group falls back to « account »');
 assert.deepEqual(expoMessages(null,'meet','x',0,'k'),[]);
 assert.equal(expoMessages(Array.from({length:9},(_,i)=>`ExponentPushToken[phone${i}xxxxxxxxxxx]`),'meet','x',0,'k').length,5,'never more than 5 phones');
});

test('server: a phone whose app was uninstalled is forgotten; other errors keep the phone',()=>{
 const {goneTokens}=serverHelpers();
 const msgs=[{to:'A'},{to:'B'},{to:'C'}];
 assert.deepEqual(goneTokens(msgs,{data:[{status:'ok'},{status:'error',details:{error:'DeviceNotRegistered'}},{status:'error',details:{error:'MessageRateExceeded'}}]}),['B']);
 assert.deepEqual(goneTokens(msgs,null),[]);assert.deepEqual(goneTokens(msgs,{errors:[{}]}),[]);
});

test('website: the phone is handed to the server for the signed-in member and taken back at sign-out; choices are per group',()=>{
 const web=fs.readFileSync(path.join(__dirname,'..','src','account.js'),'utf8');
 assert.match(web,/rpc\('register_device',\{p_token:st\.token,p_platform:st\.platform==='ios'\?'ios':'android'\}\)/);
 assert.match(web,/action==='signout'\)\{await pushDisable\(true\);await forgetDevice\(\);/,'before the session ends');
 assert.match(web,/if\(!user\|\|!st\|\|!st\.allowed\|\|!st\.token\)return;/,'never without a member, permission and an address');
 assert.match(web,/rpc\('set_notification_pref',\{p_group:g,p_on:on\}\)/);
 assert.match(web,/data-notif-group="\$\{k\}"/);
 for(const k of ['meet','messages','talents'])assert.ok(web.includes(`['${k}',`));
 assert.doesNotMatch(web,/data-notif-group="account"/,'account information cannot be switched off');
});

// --- Purchases (4 Dec 2026): the page asks, the app opens the store's window and reports. The rules are in tests/shop.test.cjs. ---
const BUYER='11111111-2222-4333-8444-555555555555';
function pretendStore(){const log=[];let who=null;return {log,
 configure(o){log.push('configure:'+o.appUserID);who=o.appUserID;},getAppUserID:async()=>who,logIn:async(u)=>{log.push('login:'+u);who=u;return {};},
 getOfferings:async()=>({current:{availablePackages:[{product:{identifier:'upzone_venue_pass',priceString:'2,99 €'}}]}}),
 purchasePackage:async(p)=>{log.push('buy:'+p.product.identifier);return {};}};}
const shopAnswer=(a)=>{const js=a.seen.injected.filter(x=>x.includes('window.__upzoneShop=')).pop();return js?JSON.parse(js.slice(js.indexOf('=')+1,js.indexOf(";window.dispatchEvent(new Event('upzone-shop'))"))):null;};

test('the page asks to buy the pass: the store window is opened for the account that is open, and the page is told',async()=>{
 require('../mobile/shop.js').reset();
 const store=pretendStore(),a=startApp({store});await a.settle();
 a.fromPage({upzone:'shop',action:'buy',user:BUYER,product:'venue_pass',id:'abc'});await a.settle();
 assert.deepEqual(store.log,['configure:'+BUYER,'buy:upzone_venue_pass']);
 const r=shopAnswer(a);
 assert.equal(r.bought,true);assert.equal(r.id,'abc');assert.equal(r.user,BUYER);assert.equal(r.prices.venue_pass,'2,99 €');
});
test('a purchase request from another website, or an unknown action, is not listened to',async()=>{
 require('../mobile/shop.js').reset();
 const store=pretendStore(),a=startApp({store});await a.settle();
 a.fromPage({upzone:'shop',action:'buy',user:BUYER,product:'venue_pass'},'https://example.com/');
 a.fromPage({upzone:'shop',action:'grant',user:BUYER,product:'venue_pass'});await a.settle();
 assert.deepEqual(store.log,[]);assert.equal(shopAnswer(a),null);
});
test('an app built without a store key sells nothing and says so',async()=>{
 require('../mobile/shop.js').reset();
 const store=pretendStore(),a=startApp({store,shopKey:''});await a.settle();
 a.fromPage({upzone:'shop',action:'status',user:BUYER});await a.settle();
 assert.deepEqual(store.log,[]);assert.equal(shopAnswer(a).ready,false);assert.equal(shopAnswer(a).why,'no_store');
});
