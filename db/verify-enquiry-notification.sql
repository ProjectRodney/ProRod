-- Checks for db/2026-12-01-enquiry-notification.sql. Transaction-only fixtures; everything is rolled back.
-- Expected last line: PASS: enquiry notification …
begin;
insert into auth.users(id,email,email_confirmed_at,is_anonymous) values
('00000000-0000-4000-8000-00000000e001','en-member@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000e002','en-pro@example.invalid',now(),false);
insert into public.profiles(user_id,display_name,birth_date,locale,bio,avatar_path,rules_accepted_at,account_type) values
('00000000-0000-4000-8000-00000000e001','Membre','1995-01-01','fr','Bonjour.','u/e1/a.jpg',now(),'personal'),
('00000000-0000-4000-8000-00000000e002','Studio','1990-01-01','fr','Coupes.','u/e2/a.jpg',now(),'pro');
insert into private.venues(id,name,category,duration_minutes,active) values
('00000000-0000-4000-8000-00000000e100','Lieu de test','pub',180,true);
insert into private.venue_invites(id,venue_id,token_hash,expires_at,duration_minutes) values
('00000000-0000-4000-8000-00000000e200','00000000-0000-4000-8000-00000000e100',encode(extensions.digest('ENQTOKEN','sha256'),'hex'),now()+interval '10 days',180);
insert into public.venue_sessions(user_id,venue_id,invite_id,venue_name,expires_at) values
('00000000-0000-4000-8000-00000000e001','00000000-0000-4000-8000-00000000e100','00000000-0000-4000-8000-00000000e200','Lieu de test',now()+interval '60 minutes'),
('00000000-0000-4000-8000-00000000e002','00000000-0000-4000-8000-00000000e100','00000000-0000-4000-8000-00000000e200','Lieu de test',now()+interval '60 minutes');
insert into public.pro_profiles(user_id,business_name,category,pitch,status)
values('00000000-0000-4000-8000-00000000e002','Studio','hair','Coupes et tresses à domicile.','approved');

-- 1. The groups.
do $$ begin
  if private.push_group('enquiry_received')<>'messages' then raise exception 'TEST: an enquiry must be in the messages group, not %', private.push_group('enquiry_received'); end if;
  if private.push_group('introduction_received')<>'meet' then raise exception 'TEST: a hello must stay in the meet group'; end if;
end $$;

-- 2. A client enquiry notifies the professional with its own kind, never « a hello ».
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000e001","role":"authenticated"}',true);
do $$ begin perform public.send_enquiry('00000000-0000-4000-8000-00000000e002','Bonjour, quels sont vos horaires ?',null); end $$;
reset role;
do $$ declare n public.notifications; begin
  select * into n from public.notifications where user_id='00000000-0000-4000-8000-00000000e002' order by created_at desc limit 1;
  if n.kind<>'enquiry_received' then raise exception 'TEST: wrong kind for an enquiry: %', n.kind; end if;
  if coalesce(n.payload->>'enquiry','')<>'true' then raise exception 'TEST: the payload no longer says it is an enquiry'; end if;
  if (n.payload->>'from') is null then raise exception 'TEST: the sender name is missing'; end if;
  if exists(select 1 from public.notifications where user_id='00000000-0000-4000-8000-00000000e002' and kind='introduction_received')
    then raise exception 'TEST: a professional was told they received a hello'; end if;
end $$;

-- 3. A professional who switches off « Rencontres » still receives client enquiries.
do $$ declare before int; begin
  insert into private.notification_mutes(user_id,grp) values('00000000-0000-4000-8000-00000000e002','meet') on conflict do nothing;
  select count(*) into before from public.notifications where user_id='00000000-0000-4000-8000-00000000e002';
  set local role authenticated;
  perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000e001","role":"authenticated"}',true);
  perform public.send_enquiry('00000000-0000-4000-8000-00000000e002','Deuxième demande, même lieu.',null);
  reset role;
  if (select count(*) from public.notifications where user_id='00000000-0000-4000-8000-00000000e002')<>before+1
    then raise exception 'TEST: the enquiry did not reach a professional who switched off « Rencontres »'; end if;
end $$;

-- 4. The allowed list of kinds accepts the new one and still refuses anything invented.
do $$ begin
  begin
    insert into public.notifications(user_id,kind) values('00000000-0000-4000-8000-00000000e002','not_a_real_kind');
    raise exception 'TEST: any kind is accepted';
  exception when check_violation then null; end;
end $$;

-- 5. A real « bonjour » between two people is unchanged.
do $$ begin
  if private.push_group('reply_received')<>'meet' or private.push_group('message_received')<>'messages' then raise exception 'TEST: the other groups moved'; end if;
end $$;

select 'PASS: enquiry notification (own kind, messages group, reaches a pro who muted Rencontres, list of kinds, nothing else moved)' as result;
rollback;
