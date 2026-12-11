-- Closes the test place « Test Upzone » once the closed test is over (public release, 11 December 2026).
-- Run once in the Supabase SQL editor of the ProRod project. One transaction; safe to run again.
-- What it does:
--   1. ends every visit still open in « Test Upzone » (the testers land on the scan screen at their next opening);
--   2. revokes all its QR codes (an old link or a photo of the poster no longer lets anyone in);
--   3. marks the place inactive (kept, not deleted: history, reports and the audit log stay intact; the administrator
--      can reactivate it later and print a new QR code, for example for a store review);
--   4. makes sure the test mode and the test bots are off.
-- What it does NOT touch: accounts, profiles, photos, conversations, messages, reports, other places, settings.
-- If no place, or more than one, is named « Test Upzone », nothing is changed and the script says so.

begin;

do $$
declare v uuid; n int; visits int; codes int;
begin
  select count(*), min(id::text)::uuid into n, v from private.venues where name = 'Test Upzone';
  if n <> 1 then
    raise exception 'Nothing changed: % place(s) named « Test Upzone » (exactly one expected).', n;
  end if;
  update public.venue_sessions set ended_at = now() where venue_id = v and ended_at is null;
  get diagnostics visits = row_count;
  update private.venue_invites set revoked_at = now() where venue_id = v and revoked_at is null;
  get diagnostics codes = row_count;
  update private.venues set active = false where id = v;
  delete from private.app_settings where key = 'test_entry_venue';
  insert into private.app_settings(key, value) values ('test_bots', 'false') on conflict (key) do update set value = 'false';
  raise notice 'Test Upzone closed: % visit(s) ended, % QR code(s) revoked.', visits, codes;
end $$;

commit;

-- Check (nothing is changed here): every line should read 0 / false / OFF.
select 'Test Upzone active' as item, coalesce(bool_or(active), false)::text as value from private.venues where name = 'Test Upzone'
union all select 'visits still open in Test Upzone', count(*)::text from public.venue_sessions s
  join private.venues v on v.id = s.venue_id where v.name = 'Test Upzone' and s.ended_at is null
union all select 'valid QR codes of Test Upzone', count(*)::text from private.venue_invites i
  join private.venues v on v.id = i.venue_id where v.name = 'Test Upzone' and i.revoked_at is null and i.expires_at > now()
union all select 'test mode', case when private.test_entry_venue() is null then 'OFF' else 'ON' end
union all select 'test bots', coalesce((select value::text from private.app_settings where key = 'test_bots'), 'false');
