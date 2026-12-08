-- UPZONE — 8 December 2026: automatic pause after several reports, reporter reliability, report history for the admin.
--
-- Decided by the operator on 8 December 2026. At night nobody may be awake to read reports. A report already blocks the
-- reported person for whoever reported (report_member → block_member). In addition:
--
--   1. Pause. When enough DIFFERENT people (setting « report_pause_threshold », 3 by default, 2 to 10) have reported
--      the same person in the same place within 12 hours, that person is taken out of the place's list and can no
--      longer say hello there, for 12 hours at most or until an administrator lifts the pause. It is not a suspension:
--      the account, other places and existing conversations are untouched. Only a person (the administrator) can
--      suspend, after reading the reports. The paused person is told why, in neutral words (notification
--      « visit_paused »); lifting it tells them too (« visit_resumed »).
--   2. Reliability. A reporter whose reports have often been dismissed (at least 2 dismissed, and at least half of
--      their decided reports) no longer counts towards a pause. Their reports are still recorded and read.
--   3. History. The administrator's list of reports shows, for both people, how many reports they made (and how many
--      were dismissed) and how many they received, over how many nights and places, and whether a pause is on.
--
-- The rule is the same for everyone. No message is read or analysed: only the number of reports counts.
-- Safe to run again.
begin;

insert into private.app_settings(key,value) values ('report_pause_threshold','3') on conflict (key) do nothing;

create table if not exists private.report_pauses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  venue_id uuid not null references private.venues(id) on delete cascade,
  reporters integer not null,
  created_at timestamptz not null default now(),
  until timestamptz not null,
  lifted_at timestamptz,
  lifted_by uuid references auth.users(id) on delete set null
);
create index if not exists report_pauses_active on private.report_pauses(user_id, venue_id) where lifted_at is null;
alter table private.report_pauses enable row level security;
revoke all on private.report_pauses from public, anon, authenticated;

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind in (
  'account_reinstated','account_restricted','account_warned','conversation_closed','enquiry_received',
  'introduction_received','message_received','reply_received','report_handled','talent_here',
  'visit_paused','visit_resumed'));

