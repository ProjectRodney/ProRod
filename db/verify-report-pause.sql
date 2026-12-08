-- Checks for db/2026-12-08-report-pause.sql. One single statement: it creates no table, schema or function (two
-- earlier versions that did failed in the Supabase SQL editor: « relation "who" does not exist », then « schema
-- "rp_check" does not exist », 8 December 2026). All fixtures are made inside an inner block that always ends by
-- cancelling itself, so nothing is kept whatever happens.
-- Expected last line: PASS: report pause … (shown only when every check passed). A failed check stops with « TEST: … ».
do $check$
declare
  x  uuid := '00000000-0000-4000-8000-00000000f001';
  a  uuid := '00000000-0000-4000-8000-00000000f002';
  b  uuid := '00000000-0000-4000-8000-00000000f003';
  c  uuid := '00000000-0000-4000-8000-00000000f004';
  d  uuid := '00000000-0000-4000-8000-00000000f005';
  e  uuid := '00000000-0000-4000-8000-00000000f006';
  g  uuid := '00000000-0000-4000-8000-00000000f007';
  adm uuid := '00000000-0000-4000-8000-00000000f009';
  v1 uuid := '00000000-0000-4000-8000-00000000f100';
  v2 uuid := '00000000-0000-4000-8000-00000000f101';
  member_claims text := '{"sub":"%s","role":"authenticated","aal":"aal1","app_metadata":{}}';
  admin_claims text := '{"sub":"%s","role":"authenticated","aal":"aal2","app_metadata":{"prod_admin":true}}';
  n int; r jsonb; seen boolean; reporter uuid;
