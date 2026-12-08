// Public contact address chosen by the operator (7 Dec. 2026), put on the legal pages with DZOFT's OK (8 Dec. 2026).
const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const pages=['cgu','confidentialite','protection-des-mineurs','supprimer-mon-compte'];
test('every legal page gives the contact address, in French and English, as a mail link',()=>{
  for(const p of pages){const s=fs.readFileSync(`public/${p}.html`,'utf8');
    assert.ok((s.match(/<a href="mailto:upzoneparis@gmail\.com">upzoneparis@gmail\.com<\/a>/g)||[]).length>=2,p);
    assert.ok(!/\[(adresse de )?contact (à compléter|address to be completed|to be completed)\]/.test(s),p+': placeholder left');}
});
