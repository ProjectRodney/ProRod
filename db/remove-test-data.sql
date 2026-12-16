-- UPZONE: remove test places and test accounts now that the app is public (written 16 December 2026).
-- Run in the Supabase SQL editor of the ProRod project, AFTER db/list-test-data.sql and after deciding, with the
-- operator, which accounts and places are tests. One block, all or nothing.
--
-- HOW TO USE
--   1. Fill in the two lists below (e-mails and place names exactly as db/list-test-data.sql shows them).
--      Never commit the filled-in file: e-mail addresses stay out of Git (public repository).
--   2. Run it as is: dry_run = true says what WOULD be removed (as an error message, the only thing the Supabase editor
--      always shows) and changes nothing.
--   3. Read the messages. If they are right, set dry_run := false and run it again.
--
-- WHAT IS REMOVED
--   • The fictional pilot members (e-mail ending « .test@example.invalid ») are always included.
--   • Each listed account (or, with all_but_admins, every account except the administrators), exactly as « Delete my account » in the app does (delete from auth.users): profile,
--     visits, introductions, conversations and messages, reports made or received, notifications, devices.
--   • Each listed place with everything that happened there: visits, conversations, messages, reports, passes,
--     QR codes, announcements, requests to professionals. Other places are not touched.
--   • The test robots job and the test mode settings.
--   • Before that, each removed account gets the notification « the test is over » (notify_first).
-- WHAT IS KEPT: the administrator log (private.admin_actions) and feedback (author set to empty).
-- REFUSED (nothing changes): an e-mail or place not found, an administrator account, a place with a real purchase,
--   a place where a member who is NOT being removed still has a visit in progress.
-- AFTER: photos are files, not database rows: delete the folders listed in the messages in Supabase → Storage →
--   avatars → u/ (one folder per removed account).

do $$
declare
  dry_run constant boolean := true;   -- set to false only after reading the dry-run messages
  -- Sends the notification « the test is over » to each removed account just before it is deleted (needs
  -- db/2026-12-16-test-ended.sql and the redeployed send-push). Only phones or browsers with notifications allowed show it.
  notify_first constant boolean := true;
  emails  constant text[] := array[
    -- 'someone@example.com',
    ''
  ];
  -- Remove EVERY account that is not an administrator (keeps only the admins). Leave the e-mail list empty then.
  -- With a date, only accounts created before it (e.g. '2026-12-11', the public release) are removed.
  all_but_admins constant boolean := false;
  created_before constant timestamptz := null;   -- e.g. '2026-12-11'
  places  constant text[] := array[
    -- 'Test Upzone',
    ''
  ];
  e text; p text; ids uuid[]; vids uuid[]; n int; bad text;
