const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const source=fs.readFileSync('src/account.js','utf8');
function extract(name){const start=source.indexOf('function '+name+'(');assert.ok(start>=0,name);const end=source.indexOf('\nfunction ',start+1);return source.slice(start,end);}
function context(overrides={}){return vm.createContext({lang:'en',T:(en,fr)=>en,esc:s=>String(s??''),user:{email:'fixture@example.invalid'},profile:{display_name:'Test member',birth_date:'1995-01-01',locale:'en',bio:'Hello'},avatarUrl:'',passes:[],isAdmin:false,isVenue:()=>false,isPro:()=>false,complete:()=>true,recovery:false,view:'home',unreadTotal:()=>2,age:()=>31,field:()=>'<input name="displayName">',photoField:()=>'<input name="photo" type="file">',pushBlock:()=>'<h3>Notifications</h3><button data-action="push-on">Enable</button>',talentAlertsBlock:()=>'<h3>Talent alerts</h3><form data-form="talent-alerts"></form>',passkeysBlock:()=>'<h3>Passkeys</h3><button data-action="passkey-register">Add</button>',signInMethodsBlock:()=>'<h3>Ways to sign in</h3><form data-form="link-phone"></form>',switchRow:()=>'<div class="account-switch"><button class="link" data-action="add-account">+ Add an account</button></div>',...overrides});}
test('member navigation has three destinations and excludes guests, incomplete profiles and venue accounts',()=>{const c=context();vm.runInContext(extract('uiIcon')+'\n'+extract('memberNav'),c);let h=vm.runInContext('memberNav()',c);assert.equal((h.match(/<button /g)||[]).length,3);assert.match(h,/data-action="messages"/);assert.match(h,/data-view="settings"/);assert.match(h,/aria-current="page"/);for(const overrides of [{user:null},{complete:()=>false},{isVenue:()=>true},{recovery:true}]){const x=context(overrides);vm.runInContext(extract('uiIcon')+'\n'+extract('memberNav'),x);assert.equal(vm.runInContext('memberNav()',x),'');}});
test('profile editing and settings keep each editable profile, recovery, export, delete and sign-out control once',()=>{
  const line=pre=>{const i=source.indexOf(pre);assert.ok(i>=0,pre);return source.slice(i,source.indexOf('\n',i));};
  const helpers=['const GEAR','const PEN','const ageBand','const deptName','const heightText','const subHead','const DEPTS'].map(line).join('\n');
  for(const pro of [false,true]){
    const c=context({photoPreview:'',isPro:()=>pro,pinPhoto:()=>'<span class="pin"></span>',when:()=>'1/1',proData:pro?{status:'approved',enquiries:[]}:null,switchRow:()=>'<div class="account-switch"></div>',appVersionLine:()=>'',photoFallback:()=>'',langChips:()=>'<div class="lang-choice"></div>',talentAlertsBlock:()=>'<h3>Talent alerts</h3>'});
    vm.runInContext(helpers+'\n'+['genderField','interestField','departmentField','heightField','editView','prefsView','profileHubView'].map(extract).join('\n'),c);
    const h=vm.runInContext('editView()+prefsView()',c);
    for(const attr of ['data-form="settings"','data-form="link-phone"','data-action="export"','data-action="delete"','data-action="signout"','data-action="push-on"','data-action="passkey-register"'])assert.equal(h.split(attr).length-1,1,attr+(pro?' (pro)':''));
    assert.equal((h.match(/<form/g)||[]).length,(h.match(/<\/form>/g)||[]).length);
    assert.doesNotMatch(h,/undefined/);
    if(pro){assert.doesNotMatch(h,/id="gender"|id="interest"/,'no dating fields for a pro account');assert.doesNotMatch(h,/data-action="become-pro"/);}
    else{assert.match(h,/id="gender"/);assert.match(h,/name="interestConsent"/);assert.match(h,/data-action="become-pro"/);assert.match(h,/id="private-info"/);}
  }
  const c=context({pinPhoto:m=>m.veiled?'<span class="pin pin-veiled"></span>':'<span class="pin"></span>',profileTab:'veiled',live:()=>false});
  vm.runInContext(['const GEAR','const PEN','const ageBand','const deptName','const heightText','const DEPTS'].map(line).join('\n')+'\n'+extract('profileHubView'),c);
  const v=vm.runInContext('profile.department="75";profileHubView()',c);
  assert.match(v,/pin-veiled/);assert.match(v,/31-35/);assert.doesNotMatch(v,/Test member|Hello/,'the « seen without a pass » preview never shows the name or the bio');
});
test('gender choices remain optional, bilingual, private and editable',()=>{
 for(const french of [false,true]){
  const c=context({T:(en,fr)=>french?fr:en}); vm.runInContext(extract('genderField'),c);
  for(const value of ['', 'woman','man','non_binary','another_identity','prefer_not_to_say']){
   const html=vm.runInContext(`genderField('${value}')`,c);
   assert.match(html,new RegExp(`value="${value}" selected`));
   assert.equal((html.match(/<option /g)||[]).length,6);
   assert.doesNotMatch(html,/required/);
   assert.match(html,/gender-hint/);
  }
  assert.match(vm.runInContext("genderField('')",c),french?/non affiché aux autres membres/:/not shown to other members/);
 }
 assert.equal((source.match(/rpc\('save_member_profile'/g)||[]).length,2);
});
test('the profile screen opens the settings once (gear at the top), not twice',()=>{
  const i=source.indexOf('function profileHubView(');const f=source.slice(i,source.indexOf('\nfunction ',i+1));
  assert.equal(f.split('data-view="prefs"').length-1,1);
});
test('top right corner: the member\'s photo opens their profile; the language is chosen in the settings (20 Nov)',()=>{
  const s=fs.readFileSync('src/account.js','utf8');
  assert.match(s,/function headerNav\(\)\{if\(user&&accountType&&complete\(profile\)&&!recovery&&!passwordDone\)\{/,'only for a signed-in member with a finished profile');
  assert.match(s,/class="head-me" data-view="\$\{venueAcc\?'venue-settings':'settings'\}"/);
  assert.match(s,/return `<button type="button" data-language="fr" aria-pressed="\$\{lang==='fr'\}">FR<\/button><button type="button" data-language="en"/,'a visitor without an account keeps FR / EN');
  assert.match(s,/<h3 class="pref-title">\$\{T\('Language','Langue'\)\}<\/h3>\$\{langChips\(\)\}/,'the language is in « Réglages »');
});

// Legibility pass (25 Nov 2026): measured in a browser on every reachable screen, kept here as rules.
test('nothing is written under 12 px, and the small controls found by the audit are 44 px to tap',()=>{
  const fs=require('node:fs'),assert=require('node:assert/strict');
  const css=fs.readFileSync('public/member-design.css','utf8'),app=fs.readFileSync('public/app.css','utf8'),inst=fs.readFileSync('public/install.css','utf8'),adm=fs.readFileSync('public/admin.css','utf8'),legal=fs.readFileSync('public/legal.css','utf8');
  assert.match(css,/\.account-card \.eyebrow,\.pilot-note,\.journey-hint,\.dept-abbr,\.bubble\.announce small,\.badge,\.member-nav button span,\.member-nav button\{font-size:12px\}/);
  assert.match(css,/\.account-card small,small\{font-size:max\(12px,\.86em\)\}/);
  assert.match(app,/\n\.eyebrow\{font-size:12px\}/);
  assert.match(css,/\.photo-preview\.empty\{color:#5c5440\}/,'« no photo yet » passes the contrast threshold');
  assert.match(css,/\.account-card details>summary\{min-height:44px;/);
  assert.match(inst,/\.install-banner \.link\{min-width:44px;min-height:44px;/);
  assert.match(adm,/body\.admin header nav button\{min-width:44px;min-height:44px\}/);
  assert.match(legal,/nav\[aria-label=Langue\] a,nav\[aria-label=Language\] a\{[^}]*min-height:44px\}/);
});

// Readability pass on the conversation and the message list (26 Nov 2026).
require('node:test')('the translate option keeps its note under the sentence, and message rows read from the left',()=>{
  const assert=require('node:assert');const fs=require('node:fs');
  const app=fs.readFileSync('src/account.js','utf8'),css=fs.readFileSync('public/member-design.css','utf8');
  assert.match(app,/data-toggle="autotranslate" \$\{autoTranslate\?'checked':''\}><span>/,'checkbox and text are two items, not three');
  assert.ok(css.includes('.account-card label.agreement>span{flex:1;min-width:0}'));
  assert.ok(css.includes('body[data-screen=messages] .account-card button.person,body[data-screen=messages] .account-card button.person span:not(.avatar){text-align:left}'));
  assert.ok(css.includes('body[data-screen=messages] .account-card button.person small{-webkit-line-clamp:3}'),'the hidden-reply line is not cut mid-sentence');
});
test('link buttons are 44 px high in the app and in the admin portal',()=>{
  const css=fs.readFileSync('public/member-design.css','utf8'),adm=fs.readFileSync('public/admin.css','utf8');
  assert.match(css,/\.account-card \.link\{min-height:44px;padding-top:11px;padding-bottom:11px;box-sizing:border-box\}/);
  assert.match(adm,/body\.admin \.link,body\.admin \.topbar \.link\{min-height:44px;/);
  assert.ok(css.lastIndexOf('.account-card .link{min-height:44px')>css.lastIndexOf('.account-card .link{min-height:36px'),'the 44 px rule comes after the old 36 px one');
});
test('opening and loading: the icon, never a bare « Loading / Chargement… » box',()=>{
  const html=fs.readFileSync('public/account.html','utf8'),css=fs.readFileSync('public/member-design.css','utf8');
  assert.match(html,/<div id="account-root"><div class="boot" role="status"><img src="\.\/assets\/upzone-icon-192\.png" alt="" width="96" height="96"><span class="boot-text">Loading \/ Chargement…<\/span><\/div><\/div>/,'the page starts on the icon; the words stay for screen readers');
  assert.match(css,/\.boot-text\{position:absolute;width:1px;height:1px;overflow:hidden;/,'the two-language text is not shown');
  assert.match(css,/\.account-card:has\(\.boot\)\{background:transparent;border-color:transparent;box-shadow:none\}/,'no empty card around it');
  assert.match(source,/function loadingBlock\(\)\{return `<div class="loading" role="status"><img src="\.\/assets\/upzone-icon-192\.png" alt="" width="56" height="56"><span>\$\{T\('Loading…','Chargement…'\)\}<\/span><\/div>`;\}/,'one loading block, in the member’s language');
  assert.ok(!source.includes("<p role=\"status\">${T('Loading…','Chargement…')}</p>"),'no plain loading line left');
  assert.ok(fs.existsSync('public/assets/upzone-icon-192.png'));
});
test('the letter shown in place of a missing photo is never styled as the text beside it (16 Dec 2026: stretched oval in Messages)',()=>{
  const css=['public/app.css','public/account.css','public/install.css','public/member-design.css'].map(f=>fs.readFileSync(f,'utf8')).join('\n').replace(/\/\*[\s\S]*?\*\//g,'');
  // Any rule that targets a span inside a person row must exclude the avatar span: it is a span too.
  for(const rule of css.match(/[^{}]+\{[^}]*\}/g)||[]){
    const sel=rule.slice(0,rule.indexOf('{'));
    for(const part of sel.split(',')){
      if(/\.person[^,]*\s*>?\s*span(?![\w-])(?!\.)/.test(part)&&!/\.pin/.test(part.replace(/:not\(\.pin\)/g,''))&&/flex|padding|display|width|height/.test(rule))
        assert.match(part,/:not\(\.avatar\)/,'avatar not excluded: '+part.trim());
    }
  }
  assert.match(css,/\.avatar\.avatar-letter\{flex:0 0 auto;padding:0/);
  assert.match(source,/<span class="avatar avatar-letter"/);
});
