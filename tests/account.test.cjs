const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
test('built account client parses and is included in offline shell',()=>{
  new vm.Script(fs.readFileSync('public/account.bundle.js','utf8'));
  assert.match(fs.readFileSync('public/sw.js','utf8'),/account\.bundle\.js/);
  assert.equal(JSON.parse(fs.readFileSync('public/manifest.webmanifest')).start_url,'./account.html');
});
test('all local account assets exist and no secret key is in public configuration',()=>{
  const page=fs.readFileSync('public/account.html','utf8');
  for(const match of page.matchAll(/(?:src|href)="\.\/([^"#?]+)"/g))assert.ok(fs.existsSync('public/'+match[1]),match[1]);
  const config=fs.readFileSync('src/public-config.js','utf8');
  assert.match(config,/sb_publishable_/);
  assert.doesNotMatch(config,/sb_secret_|service_role/);
});
test('settings and help views exist in both languages and account deletion goes through the server',()=>{
  const source=fs.readFileSync('src/account.js','utf8');
  for(const needle of ['function settingsView','function helpView','data-view="help"','data-view="settings"',"rpc('delete_account')",'Aide et sécurité','Help & safety','Supprimer mon compte','Delete my account','112'])assert.ok(source.includes(needle),needle);
  assert.ok(source.includes("p_birth_date:profile.birth_date"),'settings must not change the birth date');
});
test('QR scanning uses the rear camera only to read a venue invitation, explains it, and never asks for a selfie',()=>{
  const source=fs.readFileSync('src/account.js','utf8');
  for(const needle of ['data-action="scan"',"facingMode:{ideal:'environment'}",'getTracks().forEach(t=>t.stop())','Aucune photo n’est prise ni conservée','No photo is taken or stored',"searchParams.get('venue')"])assert.ok(source.includes(needle),needle);
  assert.doesNotMatch(source,/capture="user"|facingMode:\s*['"]user/);
  const scanner=source.slice(source.indexOf('async function startScan'),source.indexOf('function render('));
  assert.doesNotMatch(scanner,/toDataURL|toBlob|\.upload\(|from\('avatars'\)/,'no camera frame is exported');
});
test('profile onboarding requires name, photo, date of birth and bio, and photos go to the private avatars bucket',()=>{
  const source=fs.readFileSync('src/account.js','utf8');
  for(const needle of ['function complete(p)','p.bio&&p.avatar_path','class="photo-input" id="photo" name="photo" type="file" accept="image/*"','<textarea id="bio" name="bio" required','p_bio:values.bio','p_avatar_path:path',"from('avatars').upload","createSignedUrl(profile.avatar_path",'function age(date)'])assert.ok(source.includes(needle),needle);
  assert.doesNotMatch(source,/capture="user"/);
});
test('venue discovery is server-scoped and only reachable from a live session',()=>{
  const source=fs.readFileSync('src/account.js','utf8');
  for(const needle of ["rpc('venue_members')",'function peopleView','function personView','data-action="people"','createSignedUrl(m.avatar_path,900)'])assert.ok(source.includes(needle),needle);
  assert.doesNotMatch(source,/from\('profiles'\)\.select\('\*'\)\.neq|birth_date[^,]*other/,'no client-side listing of other profiles');
});
test('conversations are consent-gated and every screen exposes end, block and report',()=>{
  const source=fs.readFileSync('src/account.js','utf8');
  for(const needle of ["rpc('send_introduction'","rpc('respond_introduction'","rpc('my_inbox')","rpc('conversation_messages'","rpc('send_message'","rpc('end_conversation'","rpc('block_member'","rpc('report_member'",'This person is not obliged to respond','Cette personne n’est pas obligée de répondre','data-action="block"','data-action="report"','data-action="close"'])assert.ok(source.includes(needle),needle);
  assert.doesNotMatch(source,/from\('(messages|conversations|introductions|reports|blocks)'\)/,'no direct table access from the client');
});
test('notifications are fetched through the server and rendered without message contents',()=>{
  const source=fs.readFileSync('src/account.js','utf8');
  for(const needle of ["rpc('my_notifications',{p_mark_read:false})","rpc('my_notifications',{p_mark_read:true})",'function notifText','introduction_received','reply_received','report_handled'])assert.ok(source.includes(needle),needle);
  assert.doesNotMatch(source.slice(source.indexOf('function notifText'),source.indexOf('function notifFeed')),/\.body|\.message\b/,'notification texts never include message bodies');
});
test('meeting prompt needs two yes, auto-dismisses after five seconds and never repeats after a no; data export exists',()=>{
  const source=fs.readFileSync('src/account.js','utf8');
  for(const needle of ["rpc('meeting_answer'",'function meetingBlock','meetingDismissed[id]=true','let left=5',"rpc('my_data_export')",'Download my data'])assert.ok(source.includes(needle),needle);
  assert.ok(source.includes("if(m.my_answer===true)return"),'a yes is shown as a proposal, never as an agreement');
});
test('private auth/API calls and token-bearing assets bypass the offline cache',()=>{
  const handlers={};
  vm.runInNewContext(fs.readFileSync('public/sw.js','utf8'),{URL,self:{registration:{scope:'https://test.example/'},location:{origin:'https://test.example'},addEventListener:(name,fn)=>handlers[name]=fn}});
  for(const url of ['https://blqcmpqctetmjqsfdvsq.supabase.co/auth/v1/user','https://test.example/account.bundle.js?access_token=secret','https://test.example/rest/v1/profiles']){
    let called=false;handlers.fetch({request:{url,method:'GET',mode:'cors'},respondWith(){called=true;}});assert.equal(called,false);
  }
});

test('administration page: separate bundle, admin role from app_metadata only, no offline caching, no private fields',()=>{
  new vm.Script(fs.readFileSync('public/admin.bundle.js','utf8'));
  const page=fs.readFileSync('public/admin.html','utf8');
  assert.match(page,/noindex/);
  for(const match of page.matchAll(/(?:src|href)="\.\/([^"#?]+)"/g))assert.ok(fs.existsSync('public/'+match[1]),match[1]);
  assert.doesNotMatch(fs.readFileSync('public/sw.js','utf8'),/admin/,'admin assets are never cached offline');
  const source=fs.readFileSync('src/admin.js','utf8');
  for(const needle of ["rpc('is_admin')","rpc('admin_create_invite'","rpc('admin_decide_report'","rpc('admin_restrict'","rpc('admin_audit'"])assert.ok(source.includes(needle),needle);
  assert.doesNotMatch(source,/user_metadata|birth_date|email_confirmed/,'no client-side role or private data');
});

test('an address is confirmed by the link or by the code from the email, and only then signed in',()=>{
  const fs=require('node:fs');const app=fs.readFileSync('src/account.js','utf8');
  assert.ok(app.includes("client.auth.verifyOtp({email:confirmEmail,token:String(values.emailCode||'').trim(),type:'email'})"),'the code is checked by the server, never in the app');
  assert.ok(app.includes("if(result.error.code==='email_not_confirmed'){setConfirmEmail(values.email)"),'an unconfirmed address is led to the code screen, not signed in');
  assert.ok(fs.readFileSync('supabase/templates/confirm-signup.html','utf8').includes('{{ .Token }}'),'the email carries the code');
  for(const f of ['confirm-signup.html','reset-password.html'])assert.doesNotMatch(fs.readFileSync('supabase/templates/'+f,'utf8'),/anziak/i);
});

test('a profile photo is accepted whatever its size or declared format; only an unreadable file is refused, with its own message',()=>{
  const fs=require('node:fs');const app=fs.readFileSync('src/account.js','utf8');
  const prep=app.split('async function prepareImage(file){')[1].split('let lastPhotoBlob')[0];
  // The declared type is only quoted in the short diagnostic code; it never decides.
  assert.doesNotMatch(prep.replace('`t=${file.type||\'-\'}`',''),/file\.type/,'the declared type no longer decides');
  assert.doesNotMatch(prep,/12\*1024\*1024/,'no 12 MB limit: the photo is reduced on the phone anyway');
  assert.ok(prep.includes('decodeViaImg(mem)'),'second way of reading the photo, from the in-memory copy');
  assert.ok(app.includes("photo_unreadable:['This photo could not be read."),'a clear message when a file cannot be read');
  assert.ok(app.includes("typing()||pendingPhoto||document.querySelector('form[data-form=\"profile\"]')"),'no self-reload while a profile is being filled in');
});

test('the QR scanner keeps its camera picture when the screen is redrawn (it went black in the phone app)',()=>{
  const s=fs.readFileSync('src/account.js','utf8');
  assert.match(s,/function keepScan\(\)\{if\(view!=='scan'\|\|!scanStream\)return;const video=document\.getElementById\('scan-video'\)[^}]*video\.srcObject=scanStream;video\.play\(\)/,'a redraw puts the live camera on the new video');
  assert.match(s,/clock\(\);keepScan\(\);\}/,'after every redraw');
  assert.match(s,/const tick=async\(\)=>\{if\(view!=='scan'\|\|!scanStream\)return;const video=document\.getElementById\('scan-video'\),status=document\.getElementById\('scan-status'\);/,'the scan loop reads the video that is on screen now, not the one it started with');
  assert.match(s,/window\.addEventListener\('upzone-notif',\(\)=>\{syncDevice\(\);if\(!loading&&!typing\(\)&&view!=='scan'\)render\(\);\}\);/,'the phone app reporting its notification state does not redraw the scanner');
  assert.match(s,/function stopScan\(\)\{if\(scanTimer\)\{clearTimeout\(scanTimer\);scanTimer=null;\}if\(scanStream\)\{scanStream\.getTracks\(\)\.forEach\(t=>t\.stop\(\)\);scanStream=null;\}/,'leaving the scanner still switches the camera off');
});
