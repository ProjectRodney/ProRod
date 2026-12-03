// Test mode (4 December 2026): opening the app enters the test place while the operator's server switch is on.
// In production the switch is off and a place is entered by scanning its QR code only.
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const strip=s=>s.split('\n').filter(l=>!l.trim().startsWith('--')).join('\n');
const mig=strip(fs.readFileSync('db/2026-12-04-test-entry.sql','utf8'));
const verify=fs.readFileSync('db/verify-test-entry.sql','utf8');
const app=fs.readFileSync('src/account.js','utf8');

test('the migration does not switch the mode on, and nothing about the test place is in the repository',()=>{
  assert.ok(!/insert into private\.app_settings/.test(mig),'the setting is only written by db/test-entry-on.sql');
  assert.match(fs.readFileSync('db/test-entry-on.sql','utf8'),/select 'test_entry_venue', to_jsonb\(v\.id::text\) from private\.venues v where v\.name='Test Upzone' and v\.active/);
  assert.match(fs.readFileSync('db/test-entry-off.sql','utf8'),/delete from private\.app_settings where key='test_entry_venue';/);
  for(const f of ['src/account.js','src/public-config.js','public/account.html'])assert.ok(!/test_entry_venue/.test(fs.readFileSync(f,'utf8')),'no place id in '+f);
  assert.ok(!/[?&]venue=[A-Za-z0-9_-]{20,}/.test(app),'no QR token in the app');
});
test('three locks on the server: the setting, simulation, and who may be entered',()=>{
  assert.match(mig,/if v is null or \(private\.setting\('simulation'\)\)::boolean is distinct from true then return null; end if;/,'off without the setting, and off as soon as payments are real');
  assert.match(mig,/declare uid uuid := private\.require_person\(\); vid uuid := private\.test_entry_venue\(\)/,'refuses event accounts and suspended accounts like everywhere else');
  assert.match(mig,/not private\.profile_complete\(me\) or me\.account_type is distinct from 'personal'/,'personal accounts with a completed profile only');
  assert.match(mig,/if mine\.id is not null then return jsonb_build_object\('entered',false,'reason','already_in_a_place'\)/,'never takes someone out of a place');
  assert.match(mig,/from private\.venue_invites where venue_id=vid and revoked_at is null and expires_at>now\(\)/,'only through a valid QR code of the place');
  assert.match(mig,/'venue_pass',true,0,mine\.expires_at/,'the pass is simulated, 0 €, for this visit');
  assert.match(mig,/'test_entry',private\.test_entry_venue\(\) is not null\)/,'the app is told yes or no, never the place');
  assert.match(mig,/revoke all on function private\.test_entry_venue\(\), private\.test_enter\(\), public\.test_enter\(\) from public, anon, authenticated;/);
});
test('the app asks only when the server says the mode is on, and never blocks the opening',()=>{
  assert.match(app,/async function testEntry\(\)\{if\(!settings\.test_entry\|\|live\(\)\|\|accountType!=='personal'\|\|!complete\(profile\)\|\|invite\|\|recovery\)return;/);
  assert.match(app,/Promise\.race\(\[rpc\('test_enter'\),new Promise\(done=>setTimeout\(\(\)=>done\(null\),5000\)\)\]\)/,'five seconds at most');
  assert.match(app,/if\(r\?\.entered&&r\.session\)session=r\.session;\}catch\{\}\}/,'a refusal leaves the scanner as before');
  assert.match(app,/session=q\.data;await testEntry\(\);/,'before the first screen is chosen');
});
test('the checks cover every lock',()=>{
  for(const n of ['TEST: on without the setting','TEST: the place id is given to the app','TEST: entered twice','TEST: not entered through a QR code of the place','TEST: wrong length of visit','TEST: expected one simulated pass','TEST: taken out of a real place','TEST: a professional account was entered','TEST: an account with no profile was entered','TEST: a suspended account was entered','TEST: entered without a valid QR code','TEST: entered a closed place','TEST: still on with real payments','TEST: a wrong setting did not switch it off'])
    assert.ok(verify.includes(n),n);
  assert.ok(!/pg_temp|create temp/i.test(verify));assert.match(verify,/rollback;\s*$/);
});
