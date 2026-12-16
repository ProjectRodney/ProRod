// Opening the app before the phone's network is ready (1 December 2026, reported by DZOFT): the member is still signed
// in, so the app must never paint the signed-out welcome screen there.
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const app=fs.readFileSync('src/account.js','utf8');
const tu=fs.readFileSync('src/tu.js','utf8');

test('a network error never wipes the session: it waits and tries again',()=>{
  assert.match(app,/if\(error\)\{if\(error\.name==='AuthRetryableFetchError'&&storedSession\(\)\)\{if\(!user\)waitingView\(\);bootRetry\(\);return;\}user=null;/,
    'a retryable error returns before user/profile/session are cleared');
  assert.match(app,/function bootRetry\(\)\{clearTimeout\(bootTimer\);if\(bootTries>=6\)return;/,'tries again, and stops after six tries');
  assert.match(app,/Math\.min\(8000,600\*2\*\*bootTries\)/,'waits longer between tries, up to 8 s');
  assert.match(app,/window\.addEventListener\('online',\(\)=>\{if\(storedSession\(\)&&!user\)\{bootTries=0;load\(\)/,'comes back as soon as the phone is online');
  assert.match(app,/if\(action==='retry-load'\)\{bootTries=0;waitingView\(\);load\(\)/,'« Réessayer » tries again');
});
test('the screen says what is happening, and says the member is still signed in',()=>{
  assert.ok(app.includes("T('Waiting for the network','En attente du réseau')"),'title in both languages');
  assert.ok(app.includes("T('You are still signed in on this phone. The app is trying to reconnect.','Vous êtes toujours connecté sur ce téléphone. L’application essaie de se reconnecter.')"));
  assert.ok(tu.includes("'Vous êtes toujours connecté sur ce téléphone. L’application essaie de se reconnecter.': 'Tu es toujours connecté"),'« tu » version for personal accounts');
  for(const w of ['Commencer','premier pas'])assert.ok(!app.includes(`waitingView(){root.innerHTML=\`<h2 id="card-title">\${T('Waiting for the network','En attente du réseau')}</h2>\`+'${w}'`),'the waiting screen is not the welcome screen');
});
test('a session the server really rejects still signs the member out',()=>{
  const line=app.slice(app.indexOf('async function load(){'),app.indexOf('bootTries=0;clearTimeout(bootTimer);'));
  assert.match(line,/user=null;profile=null;session=null;[^]*?render\(\);showLinkError\(\);/,'any other error still clears the session');
  assert.match(line,/storedSession\(\)/,'and a phone with no stored session never waits: it shows the welcome screen');
  assert.match(app,/const storedSession=\(\)=>\{try\{return !!localStorage\.getItem\('prorod-auth'\);\}catch\{return false;\}\};/);
});
test('a successful load clears the retry state',()=>{
  assert.match(app,/return;\}bootTries=0;clearTimeout\(bootTimer\);/,'no timer is left running once the app has loaded');
});

test('nothing else redraws the screen while the account is being read (half-read screens flashed before the list, 5 Dec 2026)',()=>{
  const s=fs.readFileSync('src/account.js','utf8');
  assert.match(s,/let loading=0;\nasync function load\(\)\{loading\+\+;try\{return await loadNow\(\);\}finally\{loading--;\}\}/);
  assert.match(s,/addEventListener\('upzone-notif',\(\)=>\{syncDevice\(\);if\(!loading&&/,'the phone app\u2019s launch message waits');
  assert.match(s,/s\.id!==shopWait\)\{if\(!loading&&!typing\(\)&&view!=='scan'\)render\(\);return;\}/,'so does the store\u2019s answer');
});

