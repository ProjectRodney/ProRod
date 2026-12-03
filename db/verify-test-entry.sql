-- Checks for db/2026-12-04-test-entry.sql. Transaction-only fixtures; everything is rolled back, and the project's own
-- setting is put back as it was by the rollback. Expected last line: PASS: test entry …
begin;
insert into auth.users(id,email,email_confirmed_at,is_anonymous) values
('00000000-0000-4000-8000-00000000f001','te-member@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f002','te-pro@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f003','te-new@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f004','te-susp@example.invalid',now(),false);
insert into public.profiles(user_id,display_name,birth_date,locale,bio,avatar_path,rules_accepted_at,account_type) values
('00000000-0000-4000-8000-00000000f001','Membre','1995-01-01','fr','Bonjour.','u/f1/a.jpg',now(),'personal'),
('00000000-0000-4000-8000-00000000f002','Studio','1990-01-01','fr','Coupes.','u/f2/a.jpg',now(),'pro'),
('00000000-0000-4000-8000-00000000f004','Suspendu','1990-01-01','fr','Bonjour.','u/f4/a.jpg',now(),'personal');
insert into private.account_restrictions(user_id,suspended) values('00000000-0000-4000-8000-00000000f004',true);
insert into private.venues(id,name,category,duration_minutes,active) values
('00000000-0000-4000-8000-00000000f100','Lieu de test auto','test',180,true),
('00000000-0000-4000-8000-00000000f101','Autre lieu','pub',180,true);
insert into private.venue_invites(id,venue_id,token_hash,expires_at,duration_minutes) values
('00000000-0000-4000-8000-00000000f200','00000000-0000-4000-8000-00000000f100',encode(extensions.digest('TESTENTRYTOKEN','sha256'),'hex'),now()+interval '10 days',240),
('00000000-0000-4000-8000-00000000f201','00000000-0000-4000-8000-00000000f101',encode(extensions.digest('OTHERPLACETOKEN','sha256'),'hex'),now()+interval '10 days',60);
insert into private.app_settings(key,value) values('simulation','true') on conflict (key) do update set value='true';
delete from private.app_settings where key='test_entry_venue';

-- 1. Off by default: the app is told so, and nobody is entered.
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f001","role":"authenticated"}',true);
do $$ declare r jsonb; begin
  if (public.app_settings_public()->>'test_entry')::boolean then raise exception 'TEST: on without the setting'; end if;
  r := public.test_enter();
  if (r->>'entered')::boolean or r->>'reason'<>'off' then raise exception 'TEST: entered while off %', r; end if;
  if public.app_settings_public() ? 'test_entry_venue' or public.app_settings_public()::text like '%f100%' then raise exception 'TEST: the place id is given to the app'; end if;
end $$;
reset role;
insert into private.app_settings(key,value) values('test_entry_venue','"00000000-0000-4000-8000-00000000f100"');

-- 2. On: a member with a completed profile, in no place, is entered with the QR code's own length of visit and the pass.
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f001","role":"authenticated"}',true);
do $$ declare r jsonb; begin
  if not (public.app_settings_public()->>'test_entry')::boolean then raise exception 'TEST: off with the setting'; end if;
  r := public.test_enter();
  if not (r->>'entered')::boolean then raise exception 'TEST: not entered %', r; end if;
  if r->'session'->>'venue_name'<>'Lieu de test auto' then raise exception 'TEST: wrong place %', r; end if;
  -- a second call changes nothing
  r := public.test_enter();
  if (r->>'entered')::boolean or r->>'reason'<>'already_in_a_place' then raise exception 'TEST: entered twice %', r; end if;