begin
  -- accounts
  select coalesce(array_agg(id), '{}') into ids from auth.users
   where email like '%.test@example.invalid' or lower(email) = any (select lower(x) from unnest(emails) x where x <> '')
      or (all_but_admins and coalesce(raw_app_meta_data->>'prod_admin','') <> 'true' and (created_before is null or created_at < created_before));
  if all_but_admins and not exists (select 1 from auth.users where coalesce(raw_app_meta_data->>'prod_admin','') = 'true') then
    raise exception 'Nothing changed: no administrator account found, refusing to remove everyone';
  end if;
  foreach e in array emails loop
    if e <> '' and not exists (select 1 from auth.users where lower(email) = lower(e)) then
      raise exception 'Nothing changed: no account with the e-mail %', e;
    end if;
  end loop;
  select string_agg(email, ', ') into bad from auth.users where id = any(ids) and coalesce(raw_app_meta_data->>'prod_admin','') = 'true';
  if bad is not null then raise exception 'Nothing changed: administrator account(s) in the list: %', bad; end if;

  -- places
  select coalesce(array_agg(id), '{}') into vids from private.venues where name = any(places);
  foreach p in array places loop
    if p <> '' and (select count(*) from private.venues where name = p) <> 1 then
      raise exception 'Nothing changed: % place(s) named « % » (exactly one expected)', (select count(*) from private.venues where name = p), p;
    end if;
  end loop;
  if exists (select 1 from public.purchases where venue_id = any(vids)) then
    raise exception 'Nothing changed: a listed place has a real purchase';
  end if;
  select string_agg(distinct coalesce(u.email, u.phone, u.id::text), ', ') into bad from public.venue_sessions s join auth.users u on u.id = s.user_id
   where s.venue_id = any(vids) and s.ended_at is null and s.expires_at > now() and not (s.user_id = any(ids));
  if bad is not null then raise exception 'Nothing changed: still inside a listed place and not in the list: %', bad; end if;

  -- what will go
  for e in select coalesce(u.email, u.phone, u.id::text) || ' · ' || coalesce(pr.display_name, '(no profile)') || ' · photos: u/' || u.id || '/'
           from auth.users u left join public.profiles pr on pr.user_id = u.id where u.id = any(ids) order by 1 loop
    raise notice 'Account: %', e;
  end loop;
  for p in select name || ' · ' || (select count(*) from public.venue_sessions s where s.venue_id = v.id) || ' visit(s)' from private.venues v where v.id = any(vids) loop
    raise notice 'Place: %', p;
  end loop;
  if notify_first and not exists (select 1 from pg_constraint where conname = 'notifications_kind_check'
       and pg_get_constraintdef(oid) like '%test_ended%') then
    raise exception 'Nothing changed: run db/2026-12-16-test-ended.sql first (or set notify_first := false)';
  end if;
  if notify_first then
    raise notice '% of the removed accounts can receive the notification (notifications allowed on a phone or browser).',
      (select count(distinct x) from (select user_id x from public.push_subscriptions where user_id = any(ids)
         union select user_id from public.app_devices where user_id = any(ids)) s);
  end if;
  raise notice '% account(s), % place(s). Kept: % administrator(s), % other account(s).', cardinality(ids), cardinality(vids),
    (select count(*) from auth.users where coalesce(raw_app_meta_data->>'prod_admin','') = 'true'),
    (select count(*) from auth.users where not (id = any(ids)) and coalesce(raw_app_meta_data->>'prod_admin','') <> 'true');
  if dry_run then
    -- The Supabase SQL editor hides notices: the dry run reports through an error message, which it always shows.
    -- An error also guarantees that nothing at all is changed.
    raise exception using message = format(
      'DRY RUN, nothing changed. Would remove %s account(s) and %s place(s)%s. Would keep %s administrator(s) and %s other account(s).%s Set dry_run := false to remove.',
      cardinality(ids), cardinality(vids),
      coalesce(' (' || (select string_agg(name, ', ') from private.venues where id = any(vids)) || ')', ''),
      (select count(*) from auth.users where coalesce(raw_app_meta_data->>'prod_admin','') = 'true'),
      (select count(*) from auth.users where not (id = any(ids)) and coalesce(raw_app_meta_data->>'prod_admin','') <> 'true'),
      case when notify_first then format(' %s of them can receive the notification « test over ».',
        (select count(distinct x) from (select user_id x from public.push_subscriptions where user_id = any(ids)
           union select user_id from public.app_devices where user_id = any(ids)) s)) else '' end);
  end if;

  -- « the test is over »: the push request is queued with this transaction and leaves once it is committed; it carries
  -- everything it needs, so deleting the accounts right after does not stop it.
  if notify_first then
    perform private.notify(u, 'test_ended', '{}'::jsonb, null) from unnest(ids) u;
  end if;

  -- robots and test mode off
  perform cron.unschedule(jobname) from cron.job where jobname = 'anziak-test-bots';
  insert into private.app_settings(key, value) values ('test_bots', 'false') on conflict (key) do update set value = 'false';
  delete from private.app_settings where key = 'test_entry_venue';

  -- places first (their visits hold the introductions and conversations), then accounts
  delete from public.reports where venue_id = any(vids);
  delete from public.passes where venue_id = any(vids);
  delete from public.enquiries where venue_id = any(vids);
  delete from public.venue_sessions where venue_id = any(vids);
  delete from public.introductions where venue_id = any(vids);
  delete from public.conversations where venue_id = any(vids);
  delete from private.venue_invites where venue_id = any(vids);
  delete from private.venues where id = any(vids);
  get diagnostics n = row_count;
  raise notice 'Removed % place(s).', n;

  delete from auth.users where id = any(ids);
  get diagnostics n = row_count;
  raise notice 'Removed % account(s). Now delete their photo folders in Storage (listed above).', n;
end $$;

-- What is left (shown in the editor after a real run; read only).
select 'accounts left' as item, count(*)::text as value from auth.users
union all select 'administrators among them', count(*)::text from auth.users where coalesce(raw_app_meta_data->>'prod_admin','') = 'true'
union all select 'places left', coalesce(string_agg(name, ', '), '(none)') from private.venues
union all select '« test over » notifications sent to a phone or browser', count(*)::text from private.push_log where kind = 'test_ended';
