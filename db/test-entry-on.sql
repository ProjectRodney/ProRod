-- Switches the test mode ON: opening the app enters the place named « Test Upzone » (see db/2026-12-04-test-entry.sql).
-- Change the name below if the test place is called otherwise. The last line shows what was set.
insert into private.app_settings(key,value)
select 'test_entry_venue', to_jsonb(v.id::text) from private.venues v where v.name='Test Upzone' and v.active limit 1
on conflict (key) do update set value=excluded.value;
select case when private.test_entry_venue() is null then 'Test mode is OFF: no active place named « Test Upzone », or simulation is off.'
            else 'Test mode is ON for: '||(select name from private.venues where id=private.test_entry_venue()) end as result;
