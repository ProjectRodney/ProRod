-- Switches the test mode OFF. To run before the public release: from then on a place is entered by scanning its QR code only.
delete from private.app_settings where key='test_entry_venue';
select case when private.test_entry_venue() is null then 'Test mode is OFF.' else 'Test mode is still ON.' end as result;