begin
  begin  -- inner block: everything below is cancelled by the exception at its end

  insert into private.app_settings(key,value) values ('pass_rule','"none"'),('report_pause_threshold','3')
    on conflict (key) do update set value=excluded.value;
  insert into auth.users(id,email,email_confirmed_at,is_anonymous) values
    (x,'rp-x@example.invalid',now(),false),(a,'rp-a@example.invalid',now(),false),(b,'rp-b@example.invalid',now(),false),
    (c,'rp-c@example.invalid',now(),false),(d,'rp-d@example.invalid',now(),false),(e,'rp-e@example.invalid',now(),false),
    (g,'rp-g@example.invalid',now(),false),(adm,'rp-admin@example.invalid',now(),false);
  insert into public.profiles(user_id,display_name,birth_date,locale,bio,avatar_path,rules_accepted_at,account_type)
    select u,'Membre','1995-01-01','fr','Bonjour.','u/x/a.jpg',now(),'personal' from unnest(array[x,a,b,c,d,e,g]) u;
  insert into private.venues(id,name,category,duration_minutes,active) values (v1,'Lieu un','pub',180,true),(v2,'Lieu deux','pub',180,true);
  insert into private.venue_invites(id,venue_id,token_hash,expires_at,duration_minutes) values
    ('00000000-0000-4000-8000-00000000f200',v1,encode(extensions.digest('RPTOKEN1','sha256'),'hex'),now()+interval '10 days',180),
    ('00000000-0000-4000-8000-00000000f201',v2,encode(extensions.digest('RPTOKEN2','sha256'),'hex'),now()+interval '10 days',180);
  insert into public.venue_sessions(user_id,venue_id,invite_id,venue_name,expires_at)
    select u,v1,'00000000-0000-4000-8000-00000000f200','Lieu un',now()+interval '3 hours' from unnest(array[x,a,b,c,d,e,g]) u;

  -- 0. Before any report, E sees X.
  perform set_config('request.jwt.claims',format(member_claims,e),true); set local role authenticated;
  select count(*)=1 into seen from public.venue_members() m where m.user_id=x; reset role;
  if not seen then raise exception 'TEST: fixture broken, E does not see X'; end if;

  -- 1. One or two people are not enough.
  foreach reporter in array array[a,b] loop
    perform set_config('request.jwt.claims',format(member_claims,reporter),true); set local role authenticated;
    perform public.report_member(x,'harassment',null,null); reset role;
  end loop;
  if private.is_paused(x,v1) then raise exception 'TEST: two reports paused someone'; end if;
  perform set_config('request.jwt.claims',format(member_claims,e),true); set local role authenticated;
  select count(*)=1 into seen from public.venue_members() m where m.user_id=x; reset role;
  if not seen then raise exception 'TEST: X left the list after two reports'; end if;

  -- 2. A reporter whose reports are often dismissed does not count, but the report is recorded.
  insert into public.reports(reporter_id,reported_id,category,status,created_at) values
    (d,e,'other','dismissed',now()-interval '20 days'),(d,g,'other','dismissed',now()-interval '19 days');
  if not private.unreliable_reporter(d) then raise exception 'TEST: D should be unreliable'; end if;
  if private.unreliable_reporter(a) then raise exception 'TEST: A has no decided report and is unreliable'; end if;
  perform set_config('request.jwt.claims',format(member_claims,d),true); set local role authenticated;
  perform public.report_member(x,'harassment',null,null); reset role;
  if private.is_paused(x,v1) then raise exception 'TEST: an unreliable reporter made the third report count'; end if;
  if not exists(select 1 from public.reports where reporter_id=d and reported_id=x) then raise exception 'TEST: the unreliable report was not recorded'; end if;

  -- 3. The third reliable person pauses X in that place, once, and X is told.
  perform set_config('request.jwt.claims',format(member_claims,c),true); set local role authenticated;
  perform public.report_member(x,'harassment',null,null); reset role;
  if not private.is_paused(x,v1) then raise exception 'TEST: three reports did not pause'; end if;
  if (select count(*) from private.report_pauses where user_id=x)<>1 then raise exception 'TEST: not exactly one pause'; end if;
  if (select reporters from private.report_pauses where user_id=x)<>3 then raise exception 'TEST: wrong number of reporters on the pause'; end if;
  if (select until from private.report_pauses where user_id=x) > now()+interval '12 hours 1 minute' then raise exception 'TEST: pause longer than 12 hours'; end if;
  if not exists(select 1 from public.notifications where user_id=x and kind='visit_paused') then raise exception 'TEST: X was not told'; end if;
  perform set_config('request.jwt.claims',format(member_claims,e),true); set local role authenticated;
  select count(*)=1 into seen from public.venue_members() m where m.user_id=x; reset role;
  if seen then raise exception 'TEST: a paused person is still in the list'; end if;
  if private.is_paused(x,v2) then raise exception 'TEST: the pause reached another place'; end if;
  if exists(select 1 from private.account_restrictions where user_id=x) then raise exception 'TEST: a pause suspended the account'; end if;

  -- 4. X cannot say hello in that place.
  perform set_config('request.jwt.claims',format(member_claims,x),true);
  begin
    set local role authenticated;
    perform public.send_introduction(e,'Salut');
    raise exception 'TEST: a paused person said hello';
  exception when others then
    if sqlerrm<>'visit_paused' then raise exception 'TEST: wrong refusal for a paused hello: %', sqlerrm; end if;
  end;
  reset role;

  -- 5. Nobody but the administrator lifts a pause or reads the pauses.
  perform set_config('request.jwt.claims',format(member_claims,e),true);
  begin
    set local role authenticated;
    perform public.admin_lift_pause(x);
    raise exception 'TEST: a member lifted a pause';
  exception when others then
    if sqlerrm<>'admin_required' then raise exception 'TEST: wrong refusal: %', sqlerrm; end if;
  end;
  begin
    set local role authenticated;
    perform 1 from private.report_pauses;
    raise exception 'TEST: a member read the pauses';
  exception when insufficient_privilege then null;
  end;
  reset role;

  -- 6. The administrator's list shows both histories and the pause.
  perform set_config('request.jwt.claims',format(admin_claims,adm),true); set local role authenticated;
  select j into r from jsonb_array_elements(public.admin_reports('open')) j
   where j->'reporter'->>'user_id'=d::text and j->'reported'->>'user_id'=x::text;
  reset role;
  if r is null then raise exception 'TEST: report not listed'; end if;
  if (r->>'reported_paused')::boolean is not true then raise exception 'TEST: pause not shown'; end if;
  if (r->'reported_history'->>'received')::int<>4 or (r->'reported_history'->>'received_people')::int<>4 then raise exception 'TEST: wrong received history %', r->'reported_history'; end if;
  if (r->'reported_history'->>'received_places')::int<>1 then raise exception 'TEST: wrong places count'; end if;
  if (r->'reporter_history'->>'unreliable')::boolean is not true or (r->'reporter_history'->>'made_dismissed')::int<>2 then raise exception 'TEST: wrong reporter history %', r->'reporter_history'; end if;

  -- 7. The administrator lifts the pause: back in the list, told, logged.
  perform set_config('request.jwt.claims',format(admin_claims,adm),true); set local role authenticated;
  n := public.admin_lift_pause(x); reset role;
  if n<>1 then raise exception 'TEST: lift returned %', n; end if;
  perform set_config('request.jwt.claims',format(member_claims,e),true); set local role authenticated;
  select count(*)=1 into seen from public.venue_members() m where m.user_id=x; reset role;
  if not seen then raise exception 'TEST: X not back in the list'; end if;
  if not exists(select 1 from public.notifications where user_id=x and kind='visit_resumed') then raise exception 'TEST: X not told of the lift'; end if;
  if not exists(select 1 from private.admin_actions where action='pause_lifted' and target=x::text) then raise exception 'TEST: lift not logged'; end if;

  -- 8. A pause ends by itself after its time.
  update private.report_pauses set lifted_at=null, created_at=now()-interval '13 hours', until=now()-interval '1 hour' where user_id=x;
  if private.is_paused(x,v1) then raise exception 'TEST: an expired pause still applies'; end if;

  -- 9. Reports older than 12 hours do not add up with tonight's.
  insert into public.reports(reporter_id,reported_id,category,venue_id,created_at) values
    (a,g,'other',v1,now()-interval '13 hours'),(b,g,'other',v1,now()-interval '13 hours');
  perform set_config('request.jwt.claims',format(member_claims,c),true); set local role authenticated;
  perform public.report_member(g,'harassment',null,null); reset role;
  if private.is_paused(g,v1) then raise exception 'TEST: old reports were counted'; end if;

  -- 10. The threshold can never go below 2 people, nor above 10.
  update private.app_settings set value='1' where key='report_pause_threshold';
  if private.report_pause_threshold()<>3 then raise exception 'TEST: threshold 1 accepted'; end if;
  update private.app_settings set value='50' where key='report_pause_threshold';
  if private.report_pause_threshold()<>10 then raise exception 'TEST: threshold above 10'; end if;
  update private.app_settings set value='"oops"' where key='report_pause_threshold';
  if private.report_pause_threshold()<>3 then raise exception 'TEST: bad threshold not defaulted'; end if;

  -- 11. The list of notification kinds still refuses anything invented.
  begin
    insert into public.notifications(user_id,kind) values(x,'not_a_real_kind');
    raise exception 'TEST: any kind accepted';
  exception when check_violation then null;
  end;

  raise exception 'ALL_CHECKS_PASSED';  -- cancels every fixture above
  exception when others then
    reset role;
    if sqlerrm<>'ALL_CHECKS_PASSED' then raise; end if;
  end;
  if exists(select 1 from auth.users where id=x) then raise exception 'TEST: fixtures were not cancelled'; end if;
  raise notice 'PASS: report pause (3 different people, unreliable reporters ignored, one place, 12 h, list and hello, admin history and lift, old reports, threshold bounds)';
end $check$;
select 'PASS: report pause (3 different people, unreliable reporters ignored, one place, 12 h, list and hello, admin history and lift, old reports, threshold bounds)' as result;
