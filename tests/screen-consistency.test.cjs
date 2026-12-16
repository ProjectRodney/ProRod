// Inconsistencies found in a full pass over the app's screens on 16 Dec 2026 (real server functions on a local database).
const test=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const vm=require('node:vm');
const source=fs.readFileSync('src/account.js','utf8');
function extract(name){const start=source.indexOf('function '+name+'(');assert.ok(start>=0,name);const end=source.indexOf('\nfunction ',start+1);return source.slice(start,end);}
test('the visit clock shows hours once there is at least one (174:57 read as 174 hours)',()=>{
  const c=vm.createContext({});vm.runInContext(extract('clockText'),c);const f=s=>vm.runInContext(`clockText(${s})`,c);
  assert.equal(f(174*60+57),'2:54:57');assert.equal(f(3600),'1:00:00');assert.equal(f(59*60+5),'59:05');assert.equal(f(0),'0:00');
  assert.match(extract('clock'),/clockText\(seconds\)/);
});
test('the venue pass (to see and meet people) is never offered to a professional or event account',()=>{
  assert.match(extract('passBlock'),/\|\|formal\(\)\)return '';/);
});
test('personal accounts read « tu » in sentences built with a name or a number',()=>{
  for(const s of ['s’est présenté·e à ${formal()?\'vous\':\'toi\'}','${formal()?\'Ouvrez\':\'Ouvre\'} la conversation','${formal()?\'Votre\':\'Ton\'} espace','${formal()?\'Vous avez\':\'Tu as\'} ${a} ans. ','${formal()?\'Vous avez\':\'Tu as\'} ${a} ans : '])
    assert.ok(source.includes(s),s);
});
test('counts use real plurals, never « (s) »',()=>{assert.doesNotMatch(source,/[a-zé]\(s\)/);});
test('« Réglages » has one language choice, not two',()=>{assert.equal((extract('prefsView').match(/langChips\(\)/g)||[]).length,1);});
test('the activity list is not titled twice',()=>{assert.doesNotMatch(extract('notifFeed'),/'Activity','Activité'/);});
test('talents rows read from the left like the Messages rows',()=>{
  assert.match(fs.readFileSync('public/member-design.css','utf8'),/body\[data-screen=talents\] \.account-card button\.person>span:not\(\.avatar\)\{flex:1;padding:4px 0\}/);
});
