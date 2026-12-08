-- Checks for db/2026-12-08-report-pause.sql. Transaction-only fixtures; everything is rolled back.
-- Expected last line: PASS: report pause …
begin;
insert into private.app_settings(key,value) values ('pass_rule','"none"'),('report_pause_threshold','3')
  on conflict (key) do update set value=excluded.value;

-- X is reported; A, B, C, D report; E is another person present; F reports often for nothing; G is reported long ago.
insert into auth.users(id,email,email_confirmed_at,is_anonymous) values
('00000000-0000-4000-8000-00000000f001','rp-x@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f002','rp-a@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f003','rp-b@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f004','rp-c@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f005','rp-d@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f006','rp-e@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f007','rp-g@example.invalid',now(),false),
('00000000-0000-4000-8000-00000000f009','rp-admin@example.invalid',now(),false);
insert into public.profiles(user_id,display_name,birth_date,locale,bio,avatar_path,rules_accepted_at,account_type)
select id,'Membre '||right(id::text,1),'1995-01-01','fr','Bonjour.','u/x/a.jpg',now(),'personal'
from auth.users where id::text like '00000000-0000-4000-8000-00000000f00%' and id<>'00000000-0000-4000-8000-00000000f009';
insert into private.venues(id,name,category,duration_minutes,active) values
('00000000-0000-4000-8000-00000000f100','Lieu un','pub',180,true),
('00000000-0000-4000-8000-00000000f101','Lieu deux','pub',180,true);
insert into private.venue_invites(id,venue_id,token_hash,expires_at,duration_minutes) values
('00000000-0000-4000-8000-00000000f200','00000000-0000-4000-8000-00000000f100',encode(extensions.digest('RPTOKEN1','sha256'),'hex'),now()+interval '10 days',180),
('00000000-0000-4000-8000-00000000f201','00000000-0000-4000-8000-00000000f101',encode(extensions.digest('RPTOKEN2','sha256'),'hex'),now()+interval '10 days',180);
insert into public.venue_sessions(user_id,venue_id,invite_id,venue_name,expires_at)
select id,'00000000-0000-4000-8000-00000000f100','00000000-0000-4000-8000-00000000f200','Lieu un',now()+interval '3 hours'
from auth.users where id::text like '00000000-0000-4000-8000-00000000f00%' and id<>'00000000-0000-4000-8000-00000000f009';

-- Helpers live in a throwaway schema created inside this transaction (removed by the final rollback). No temporary
-- table: the Supabase SQL editor did not find one (« relation "who" does not exist », 8 December 2026).
create schema rp_check;
create table rp_check.who(k text primary key, id uuid);
insert into rp_check.who values ('x','00000000-0000-4000-8000-00000000f001'),('a','00000000-0000-4000-8000-00000000f002'),
 ('b','00000000-0000-4000-8000-00000000f003'),('c','00000000-0000-4000-8000-00000000f004'),('d','00000000-0000-4000-8000-00000000f005'),
 ('e','00000000-0000-4000-8000-00000000f006'),('g','00000000-0000-4000-8000-00000000f007'),('admin','00000000-0000-4000-8000-00000000f009'),
 ('v1','00000000-0000-4000-8000-00000000f100'),('v2','00000000-0000-4000-8000-00000000f101');
create function rp_check.id(p text) returns uuid language sql stable as $$ select w.id from rp_check.who w where w.k=p $$;
create function rp_check.as_user(p text, admin boolean default false) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object('sub',rp_check.id(p),'role','authenticated',
    'aal', case when admin then 'aal2' else 'aal1' end,
    'app_metadata', case when admin then '{"prod_admin":true}'::jsonb else '{}'::jsonb end)::text, true) $$;
create function rp_check.report(p_from text, p_to text) returns void language plpgsql as $$
declare target uuid := rp_check.id(p_to);
begin
  perform rp_check.as_user(p_from);
  set local role authenticated;
  perform public.report_member(target,'harassment',null,null);
  reset role;
