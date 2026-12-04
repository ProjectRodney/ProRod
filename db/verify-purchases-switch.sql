-- Checks for db/2026-12-04-purchases-switch.sql. Transaction-only fixtures; everything is rolled back, and the
-- project's own settings are put back as they were by the rollback. Expected last line: PASS: purchases switch …
begin;
insert into auth.users(id,email,email_confirmed_at,is_anonymous) values
('00000000-0000-4000-8000-00000000e001','ps-one@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000e002','ps-two@example.invalid',now(),false);
insert into public.profiles(user_id,display_name,birth_date,locale,bio,avatar_path,rules_accepted_at,account_type) values
('00000000-0000-4000-8000-00000000e001','Un','1995-01-01','fr','Bonjour.','u/e1/a.jpg',now(),'personal'),
('00000000-0000-4000-8000-00000000e002','Deux','1995-01-01','fr','Bonjour.','u/e2/a.jpg',now(),'personal');
insert into private.venues(id,name,category,duration_minutes,active) values('00000000-0000-4000-8000-00000000e100','Lieu du test achats','test',180,true);
insert into private.venue_invites(id,venue_id,token_hash,expires_at,duration_minutes) values
('00000000-0000-4000-8000-00000000e200','00000000-0000-4000-8000-00000000e100',encode(extensions.digest('PURCHASESWITCHTOKEN','sha256'),'hex'),now()+interval '10 days',120);
insert into private.app_settings(key,value) values('simulation','true') on conflict (key) do update set value='true';
insert into private.app_settings(key,value) values('test_entry_venue','"00000000-0000-4000-8000-00000000e100"') on conflict (key) do update set value=excluded.value;
delete from private.app_settings where key='purchases';

-- 1. Off by default: the app is told « false », and the test mode hands out its simulated pass as before.
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000e001","role":"authenticated"}',true);
do $$ declare r jsonb; begin
  if public.app_settings_public()->'purchases' is distinct from 'false'::jsonb then raise exception 'TEST: purchases not false by default: %', public.app_settings_public(); end if;
  r := public.test_enter();
  if not (r->>'entered')::boolean then raise exception 'TEST: not entered %', r; end if;
  if (select count(*) from jsonb_array_elements(public.my_passes()) p where p->>'kind'='venue_pass' and (p->>'simulated')::boolean and (p->>'active')::boolean)<>1 then raise exception 'TEST: no simulated pass while purchases are off'; end if;
end $$;
reset role;

-- 2. A value that is not exactly true keeps it off, and never raises.
update private.app_settings set value='"yes"' where key='purchases';
insert into private.app_settings(key,value) values('purchases','"yes"') on conflict (key) do update set value='"yes"';
do $$ begin if private.purchases_on() then raise exception 'TEST: on with a wrong value'; end if; end $$;
update private.app_settings set value='null' where key='purchases';
do $$ begin if private.purchases_on() then raise exception 'TEST: on with null'; end if; end $$;

-- 3. On: the app is told « true »; the test mode enters the place but gives no pass, so the purchase button is seen.
update private.app_settings set value='true' where key='purchases';
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000e002","role":"authenticated"}',true);
do $$ declare r jsonb; begin
  if public.app_settings_public()->'purchases' is distinct from 'true'::jsonb then raise exception 'TEST: purchases not true'; end if;
  r := public.test_enter();
  if not (r->>'entered')::boolean then raise exception 'TEST: not entered with purchases on %', r; end if;
  if jsonb_array_length(public.my_passes())<>0 then raise exception 'TEST: a pass was handed out while purchases are on'; end if;
  -- The switch grants nothing by itself, and a member cannot call the function that does.
  begin perform public.record_purchase('00000000-0000-4000-8000-00000000e002','google','venue_pass','GPA.TEST-SWITCH-1',299,'EUR');
    raise exception 'TEST: a member recorded a purchase';
  exception when insufficient_privilege then null; end;
  begin perform private.purchases_on(); raise exception 'TEST: a member can call the private switch';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- 4. The server records the purchase (as the webhook does): the paid pass is there, not simulated.
do $$ declare r jsonb; begin
  r := private.record_purchase('00000000-0000-4000-8000-00000000e002','google','venue_pass','GPA.TEST-SWITCH-1',299,'EUR');
  if not (r->>'granted')::boolean then raise exception 'TEST: purchase not granted %', r; end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000e002","role":"authenticated"}',true);
do $$ begin
  if (select count(*) from jsonb_array_elements(public.my_passes()) p where p->>'kind'='venue_pass' and not (p->>'simulated')::boolean and (p->>'active')::boolean and (p->>'amount_cents')::int=299)<>1 then raise exception 'TEST: paid pass missing %', public.my_passes(); end if;
end $$;
reset role;

-- 5. Off again: the setting is gone, the app is told « false », the paid pass stays.
delete from private.app_settings where key='purchases';
do $$ begin
  if private.purchases_on() then raise exception 'TEST: still on'; end if;
  if not exists(select 1 from public.passes where user_id='00000000-0000-4000-8000-00000000e002' and not simulated and status='active') then raise exception 'TEST: paid pass lost'; end if;
end $$;
select 'PASS: purchases switch (off by default, wrong value = off, on = button shown and no free test pass, grants nothing by itself, paid pass kept)' as result;
rollback;