end $$;
reset role;
do $$ declare s public.venue_sessions; n int; begin
  select * into s from public.venue_sessions where user_id='00000000-0000-4000-8000-00000000f001' and ended_at is null;
  if s.invite_id<>'00000000-0000-4000-8000-00000000f200' then raise exception 'TEST: not entered through a QR code of the place'; end if;
  if s.expires_at not between now()+interval '239 minutes' and now()+interval '241 minutes' then raise exception 'TEST: wrong length of visit'; end if;
  select count(*) into n from public.passes where user_id=s.user_id and session_id=s.id and kind='venue_pass' and simulated and amount_cents=0 and expires_at=s.expires_at;
  if n<>1 then raise exception 'TEST: expected one simulated pass for the visit, found %', n; end if;
  if (select count(*) from public.venue_sessions where user_id=s.user_id)<>1 then raise exception 'TEST: more than one visit'; end if;
end $$;

-- 3. Someone already in another place is left there.
do $$ begin
  update public.venue_sessions set ended_at=now() where user_id='00000000-0000-4000-8000-00000000f001';
  insert into public.venue_sessions(user_id,venue_id,invite_id,venue_name,expires_at) values('00000000-0000-4000-8000-00000000f001','00000000-0000-4000-8000-00000000f101','00000000-0000-4000-8000-00000000f201','Autre lieu',now()+interval '30 minutes');
end $$;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f001","role":"authenticated"}',true);
do $$ declare r jsonb := public.test_enter(); begin
  if (r->>'entered')::boolean then raise exception 'TEST: taken out of a real place'; end if;
end $$;

-- 4. A professional account, an account with no profile and a suspended account are never entered.
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f002","role":"authenticated"}',true);
do $$ declare r jsonb := public.test_enter(); begin if (r->>'entered')::boolean then raise exception 'TEST: a professional account was entered'; end if; end $$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f003","role":"authenticated"}',true);
do $$ declare r jsonb := public.test_enter(); begin if (r->>'entered')::boolean then raise exception 'TEST: an account with no profile was entered'; end if; end $$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f004","role":"authenticated"}',true);
do $$ begin
  begin perform public.test_enter(); raise exception 'TEST: a suspended account was entered';
  exception when insufficient_privilege then null; end;
  begin perform private.test_entry_venue(); raise exception 'TEST: a member can read the place id';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- 5. The locks: no valid QR code, place closed, real payments, a setting that is not an id.
do $$ begin
  update public.venue_sessions set ended_at=now() where user_id='00000000-0000-4000-8000-00000000f001';
  update private.venue_invites set revoked_at=now() where id='00000000-0000-4000-8000-00000000f200';
end $$;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f001","role":"authenticated"}',true);
do $$ declare r jsonb := public.test_enter(); begin if (r->>'entered')::boolean or r->>'reason'<>'no_qr_code' then raise exception 'TEST: entered without a valid QR code %', r; end if; end $$;
reset role;
do $$ begin update private.venue_invites set revoked_at=null where id='00000000-0000-4000-8000-00000000f200'; update private.venues set active=false where id='00000000-0000-4000-8000-00000000f100'; end $$;
set local role authenticated;
do $$ declare r jsonb := public.test_enter(); begin if (r->>'entered')::boolean or r->>'reason'<>'place_closed' then raise exception 'TEST: entered a closed place %', r; end if; end $$;
reset role;
do $$ begin update private.venues set active=true where id='00000000-0000-4000-8000-00000000f100'; update private.app_settings set value='false' where key='simulation'; end $$;
set local role authenticated;
do $$ declare r jsonb := public.test_enter(); begin
  if (r->>'entered')::boolean or r->>'reason'<>'off' then raise exception 'TEST: still on with real payments %', r; end if;
  if (public.app_settings_public()->>'test_entry')::boolean then raise exception 'TEST: announced on with real payments'; end if;
end $$;
reset role;
do $$ begin update private.app_settings set value='true' where key='simulation'; update private.app_settings set value='"not-an-id"' where key='test_entry_venue'; end $$;
set local role authenticated;
do $$ declare r jsonb := public.test_enter(); begin if (r->>'entered')::boolean or r->>'reason'<>'off' then raise exception 'TEST: a wrong setting did not switch it off %', r; end if; end $$;
reset role;

select 'PASS: test entry (off by default, enters through a QR code with the pass, once, never from another place, never a pro / no profile / suspended, off without QR code, closed place, real payments or a wrong setting)' as result;
rollback;
