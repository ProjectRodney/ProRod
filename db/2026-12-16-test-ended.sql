-- UPZONE: notification « test_ended », sent by db/remove-test-data.sql to each test account just before it is deleted
-- (16 December 2026, request of DZOFT after the public release). Run once in the Supabase SQL editor of the ProRod
-- project, BEFORE db/remove-test-data.sql; safe to run again. Then redeploy the Edge Function send-push (its text for
-- this kind: « Le test UPZONE est terminé… »). Group « account »: it cannot be switched off, like any account information.
-- Only a phone or browser where the member allowed notifications receives it on the lock screen; the text is generic.
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind in (
  'account_reinstated','account_restricted','account_warned','conversation_closed','enquiry_received',
  'introduction_received','message_received','reply_received','report_handled','talent_here',
  'test_ended','visit_paused','visit_resumed'));
select 'test_ended notification installed' as result;