end $$;
create function rp_check.e_sees_x() returns boolean language plpgsql as $$
declare n int; x uuid := rp_check.id('x');
begin
  perform rp_check.as_user('e');
  set local role authenticated;
  select count(*) into n from public.venue_members() m where m.user_id=x;
  reset role;
  return n=1;
end $$;
grant usage on schema rp_check to authenticated;
grant select on rp_check.who to authenticated;
grant execute on all functions in schema rp_check to authenticated;

-- 0. Before any report, E sees X.
do $$ begin if not rp_check.e_sees_x() then raise exception 'TEST: fixture broken, E does not see X'; end if; end $$;

-- 1. One or two people are not enough.
do $$ begin
  perform rp_check.report('a','x');
  perform rp_check.report('b','x');
  if private.is_paused(rp_check.id('x'),rp_check.id('v1')) then raise exception 'TEST: two reports paused someone'; end if;
  if not rp_check.e_sees_x() then raise exception 'TEST: X left the list after two reports'; end if;
end $$;

-- 2. A reporter whose reports are often dismissed does not count.
do $$ begin
  insert into public.reports(reporter_id,reported_id,category,status,created_at) values
   (rp_check.id('d'),rp_check.id('e'),'other','dismissed',now()-interval '20 days'),
   (rp_check.id('d'),rp_check.id('g'),'other','dismissed',now()-interval '19 days');
  if not private.unreliable_reporter(rp_check.id('d')) then raise exception 'TEST: D should be unreliable'; end if;
  if private.unreliable_reporter(rp_check.id('a')) then raise exception 'TEST: A has no decided report and is unreliable'; end if;
  perform rp_check.report('d','x');
  if private.is_paused(rp_check.id('x'),rp_check.id('v1')) then raise exception 'TEST: an unreliable reporter made the third report count'; end if;
  if not exists(select 1 from public.reports where reporter_id=rp_check.id('d') and reported_id=rp_check.id('x'))
    then raise exception 'TEST: the unreliable report was not recorded'; end if;
end $$;

-- 3. The third reliable person pauses X in that place, once, and X is told.
do $$ begin
  perform rp_check.report('c','x');
  if not private.is_paused(rp_check.id('x'),rp_check.id('v1')) then raise exception 'TEST: three reports did not pause'; end if;
  if (select count(*) from private.report_pauses where user_id=rp_check.id('x'))<>1 then raise exception 'TEST: not exactly one pause'; end if;
  if (select reporters from private.report_pauses where user_id=rp_check.id('x'))<>3 then raise exception 'TEST: wrong number of reporters on the pause'; end if;
  if (select until from private.report_pauses where user_id=rp_check.id('x')) > now()+interval '12 hours 1 minute' then raise exception 'TEST: pause longer than 12 hours'; end if;
  if not exists(select 1 from public.notifications where user_id=rp_check.id('x') and kind='visit_paused') then raise exception 'TEST: X was not told'; end if;
  if rp_check.e_sees_x() then raise exception 'TEST: a paused person is still in the list'; end if;
  if private.is_paused(rp_check.id('x'),rp_check.id('v2')) then raise exception 'TEST: the pause reached another place'; end if;
  if exists(select 1 from private.account_restrictions where user_id=rp_check.id('x')) then raise exception 'TEST: a pause suspended the account'; end if;
end $$;

-- 4. X cannot say hello in that place.
do $$ begin
  perform rp_check.as_user('x');
  set local role authenticated;
  begin
    perform public.send_introduction(rp_check.id('e'),'Salut');
    raise exception 'TEST: a paused person said hello';
  exception when others then
    if sqlerrm<>'visit_paused' then raise exception 'TEST: wrong refusal for a paused hello: %', sqlerrm; end if;
  end;
  reset role;
end $$;

-- 5. Nobody but the administrator sees the history or lifts the pause.
do $$ begin
  perform rp_check.as_user('e');
  set local role authenticated;
  begin perform public.admin_lift_pause(rp_check.id('x')); raise exception 'TEST: a member lifted a pause';
  exception when others then if sqlerrm<>'admin_required' then raise exception 'TEST: wrong refusal: %', sqlerrm; end if; end;
  begin perform 1 from private.report_pauses; raise exception 'TEST: a member read the pauses';
  exception when insufficient_privilege then null; end;
  reset role;