create or replace function private.report_pause_threshold() returns integer language plpgsql stable security definer set search_path = '' as $$
declare n integer;
begin
  n := (private.setting('report_pause_threshold') #>> '{}')::integer;
  if n is null or n < 2 then return 3; end if;  -- never fewer than 2 people: one person alone never removes anyone
  return least(n, 10);
exception when others then
  return 3;
end $$;

create or replace function private.is_paused(p_user uuid, p_venue uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from private.report_pauses x where x.user_id=p_user and x.venue_id=p_venue and x.lifted_at is null and x.until>now())
$$;

-- A reporter whose reports were often found unfounded.
create or replace function private.unreliable_reporter(p_user uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select d >= 2 and d*2 >= n from (
    select count(*) filter (where r.status='dismissed') as d, count(*) filter (where r.status<>'open') as n
    from public.reports r where r.reporter_id=p_user) c
$$;

create or replace function private.report_history(p_user uuid) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'made', (select count(*) from public.reports r where r.reporter_id=p_user),
    'made_dismissed', (select count(*) from public.reports r where r.reporter_id=p_user and r.status='dismissed'),
    'received', (select count(*) from public.reports r where r.reported_id=p_user),
    'received_people', (select count(distinct r.reporter_id) from public.reports r where r.reported_id=p_user),
    'received_nights', (select count(distinct ((r.created_at at time zone 'Europe/Paris') - interval '12 hours')::date) from public.reports r where r.reported_id=p_user),
    'received_places', (select count(distinct r.venue_id) from public.reports r where r.reported_id=p_user),
    'unreliable', private.unreliable_reporter(p_user),
    'paused', exists(select 1 from private.report_pauses x where x.user_id=p_user and x.lifted_at is null and x.until>now()))
$$;

-- After each report: count the different reliable people who reported the same person in the same place within
-- 12 hours; at the threshold, pause once.
create or replace function private.after_report() returns trigger language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  -- Only reports about a meeting count (not a client's report about a professional's thread).
  if new.venue_id is null or new.enquiry_id is not null or private.is_paused(new.reported_id, new.venue_id) then return null; end if;
  select count(distinct r.reporter_id) into n from public.reports r
   where r.reported_id=new.reported_id and r.venue_id=new.venue_id and r.enquiry_id is null and r.created_at>now()-interval '12 hours'
     and not private.unreliable_reporter(r.reporter_id);
  if n >= private.report_pause_threshold() then
    insert into private.report_pauses(user_id,venue_id,reporters,until) values(new.reported_id,new.venue_id,n,now()+interval '12 hours');
    perform private.notify(new.reported_id,'visit_paused',
      jsonb_build_object('venue',(select v.name from private.venues v where v.id=new.venue_id),'hours',12),null);
  end if;
  return null;
end $$;
drop trigger if exists report_pause on public.reports;
create trigger report_pause after insert on public.reports for each row execute function private.after_report();

-- A paused person cannot say hello in that place.
create or replace function private.paused_cannot_introduce() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if private.is_paused(new.sender_id, new.venue_id) then raise exception 'visit_paused' using errcode='42501'; end if;
  return new;
end $$;
drop trigger if exists introduction_not_paused on public.introductions;
create trigger introduction_not_paused before insert on public.introductions for each row execute function private.paused_cannot_introduce();

-- The place's list: unchanged, except that a paused person is not in it.
create or replace function private.venue_members()
 returns table(user_id uuid, display_name text, age integer, bio text, avatar_path text, since timestamp with time zone, height_cm smallint, department text, age_band text, veiled boolean, blur_path text, blur_data text)
 language plpgsql stable security definer set search_path to '' as $function$
declare uid uuid := private.require_person(); mine public.venue_sessions; wants text; open boolean;
begin
  if private.is_pro(uid) then raise exception 'pro_account_dating'; end if;
  mine := private.live_session(uid);
  if mine.id is null then raise exception 'no_live_session'; end if;
  select p.interested_in into wants from public.profiles p where p.user_id=uid;
  open := private.venue_unlocked(uid, mine.venue_id);
  return query
    select case when open then p.user_id end, case when open then p.display_name end,
           case when open then date_part('year', age(p.birth_date))::integer end, case when open then p.bio end,
           case when open then p.avatar_path end, case when open then s.started_at end, case when open then p.height_cm end,
           p.department, private.age_band(p.birth_date), not open,
           null::text,
           case when not open then p.avatar_blur end
    from public.venue_sessions s join public.profiles p on p.user_id=s.user_id
    where s.venue_id=mine.venue_id and s.ended_at is null and s.expires_at>now() and s.user_id<>uid
      and p.account_type='personal' and private.profile_complete(p)
      and not private.blocked_between(uid, s.user_id)
      and not exists(select 1 from private.account_restrictions r where r.user_id=s.user_id and r.suspended)
      and not private.is_paused(s.user_id, mine.venue_id)
      and (wants is null or wants='everyone' or (wants='women' and p.gender='woman') or (wants='men' and p.gender='man'))
    order by case when open then s.started_at end desc nulls last, p.department nulls last, 9;
end $function$;

-- The admin's list of reports: unchanged, plus both people's history and the pause.
create or replace function private.admin_reports(p_status text default 'open'::text)
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'created_at',r.created_at,'category',r.category,'details',r.details,'status',r.status,'decision',r.decision,'decided_at',r.decided_at,
      'venue',(select name from private.venues v where v.id=r.venue_id),
      'reporter',private.member_card(r.reporter_id),'reported',private.member_card(r.reported_id),
      'reported_suspended',exists(select 1 from private.account_restrictions a where a.user_id=r.reported_id and a.suspended),
      'reported_report_count',(select count(*) from public.reports x where x.reported_id=r.reported_id),
      'reporter_history',private.report_history(r.reporter_id),
      'reported_history',private.report_history(r.reported_id),
      'reported_paused',r.venue_id is not null and private.is_paused(r.reported_id, r.venue_id),
      'conversation',case
        when r.conversation_id is not null then (select jsonb_agg(jsonb_build_object('from_reported',m.sender_id=r.reported_id,'body',m.body,'created_at',m.created_at) order by m.created_at) from public.messages m where m.conversation_id=r.conversation_id)
        when r.enquiry_id is not null then (select jsonb_build_array(jsonb_build_object('from_reported',e.from_id=r.reported_id,'body',e.message,'created_at',e.created_at))
            || coalesce((select jsonb_agg(jsonb_build_object('from_reported',m.sender_id=r.reported_id,'body',m.body,'created_at',m.created_at) order by m.created_at) from public.enquiry_messages m where m.enquiry_id=e.id),'[]'::jsonb)
          from public.enquiries e where e.id=r.enquiry_id)
        else null end)
    order by r.created_at desc) from public.reports r where p_status is null or r.status=p_status),'[]'::jsonb);
end $function$;

-- The administrator puts the person back in the list (after reading the reports). Logged; the person is told.
create or replace function private.admin_lift_pause(p_user uuid) returns integer language plpgsql security definer set search_path = '' as $$
declare uid uuid := private.require_admin(); n integer;
begin
  update private.report_pauses set lifted_at=now(), lifted_by=uid where user_id=p_user and lifted_at is null and until>now();
  get diagnostics n = row_count;
  if n > 0 then
    perform private.notify(p_user,'visit_resumed','{}'::jsonb,null);
    perform private.log_admin(uid,'pause_lifted',p_user::text,jsonb_build_object('pauses',n));
  end if;
  return n;
end $$;
create or replace function public.admin_lift_pause(p_user uuid) returns integer language sql set search_path = '' as $$ select private.admin_lift_pause(p_user) $$;

revoke all on function private.report_pause_threshold(), private.is_paused(uuid,uuid), private.unreliable_reporter(uuid),
  private.report_history(uuid), private.after_report(), private.paused_cannot_introduce(), private.admin_lift_pause(uuid)
  from public, anon, authenticated;
grant execute on function private.admin_lift_pause(uuid) to authenticated;
revoke all on function public.admin_lift_pause(uuid) from public, anon;
grant execute on function public.admin_lift_pause(uuid) to authenticated, service_role;

commit;
