// Automatic pause after several reports, reporter reliability, report history (8 December 2026, operator's decision).
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const mig=fs.readFileSync('db/2026-12-08-report-pause.sql','utf8');
const verify=fs.readFileSync('db/verify-report-pause.sql','utf8');
const app=fs.readFileSync('src/account.js','utf8');
const tu=fs.readFileSync('src/tu.js','utf8');
const admin=fs.readFileSync('src/admin.js','utf8');
const push=fs.readFileSync('supabase/functions/send-push/index.ts','utf8');

test('the pause needs several DIFFERENT people, in the same place, within 12 hours',()=>{
  assert.match(mig,/count\(distinct r\.reporter_id\)[\s\S]{0,200}r\.venue_id=new\.venue_id[\s\S]{0,120}interval '12 hours'/);
  assert.match(mig,/if n is null or n < 2 then return 3; end if;/,'never fewer than 2 people, default 3');
  assert.match(mig,/return least\(n, 10\)/);
  assert.match(mig,/values \('report_pause_threshold','3'\) on conflict \(key\) do nothing/,'3 by default, an existing choice is kept');
  assert.match(mig,/now\(\)\+interval '12 hours'/,'12 hours at most');
});
test('a pause is never a suspension and stays in its place',()=>{
  const trig=mig.slice(mig.indexOf('function private.after_report'),mig.indexOf('drop trigger if exists report_pause'));
  assert.ok(!/account_restrictions|venue_sessions|ended_at/.test(trig),'the account and the visit are untouched');
  assert.match(mig,/and not private\.is_paused\(s\.user_id, mine\.venue_id\)/,'only the list of that place');
  assert.match(mig,/raise exception 'visit_paused'/,'no hello in that place');
});
test('reporters whose reports are often dismissed do not count, but are still recorded',()=>{
  assert.match(mig,/select d >= 2 and d\*2 >= n/);
  assert.match(mig,/and not private\.unreliable_reporter\(r\.reporter_id\)/);
  assert.ok(!/delete from public\.reports/.test(mig));
});
test('no message is read: only the number of reports counts',()=>{
  const trig=mig.slice(mig.indexOf('function private.after_report'),mig.indexOf('drop trigger if exists report_pause'));
  assert.ok(!/messages|details|body/.test(trig));
});
test('only the administrator sees the history and lifts a pause; the lift is logged and the person told',()=>{
  assert.match(mig,/function private\.admin_lift_pause[\s\S]{0,120}private\.require_admin\(\)/);
  assert.match(mig,/log_admin\(uid,'pause_lifted'/);
  assert.match(mig,/notify\(p_user,'visit_resumed'/);
  assert.match(mig,/revoke all on private\.report_pauses from public, anon, authenticated/);
  assert.match(mig,/'reporter_history',private\.report_history\(r\.reporter_id\)/);
  assert.match(mig,/'reported_history',private\.report_history\(r\.reported_id\)/);
  assert.match(mig,/revoke all on function public\.admin_lift_pause\(uuid\) from public, anon/);
});
test('the database check covers each rule',()=>{
  for(const s of ['two reports paused','unreliable reporter made','three reports did not pause','the pause reached another place','a pause suspended the account','a paused person said hello','a member lifted a pause','X not back in the list','an expired pause still applies','old reports were counted','threshold 1 accepted'])
    assert.ok(verify.includes(s),s);
  assert.match(verify,/raise exception 'ALL_CHECKS_PASSED';[\s\S]*if sqlerrm<>'ALL_CHECKS_PASSED' then raise; end if;/,'every fixture is cancelled');
  assert.ok(!/create (temporary |temp )?(table|schema|function)/i.test(verify),'no object created: the Supabase SQL editor did not find them');
});
test('the person is told in neutral words, with « tu » for personal accounts',()=>{
  assert.ok(app.includes("case 'visit_paused'")&&app.includes("case 'visit_resumed'"));
  assert.ok(app.includes('Ce n’est pas une suspension de votre compte.'));
  assert.ok(tu.includes('Ce n’est pas une suspension de ton compte.'));
  assert.ok(app.includes("visit_paused:['After several reports"));
  assert.ok(tu.includes('tu ne peux pas dire bonjour dans ce lieu pour le moment'));
  assert.ok(push.includes('visit_paused: ["Information importante sur ta visite."'),'nothing about reports on the lock screen');
});
test('the admin portal shows both histories, the pause and the button to put the person back',()=>{
  assert.match(admin,/\$\{pauseLine\(x\)\}\$\{historyLines\(x\)\}/);
  assert.match(admin,/data-action="lift-pause"/);
  assert.match(admin,/rpc\('admin_lift_pause',\{p_user:t\.dataset\.id\}\)/);
  assert.match(admin,/if\(!confirm\(tx\('Remettre cette personne/,'asks before putting back');
  assert.ok(admin.includes("['Remettre dans la liste','Put back in the list']"),'English');
});
