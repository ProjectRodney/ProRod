-- UPZONE — 4 December 2026: the switch that shows the real purchase buttons.
--
-- The purchase buttons are built (phone app: mobile/shop.js; pages: src/account.js) but must stay hidden until the
-- operator decides to sell. One server setting, « purchases », decides: absent or anything but true = the buttons do
-- not exist for anyone and nothing changes; true = a phone app that can sell shows « Obtenir mon pass · price », and
-- the store's own payment window opens.
--
-- What this switch does NOT do: it grants nothing. A pass is switched on only by record_purchase, called by the server
-- function that RevenueCat calls once the store has confirmed the payment (db/2026-11-26-purchases.sql). A phone that
-- pretended the switch is on would only see a button that opens the store.
--
-- Test mode (db/2026-12-04-test-entry.sql): while purchases are shown, opening the app still enters the test place
-- but no longer hands out the simulated pass — otherwise a tester would never see the purchase button.
--
-- Safe to run again. This script does NOT switch purchases on: run db/purchases-on.sql for that.
begin;

do $$ begin
  if to_regprocedure('private.test_entry_venue()') is null then raise exception 'Install db/2026-12-04-test-entry.sql first.'; end if;
  if to_regclass('public.purchases') is null then raise exception 'Install db/2026-11-26-purchases.sql first.'; end if;
end $$;

-- True only when the setting is exactly true. Never raises: a wrong value means « off ».
create or replace function private.purchases_on() returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
  return coalesce((private.setting('purchases'))::boolean, false);
exception when others then
  return false;
end $$;

create or replace function private.app_settings_public() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('simulation',private.setting('simulation'),'max_session_minutes',private.setting('max_session_minutes'),'pass_rule',private.setting('pass_rule'),
                            'test_entry',private.test_entry_venue() is not null,'purchases',private.purchases_on())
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
  -- The simulated pass, unless the purchase buttons are being tested: the tester then buys it like anyone will.
  if not private.purchases_on() then
    insert into public.passes(user_id,venue_id,session_id,kind,simulated,amount_cents,expires_at) values(uid,venue.id,mine.id,'venue_pass',true,0,mine.expires_at);
  end if;
  return jsonb_build_object('entered',true,'session',to_jsonb(mine));
end $$;

revoke all on function private.purchases_on() from public, anon, authenticated;

commit;
