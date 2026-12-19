// The real purchase button (4 December 2026): built, but hidden until the operator's server switch is on.
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const strip=s=>s.split('\n').filter(l=>!l.trim().startsWith('--')).join('\n');
const mig=strip(fs.readFileSync('db/2026-12-04-purchases-switch.sql','utf8'));
const app=fs.readFileSync('src/account.js','utf8');

test('the migration does not switch purchases on; only db/purchases-on.sql does, and db/purchases-off.sql undoes it',()=>{
  assert.ok(!/insert into private\.app_settings|update private\.app_settings/.test(mig));
  assert.match(fs.readFileSync('db/purchases-on.sql','utf8'),/insert into private\.app_settings\(key,value\) values\('purchases','true'\)/);
  assert.match(fs.readFileSync('db/purchases-off.sql','utf8'),/delete from private\.app_settings where key='purchases';/);
});
test('the switch is true only for the exact value, never raises, and is not callable by members',()=>{
  assert.match(mig,/return coalesce\(\(private\.setting\('purchases'\)\)::boolean, false\);\s*exception when others then\s*return false;/);
  assert.match(mig,/revoke all on function private\.purchases_on\(\) from public, anon, authenticated;/);
  assert.match(mig,/'purchases',private\.purchases_on\(\)\)/,'the app only learns true or false');
});
test('the switch grants nothing: the migration touches no pass except withholding the free test pass',()=>{
  assert.ok(!/record_purchase|refund_purchase|grant execute/.test(mig));
  assert.match(mig,/if not private\.purchases_on\(\) then\s*insert into public\.passes\([^)]*\) values\(uid,venue\.id,mine\.id,'venue_pass',true,0,mine\.expires_at\);\s*end if;/);
});
test('three conditions for a real button: server switch, phone app, store answered for the account that is open',()=>{
  assert.match(app,/const shopState=\(\)=>\{const s=window\.__upzoneShop;return s&&typeof s==='object'&&user&&s\.user===user\.id\?s:null;\};/);
  assert.match(app,/const shopOn=\(\)=>settings\.purchases===true&&inShell\(\)&&!!shopState\(\)\?\.ready;/);
  assert.match(app,/const inShell=\(\)=>\/UPZONEApp\/\.test\(navigator\.userAgent\|\|''\)&&!!window\.ReactNativeWebView;/);
});
test('switch off: the page never talks to the store and the simulated pass is offered exactly as before',()=>{
  assert.match(app,/function shopSync\(\)\{if\(settings\.purchases===true&&/);
  assert.match(app,/if\(target\.dataset\.action==='shop-buy'\)\{if\(shopWait\|\|!shopOn\(\)\|\|/,'a tap does nothing unless the three conditions hold');
  assert.match(app,/if\(settings\.simulation!==false\)return `<button class="\$\{cls\}" data-action="\$\{simAction\}"\$\{extra\}>\$\{sim\}<\/button>`;/);
});
test('the price shown is the store\'s own text, escaped; no price is written in the pages',()=>{
  assert.match(app,/`\$\{real\} · \$\{esc\(price\)\}`/);
  for(const f of ['src/account.js','public/index.html','public/cgu.html'])assert.ok(!/[0-9],[0-9]{2}\s?€|€\s?[0-9]/.test(fs.readFileSync(f,'utf8')),'no price in '+f);
});
test('the page never switches a pass on after a payment: it only waits for the server\'s paid pass',()=>{
  const block=app.slice(app.indexOf("window.addEventListener('upzone-shop'"),app.indexOf('function appNotif(action)'));
  assert.ok(block.length>200);
  assert.ok(!/buy_pass_simulated|subscribe_talent_simulated|record_purchase/.test(block));
  assert.match(app,/passes\.some\(p=>p\.kind===kind&&p\.active&&!p\.simulated&&/);
  assert.match(block,/shopMark\(product\);const ok=await shopArrived\(product\)/,'a payment the store accepted is remembered before anything else');
  assert.match(block,/if\(s\.action!=='buy'\|\|!shopWait\|\|s\.id!==shopWait\)/,'only the answer to the request this page made');
});
test('every place that offers the pass uses the same button, and the pro\'s visibility too',()=>{
  assert.equal((app.match(/passOffer\(T\(/g)||[]).length,4);
  assert.equal((app.match(/data-action="buy-pass"/g)||[]).length,0,'no hard-coded simulated button left');
  assert.match(app,/shopOffer\('pro_evening',T\('Be visible this evening','Être visible ce soir'\)/);
});
test('no rule or price depends on gender',()=>{
  const block=app.slice(app.indexOf('// Purchases (4 Dec 2026)'),app.indexOf('function appNotif(action)'));
  assert.ok(!/gender|woman|man\b|femme|homme/i.test(block));
  assert.ok(!/gender/.test(mig)&&!/gender/.test(fs.readFileSync('mobile/shop.js','utf8')));
});
test('a payment accepted by the store is never offered a second time while the pass is on its way',()=>{
  assert.match(app,/function shopOffer\(product,real,sim,simAction,\{cls='button',extra=''\}=\{\}\)\{\n  if\(shopPaid\(product\)\)return `<p class="quiet shop-line">/,'the button is replaced by « Paiement reçu. Activation en cours… »');
  assert.match(app,/\|\|shopPaid\(target\.dataset\.product\)\)return;/,'and a tap is refused');
  assert.match(app,/v\.user===user\.id&&v\.session===\(session\?\.id\|\|''\)&&\(!product\|\|v\.product===product\)&&Date\.now\(\)-v\.at<600000/,'for this account, this visit, ten minutes at most');
  assert.match(app,/localStorage\.setItem\(PAID_KEY,JSON\.stringify\(\{user:user\.id,session:session\?\.id\|\|'',product,at:Date\.now\(\)\}\)\)/,'only ids and a time are kept on the phone');
});
test('the pass is sold to personal accounts only and the evening visibility to professionals only',()=>{
  assert.match(app,/const shopFor=product=>product==='venue_pass'\?accountType==='personal':product==='pro_evening'\?isPro\(\):false;/);
  assert.match(app,/if\(shopOn\(\)&&!shopFor\(product\)\)return settings\.simulation!==false\?/,'no real button for the wrong kind of account');
  assert.match(app,/!shopOn\(\)\|\|!shopFor\(target\.dataset\.product\)\|\|/,'and a tap is refused');
});
test('the pro card never says « gratuit » once the evening is sold (19 Dec 2026)',()=>{
  assert.match(app,/<small>\$\{simNow\(\)\?T\('VISIBLE THIS EVENING · FREE','VISIBLE CE SOIR · GRATUIT'\):T\('VISIBLE THIS EVENING','VISIBLE CE SOIR'\)\}<\/small>/);
  assert.ok(!/<small>\$\{T\('VISIBLE THIS EVENING · FREE'/.test(app));
});
test('no store price yet (products awaiting approval): the free launch pass stays offered, never a dead end (19 Dec 2026)',()=>{
  assert.match(app,/if\(!price\)return settings\.simulation!==false\?`<button class="\$\{cls\}" data-action="\$\{simAction\}"\$\{extra\}>\$\{sim\}<\/button>`:/);
  assert.match(app,/const simNow=\(\)=>settings\.simulation!==false&&!shopSelling\(\);/);
  assert.match(app,/function shopSelling\(\)\{return shopOn\(\)&&Object\.values\(shopState\(\)\?\.prices\|\|\{\}\)\.some\(/);
});
test('a real purchase needs the express withdrawal waiver ticked first (art. L221-28, 19 Dec 2026)',()=>{
  assert.match(app,/<input type="checkbox" data-shop-consent="\$\{product\}"/);
  assert.match(app,/je renonce à mon droit de rétractation de 14 jours/);
  assert.match(app,/if\(!root\.querySelector\(`\[data-shop-consent="\$\{target\.dataset\.product\}"\]`\)\?\.checked\)\{notice\(/);
  assert.ok(!/data-shop-consent="\$\{product\}" checked/.test(app),'never ticked in advance');
});