end $$;

-- 6. The administrator's list shows both histories and the pause.
do $$ declare r jsonb; begin
  perform rp_check.as_user('admin', true);
  set local role authenticated;
  select x into r from jsonb_array_elements(public.admin_reports('open')) x
   where x->'reporter'->>'user_id'=rp_check.id('d')::text and x->'reported'->>'user_id'=rp_check.id('x')::text;
  reset role;
  if r is null then raise exception 'TEST: report not listed'; end if;
  if (r->>'reported_paused')::boolean is not true then raise exception 'TEST: pause not shown'; end if;
  if (r->'reported_history'->>'received')::int<>4 or (r->'reported_history'->>'received_people')::int<>4 then raise exception 'TEST: wrong received history %', r->'reported_history'; end if;
  if (r->'reported_history'->>'received_places')::int<>1 then raise exception 'TEST: wrong places count'; end if;
  if (r->'reporter_history'->>'unreliable')::boolean is not true or (r->'reporter_history'->>'made_dismissed')::int<>2 then raise exception 'TEST: wrong reporter history %', r->'reporter_history'; end if;
end $$;

-- 7. The administrator lifts the pause: back in the list, told, logged.
do $$ declare n int; begin
  perform rp_check.as_user('admin', true);
  set local role authenticated;
  n := public.admin_lift_pause(rp_check.id('x'));
  reset role;
  if n<>1 then raise exception 'TEST: lift returned %', n; end if;
  if not rp_check.e_sees_x() then raise exception 'TEST: X not back in the list'; end if;
  if not exists(select 1 from public.notifications where user_id=rp_check.id('x') and kind='visit_resumed') then raise exception 'TEST: X not told of the lift'; end if;
  if not exists(select 1 from private.admin_actions where action='pause_lifted' and target=rp_check.id('x')::text) then raise exception 'TEST: lift not logged'; end if;
end $$;

-- 8. A pause ends by itself after its time.
do $$ begin
  update private.report_pauses set lifted_at=null, created_at=now()-interval '13 hours', until=now()-interval '1 hour' where user_id=rp_check.id('x');
  if private.is_paused(rp_check.id('x'),rp_check.id('v1')) then raise exception 'TEST: an expired pause still applies'; end if;
end $$;

-- 9. Reports older than 12 hours do not add up with tonight's.
do $$ begin
  insert into public.reports(reporter_id,reported_id,category,venue_id,created_at) values
   (rp_check.id('a'),rp_check.id('g'),'other',rp_check.id('v1'),now()-interval '13 hours'),
   (rp_check.id('b'),rp_check.id('g'),'other',rp_check.id('v1'),now()-interval '13 hours');
  perform rp_check.report('c','g');
  if private.is_paused(rp_check.id('g'),rp_check.id('v1')) then raise exception 'TEST: old reports were counted'; end if;
end $$;

-- 10. The threshold can never go below 2 people, nor above 10.
do $$ begin
  update private.app_settings set value='1' where key='report_pause_threshold';
  if private.report_pause_threshold()<>3 then raise exception 'TEST: threshold 1 accepted'; end if;
  update private.app_settings set value='50' where key='report_pause_threshold';
  if private.report_pause_threshold()<>10 then raise exception 'TEST: threshold above 10'; end if;
  update private.app_settings set value='"oops"' where key='report_pause_threshold';
  if private.report_pause_threshold()<>3 then raise exception 'TEST: bad threshold not defaulted'; end if;
end $$;

-- 11. The list of notification kinds still refuses anything invented.
do $$ begin
  begin insert into public.notifications(user_id,kind) values(rp_check.id('x'),'not_a_real_kind'); raise exception 'TEST: any kind accepted';
  exception when check_violation then null; end;
end $$;

select 'PASS: report pause (3 different people, unreliable reporters ignored, one place, 12 h, list and hello, admin history and lift, old reports, threshold bounds)' as result;
rollback;
