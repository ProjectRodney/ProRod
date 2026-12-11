// Public release (11 Dec 2026): members never read « simulation » / « simulé ». While the free pass is on, the app says
// « gratuit pendant le lancement ». Internal names (buy_pass_simulated, settings.simulation, p.simulated) are not text.
const test=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');
const app=fs.readFileSync(__dirname+'/../src/account.js','utf8');const tu=fs.readFileSync(__dirname+'/../src/tu.js','utf8');
// Screen texts: every T('English','Français') pair, the error messages, and the « tu » versions.
const texts=src=>[...src.matchAll(/T\('((?:[^'\\]|\\.)*)','((?:[^'\\]|\\.)*)'\)|:\['((?:[^'\\]|\\.)*)','((?:[^'\\]|\\.)*)'\]|^'((?:[^'\\]|\\.)*)':'((?:[^'\\]|\\.)*)',?$/gm)].flatMap(m=>m.slice(1).filter(Boolean));
test('no member-facing text says simulation or simulated',()=>{
  assert.ok(texts(app).length>500&&texts(tu).length>100,'the screen texts were found');
  for(const t of [...texts(app),...texts(tu)])assert.doesNotMatch(t,/simula|simulé/i,t);
});
test('the free pass is announced as free during the launch, in both languages',()=>{
  for(const s of ['Obtenir mon pass gratuit','Get my free pass','GRATUIT PENDANT LE LANCEMENT','Pass activé (gratuit pendant le lancement).','Tes pass apparaîtront ici. Ils sont gratuits pendant le lancement.'])
    assert.ok(app.includes(s)||tu.includes(s),s);
});
