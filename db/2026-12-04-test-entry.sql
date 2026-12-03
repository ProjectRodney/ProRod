-- UPZONE — 4 December 2026: test mode, « open the app and be in the test place ».
--
-- Asked by DZOFT for the closed test: a tester's visit ends after a few hours, and the app then asks for the QR code
-- again, which remote testers do not have in front of them. Until the test is over, opening the app must show the
-- test place, with the pass, and who is there. In production nothing changes: a place is entered by scanning its QR
-- code on site, and only so.
--
-- How: one server setting, « test_entry_venue », holds the id of the test place. While it is set, a personal account
-- with a completed profile that is in no place is entered into that place when the app opens, through a valid QR code
-- of that place (same length of visit as a scan), and given the simulated pass. Nothing is stored in the app or in the
-- repository: no token, no place id.
--
-- Three locks, so that it cannot survive into production by accident:
--   1. it works only while the setting exists — db/test-entry-off.sql removes it;
--   2. it works only while « simulation » is on: the day payments are real, it stops by itself;
--   3. it never enters someone who is already in a place, nor a professional or event account; a suspended account is
--      refused like everywhere else (require_person).
--
-- Safe to run again. This script does NOT switch the mode on: run db/test-entry-on.sql for that.
begin;

create or replace function private.test_entry_venue() returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v text := private.setting('test_entry_venue') #>> '{}';
begin
  if v is null or (private.setting('simulation'))::boolean is distinct from true then return null; end if;
  return v::uuid;
exception when others then
  return null;  -- a setting that is not a place id switches the mode off, it never raises
end $$;

-- The app reads this to know whether to ask; it carries no id.
create or replace function private.app_settings_public() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('simulation',private.setting('simulation'),'max_session_minutes',private.setting('max_session_minutes'),'pass_rule',private.setting('pass_rule'),
                            'test_entry',private.test_entry_venue() is not null)
$$;

create or replace function private.test_enter() returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid := private.require_person(); vid uuid := private.test_entry_venue(); me public.profiles;
        venue private.venues; inv private.venue_invites; mine public.venue_sessions;
begin
  if vid is null then return jsonb_build_object('entered',false,'reason','off'); end if;
  perform 1 from auth.users where id=uid for update;
  select * into me from public.profiles where user_id=uid;
  if not found or not private.profile_complete(me) or me.account_type is distinct from 'personal' then return jsonb_build_object('entered',false,'reason','profile'); end if;
  mine := private.live_session(uid);
  if mine.id is not null then return jsonb_build_object('entered',false,'reason','already_in_a_place'); end if;
  select * into venue from private.venues where id=vid and active;
  if not found then return jsonb_build_object('entered',false,'reason','place_closed'); end if;
  select * into inv from private.venue_invites where venue_id=vid and revoked_at is null and expires_at>now() order by expires_at desc limit 1;
  if not found then return jsonb_build_object('entered',false,'reason','no_qr_code'); end if;
  update public.venue_sessions set ended_at=now() where user_id=uid and ended_at is null;
  insert into public.venue_sessions(user_id,venue_id,invite_id,venue_name,expires_at)
  values(uid,venue.id,inv.id,venue.name,now()+make_interval(mins=>coalesce(inv.duration_minutes,least(venue.duration_minutes,coalesce((private.setting('max_session_minutes'))::int,180)))))
  returning * into mine;
  insert into public.passes(user_id,venue_id,session_id,kind,simulated,amount_cents,expires_at) values(uid,venue.id,mine.id,'venue_pass',true,0,mine.expires_at);
  return jsonb_build_object('entered',true,'session',to_jsonb(mine));
end $$;

create or replace function public.test_enter() returns jsonb language sql set search_path = '' as $$ select private.test_enter() $$;

revoke all on function private.test_entry_venue(), private.test_enter(), public.test_enter() from public, anon, authenticated;
grant execute on function private.test_enter() to authenticated;
grant execute on function public.test_enter() to authenticated, service_role;

commit;
