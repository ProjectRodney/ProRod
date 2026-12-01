-- UPZONE — 1 December 2026: a client enquiry to a professional was filed as « introduction_received ».
--
-- Found during the screen audit. private.send_enquiry created the professional's notification with the kind
-- « introduction_received » (a « bonjour »), telling them apart only by payload.enquiry. Two consequences:
--   1. push_group puts « introduction_received » in the group « meet » (Rencontres). A professional account never
--      takes part in rencontres, so switching that group off is the natural thing to do — and it silently stopped
--      the professional from being told about new client enquiries.
--   2. The Edge function send-push only receives the kind, never the payload, so the phone's lock screen said
--      « Quelqu'un dit bonjour. » for a client enquiry.
--
-- A client enquiry now has its own kind, « enquiry_received », in the group « messages » (for a professional, enquiries
-- are their messages). Rows already filed wrongly are relabelled. The app already wrote the right sentence from
-- payload.enquiry and keeps doing so for both kinds.
--
-- Safe to run again. After it, redeploy supabase/functions/send-push so the lock screen says « Nouvelle demande. »
-- (without that, the phone falls back to « Nouvelle activité. », which is still correct).
begin;

do $$ begin
  if to_regclass('public.enquiries') is null then raise exception 'Install db/2026-11-26-pro-exchange.sql first.'; end if;
end $$;

-- The list of allowed kinds has to accept the new one before anything writes it.
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind in (
  'account_reinstated','account_restricted','account_warned','conversation_closed','enquiry_received',
  'introduction_received','message_received','reply_received','report_handled','talent_here'));

create or replace function private.push_group(p_kind text) returns text language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('introduction_received','reply_received','conversation_closed') then 'meet'
    when p_kind in ('message_received','enquiry_received') then 'messages'
    when p_kind = 'talent_here' then 'talents'
    else 'account' end
$$;

create or replace function private.send_enquiry(p_pro uuid, p_message text, p_contact text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid := private.require_person(); mine public.venue_sessions; theirs public.venue_sessions; row public.enquiries;
begin
  if p_message is null or char_length(btrim(p_message)) not between 1 and 1000 then raise exception 'message_length'; end if;
  mine := private.live_session(uid); theirs := private.live_session(p_pro);
  if mine.id is null or theirs.id is null or theirs.venue_id<>mine.venue_id then raise exception 'not_co_present'; end if;
  if not exists(select 1 from public.pro_profiles t where t.user_id=p_pro and t.status='approved') then raise exception 'not_co_present'; end if;
  if private.blocked_between(uid,p_pro) then raise exception 'not_co_present'; end if;
  if (select count(*) from public.enquiries e where e.from_id=uid and e.created_at>now()-interval '1 day')>=10 then raise exception 'introduction_limit'; end if;
  insert into public.enquiries(from_id,pro_id,venue_id,message,contact) values(uid,p_pro,mine.venue_id,btrim(p_message),nullif(btrim(p_contact),'')) returning * into row;
  perform private.notify(p_pro,'enquiry_received',jsonb_build_object('from',(select display_name from public.profiles where user_id=uid),'venue',(select name from private.venues where id=mine.venue_id),'enquiry',true),row.id::text);
  return jsonb_build_object('id',row.id);
end $$;

-- Enquiries already filed as a « bonjour »: same notification, right label.
update public.notifications set kind='enquiry_received'
 where kind='introduction_received' and coalesce(payload->>'enquiry','')='true';

revoke all on function private.push_group(text), private.send_enquiry(uuid,text,text) from public, anon, authenticated;
grant execute on function private.send_enquiry(uuid,text,text) to authenticated;

commit;
