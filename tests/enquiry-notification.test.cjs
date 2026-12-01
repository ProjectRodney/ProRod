// A client enquiry to a professional is not a « bonjour » (1 December 2026, found during the screen audit).
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const mig=fs.readFileSync('db/2026-12-01-enquiry-notification.sql','utf8');
const verify=fs.readFileSync('db/verify-enquiry-notification.sql','utf8');
const app=fs.readFileSync('src/account.js','utf8');
const push=fs.readFileSync('supabase/functions/send-push/index.ts','utf8');

test('the server files an enquiry under its own kind, in the messages group',()=>{
  assert.match(mig,/perform private\.notify\(p_pro,'enquiry_received'/,'send_enquiry uses the new kind');
  assert.ok(!/notify\(p_pro,'introduction_received'/.test(mig),'never « a hello » for a professional');
  assert.match(mig,/when p_kind in \('message_received','enquiry_received'\) then 'messages'/,'grouped with messages');
  assert.match(mig,/when p_kind in \('introduction_received','reply_received','conversation_closed'\) then 'meet'/,'a real hello stays in meet');
  assert.match(mig,/notifications_kind_check check \(kind in \([\s\S]*'enquiry_received'/,'the allowed list accepts it');
  assert.match(mig,/update public\.notifications set kind='enquiry_received'\s*\n\s*where kind='introduction_received' and coalesce\(payload->>'enquiry',''\)='true';/,'rows already filed wrongly are relabelled');
});
test('why it mattered is written down, and the migration is safe to run again',()=>{
  assert.match(mig,/switching that group off .* silently stopped[\s\S]{0,200}professional from being told about new client enquiries/,'the reason is recorded');
  assert.match(mig,/create or replace function/,'replaces, never drops');
  assert.ok(!/drop function|drop table|delete from/.test(mig),'nothing is dropped or deleted');
  assert.match(mig,/begin;[\s\S]*commit;$/m);
});
test('the app and the lock screen say « demande », not « bonjour »',()=>{
  assert.match(app,/case 'enquiry_received':case 'introduction_received':if\(p\.enquiry\|\|n\.kind==='enquiry_received'\)/,'both labels read as an enquiry');
  assert.ok(app.includes('Nouvelle demande de ${p.from}'),'the sentence in the activity list');
  assert.ok(push.includes('enquiry_received: ["Nouvelle demande.", "New enquiry."]'),'the lock-screen text');
  assert.ok(push.includes('introduction_received: ["Quelqu’un dit bonjour.", "Someone says hello."]'),'a real hello is unchanged');
});
test('a professional account is no longer offered the « Rencontres » switch it has no use for',()=>{
  assert.match(app,/const NOTIF_GROUPS=\(\)=>\(isPro\(\)\?\[\['messages',T\('Enquiries and messages','Demandes et messages'\)/);
  assert.ok(app.includes("T('A client writes to you, or answers you','Un client vous écrit, ou vous répond')"));
});
test('the checks cover the group, the kind, and a pro who muted Rencontres',()=>{
  for(const n of ['TEST: an enquiry must be in the messages group','TEST: wrong kind for an enquiry','TEST: a professional was told they received a hello',
                  'TEST: the enquiry did not reach a professional who switched off','TEST: any kind is accepted','TEST: the other groups moved'])
    assert.ok(verify.includes(n),n);
  assert.ok(!/pg_temp|create temp/i.test(verify),'no temporary objects');
  assert.match(verify,/rollback;\s*$/,'everything is rolled back');
});
