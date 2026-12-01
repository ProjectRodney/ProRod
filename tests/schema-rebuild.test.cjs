// The repository must be able to rebuild the database on its own (it is meant to be handed to the client).
// Found on 1 December 2026: public.profiles.gender was written by db/functions.sql but created by no schema file,
// so a database built from this repository had no such column and saving a profile failed.
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');const path=require('node:path');

const schemaFiles=fs.readdirSync('db').filter(f=>f.endsWith('.sql')&&f!=='functions.sql'&&!f.startsWith('verify-')).map(f=>path.join('db',f));
const strip=s=>s.split('\n').filter(l=>!l.trim().startsWith('--')).join('\n');
const schema=strip(schemaFiles.map(f=>fs.readFileSync(f,'utf8')).join('\n'));
const fn=strip(fs.readFileSync('db/functions.sql','utf8'));

// Splits « a int, b text default f(x,y), c date » on the commas that are not inside brackets.
function topLevel(list){const out=[];let depth=0,cur='';
  for(const ch of list){ if(ch==='(')depth++; else if(ch===')')depth--;
    if(ch===','&&depth===0){out.push(cur);cur='';} else cur+=ch; }
  out.push(cur); return out.map(s=>s.trim()).filter(Boolean);}

function createdColumns(table){
  const out=new Set(); const esc=table.replace('.','\\.');
  for(const m of schema.matchAll(new RegExp('create table (?:if not exists )?'+esc+'\\s*\\(([\\s\\S]*?)\\n\\);','gi')))
    for(const part of topLevel(m[1])){
      if(/^(primary key|unique|check|constraint|foreign key|exclude)\b/i.test(part)) continue;
      const c=part.match(/^([a-z_][a-z_0-9]*)\s+\S/i); if(c) out.add(c[1]);
    }
  for(const a of schema.matchAll(new RegExp('alter table (?:if exists )?'+esc+'[\\s\\S]{0,120}?add column (?:if not exists )?([a-z_][a-z_0-9]*)','gi'))) out.add(a[1]);
  return out;
}
function writtenColumns(table){
  const out=new Set(); const esc=table.replace('.','\\.');
  for(const m of fn.matchAll(new RegExp('update '+esc+' set ([\\s\\S]*?)(?:\\s+where\\s|\\s+returning\\s|;)','gi')))
    for(const part of topLevel(m[1])){ const c=part.match(/^([a-z_][a-z_0-9]*)\s*=/i); if(c) out.add(c[1]); }
  for(const m of fn.matchAll(new RegExp('insert into '+esc+'\\s*\\(([^)]*)\\)','gi')))
    for(const c of topLevel(m[1])) if(/^[a-z_][a-z_0-9]*$/.test(c)) out.add(c);
  return out;
}

for(const table of ['public.profiles','public.pro_profiles','public.venue_sessions','public.notifications','public.passes','public.enquiries']){
  test(`every column the functions write on ${table} is created by the schema files`,()=>{
    const created=createdColumns(table), written=writtenColumns(table);
    assert.ok(created.size>0,`${table} is not created by any schema file`);
    const missing=[...written].filter(c=>!created.has(c));
    assert.deepEqual(missing,[],`${table}: « ${missing.join(', ')} » written by db/functions.sql but created by no schema file — a database rebuilt from this repository would not have it`);
  });
}

test('gender is created by the schema and by a dated migration, with the values the server enforces',()=>{
  assert.match(fs.readFileSync('db/accounts-and-venues.sql','utf8'),/gender text check \(gender is null or gender in \('woman','man','non_binary','another_identity','prefer_not_to_say'\)\)/,'fresh install');
  const mig=fs.readFileSync('db/2026-12-01-gender-column.sql','utf8');
  assert.match(mig,/alter table public\.profiles add column if not exists gender text;/,'existing databases');
  assert.match(mig,/profiles_gender_check/);
  assert.ok(!/drop column|delete from public\.profiles/.test(mig),'the migration never drops anything');
  for(const m of fn.matchAll(/p_gender not in \(([^)]*)\)/g))
    assert.equal(m[1].replace(/\s/g,''),"'woman','man','non_binary','another_identity','prefer_not_to_say'",'schema and server agree on the values');
});
