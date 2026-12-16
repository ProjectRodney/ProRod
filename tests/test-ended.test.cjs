// End of the test (16 December 2026, request of DZOFT): test accounts are told « the test is over » by a notification
// sent just before db/remove-test-data.sql deletes them, and a phone that opens the app with a deleted account gets a
// clear sentence instead of an error.
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const app=fs.readFileSync('src/account.js','utf8'),tu=fs.readFileSync('src/tu.js','utf8');
const mig=fs.readFileSync('db/2026-12-16-test-ended.sql','utf8'),rm=fs.readFileSync('db/remove-test-data.sql','utf8');
const push=fs.readFileSync('supabase/functions/send-push/index.ts','utf8');

test('the notification kind exists, keeping every earlier kind',()=>{
  for(const k of ['account_reinstated','account_restricted','account_warned','conversation_closed','enquiry_received','introduction_received','message_received','reply_received','report_handled','talent_here','test_ended','visit_paused','visit_resumed'])
    assert.ok(mig.includes(`'${k}'`),k);
});
test('the lock-screen text is generic and exists in both languages',()=>{
  const m=push.match(/test_ended: \["([^"]+)", "([^"]+)"\]/);
  assert.ok(m,'send-push has a text for test_ended');
  assert.match(m[1],/terminé/);assert.match(m[2],/over/);
});
test('the removal script notifies only for real, before deleting, and refuses without the migration',()=>{
  const dry=rm.indexOf("if dry_run then"),notify=rm.indexOf("perform private.notify(u, 'test_ended'"),del=rm.indexOf('delete from auth.users where id = any(ids)');
  assert.ok(dry>0&&notify>dry,'nothing is sent during the dry run');
  assert.ok(del>notify,'the notification is created before the accounts are deleted');
  assert.match(rm,/run db\/2026-12-16-test-ended\.sql first/);
  assert.match(rm,/notify_first constant boolean := true;/);
  assert.match(rm,/dry_run constant boolean := true;/,'the file is committed as a dry run');
  assert.match(rm,/all_but_admins constant boolean := false;/,'and never removes everyone by default');
});
test('a deleted account is signed out on the phone with a clear sentence, once',()=>{
  assert.match(app,/let bootSession=storedSession\(\);/);
  assert.match(app,/const gone=error\.code==='user_not_found'\|\|error\.code==='session_not_found';if\(gone\)\{try\{await client\.auth\.signOut\(\{scope:'local'\}\);\}catch\{\}\}/,'the refused token is removed from the phone');
  assert.match(app,/if\(gone\|\|\(had&&error\.name==='AuthSessionMissingError'\)\)goneNote\(\);/,'clear sentence, not an error');
  assert.match(app,/n\.textContent=sessionGone\(\);root\.before\(n\);/,'shown at the top of the card');
  assert.match(app,/bootSession=false;document\.getElementById\('gone-note'\)\?\.remove\(\);/,'and gone once an account opens');
  assert.match(app,/const had=bootSession;bootSession=false;/,'only for the session found when the app opened (a later sign-out says nothing)');
  assert.match(app,/clearTimeout\(bootTimer\);bootSession=false;/,'and never after a successful load');
  const vous='Si votre compte avait été créé avant le lancement public d’UPZONE, il a été supprimé : créez un nouveau compte pour continuer.';
  assert.ok(app.includes(vous));
  assert.ok(tu.includes('Si ton compte avait été créé avant le lancement public d’UPZONE, il a été supprimé : crée un nouveau compte pour continuer.'),'« tu » for visitors');
  assert.match(app,/case 'test_ended':return T\(/,'the notification also reads well in the activity list');
});
