-- UPZONE (formerly ANZIAK, P.Rod) — every database function, exported from the live project with pg_get_functiondef (schemas private and public).
-- Regenerate after each migration (docs/verification-log.md says how). Tables, indexes, RLS and storage policies: db/accounts-and-venues.sql.
-- Apply order on a fresh project: tables (db/accounts-and-venues.sql), then this file (definitions, then the grants at the end).

CREATE OR REPLACE FUNCTION private.admin_audit(p_limit integer DEFAULT 100)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'created_at',a.created_at,'action',a.action,'target',a.target,'details',a.details,'admin',(select p.display_name from public.profiles p where p.user_id=a.admin_id)) order by a.created_at desc)
    from (select * from private.admin_actions order by created_at desc limit least(coalesce(p_limit,100),500)) a),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_create_invite(p_venue uuid, p_days integer DEFAULT 30, p_minutes integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); token text; row private.venue_invites;
begin
  if not exists(select 1 from private.venues where id=p_venue) then raise exception 'venue_missing'; end if;
  if p_days is null or p_days not between 1 and 365 then raise exception 'invalid_duration'; end if;
  if p_minutes is not null and p_minutes not between 15 and 720 then raise exception 'invalid_duration'; end if;
  token := translate(encode(extensions.gen_random_bytes(32),'base64'),'+/=','-_');
  insert into private.venue_invites(venue_id,token_hash,expires_at,duration_minutes) values(p_venue,encode(extensions.digest(token,'sha256'),'hex'),now()+make_interval(days=>p_days),p_minutes) returning * into row;
  perform private.log_admin(uid,'invite_created',row.id::text,jsonb_build_object('venue',p_venue,'expires_at',row.expires_at,'duration_minutes',row.duration_minutes));
  return jsonb_build_object('id',row.id,'token',token,'expires_at',row.expires_at,'duration_minutes',row.duration_minutes);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_decide_pro(p_user uuid, p_approve boolean, p_decision text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  update public.pro_profiles set status=case when p_approve then 'approved' else 'rejected' end, decision=p_decision, decided_at=now(), updated_at=now() where user_id=p_user;
  if not found then raise exception 'profile_missing'; end if;
  perform private.notify(p_user,case when p_approve then 'account_reinstated' else 'account_restricted' end,jsonb_build_object('pro',true,'approved',p_approve,'reason',coalesce(p_decision,'')),null);
  perform private.log_admin(uid,case when p_approve then 'pro_approved' else 'pro_rejected' end,p_user::text,null);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_decide_report(p_id uuid, p_status text, p_decision text, p_suspend boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); row public.reports;
begin
  if p_status not in ('reviewed','actioned','dismissed') then raise exception 'invalid_status'; end if;
  update public.reports set status=p_status,decision=nullif(left(p_decision,1000),''),decided_at=now(),decided_by=uid where id=p_id returning * into row;
  if not found then raise exception 'report_missing'; end if;
  if p_suspend then
    insert into private.account_restrictions(user_id,suspended) values(row.reported_id,true) on conflict(user_id) do update set suspended=true;
    update public.venue_sessions set ended_at=now() where user_id=row.reported_id and ended_at is null;
    perform private.notify(row.reported_id,'account_restricted',jsonb_build_object('reason',coalesce(nullif(left(p_decision,300),''),'')),null);
  end if;
  perform private.notify(row.reporter_id,'report_handled',jsonb_build_object('status',p_status),row.id::text);
  perform private.log_admin(uid,'report_decided',p_id::text,jsonb_build_object('status',p_status,'suspend',p_suspend));
end $function$;

CREATE OR REPLACE FUNCTION private.admin_decide_venue(p_id uuid, p_approve boolean, p_decision text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); app public.venue_applications; v private.venues;
begin
  select * into app from public.venue_applications where id=p_id and status='pending' for update;
  if not found then raise exception 'application_missing'; end if;
  if p_approve then
    insert into private.venues(name,category,duration_minutes,address,hours,contact,active) values(app.venue_name,app.category,app.duration_minutes,app.address,app.hours,app.contact,true) returning * into v;
    insert into private.venue_managers(user_id,venue_id) values(app.user_id,v.id) on conflict do nothing;
    update public.venue_applications set status='approved',venue_id=v.id,decision=p_decision,decided_at=now(),decided_by=uid where id=app.id;
    perform private.notify(app.user_id,'account_reinstated',jsonb_build_object('venue',v.name,'approved',true),null);
  else
    update public.venue_applications set status='rejected',decision=p_decision,decided_at=now(),decided_by=uid where id=app.id;
    perform private.notify(app.user_id,'account_restricted',jsonb_build_object('venue',app.venue_name,'rejected',true,'reason',coalesce(p_decision,'')),null);
  end if;
  perform private.log_admin(uid,case when p_approve then 'venue_approved' else 'venue_rejected' end,app.id::text,jsonb_build_object('venue_name',app.venue_name));
  return jsonb_build_object('status',case when p_approve then 'approved' else 'rejected' end,'venue_id',v.id);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_feedback()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'member',case when f.user_id is null then null else private.member_card(f.user_id) end,'account_type',f.account_type,'score',f.score,'change_text',f.change_text,'bug',f.bug,'bug_text',f.bug_text,'context',f.context,'emailed_at',f.emailed_at,'created_at',f.created_at) order by f.created_at desc)
    from (select * from public.feedback order by created_at desc limit 300) f where private.require_admin() is not null),'[]'::jsonb)
$function$;

CREATE OR REPLACE FUNCTION private.admin_members(p_search text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('user_id',p.user_id,'display_name',p.display_name,'age',date_part('year',age(p.birth_date))::int,'complete',private.profile_complete(p),'created_at',p.rules_accepted_at,
      'suspended',exists(select 1 from private.account_restrictions a where a.user_id=p.user_id and a.suspended),
      'reports_against',(select count(*) from public.reports r where r.reported_id=p.user_id),
      'live_venue',(select s.venue_name from public.venue_sessions s where s.user_id=p.user_id and s.ended_at is null and s.expires_at>now() limit 1))
    order by p.rules_accepted_at desc) from public.profiles p where p_search is null or p.display_name ilike '%'||p_search||'%' limit 200),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return jsonb_build_object(
    'venues_active',(select count(*) from private.venues where active),
    'sessions_live',(select count(*) from public.venue_sessions where ended_at is null and expires_at>now()),
    'members',(select count(*) from public.profiles),
    'members_complete',(select count(*) from public.profiles p where private.profile_complete(p)),
    'reports_open',(select count(*) from public.reports where status='open'),
    'suspended',(select count(*) from private.account_restrictions where suspended),
    'conversations_24h',(select count(*) from public.conversations where created_at>now()-interval '24 hours'),
    'introductions_24h',(select count(*) from public.introductions where created_at>now()-interval '24 hours'));
end $function$;

CREATE OR REPLACE FUNCTION private.admin_passes()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'member',private.member_card(p.user_id),'kind',p.kind,'status',p.status,'simulated',p.simulated,'amount_cents',p.amount_cents,'created_at',p.created_at,'expires_at',p.expires_at,'venue',(select name from private.venues v where v.id=p.venue_id)) order by p.created_at desc)
    from (select * from public.passes order by created_at desc limit 200) p where private.require_admin() is not null),'[]'::jsonb)
$function$;

CREATE OR REPLACE FUNCTION private.admin_pro_profiles(p_status text DEFAULT 'pending'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('user_id',t.user_id,'member',private.member_card(t.user_id),'business_name',t.business_name,'professional_name',t.professional_name,'category',t.category,'pitch',t.pitch,'website',t.website,'socials',t.socials,'city',t.city,'status',t.status,'decision',t.decision,'subscription_until',t.subscription_until,'created_at',t.created_at) order by t.created_at desc) from public.pro_profiles t where p_status is null or t.status=p_status),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_refund_pass(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  update public.passes set status='refunded' where id=p_id and status='active';
  if not found then raise exception 'pass_missing'; end if;
  perform private.log_admin(uid,'pass_refunded',p_id::text,null);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_reports(p_status text DEFAULT 'open'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'created_at',r.created_at,'category',r.category,'details',r.details,'status',r.status,'decision',r.decision,'decided_at',r.decided_at,
      'venue',(select name from private.venues v where v.id=r.venue_id),
      'reporter',private.member_card(r.reporter_id),'reported',private.member_card(r.reported_id),
      'reported_suspended',exists(select 1 from private.account_restrictions a where a.user_id=r.reported_id and a.suspended),
      'reported_report_count',(select count(*) from public.reports x where x.reported_id=r.reported_id),
      'conversation',case
        when r.conversation_id is not null then (select jsonb_agg(jsonb_build_object('from_reported',m.sender_id=r.reported_id,'body',m.body,'created_at',m.created_at) order by m.created_at) from public.messages m where m.conversation_id=r.conversation_id)
        when r.enquiry_id is not null then (select jsonb_build_array(jsonb_build_object('from_reported',e.from_id=r.reported_id,'body',e.message,'created_at',e.created_at))
            || coalesce((select jsonb_agg(jsonb_build_object('from_reported',m.sender_id=r.reported_id,'body',m.body,'created_at',m.created_at) order by m.created_at) from public.enquiry_messages m where m.enquiry_id=e.id),'[]'::jsonb)
          from public.enquiries e where e.id=r.enquiry_id)
        else null end)
    order by r.created_at desc) from public.reports r where p_status is null or r.status=p_status),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_restrict(p_user uuid, p_suspended boolean, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  insert into private.account_restrictions(user_id,suspended) values(p_user,coalesce(p_suspended,false)) on conflict(user_id) do update set suspended=excluded.suspended;
  if coalesce(p_suspended,false) then update public.venue_sessions set ended_at=now() where user_id=p_user and ended_at is null; end if;
  perform private.log_admin(uid,case when p_suspended then 'member_suspended' else 'member_reinstated' end,p_user::text,jsonb_build_object('reason',p_reason));
end $function$;

CREATE OR REPLACE FUNCTION private.admin_revoke_invite(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  update private.venue_invites set revoked_at=now() where id=p_id and revoked_at is null;
  update public.venue_sessions set ended_at=now() where invite_id=p_id and ended_at is null;
  perform private.log_admin(uid,'invite_revoked',p_id::text,null);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_save_venue(p_id uuid, p_name text, p_category text, p_duration integer, p_address text, p_active boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); row private.venues;
begin
  if p_name is null or char_length(btrim(p_name)) not between 2 and 100 then raise exception 'name_length'; end if;
  if p_category not in ('restaurant','pub','chicha','nightclub','barber','event','test') then raise exception 'invalid_category'; end if;
  if p_duration is null or p_duration not between 15 and 720 then raise exception 'invalid_duration'; end if;
  if p_id is null then
    insert into private.venues(name,category,duration_minutes,address,active) values(btrim(p_name),p_category,p_duration,nullif(btrim(p_address),''),coalesce(p_active,true)) returning * into row;
  else
    update private.venues set name=btrim(p_name),category=p_category,duration_minutes=p_duration,address=nullif(btrim(p_address),''),active=coalesce(p_active,true) where id=p_id returning * into row;
    if not found then raise exception 'venue_missing'; end if;
    if not row.active then update public.venue_sessions set ended_at=now() where venue_id=row.id and ended_at is null; end if;
  end if;
  perform private.log_admin(uid,'venue_saved',row.id::text,jsonb_build_object('name',row.name,'active',row.active,'duration',row.duration_minutes));
  return jsonb_build_object('id',row.id);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_send_feedback(p_hours integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); api_key text; to_addr text; from_addr text; n integer; avg_score numeric; bugs integer; body text; period text; ids uuid[];
begin
  if p_hours is not null and p_hours not between 1 and 8760 then raise exception 'invalid_duration'; end if;
  select decrypted_secret into api_key from vault.decrypted_secrets where name='brevo_api_key' limit 1;
  to_addr := private.setting('feedback_email') #>> '{}'; from_addr := private.setting('feedback_sender') #>> '{}';
  if api_key is null or to_addr is null or from_addr is null then raise exception 'feedback_email_not_configured'; end if;
  select array_agg(id) into ids from (select f.id from public.feedback f
    where p_hours is null or f.created_at > now() - make_interval(hours => p_hours) order by f.created_at desc limit 300) picked;
  n := coalesce(array_length(ids,1),0);
  if n = 0 then return jsonb_build_object('count',0); end if;
  select round(avg(score),1), count(*) filter (where bug) into avg_score, bugs from public.feedback where id = any(ids);
  period := case when p_hours is null then 'Tous les retours' else 'Retours des ' || p_hours || ' dernières heures' end;
  select 'UPZONE · retours des membres' || E'\n' || period || ' · envoyé le ' || to_char(now() at time zone 'Europe/Paris','DD/MM/YYYY HH24:MI') || E'\n' ||
         n || ' retour(s) · note moyenne ' || avg_score || '/4 · ' || bugs || ' bug(s) signalé(s)' || E'\n\n' ||
         string_agg(
           '— Retour ' || rn || ' · ' || to_char(created_at at time zone 'Europe/Paris','DD/MM/YYYY HH24:MI') || ' —' || E'\n' ||
           'Note : ' || score || '/4' || E'\n' ||
           'Compte : ' || coalesce(who,'(supprimé)') || ' · type ' || coalesce(account_type,'?') || E'\n' ||
           'Utilisation : ' || coalesce(context->>'minutes','?') || ' min · ' || case when context->>'installed'='true' then 'application installée' else 'navigateur' end || E'\n' ||
           case when change_text is not null then 'À changer en premier : ' || change_text || E'\n' else '' end ||
           case when bug then 'Bug : ' || coalesce(bug_text,'signalé sans détail') || E'\n' else '' end,
           E'\n' order by created_at)
    into body from (select f.*, (select display_name from public.profiles p where p.user_id=f.user_id) as who, row_number() over (order by f.created_at) as rn
                    from public.feedback f where f.id = any(ids)) x;
  perform net.http_post(url:='https://api.brevo.com/v3/smtp/email',
    headers:=jsonb_build_object('api-key',api_key,'content-type','application/json','accept','application/json'),
    body:=jsonb_build_object('sender',jsonb_build_object('email',from_addr,'name','UPZONE'),'to',jsonb_build_array(jsonb_build_object('email',to_addr)),'subject','[UPZONE] Retours regroupés (' || n || ')','textContent',body));
  update public.feedback set emailed_at=now() where emailed_at is null and id = any(ids);
  perform private.log_admin(uid,'feedback_sent',null,jsonb_build_object('count',n,'hours',p_hours));
  return jsonb_build_object('count',n,'to',to_addr);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_update_invite(p_id uuid, p_minutes integer DEFAULT NULL::integer, p_apply boolean DEFAULT true, p_days integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); inv private.venue_invites; n integer := 0;
begin
  select * into inv from private.venue_invites where id=p_id and revoked_at is null and expires_at>now() for update;
  if not found then raise exception 'invite_missing'; end if;
  if p_minutes is null and p_days is null then raise exception 'nothing_to_change'; end if;
  if p_minutes is not null and p_minutes not between 15 and 720 then raise exception 'invalid_duration'; end if;
  if p_days is not null and p_days not between 1 and 365 then raise exception 'invalid_duration'; end if;
  if p_minutes is not null then
    update private.venue_invites set duration_minutes=p_minutes where id=p_id;
    if coalesce(p_apply,true) then
      -- A visit lasts the new length counted from its own start; one that began longer ago than that ends now.
      -- The pass taken for a visit ends with that visit: it follows the visit's new end, or the member would lose the
      -- unveiled view at the old time while still inside.
      with moved as (
        update public.venue_sessions set expires_at=started_at+make_interval(mins=>p_minutes)
          where invite_id=p_id and ended_at is null and expires_at>now() returning id, expires_at
      ), passes_moved as (
        update public.passes p set expires_at=m.expires_at from moved m
          where p.session_id=m.id and p.kind='venue_pass' and p.status='active' returning 1
      )
      select count(*) into n from moved;
    end if;
  end if;
  -- Pushing back the last day adds days to it; it never brings it closer.
  if p_days is not null then update private.venue_invites set expires_at=least(expires_at+make_interval(days=>p_days),now()+interval '365 days') where id=p_id; end if;
  select * into inv from private.venue_invites where id=p_id;
  perform private.log_admin(uid,'invite_updated',p_id::text,jsonb_build_object('duration_minutes',inv.duration_minutes,'expires_at',inv.expires_at,'visits_changed',n));
  return jsonb_build_object('id',inv.id,'duration_minutes',inv.duration_minutes,'expires_at',inv.expires_at,'visits_changed',n);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_venue_applications(p_status text DEFAULT 'pending'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'venue_name',a.venue_name,'category',a.category,'address',a.address,'hours',a.hours,'contact',a.contact,'duration_minutes',a.duration_minutes,'status',a.status,'decision',a.decision,'created_at',a.created_at,'applicant',(select display_name from public.profiles where user_id=a.user_id)) order by a.created_at desc) from public.venue_applications a where p_status is null or a.status=p_status),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_venues()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'name',v.name,'category',v.category,'duration_minutes',v.duration_minutes,'address',v.address,'active',v.active,
      'live',(select count(*) from public.venue_sessions s where s.venue_id=v.id and s.ended_at is null and s.expires_at>now()),
      'invites',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'expires_at',i.expires_at,'duration_minutes',i.duration_minutes,'revoked_at',i.revoked_at,
        'uses',(select count(*) from public.venue_sessions s where s.invite_id=i.id),
        'live',(select count(*) from public.venue_sessions s where s.invite_id=i.id and s.ended_at is null and s.expires_at>now())) order by i.expires_at desc) from private.venue_invites i where i.venue_id=v.id),'[]'::jsonb)) order by v.name) from private.venues v),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_warn_member(p_report uuid, p_message text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); row public.reports;
begin
  select * into row from public.reports where id=p_report;
  if not found then raise exception 'report_missing'; end if;
  perform private.notify(row.reported_id,'account_warned',jsonb_build_object('message',coalesce(nullif(left(btrim(p_message),300),''),'')),null);
  update public.reports set status=case when status='open' then 'actioned' else status end, decided_at=coalesce(decided_at,now()), decided_by=coalesce(decided_by,uid) where id=p_report;
  perform private.log_admin(uid,'member_warned',row.reported_id::text,jsonb_build_object('report',p_report));
end $function$;

CREATE OR REPLACE FUNCTION private.age_band(p_birth date)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case when a is null then null when a <= 20 then '18-20' else (21 + 5*((a-21)/5))::text || '-' || (25 + 5*((a-21)/5))::text end
  from (select date_part('year', age(p_birth))::int as a) x
$function$;

CREATE OR REPLACE FUNCTION private.announce_talent(p_pro uuid, p_session venue_sessions)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s record; n integer := 0;
begin
  if p_session.id is null or not private.talent_listed(p_pro) then return 0; end if;
  for s in select v.id, v.user_id from public.venue_sessions v
    where v.venue_id=p_session.venue_id and v.ended_at is null and v.expires_at>now() and v.user_id<>p_pro loop
    if private.send_talent_alert(s.user_id, s.id, p_pro, p_session.venue_name) then n := n+1; end if;
  end loop;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION private.app_settings_public()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('simulation',private.setting('simulation'),'max_session_minutes',private.setting('max_session_minutes'),'pass_rule',private.setting('pass_rule'),
                            'test_entry',private.test_entry_venue() is not null,'purchases',private.purchases_on())
$function$;

CREATE OR REPLACE FUNCTION private.apply_venue(p_name text, p_category text, p_address text, p_hours text, p_contact text, p_duration integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); row public.venue_applications;
begin
  if not exists(select 1 from public.profiles p where p.user_id=uid and p.account_type='venue') then raise exception 'venue_account_required'; end if;
  if not exists(select 1 from public.profiles p where p.user_id=uid and private.profile_complete(p)) then raise exception 'profile_required'; end if;
  if exists(select 1 from public.venue_applications a where a.user_id=uid and a.status='pending') then raise exception 'application_pending'; end if;
  insert into public.venue_applications(user_id,venue_name,category,address,hours,contact,duration_minutes)
  values(uid,btrim(p_name),p_category,btrim(p_address),nullif(btrim(p_hours),''),nullif(btrim(p_contact),''),least(coalesce(p_duration,60),180)) returning * into row;
  return jsonb_build_object('id',row.id,'status',row.status);
end $function$;

CREATE OR REPLACE FUNCTION private.block_member(p_user uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'verified_account_required' using errcode='42501'; end if;
  if p_user is null or p_user=uid then raise exception 'invalid_recipient'; end if;
  if not private.has_met(uid,p_user) then raise exception 'invalid_recipient'; end if;
  insert into public.blocks(blocker_id,blocked_id) values(uid,p_user) on conflict do nothing;
  update public.conversations set closed_at=now(), closed_by=uid where closed_at is null and ((a_id=uid and b_id=p_user) or (a_id=p_user and b_id=uid));
  update public.introductions set status='declined', responded_at=now() where status='pending' and ((sender_id=uid and recipient_id=p_user) or (sender_id=p_user and recipient_id=uid));
end $function$;

CREATE OR REPLACE FUNCTION private.blocked_between(a uuid, b uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists(select 1 from public.blocks where (blocker_id=a and blocked_id=b) or (blocker_id=b and blocked_id=a))
$function$;

CREATE OR REPLACE FUNCTION private.bot_as(p_uid uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  select set_config('request.jwt.claims', case when p_uid is null then '' else jsonb_build_object('sub',p_uid::text,'role','authenticated')::text end, true)::void
$function$;

CREATE OR REPLACE FUNCTION private.buy_pass_simulated()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); mine public.venue_sessions; row public.passes;
begin
  if (private.setting('simulation'))::boolean is distinct from true then raise exception 'simulation_only'; end if;
  mine := private.live_session(uid);
  if mine.id is null then raise exception 'no_live_session'; end if;
  select * into row from public.passes where user_id=uid and venue_id=mine.venue_id and status='active' and kind='venue_pass' and expires_at>now();
  if found then return jsonb_build_object('id',row.id,'expires_at',row.expires_at,'simulated',row.simulated,'already',true); end if;
  insert into public.passes(user_id,venue_id,session_id,kind,simulated,amount_cents,expires_at) values(uid,mine.venue_id,mine.id,'venue_pass',true,0,mine.expires_at) returning * into row;
  return jsonb_build_object('id',row.id,'expires_at',row.expires_at,'simulated',row.simulated,'already',false);
end $function$;

CREATE OR REPLACE FUNCTION private.clear_places()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); n int;
begin
  update public.venue_sessions set history_hidden_at=now() where user_id=uid and history_hidden_at is null;
  get diagnostics n = row_count;
  return jsonb_build_object('hidden', n);
end $function$;

CREATE OR REPLACE FUNCTION private.close_conversation(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); conv public.conversations;
begin
  update public.conversations set closed_at=now(), closed_by=uid where id=p_id and (a_id=uid or b_id=uid) and closed_at is null returning * into conv;
  if found then perform private.notify(case when conv.a_id=uid then conv.b_id else conv.a_id end,'conversation_closed',jsonb_build_object('conversation',conv.id),conv.id::text); end if;
end $function$;

CREATE OR REPLACE FUNCTION private.close_enquiries_on_block()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.enquiries set closed_at=now(), closed_by=new.blocker_id
    where closed_at is null and ((from_id=new.blocker_id and pro_id=new.blocked_id) or (from_id=new.blocked_id and pro_id=new.blocker_id));
  return new;
end $function$;

CREATE OR REPLACE FUNCTION private.close_enquiry(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person();
begin
  update public.enquiries set closed_at=now(), closed_by=uid where id=p_id and (from_id=uid or pro_id=uid) and closed_at is null;
  if not found and not exists(select 1 from public.enquiries where id=p_id and (from_id=uid or pro_id=uid)) then raise exception 'enquiry_missing'; end if;
end $function$;

CREATE OR REPLACE FUNCTION private.co_present(viewer uuid, owner uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select viewer is not null and owner is not null and viewer <> owner and exists (
    select 1 from public.venue_sessions a join public.venue_sessions b on a.venue_id=b.venue_id
    where a.user_id=viewer and a.ended_at is null and a.expires_at>now()
      and b.user_id=owner and b.ended_at is null and b.expires_at>now()
  ) and not private.blocked_between(viewer, owner)
$function$;

CREATE OR REPLACE FUNCTION private.co_present_in(p_conv conversations, p_uid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists(select 1 from public.venue_sessions a join public.venue_sessions b on b.venue_id=a.venue_id
    where a.user_id=p_uid and b.user_id=case when p_conv.a_id=p_uid then p_conv.b_id else p_conv.a_id end
      and a.venue_id=p_conv.venue_id and a.ended_at is null and a.expires_at>now() and b.ended_at is null and b.expires_at>now())
$function$;

CREATE OR REPLACE FUNCTION private.conversation_messages(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); conv public.conversations; other uuid; msgs jsonb; mine_count int; theirs_count int; locked boolean; live boolean;
begin
  select * into conv from public.conversations where id=p_id and (a_id=uid or b_id=uid);
  if not found then raise exception 'conversation_unavailable'; end if;
  other := case when conv.a_id=uid then conv.b_id else conv.a_id end;
  if private.blocked_between(uid,other) then raise exception 'conversation_unavailable'; end if;
  locked := private.needs_pass(conv,uid); live := private.co_present_in(conv,uid);
  select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'body',case when private.message_hidden(conv,uid,m.sender_id,m.created_at) then null else m.body end,'locked',private.message_hidden(conv,uid,m.sender_id,m.created_at),'mine',m.sender_id=uid,'created_at',m.created_at) order by m.created_at),'[]'::jsonb) into msgs from public.messages m where m.conversation_id=conv.id;
  select count(*) filter (where sender_id=uid), count(*) filter (where sender_id=other) into mine_count, theirs_count from public.messages where conversation_id=conv.id;
  insert into public.conversation_reads(conversation_id,user_id) values(conv.id,uid) on conflict(conversation_id,user_id) do update set read_at=now();
  update public.notifications set read_at=now() where user_id=uid and read_at is null and kind in ('reply_received','message_received','conversation_closed') and (payload->>'key'=conv.id::text or payload->>'key'=conv.id::text||':meeting');
  return jsonb_build_object('id',conv.id,'closed_at',conv.closed_at,'closed_by_me',conv.closed_by=uid,'closed_reason',conv.closed_reason,'with',private.member_card(other),'venue',(select name from private.venues v where v.id=conv.venue_id),'venue_id',conv.venue_id,'locked',locked,'live',live,'messages',msgs,
    'meeting',private.meeting_state(conv,uid)||jsonb_build_object('can_ask',conv.closed_at is null and live and mine_count>=2 and theirs_count>=2));
end $function$;

CREATE OR REPLACE FUNCTION private.delete_account()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'verified_account_required' using errcode='42501'; end if;
  delete from auth.users where id=uid;
end $function$;

CREATE OR REPLACE FUNCTION private.delete_push_subscription(p_endpoint text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  delete from public.push_subscriptions where endpoint=p_endpoint and user_id=uid;
end $function$;

CREATE OR REPLACE FUNCTION private.end_conversation(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); conv public.conversations;
begin
  if p_reason is null or p_reason not in ('not_available','left_venue','not_interested','other') then raise exception 'invalid_reason'; end if;
  update public.conversations set closed_at=now(), closed_by=uid, closed_reason=p_reason where id=p_id and (a_id=uid or b_id=uid) and closed_at is null returning * into conv;
  if found then perform private.notify(case when conv.a_id=uid then conv.b_id else conv.a_id end,'conversation_closed',jsonb_build_object('conversation',conv.id,'reason',p_reason),conv.id::text); end if;
end $function$;

CREATE OR REPLACE FUNCTION private.enquiry_block(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); e public.enquiries;
begin
  select * into e from public.enquiries where id=p_id and (from_id=uid or pro_id=uid);
  if not found then raise exception 'enquiry_missing'; end if;
  perform private.block_member(case when uid=e.pro_id then e.from_id else e.pro_id end);
  update public.enquiries set closed_at=coalesce(closed_at,now()), closed_by=coalesce(closed_by,uid) where id=e.id;
end $function$;

CREATE OR REPLACE FUNCTION private.enquiry_open(e enquiries)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select e.closed_at is null and not private.blocked_between(e.from_id,e.pro_id)
    and not exists(select 1 from private.account_restrictions r where r.user_id in (e.from_id,e.pro_id) and r.suspended)
    and exists(select 1 from public.pro_profiles t join public.profiles p on p.user_id=t.user_id
               where t.user_id=e.pro_id and t.status='approved' and p.account_type='pro')
$function$;

CREATE OR REPLACE FUNCTION private.enquiry_pro_streak(e enquiries)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select count(*)::integer from public.enquiry_messages m where m.enquiry_id=e.id and m.sender_id=e.pro_id
    and m.created_at > coalesce((select max(x.created_at) from public.enquiry_messages x where x.enquiry_id=e.id and x.sender_id=e.from_id), e.created_at)
$function$;

CREATE OR REPLACE FUNCTION private.enquiry_report(p_id uuid, p_category text, p_details text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); e public.enquiries; r jsonb;
begin
  select * into e from public.enquiries where id=p_id and (from_id=uid or pro_id=uid);
  if not found then raise exception 'enquiry_missing'; end if;
  r := private.report_member(case when uid=e.pro_id then e.from_id else e.pro_id end,p_category,p_details,null);
  update public.reports set enquiry_id=e.id where id=(r->>'id')::uuid;
  update public.enquiries set closed_at=coalesce(closed_at,now()), closed_by=coalesce(closed_by,uid) where id=e.id;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION private.enquiry_thread(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); e public.enquiries; is_pro boolean; open boolean;
begin
  select * into e from public.enquiries where id=p_id and (from_id=uid or pro_id=uid);
  if not found then raise exception 'enquiry_missing'; end if;
  is_pro := uid=e.pro_id; open := private.enquiry_open(e);
  if is_pro then update public.enquiries set pro_read_at=clock_timestamp() where id=e.id;
  else update public.enquiries set from_read_at=clock_timestamp() where id=e.id; end if;
  update public.notifications set read_at=now() where user_id=uid and read_at is null and payload->>'key' in (e.id::text,'enquiry:'||e.id::text);
  return jsonb_build_object('id',e.id,'role',case when is_pro then 'pro' else 'member' end,
    'with',case when is_pro then (select p.display_name from public.profiles p where p.user_id=e.from_id)
                else (select coalesce(nullif(btrim(t.business_name),''),t.professional_name) from public.pro_profiles t where t.user_id=e.pro_id) end,
    'category',case when is_pro then null else (select t.category from public.pro_profiles t where t.user_id=e.pro_id) end,
    'venue',(select v.name from private.venues v where v.id=e.venue_id),
    'contact',e.contact,'created_at',e.created_at,'open',open,'closed_by_me',e.closed_by=uid,
    'wait',is_pro and open and private.enquiry_pro_streak(e)>=3,
    'messages',jsonb_build_array(jsonb_build_object('id',e.id,'mine',not is_pro,'body',e.message,'created_at',e.created_at))
      || coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'mine',m.sender_id=uid,'body',m.body,'created_at',m.created_at) order by m.created_at)
                   from public.enquiry_messages m where m.enquiry_id=e.id),'[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION private.exchanged_with(a uuid, b uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a is not null and b is not null and a <> b and (
    exists(select 1 from public.introductions i where (i.sender_id=a and i.recipient_id=b) or (i.sender_id=b and i.recipient_id=a))
    or exists(select 1 from public.enquiries e where (e.from_id=a and e.pro_id=b) or (e.from_id=b and e.pro_id=a)))
$function$;

CREATE OR REPLACE FUNCTION private.has_met(a uuid, b uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select private.exchanged_with(a,b) or exists(
    select 1 from public.venue_sessions x join public.venue_sessions y on x.venue_id=y.venue_id
    where x.user_id=a and y.user_id=b
      and x.started_at < coalesce(y.ended_at,y.expires_at) and y.started_at < coalesce(x.ended_at,x.expires_at)
      and greatest(x.started_at,y.started_at) > now()-interval '7 days')
$function$;

CREATE OR REPLACE FUNCTION private.hide_place(p_venue uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); n int;
begin
  if p_venue is null then raise exception 'invalid_place'; end if;
  update public.venue_sessions set history_hidden_at=now()
   where user_id=uid and venue_id=p_venue and history_hidden_at is null;
  get diagnostics n = row_count;
  return jsonb_build_object('hidden', n);
end $function$;

CREATE OR REPLACE FUNCTION private.is_pro(p_user uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists(select 1 from public.profiles p where p.user_id=p_user and p.account_type='pro')
$function$;

CREATE OR REPLACE FUNCTION private.join_venue(p_token text)
 RETURNS venue_sessions
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); invitation private.venue_invites; venue private.venues; result public.venue_sessions; me public.profiles;
begin
  perform 1 from auth.users where id=uid for update;
  select * into me from public.profiles where user_id=uid;
  if not found or not private.profile_complete(me) then raise exception 'profile_required'; end if;
  perform private.preview_venue(p_token);
  select * into invitation from private.venue_invites where token_hash=encode(extensions.digest(p_token,'sha256'),'hex') for share;
  select * into venue from private.venues where id=invitation.venue_id for share;
  if invitation.revoked_at is not null or invitation.expires_at<=now() or not venue.active then raise exception 'invalid_invitation'; end if;
  select * into result from public.venue_sessions where user_id=uid and invite_id=invitation.id and ended_at is null and expires_at>now();
  if found then return result; end if;
  update public.venue_sessions set ended_at=now() where user_id=uid and ended_at is null;
  insert into public.venue_sessions(user_id,venue_id,invite_id,venue_name,expires_at)
  values(uid,venue.id,invitation.id,venue.name,now()+make_interval(mins=>coalesce(invitation.duration_minutes,least(venue.duration_minutes,coalesce((private.setting('max_session_minutes'))::int,180))))) returning * into result;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION private.leave_venue()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'verified_account_required' using errcode='42501'; end if;
  perform 1 from auth.users where id=uid for update;
  update public.venue_sessions set ended_at=now() where user_id=uid and ended_at is null;
end $function$;

CREATE OR REPLACE FUNCTION private.live_session(uid uuid)
 RETURNS venue_sessions
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select s from public.venue_sessions s where s.user_id=uid and s.ended_at is null and s.expires_at>now() limit 1
$function$;

CREATE OR REPLACE FUNCTION private.log_admin(p_admin uuid, p_action text, p_target text, p_details jsonb DEFAULT NULL::jsonb)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  insert into private.admin_actions(admin_id,action,target,details) values(p_admin,p_action,p_target,p_details)
$function$;

CREATE OR REPLACE FUNCTION private.meeting_answer(p_conversation uuid, p_yes boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); conv public.conversations; other uuid; mine_count int; theirs_count int;
begin
  select * into conv from public.conversations where id=p_conversation and (a_id=uid or b_id=uid) for update;
  if not found or conv.closed_at is not null then raise exception 'conversation_unavailable'; end if;
  other := case when conv.a_id=uid then conv.b_id else conv.a_id end;
  if private.blocked_between(uid,other) then raise exception 'conversation_unavailable'; end if;
  if not private.co_present_in(conv,uid) then raise exception 'visit_over'; end if;
  select count(*) filter (where sender_id=uid), count(*) filter (where sender_id=other) into mine_count, theirs_count from public.messages where conversation_id=conv.id;
  if mine_count<2 or theirs_count<2 then raise exception 'meeting_too_early'; end if;
  if conv.a_id=uid then update public.conversations set meeting_a=p_yes, meeting_prompted_at=coalesce(meeting_prompted_at,now()) where id=conv.id returning * into conv;
  else update public.conversations set meeting_b=p_yes, meeting_prompted_at=coalesce(meeting_prompted_at,now()) where id=conv.id returning * into conv; end if;
  if conv.meeting_a is true and conv.meeting_b is true and conv.meeting_agreed_at is null then
    update public.conversations set meeting_agreed_at=now() where id=conv.id returning * into conv;
    perform private.notify(other,'reply_received',jsonb_build_object('from',(select display_name from public.profiles where user_id=uid),'conversation',conv.id,'meeting',true),conv.id::text||':meeting');
  end if;
  return private.meeting_state(conv,uid);
end $function$;

CREATE OR REPLACE FUNCTION private.meeting_state(conv conversations, uid uuid)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'eligible', conv.closed_at is null,
    'my_answer', case when conv.a_id=uid then conv.meeting_a else conv.meeting_b end,
    'other_answered', (case when conv.a_id=uid then conv.meeting_b else conv.meeting_a end) is not null,
    'agreed', conv.meeting_agreed_at is not null,
    'agreed_at', conv.meeting_agreed_at)
$function$;

CREATE OR REPLACE FUNCTION private.member_card(p_user uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('user_id',p.user_id,'display_name',p.display_name,'age',date_part('year',age(p.birth_date))::int,'bio',p.bio,'avatar_path',p.avatar_path,'height_cm',p.height_cm,'department',p.department)
  from public.profiles p where p.user_id=p_user
$function$;

CREATE OR REPLACE FUNCTION private.message_hidden(p_conv conversations, p_uid uuid, p_sender uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p_sender<>p_uid and (private.setting('pass_rule') #>> '{}')='everyone'
     and not exists(select 1 from public.passes p where p.user_id=p_uid and p.venue_id=p_conv.venue_id and p.status='active' and p.kind='venue_pass' and p.expires_at>=p_at)
$function$;

CREATE OR REPLACE FUNCTION private.my_account_type()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select account_type from public.profiles where user_id=auth.uid()),(select account_type from private.account_choices where user_id=auth.uid()))
$function$;

CREATE OR REPLACE FUNCTION private.my_data_export()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  return jsonb_build_object(
    'exported_at',now(),
    'account',(select jsonb_build_object('email',u.email,'created_at',u.created_at,'last_sign_in_at',u.last_sign_in_at) from auth.users u where u.id=uid),
    'profile',(select to_jsonb(p) from public.profiles p where p.user_id=uid),
    'venue_sessions',(select coalesce(jsonb_agg(jsonb_build_object('venue',s.venue_name,'started_at',s.started_at,'expires_at',s.expires_at,'ended_at',s.ended_at) order by s.started_at),'[]'::jsonb) from public.venue_sessions s where s.user_id=uid),
    'introductions_sent',(select coalesce(jsonb_agg(jsonb_build_object('to',(select display_name from public.profiles where user_id=i.recipient_id),'message',i.message,'created_at',i.created_at,'status',case when i.status='accepted' then 'accepted' else 'pending' end) order by i.created_at),'[]'::jsonb) from public.introductions i where i.sender_id=uid),
    'introductions_received',(select coalesce(jsonb_agg(jsonb_build_object('from',(select display_name from public.profiles where user_id=i.sender_id),'message',i.message,'created_at',i.created_at,'status',i.status) order by i.created_at),'[]'::jsonb) from public.introductions i where i.recipient_id=uid),
    'conversations',(select coalesce(jsonb_agg(jsonb_build_object('with',(select display_name from public.profiles where user_id=case when c.a_id=uid then c.b_id else c.a_id end),'created_at',c.created_at,'closed_at',c.closed_at,
        'messages',(select coalesce(jsonb_agg(jsonb_build_object('mine',m.sender_id=uid,'body',case when private.message_hidden(c,uid,m.sender_id,m.created_at) then null else m.body end,'created_at',m.created_at) order by m.created_at),'[]'::jsonb) from public.messages m where m.conversation_id=c.id)) order by c.created_at),'[]'::jsonb) from public.conversations c where c.a_id=uid or c.b_id=uid),
    'blocks',(select coalesce(jsonb_agg(jsonb_build_object('blocked',(select display_name from public.profiles where user_id=b.blocked_id and private.exchanged_with(uid,b.blocked_id)),'created_at',b.created_at)),'[]'::jsonb) from public.blocks b where b.blocker_id=uid),
    'reports_made',(select coalesce(jsonb_agg(jsonb_build_object('category',r.category,'details',r.details,'created_at',r.created_at,'status',r.status)),'[]'::jsonb) from public.reports r where r.reporter_id=uid),
    'notifications',(select coalesce(jsonb_agg(jsonb_build_object('kind',n.kind,'created_at',n.created_at,'read_at',n.read_at)),'[]'::jsonb) from public.notifications n where n.user_id=uid));
end $function$;

CREATE OR REPLACE FUNCTION private.my_enquiries()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person();
begin
  return coalesce((select jsonb_agg(x.row order by x.last_at desc) from (
    select greatest(e.created_at,coalesce(l.created_at,e.created_at)) as last_at,
      jsonb_build_object('id',e.id,
        'with',(select coalesce(nullif(btrim(t.business_name),''),t.professional_name) from public.pro_profiles t where t.user_id=e.pro_id),
        'category',(select t.category from public.pro_profiles t where t.user_id=e.pro_id),
        'last',left(coalesce(l.body,e.message),90),'last_mine',coalesce(l.sender_id,e.from_id)=uid,
        'last_at',greatest(e.created_at,coalesce(l.created_at,e.created_at)),
        'unread',(select count(*) from public.enquiry_messages m where m.enquiry_id=e.id and m.sender_id<>uid and m.created_at>coalesce(e.from_read_at,e.created_at)),
        'open',private.enquiry_open(e)) as row
    from (select * from public.enquiries where from_id=uid order by created_at desc limit 50) e
    left join lateral (select m.body,m.sender_id,m.created_at from public.enquiry_messages m where m.enquiry_id=e.id order by m.created_at desc limit 1) l on true
    where not private.blocked_between(uid,e.pro_id)) x),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.my_inbox()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); received jsonb; sent jsonb; convs jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'message',i.message,'created_at',i.created_at,'venue',(select name from private.venues v where v.id=i.venue_id),'from',private.member_card(i.sender_id)) order by i.created_at desc),'[]'::jsonb)
  into received from public.introductions i where i.recipient_id=uid and i.status='pending' and not private.blocked_between(uid,i.sender_id)
    and not exists(select 1 from private.account_restrictions r where r.user_id=i.sender_id and r.suspended);
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'message',i.message,'created_at',i.created_at,'status',case when i.status='accepted' then 'accepted' else 'pending' end,'to',private.member_card(i.recipient_id)) order by i.created_at desc),'[]'::jsonb)
  into sent from public.introductions i where i.sender_id=uid and i.created_at>now()-interval '7 days' and not exists(select 1 from public.conversations c where c.introduction_id=i.id);
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'created_at',c.created_at,'closed_at',c.closed_at,'closed_by_me',c.closed_by=uid,'closed_reason',c.closed_reason,'venue',(select name from private.venues v where v.id=c.venue_id),
      'with',private.member_card(case when c.a_id=uid then c.b_id else c.a_id end),
      'last',(select jsonb_build_object('body',case when private.message_hidden(c,uid,m.sender_id,m.created_at) then null else m.body end,'locked',private.message_hidden(c,uid,m.sender_id,m.created_at),'mine',m.sender_id=uid,'created_at',m.created_at) from public.messages m where m.conversation_id=c.id order by m.created_at desc limit 1),
      'unread',(select count(*) from public.messages m where m.conversation_id=c.id and m.sender_id<>uid and m.created_at>coalesce((select r.read_at from public.conversation_reads r where r.conversation_id=c.id and r.user_id=uid),'epoch'::timestamptz)))
    order by coalesce((select max(m.created_at) from public.messages m where m.conversation_id=c.id),c.created_at) desc),'[]'::jsonb)
  into convs from public.conversations c where (c.a_id=uid or c.b_id=uid) and not private.blocked_between(uid,case when c.a_id=uid then c.b_id else c.a_id end);
  return jsonb_build_object('received',received,'sent',sent,'conversations',convs);
end $function$;

CREATE OR REPLACE FUNCTION private.my_notifications(p_mark_read boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); result jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('id',n.id,'kind',n.kind,'payload',n.payload - 'key','created_at',n.created_at,'read',n.read_at is not null) order by n.created_at desc),'[]'::jsonb)
  into result from (select * from public.notifications where user_id=uid order by created_at desc limit 50) n;
  if p_mark_read then update public.notifications set read_at=now() where user_id=uid and read_at is null; end if;
  return jsonb_build_object('items',result,'unread',(select count(*) from public.notifications where user_id=uid and read_at is null));
end $function$;

CREATE OR REPLACE FUNCTION private.my_passes()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'kind',p.kind,'status',p.status,'simulated',p.simulated,'amount_cents',p.amount_cents,'created_at',p.created_at,'expires_at',p.expires_at,'venue',(select name from private.venues v where v.id=p.venue_id),'active',p.status='active' and p.expires_at>now()) order by p.created_at desc)
    from public.passes p where p.user_id=private.require_member()),'[]'::jsonb)
$function$;

CREATE OR REPLACE FUNCTION private.my_places()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'venue', x.venue_id, 'name', v.name, 'category', v.category, 'open', v.active,
      'visits', x.visits, 'last_visit', x.last_visit,
      'announcement', case when v.active then (select a.body from public.venue_announcements a
        where a.venue_id=x.venue_id and a.expires_at>now() order by a.created_at desc limit 1) end
    ) order by x.last_visit desc)
    from (select s.venue_id, count(*)::int as visits, max(s.started_at) as last_visit
          from public.venue_sessions s
          where s.user_id=uid and s.history_hidden_at is null and s.started_at>now()-interval '90 days'
          group by s.venue_id) x
    join private.venues v on v.id=x.venue_id
    where v.category<>'event'), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.my_pro_profile()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); row public.pro_profiles;
begin
  select * into row from public.pro_profiles where user_id=uid;
  if not found then return null; end if;
  return jsonb_build_object('business_name',row.business_name,'professional_name',row.professional_name,'category',row.category,'pitch',row.pitch,'website',row.website,'socials',row.socials,'city',row.city,'status',row.status,'decision',row.decision,'subscription_until',row.subscription_until,'subscription_active',row.subscription_until is not null and row.subscription_until>now(),
    'enquiries',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'message',e.message,'contact',e.contact,'created_at',e.created_at,'from',(select display_name from public.profiles where user_id=e.from_id),'venue',(select name from private.venues where id=e.venue_id),
        'unread',(select count(*) from public.enquiry_messages m where m.enquiry_id=e.id and m.sender_id<>uid and m.created_at>coalesce(e.pro_read_at,e.created_at)) + case when e.pro_read_at is null then 1 else 0 end,
        'answered',exists(select 1 from public.enquiry_messages m where m.enquiry_id=e.id and m.sender_id=uid),
        'last_at',greatest(e.created_at,coalesce((select max(m.created_at) from public.enquiry_messages m where m.enquiry_id=e.id),e.created_at)),
        'open',private.enquiry_open(e)) order by e.created_at desc)
      from (select * from public.enquiries where pro_id=uid and not private.blocked_between(uid,from_id) order by created_at desc limit 50) e),'[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION private.my_venue()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); v private.venues; app public.venue_applications;
begin
  select v2.* into v from private.venues v2 join private.venue_managers m on m.venue_id=v2.id where m.user_id=uid limit 1;
  if not found then
    select * into app from public.venue_applications where user_id=uid order by created_at desc limit 1;
    return jsonb_build_object('venue',null,'application',case when app.id is null then null else jsonb_build_object('id',app.id,'status',app.status,'venue_name',app.venue_name,'decision',app.decision,'created_at',app.created_at) end);
  end if;
  return jsonb_build_object('venue',jsonb_build_object('id',v.id,'name',v.name,'category',v.category,'address',v.address,'hours',v.hours,'contact',v.contact,'duration_minutes',v.duration_minutes,'active',v.active,
      'present',(select count(*) from public.venue_sessions s where s.venue_id=v.id and s.ended_at is null and s.expires_at>now()),
      'today',(select count(*) from public.venue_sessions s where s.venue_id=v.id and s.started_at>now()-interval '24 hours'),
      'open_reports',(select count(*) from public.reports r where r.venue_id=v.id and r.status='open'),
      'invites',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'expires_at',i.expires_at,'revoked_at',i.revoked_at,'uses',(select count(*) from public.venue_sessions s where s.invite_id=i.id)) order by i.expires_at desc) from private.venue_invites i where i.venue_id=v.id and i.revoked_at is null and i.expires_at>now()),'[]'::jsonb),
      'announcements',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'body',a.body,'created_at',a.created_at,'expires_at',a.expires_at) order by a.created_at desc) from public.venue_announcements a where a.venue_id=v.id and a.expires_at>now()),'[]'::jsonb)),
    'application',null);
end $function$;

CREATE OR REPLACE FUNCTION private.needs_pass(p_conv conversations, p_uid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select (private.setting('pass_rule') #>> '{}')='everyone'
     and not exists(select 1 from public.passes p where p.user_id=p_uid and p.venue_id=p_conv.venue_id and p.status='active' and p.kind='venue_pass' and p.expires_at>now())
$function$;

CREATE OR REPLACE FUNCTION private.notification_prefs()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  return jsonb_build_object(
    'meet', not exists(select 1 from private.notification_mutes m where m.user_id=uid and m.grp='meet'),
    'messages', not exists(select 1 from private.notification_mutes m where m.user_id=uid and m.grp='messages'),
    'talents', not exists(select 1 from private.notification_mutes m where m.user_id=uid and m.grp='talents'),
    'phones', (select count(*) from public.app_devices d where d.user_id=uid),
    'browsers', (select count(*) from public.push_subscriptions s where s.user_id=uid));
end $function$;

CREATE OR REPLACE FUNCTION private.notify(p_user uuid, p_kind text, p_payload jsonb DEFAULT '{}'::jsonb, p_dedupe_key text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_user is null then return; end if;
  -- One unread notification per (kind, dedupe key): a busy conversation does not flood the inbox.
  if p_dedupe_key is not null and exists(select 1 from public.notifications n where n.user_id=p_user and n.kind=p_kind and n.read_at is null and n.payload->>'key'=p_dedupe_key) then return; end if;
  insert into public.notifications(user_id,kind,payload) values(p_user,p_kind,coalesce(p_payload,'{}'::jsonb)||case when p_dedupe_key is null then '{}'::jsonb else jsonb_build_object('key',p_dedupe_key) end);
  delete from public.notifications where user_id=p_user and id not in (select id from public.notifications where user_id=p_user order by created_at desc limit 200);
end $function$;

CREATE OR REPLACE FUNCTION private.photo_visible(viewer uuid, owner uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select private.co_present(viewer, owner) and (
    private.venue_unlocked(viewer, (private.live_session(viewer)).venue_id)
    or exists(select 1 from public.introductions i where (i.sender_id=owner and i.recipient_id=viewer) or (i.sender_id=viewer and i.recipient_id=owner))
    or exists(select 1 from public.conversations c where (c.a_id=viewer and c.b_id=owner) or (c.a_id=owner and c.b_id=viewer)))
$function$;

CREATE OR REPLACE FUNCTION private.preview_venue(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
  perform private.require_member();
  if p_token is null or length(p_token) not between 32 and 256 then raise exception 'invalid_invitation'; end if;
  select jsonb_build_object('name',v.name,'category',v.category,'duration_minutes',coalesce(i.duration_minutes,least(v.duration_minutes,coalesce((private.setting('max_session_minutes'))::int,180))),'address',v.address)
  into result from private.venue_invites i join private.venues v on v.id=i.venue_id
  where i.token_hash=encode(extensions.digest(p_token,'sha256'),'hex') and i.revoked_at is null and i.expires_at>now() and v.active;
  if result is null then raise exception 'invalid_invitation'; end if;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION private.profile_complete(p profiles)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case when p.account_type='venue' then p.display_name is not null and p.locale is not null
         else p.display_name is not null and p.birth_date is not null and p.locale is not null
              and p.bio is not null and char_length(btrim(p.bio)) > 0 and p.avatar_path is not null end
$function$;

CREATE OR REPLACE FUNCTION private.push_group(p_kind text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when p_kind in ('introduction_received','reply_received','conversation_closed') then 'meet'
    when p_kind = 'message_received' then 'messages'
    when p_kind = 'talent_here' then 'talents'
    else 'account' end
$function$;

CREATE OR REPLACE FUNCTION private.push_on_notification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare secret text; url text; subs jsonb; devs jsonb; lang text; v_group text := private.push_group(new.kind); req bigint;
begin
  begin
    if v_group <> 'account' and exists(select 1 from private.notification_mutes m where m.user_id=new.user_id and m.grp=v_group) then return new; end if;
    select jsonb_agg(jsonb_build_object('endpoint',s.endpoint,'p256dh',s.p256dh,'auth',s.auth)) into subs from public.push_subscriptions s where s.user_id=new.user_id;
    select jsonb_agg(d.token) into devs from public.app_devices d where d.user_id=new.user_id;
    if subs is null and devs is null then return new; end if;
    select decrypted_secret into secret from vault.decrypted_secrets where name='push_hook_secret' limit 1;
    url := private.setting('push_function_url') #>> '{}';
    if secret is null or url is null then
      insert into private.push_log(kind,browsers,phones,checked_at,problem)
        values(left(new.kind,60),coalesce(jsonb_array_length(subs),0),coalesce(jsonb_array_length(devs),0),now(),'not_configured');
      return new;
    end if;
    select coalesce(p.locale,'fr') into lang from public.profiles p where p.user_id=new.user_id;
    req := net.http_post(url:=url,
      headers:=jsonb_build_object('content-type','application/json','x-push-secret',secret),
      body:=jsonb_build_object('kind',new.kind,'group',v_group,'lang',coalesce(lang,'fr'),'badge',private.unread_total(new.user_id),
                               'subscriptions',coalesce(subs,'[]'::jsonb),'devices',coalesce(devs,'[]'::jsonb)));
    update public.push_subscriptions set last_sent_at=now() where user_id=new.user_id;
    update public.app_devices set last_sent_at=now() where user_id=new.user_id;
    begin
      perform private.push_collect();
      insert into private.push_log(kind,browsers,phones,request_id)
        values(left(new.kind,60),coalesce(jsonb_array_length(subs),0),coalesce(jsonb_array_length(devs),0),req);
    exception when others then
      raise warning 'push_log: %', sqlerrm;
    end;
  exception when others then
    raise warning 'push_on_notification: %', sqlerrm;
  end;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION private.push_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();  -- checked first, whatever the table holds
begin
  return jsonb_build_object('devices',(select count(*) from public.push_subscriptions where user_id=uid));
end $function$;

CREATE OR REPLACE FUNCTION private.register_device(p_token text, p_platform text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  if p_token is null or p_token !~ '^Expo(nent)?PushToken\[[A-Za-z0-9_:-]{10,200}\]$' or p_platform is null or p_platform not in ('android','ios') then
    raise exception 'invalid_device';
  end if;
  -- One phone app = one token: signing in with another account on the same phone moves it to that account.
  insert into public.app_devices(user_id,token,platform,created_at) values(uid,p_token,p_platform,clock_timestamp())
  on conflict (token) do update set user_id=excluded.user_id, platform=excluded.platform, created_at=clock_timestamp();
  -- At most 5 phones per member.
  delete from public.app_devices where user_id=uid and id not in (select id from public.app_devices where user_id=uid order by created_at desc limit 5);
end $function$;

CREATE OR REPLACE FUNCTION private.reply_enquiry(p_id uuid, p_body text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); e public.enquiries; row public.enquiry_messages; other uuid; shown text;
begin
  if p_body is null or char_length(btrim(p_body)) not between 1 and 1000 then raise exception 'enquiry_length'; end if;
  select * into e from public.enquiries where id=p_id and (from_id=uid or pro_id=uid) for update;
  if not found then raise exception 'enquiry_missing'; end if;
  if not private.enquiry_open(e) then raise exception 'enquiry_closed'; end if;
  if uid=e.pro_id then
    if private.enquiry_pro_streak(e)>=3 then raise exception 'enquiry_wait'; end if;
    other := e.from_id;
    select coalesce(nullif(btrim(t.business_name),''),p.display_name) into shown from public.pro_profiles t join public.profiles p on p.user_id=t.user_id where t.user_id=uid;
  else
    if (select count(*) from public.enquiry_messages m where m.sender_id=uid and m.created_at>now()-interval '1 day')>=60 then raise exception 'enquiry_limit'; end if;
    other := e.pro_id;
    select display_name into shown from public.profiles where user_id=uid;
  end if;
  insert into public.enquiry_messages(enquiry_id,sender_id,body) values(e.id,uid,btrim(p_body)) returning * into row;
  if uid=e.pro_id then update public.enquiries set pro_read_at=clock_timestamp() where id=e.id;
  else update public.enquiries set from_read_at=clock_timestamp() where id=e.id; end if;
  perform private.notify(other,'message_received',jsonb_build_object('from',shown,'enquiry',true),'enquiry:'||e.id::text);
  return jsonb_build_object('id',row.id,'created_at',row.created_at);
end $function$;

CREATE OR REPLACE FUNCTION private.report_member(p_user uuid, p_category text, p_details text DEFAULT NULL::text, p_conversation uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid(); row public.reports; conv public.conversations;
begin
  if uid is null then raise exception 'verified_account_required' using errcode='42501'; end if;
  if p_user is null or p_user=uid then raise exception 'invalid_recipient'; end if;
  if not private.has_met(uid,p_user) then raise exception 'invalid_recipient'; end if;
  if p_category is null or p_category not in ('harassment','insults','inappropriate','impersonation','prohibited','other') then raise exception 'invalid_category'; end if;
  if p_conversation is not null then
    select * into conv from public.conversations where id=p_conversation and (a_id=uid or b_id=uid);
    if not found then p_conversation := null; end if;
  end if;
  if (select count(*) from public.reports r where r.reporter_id=uid and r.created_at>now()-interval '1 day')>=20 then raise exception 'report_limit'; end if;
  insert into public.reports(reporter_id,reported_id,category,details,conversation_id,venue_id) values(uid,p_user,p_category,nullif(left(p_details,1000),''),p_conversation,coalesce(conv.venue_id,(private.live_session(uid)).venue_id)) returning * into row;
  -- Decision of 10 November 2026: whoever reports someone no longer receives anything from them (automatic block,
  -- conversations closed, pending introductions declined). Moderation then warns or suspends.
  perform private.block_member(p_user);
  return jsonb_build_object('id',row.id,'created_at',row.created_at,'blocked',true);
end $function$;

CREATE OR REPLACE FUNCTION private.require_admin()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid(); claims jsonb := coalesce(auth.jwt(), '{}'::jsonb);
begin
  if uid is null or coalesce(claims->'app_metadata'->>'prod_admin','') <> 'true' then raise exception 'admin_required' using errcode='42501'; end if;
  if coalesce(private.setting('admin_two_step'),'true'::jsonb) <> 'false'::jsonb and coalesce(claims->>'aal','') <> 'aal2' then raise exception 'mfa_required' using errcode='42501'; end if;
  return uid;
end $function$;

CREATE OR REPLACE FUNCTION private.require_member()
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid();
begin
  if uid is null or not exists(select 1 from auth.users where id=uid and (email_confirmed_at is not null or phone_confirmed_at is not null) and coalesce(is_anonymous,false)=false) then
    raise exception 'verified_account_required' using errcode='42501';
  end if;
  if exists(select 1 from private.account_restrictions where user_id=uid and suspended) then
    raise exception 'account_restricted' using errcode='42501';
  end if;
  return uid;
end $function$;

CREATE OR REPLACE FUNCTION private.require_person()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  if exists(select 1 from public.profiles p where p.user_id=uid and p.account_type='venue') then raise exception 'venue_account' using errcode='42501'; end if;
  return uid;
end $function$;

CREATE OR REPLACE FUNCTION private.respond_introduction(p_id uuid, p_accept boolean, p_reply text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); row public.introductions; conv public.conversations;
begin
  select * into row from public.introductions where id=p_id and recipient_id=uid for update;
  if not found or row.status<>'pending' then raise exception 'introduction_unavailable'; end if;
  if private.blocked_between(uid,row.sender_id) then raise exception 'introduction_unavailable'; end if;
  if p_accept is distinct from true then
    update public.introductions set status='declined', responded_at=now() where id=row.id;
    return jsonb_build_object('status','declined');
  end if;
  if private.is_pro(uid) then raise exception 'pro_account_dating'; end if;
  if private.is_pro(row.sender_id) then raise exception 'pro_conversation_closed'; end if;
  if p_reply is null or char_length(btrim(p_reply)) not between 1 and 2000 then raise exception 'reply_required'; end if;
  update public.introductions set status='accepted', responded_at=now() where id=row.id;
  insert into public.conversations(introduction_id,venue_id,a_id,b_id) values(row.id,row.venue_id,row.sender_id,uid) returning * into conv;
  insert into public.messages(conversation_id,sender_id,body,created_at) values(conv.id,row.sender_id,row.message,row.created_at);
  insert into public.messages(conversation_id,sender_id,body) values(conv.id,uid,btrim(p_reply));
  insert into public.conversation_reads(conversation_id,user_id) values(conv.id,uid);
  perform private.notify(row.sender_id,'reply_received',jsonb_build_object('from',(select display_name from public.profiles where user_id=uid),'conversation',conv.id),conv.id::text);
  return jsonb_build_object('status','accepted','conversation_id',conv.id);
end $function$;

CREATE OR REPLACE FUNCTION private.run_test_bots()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_venue constant uuid := 'a2c1a2c1-0000-4000-8000-000000000001';
  v_invite constant uuid := 'a2c1a2c1-0000-4000-8000-000000000002';
  decliner constant uuid := 'a2c1a2c1-0000-4000-8000-0000000000f4';  -- Karim (test): always declines
  opener constant uuid := 'a2c1a2c1-0000-4000-8000-0000000000f2';    -- Sam (test): introduces himself first
  b record; i record; c record; m record; n integer := 0; lang text; mine int; theirs int; bot_is_a boolean;
  lines_fr text[] := array['Sympa ! Je suis venu·e avec des amis ce soir.','Tu viens souvent ici ?','Ça te dirait qu’on se dise bonjour au comptoir tout à l’heure ?','Avec plaisir, à tout à l’heure !','(Profil de test) Merci d’avoir testé la conversation.'];
  lines_en text[] := array['Nice! I came with friends tonight.','Do you come here often?','Shall we say hi at the counter later?','Great, see you in a bit!','(Test profile) Thanks for testing the conversation.'];
begin
  if coalesce((private.setting('test_bots') #>> '{}')::boolean,false) is not true then return 0; end if;

  -- 1. Bots stay present in the test venue (3 h visits, renewed) and hold a simulated pass.
  for b in select u.id from auth.users u where u.email like '%.test@example.invalid' loop
    begin
      if not exists(select 1 from public.venue_sessions s where s.user_id=b.id and s.venue_id=v_venue and s.ended_at is null and s.expires_at>now()+interval '5 minutes') then
        update public.venue_sessions set ended_at=now() where user_id=b.id and ended_at is null;
        insert into public.venue_sessions(user_id,venue_id,invite_id,venue_name,expires_at)
          values(b.id,v_venue,v_invite,(select v.name from private.venues v where v.id=v_venue),now()+interval '180 minutes');
      end if;
      perform private.bot_as(b.id); perform public.buy_pass_simulated();
    exception when others then null; end;
  end loop;

  -- 2. Introductions received by a bot (at least 20 s old): Karim declines, the others accept with a reply.
  for i in select x.id, x.recipient_id, x.sender_id from public.introductions x join auth.users u on u.id=x.recipient_id
           where u.email like '%.test@example.invalid' and x.status='pending' and x.created_at<now()-interval '20 seconds'
             and not exists(select 1 from auth.users s where s.id=x.sender_id and s.email like '%.test@example.invalid') loop
    begin
      select coalesce(p.locale,'fr') into lang from public.profiles p where p.user_id=i.sender_id;
      perform private.bot_as(i.recipient_id);
      if i.recipient_id=decliner then perform public.respond_introduction(i.id,false,null);
      else perform public.respond_introduction(i.id,true,case when lang='en' then 'Hi! Happy to chat. Are you here for the whole evening?' else 'Salut ! Avec plaisir. Tu es là pour toute la soirée ?' end); end if;
      n := n+1;
    exception when others then null; end;
  end loop;

  -- 3. Conversations with a bot where the other person wrote last (at least 15 s ago): the bot answers,
  --    proposes to meet once both wrote twice, and says yes when the other person proposed.
  for c in select cv.* from public.conversations cv
           where cv.closed_at is null and cv.venue_id=v_venue
             and ((select u.email from auth.users u where u.id=cv.a_id) like '%.test@example.invalid')
                 <> ((select u.email from auth.users u where u.id=cv.b_id) like '%.test@example.invalid') loop
    begin
      bot_is_a := (select u.email like '%.test@example.invalid' from auth.users u where u.id=c.a_id);
      select * into m from public.messages where conversation_id=c.id order by created_at desc limit 1;
      select coalesce(p.locale,'fr') into lang from public.profiles p where p.user_id=case when bot_is_a then c.b_id else c.a_id end;
      perform private.bot_as(case when bot_is_a then c.a_id else c.b_id end);
      if m.sender_id <> (case when bot_is_a then c.a_id else c.b_id end) and m.created_at<now()-interval '15 seconds' then
        select count(*) filter (where sender_id=(case when bot_is_a then c.a_id else c.b_id end)), count(*) filter (where sender_id<>(case when bot_is_a then c.a_id else c.b_id end))
          into mine, theirs from public.messages where conversation_id=c.id;
        perform public.send_message(c.id, (case when lang='en' then lines_en else lines_fr end)[least(greatest(mine,1),5)]);
        n := n+1;
      end if;
      select count(*) filter (where sender_id=(case when bot_is_a then c.a_id else c.b_id end)), count(*) filter (where sender_id<>(case when bot_is_a then c.a_id else c.b_id end))
        into mine, theirs from public.messages where conversation_id=c.id;
      if mine>=2 and theirs>=2 and (case when bot_is_a then c.meeting_a else c.meeting_b end) is null then
        perform public.meeting_answer(c.id,true);
      end if;
    exception when others then null; end;
  end loop;

  -- 4. Sam (test) introduces himself to each real member present in the test venue for at least 1 minute, once.
  for b in select s.user_id from public.venue_sessions s join public.profiles p on p.user_id=s.user_id join auth.users u on u.id=s.user_id
           where s.venue_id=v_venue and s.ended_at is null and s.expires_at>now() and s.started_at<now()-interval '1 minute'
             and u.email not like '%.test@example.invalid' and p.account_type<>'venue'
             and not exists(select 1 from public.introductions x where (x.sender_id=opener and x.recipient_id=s.user_id) or (x.sender_id=s.user_id and x.recipient_id=opener)) loop
    begin
      select coalesce(p.locale,'fr') into lang from public.profiles p where p.user_id=b.user_id;
      perform private.bot_as(opener);
      perform public.send_introduction(b.user_id, case when lang='en' then 'Hi! I''m Sam (test profile). Fancy a chat?' else 'Salut ! Je suis Sam (profil de test). On discute ?' end);
      n := n+1;
    exception when others then null; end;
  end loop;

  perform private.bot_as(null);
  return n;
end $function$;

CREATE OR REPLACE FUNCTION private.save_member_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text, p_gender text)
 RETURNS profiles
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); result public.profiles;
begin
  if p_gender is not null and p_gender not in ('woman','man','non_binary','another_identity','prefer_not_to_say') then
    raise exception 'invalid_gender';
  end if;
  result := private.save_profile(p_name,p_birth_date,p_locale,p_accept_rules,p_bio,p_avatar_path);
  if result.account_type = 'venue' then raise exception 'person_required'; end if;
  update public.profiles set gender=p_gender, updated_at=now() where user_id=uid returning * into result;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION private.save_pro_profile(p_business text, p_professional text, p_category text, p_pitch text, p_website text, p_socials jsonb, p_city text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); row public.pro_profiles; clean jsonb := '{}'::jsonb; k text; v text;
begin
  if not exists(select 1 from public.profiles p where p.user_id=uid and p.account_type='pro') then raise exception 'pro_account_required'; end if;
  for k, v in select key, value #>> '{}' from jsonb_each(coalesce(p_socials,'{}'::jsonb)) loop
    if k in ('instagram','tiktok','linkedin','facebook','youtube','x') and v is not null and char_length(v) between 1 and 120 then clean := clean || jsonb_build_object(k, btrim(v)); end if;
  end loop;
  insert into public.pro_profiles(user_id,business_name,professional_name,category,pitch,website,socials,city)
  values(uid,btrim(p_business),nullif(btrim(p_professional),''),btrim(p_category),btrim(p_pitch),nullif(btrim(p_website),''),clean,nullif(btrim(p_city),''))
  on conflict(user_id) do update set business_name=excluded.business_name,professional_name=excluded.professional_name,category=excluded.category,pitch=excluded.pitch,website=excluded.website,socials=excluded.socials,city=excluded.city,
    status=case when public.pro_profiles.status='approved' then 'approved' else 'pending' end, updated_at=now()
  returning * into row;
  return jsonb_build_object('status',row.status,'subscription_until',row.subscription_until);
end $function$;

CREATE OR REPLACE FUNCTION private.save_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text DEFAULT NULL::text, p_avatar_path text DEFAULT NULL::text)
 RETURNS profiles
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); result public.profiles; existing public.profiles; t text;
begin
  select * into existing from public.profiles where user_id=uid;
  t := coalesce(existing.account_type,(select account_type from private.account_choices where user_id=uid),'personal');
  if p_accept_rules is distinct from true then raise exception 'rules_required'; end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 40 then raise exception 'name_length'; end if;
  if p_locale is null or p_locale not in ('fr','en') then raise exception 'unsupported_language'; end if;
  if t<>'venue' then
    if p_birth_date is null or p_birth_date > (current_date - interval '18 years')::date or p_birth_date < (current_date - interval '120 years')::date then raise exception 'adults_only'; end if;
    if existing.user_id is not null and existing.birth_date is not null and existing.birth_date <> p_birth_date then raise exception 'birth_date_locked'; end if;
  end if;
  if p_bio is not null and char_length(btrim(p_bio)) not between 1 and 300 then raise exception 'bio_length'; end if;
  if p_avatar_path is not null and (p_avatar_path !~ ('^u/' || uid::text || '/[A-Za-z0-9._-]+$') or not exists(select 1 from storage.objects where bucket_id='avatars' and name=p_avatar_path)) then raise exception 'photo_missing'; end if;
  insert into public.profiles(user_id,display_name,birth_date,locale,bio,avatar_path,avatar_updated_at,account_type)
  values(uid,btrim(p_name),case when t='venue' then null else p_birth_date end,p_locale,nullif(btrim(p_bio),''),p_avatar_path,case when p_avatar_path is null then null else now() end,t)
  on conflict(user_id) do update set display_name=excluded.display_name,locale=excluded.locale,
    birth_date=coalesce(public.profiles.birth_date,excluded.birth_date),
    bio=coalesce(excluded.bio,public.profiles.bio),
    avatar_path=coalesce(excluded.avatar_path,public.profiles.avatar_path),
    avatar_updated_at=case when excluded.avatar_path is null then public.profiles.avatar_updated_at else now() end,
    updated_at=now()
  returning * into result;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION private.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  if p_endpoint is null or p_endpoint not like 'https://%' or char_length(p_endpoint) not between 20 and 1000
     or char_length(coalesce(p_p256dh,'')) not between 20 and 200 or char_length(coalesce(p_auth,'')) not between 8 and 100 then
    raise exception 'invalid_subscription';
  end if;
  -- One browser = one endpoint: signing in with another account on the same phone moves it to that account.
  insert into public.push_subscriptions(user_id,endpoint,p256dh,auth) values(uid,p_endpoint,p_p256dh,p_auth)
  on conflict (endpoint) do update set user_id=excluded.user_id, p256dh=excluded.p256dh, auth=excluded.auth, created_at=now();
  -- At most 10 devices per member.
  delete from public.push_subscriptions where user_id=uid and id not in (select id from public.push_subscriptions where user_id=uid order by created_at desc limit 10);
end $function$;

CREATE OR REPLACE FUNCTION private.send_enquiry(p_pro uuid, p_message text, p_contact text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); mine public.venue_sessions; theirs public.venue_sessions; row public.enquiries;
begin
  if p_message is null or char_length(btrim(p_message)) not between 1 and 1000 then raise exception 'message_length'; end if;
  mine := private.live_session(uid); theirs := private.live_session(p_pro);
  if mine.id is null or theirs.id is null or theirs.venue_id<>mine.venue_id then raise exception 'not_co_present'; end if;
  if not exists(select 1 from public.pro_profiles t where t.user_id=p_pro and t.status='approved') then raise exception 'not_co_present'; end if;
  if private.blocked_between(uid,p_pro) then raise exception 'not_co_present'; end if;
  if (select count(*) from public.enquiries e where e.from_id=uid and e.created_at>now()-interval '1 day')>=10 then raise exception 'introduction_limit'; end if;
  insert into public.enquiries(from_id,pro_id,venue_id,message,contact) values(uid,p_pro,mine.venue_id,btrim(p_message),nullif(btrim(p_contact),'')) returning * into row;
  perform private.notify(p_pro,'introduction_received',jsonb_build_object('from',(select display_name from public.profiles where user_id=uid),'venue',(select name from private.venues where id=mine.venue_id),'enquiry',true),row.id::text);
  return jsonb_build_object('id',row.id);
end $function$;

CREATE OR REPLACE FUNCTION private.send_feedback_emails()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare api_key text; to_addr text; from_addr text; subj text; f record; n integer := 0; body text; faces text[] := array['😕','😐','🙂','🤩'];
begin
  select decrypted_secret into api_key from vault.decrypted_secrets where name='brevo_api_key' limit 1;
  to_addr := private.setting('feedback_email') #>> '{}'; from_addr := private.setting('feedback_sender') #>> '{}'; subj := coalesce(private.setting('feedback_subject') #>> '{}','[UPZONE] Nouveau retour');
  if coalesce(private.setting('feedback_auto_email'),'true'::jsonb) = 'false'::jsonb then return 0; end if;
  if api_key is null or to_addr is null or from_addr is null then return 0; end if;
  for f in select fb.*, (select display_name from public.profiles p where p.user_id=fb.user_id) as who from public.feedback fb where fb.emailed_at is null order by fb.created_at limit 20 loop
    body := 'Nouveau retour UPZONE' || E'\n\n' ||
      'Note : ' || coalesce(faces[f.score],'') || ' ' || f.score || '/4' || E'\n' ||
      'Compte : ' || coalesce(f.who,'(supprimé)') || ' · type ' || coalesce(f.account_type,'?') || E'\n' ||
      'Utilisation : ' || coalesce(f.context->>'minutes','?') || ' min · ' || coalesce(f.context->>'lang','') || ' · ' || case when f.context->>'installed'='true' then 'app installée' else 'navigateur' end || ' · écran ' || coalesce(f.context->>'screen','') || E'\n' ||
      'Envoyé le : ' || to_char(f.created_at at time zone 'Europe/Paris','DD/MM/YYYY HH24:MI') || E'\n\n' ||
      'À changer en premier :' || E'\n' || coalesce(f.change_text,'(vide)') || E'\n\n' ||
      case when f.bug then 'BUG signalé :' || E'\n' || coalesce(f.bug_text,'(sans détail)') || E'\n\n' else '' end ||
      'Détail complet dans le portail d’administration, onglet Retours.';
    perform net.http_post(url:='https://api.brevo.com/v3/smtp/email',
      headers:=jsonb_build_object('api-key',api_key,'content-type','application/json','accept','application/json'),
      body:=jsonb_build_object('sender',jsonb_build_object('email',from_addr,'name','UPZONE'),'to',jsonb_build_array(jsonb_build_object('email',to_addr)),'subject',subj || ' ' || coalesce(faces[f.score],'') || case when f.bug then ' · bug' else '' end,'textContent',body));
    update public.feedback set emailed_at=now() where id=f.id; n := n+1;
  end loop;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION private.send_introduction(p_to uuid, p_message text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); mine public.venue_sessions; theirs public.venue_sessions; row public.introductions;
begin
  if p_to is null or p_to=uid then raise exception 'invalid_recipient'; end if;
  if private.is_pro(uid) then raise exception 'pro_account_dating'; end if;
  if private.is_pro(p_to) then raise exception 'not_co_present'; end if;
  if p_message is null or char_length(btrim(p_message)) not between 1 and 500 then raise exception 'message_length'; end if;
  mine := private.live_session(uid); if mine.id is null then raise exception 'no_live_session'; end if;
  if not private.venue_unlocked(uid, mine.venue_id) then raise exception 'pass_required'; end if;
  theirs := private.live_session(p_to);
  if theirs.id is null or theirs.venue_id<>mine.venue_id then raise exception 'not_co_present'; end if;
  if private.blocked_between(uid,p_to) then raise exception 'not_co_present'; end if;
  if exists(select 1 from private.account_restrictions r where r.user_id=p_to and r.suspended) then raise exception 'not_co_present'; end if;
  if exists(select 1 from public.profiles p where p.user_id=p_to and not private.profile_complete(p)) then raise exception 'not_co_present'; end if;
  if exists(select 1 from public.introductions i where i.recipient_id=uid and i.sender_id=p_to and i.session_id=theirs.id and i.status='pending') then raise exception 'introduction_received'; end if;
  if exists(select 1 from public.introductions i where i.sender_id=uid and i.recipient_id=p_to and (i.session_id=mine.id or i.status<>'accepted')) then raise exception 'introduction_exists'; end if;
  if (select count(*) from public.introductions i where i.sender_id=uid and i.venue_id=mine.venue_id and i.created_at>now()-interval '12 hours')>=5 then raise exception 'introduction_limit'; end if;
  insert into public.introductions(sender_id,recipient_id,venue_id,session_id,message) values(uid,p_to,mine.venue_id,mine.id,btrim(p_message)) returning * into row;
  perform private.notify(p_to,'introduction_received',jsonb_build_object('from',(select display_name from public.profiles where user_id=uid),'venue',(select name from private.venues where id=mine.venue_id)),row.id::text);
  return jsonb_build_object('id',row.id,'status',row.status,'created_at',row.created_at);
end $function$;

CREATE OR REPLACE FUNCTION private.send_message(p_conversation uuid, p_body text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); conv public.conversations; other uuid; row public.messages;
begin
  if p_body is null or char_length(btrim(p_body)) not between 1 and 2000 then raise exception 'message_length'; end if;
  select * into conv from public.conversations where id=p_conversation and (a_id=uid or b_id=uid) for update;
  if not found then raise exception 'conversation_unavailable'; end if;
  if conv.closed_at is not null then raise exception 'conversation_closed'; end if;
  other := case when conv.a_id=uid then conv.b_id else conv.a_id end;
  if private.is_pro(uid) then raise exception 'pro_account_dating'; end if;
  if private.is_pro(other) then raise exception 'pro_conversation_closed'; end if;
  if private.blocked_between(uid,other) then raise exception 'conversation_unavailable'; end if;
  if exists(select 1 from private.account_restrictions r where r.user_id=other and r.suspended) then raise exception 'conversation_unavailable'; end if;
  if not private.co_present_in(conv,uid) then raise exception 'visit_over'; end if;
  if private.needs_pass(conv,uid) then raise exception 'pass_required'; end if;
  insert into public.messages(conversation_id,sender_id,body) values(conv.id,uid,btrim(p_body)) returning * into row;
  insert into public.conversation_reads(conversation_id,user_id) values(conv.id,uid) on conflict(conversation_id,user_id) do update set read_at=now();
  perform private.notify(other,'message_received',jsonb_build_object('from',(select display_name from public.profiles where user_id=uid),'conversation',conv.id),conv.id::text);
  return jsonb_build_object('id',row.id,'created_at',row.created_at);
end $function$;

CREATE OR REPLACE FUNCTION private.send_talent_alert(p_to uuid, p_to_session uuid, p_pro uuid, p_venue text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me public.profiles; t public.pro_profiles; k text := md5('talent:'||p_pro::text||':'||p_to_session::text);
begin
  if p_to is null or p_to=p_pro then return false; end if;
  select * into me from public.profiles where user_id=p_to;
  if not found or me.talent_alerts_at is null or me.account_type='venue' or not private.profile_complete(me) then return false; end if;
  if exists(select 1 from private.account_restrictions r where r.user_id=p_to and r.suspended) then return false; end if;
  if private.blocked_between(p_to,p_pro) then return false; end if;
  -- One alert per professional per visit (read or not), five per person per 24 hours.
  if exists(select 1 from public.notifications n where n.user_id=p_to and n.kind='talent_here' and n.payload->>'key'=k) then return false; end if;
  if (select count(*) from public.notifications n where n.user_id=p_to and n.kind='talent_here' and n.created_at>now()-interval '24 hours')>=5 then return false; end if;
  select * into t from public.pro_profiles where user_id=p_pro;
  perform private.notify(p_to,'talent_here',jsonb_build_object('business',t.business_name,'category',t.category,'venue',p_venue),k);
  return true;
end $function$;

CREATE OR REPLACE FUNCTION private.set_account_type(p_type text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); existing text;
begin
  if p_type not in ('personal','pro','venue') then raise exception 'invalid_type'; end if;
  select account_type into existing from public.profiles where user_id=uid;
  if found then
    if (existing='venue') <> (p_type='venue') then raise exception 'type_locked'; end if;
    if existing='pro' and p_type<>'pro' then raise exception 'pro_locked'; end if;
    update public.profiles set account_type=p_type, updated_at=now() where user_id=uid;
  end if;
  insert into private.account_choices(user_id,account_type) values(uid,p_type) on conflict(user_id) do update set account_type=excluded.account_type;
  return jsonb_build_object('account_type',p_type);
end $function$;

CREATE OR REPLACE FUNCTION private.set_avatar_blur(p_path text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person();
begin
  update public.profiles set avatar_blur_path=null where user_id=uid and avatar_blur_path is not null;
  return jsonb_build_object('avatar_blur_path', null);
end $function$;

CREATE OR REPLACE FUNCTION private.set_avatar_blur_data(p_data text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person();
begin
  if p_data is not null and (char_length(p_data) > 6000 or p_data !~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+={0,2}$') then
    raise exception 'photo_invalid';
  end if;
  update public.profiles set avatar_blur=p_data, avatar_blur_path=null, updated_at=now() where user_id=uid;
  return jsonb_build_object('avatar_blur', p_data is not null);
end $function$;

CREATE OR REPLACE FUNCTION private.set_department(p_department text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); d text := nullif(upper(btrim(coalesce(p_department,''))),'');
begin
  if d is not null and d !~ '^(0[1-9]|1[0-9]|2[1-9]|[3-8][0-9]|9[0-5]|2A|2B|97[1-6])$' then raise exception 'invalid_department'; end if;
  update public.profiles set department=d, updated_at=now() where user_id=uid;
  return jsonb_build_object('department',d);
end $function$;

CREATE OR REPLACE FUNCTION private.set_height(p_cm integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  if exists(select 1 from public.profiles where user_id=uid and account_type='venue') then raise exception 'person_required'; end if;
  if p_cm is not null and p_cm not between 120 and 230 then raise exception 'invalid_height'; end if;
  update public.profiles set height_cm=p_cm, updated_at=now() where user_id=uid;
  if not found then raise exception 'profile_required'; end if;
  return jsonb_build_object('height_cm',p_cm);
end $function$;

CREATE OR REPLACE FUNCTION private.set_interest(p_interest text, p_consent boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); me public.profiles;
begin
  select * into me from public.profiles where user_id=uid for update;
  if not found then raise exception 'profile_required'; end if;
  if me.account_type='venue' then raise exception 'person_required'; end if;
  if p_interest is null or p_interest='' then
    update public.profiles set interested_in=null, interest_consent_at=null, updated_at=now() where user_id=uid;
    return jsonb_build_object('interested_in',null);
  end if;
  if p_interest not in ('women','men','everyone') then raise exception 'invalid_interest'; end if;
  if p_consent is distinct from true then raise exception 'interest_consent_required'; end if;
  update public.profiles set interested_in=p_interest, interest_consent_at=coalesce(case when interested_in is not null then interest_consent_at end, now()), updated_at=now() where user_id=uid;
  return jsonb_build_object('interested_in',p_interest);
end $function$;

CREATE OR REPLACE FUNCTION private.set_notification_pref(p_group text, p_on boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  if p_group is null or p_group not in ('meet','messages','talents') or p_on is null then raise exception 'invalid_group'; end if;
  if p_on then delete from private.notification_mutes where user_id=uid and grp=p_group;
  else insert into private.notification_mutes(user_id,grp) values(uid,p_group) on conflict do nothing;
  end if;
  return private.notification_prefs();
end $function$;

CREATE OR REPLACE FUNCTION private.set_talent_alerts(p_on boolean, p_consent boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person();
begin
  if p_on is distinct from true then
    update public.profiles set talent_alerts_at=null, updated_at=now() where user_id=uid;
    return jsonb_build_object('talent_alerts',false);
  end if;
  if p_consent is distinct from true then raise exception 'talent_alerts_consent_required'; end if;
  update public.profiles set talent_alerts_at=coalesce(talent_alerts_at,now()), updated_at=now() where user_id=uid;
  return jsonb_build_object('talent_alerts',true);
end $function$;

CREATE OR REPLACE FUNCTION private.setting(p_key text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select value from private.app_settings where key=p_key $function$;

CREATE OR REPLACE FUNCTION private.submit_feedback(p_score integer, p_change text, p_bug boolean, p_bug_text text, p_context jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); row public.feedback;
begin
  if p_score is null or p_score not between 1 and 4 then raise exception 'invalid_score'; end if;
  if (select count(*) from public.feedback f where f.user_id=uid and f.created_at>now()-interval '1 day')>=5 then raise exception 'report_limit'; end if;
  insert into public.feedback(user_id,account_type,score,change_text,bug,bug_text,context)
  values(uid,(select account_type from public.profiles where user_id=uid),p_score,nullif(btrim(p_change),''),coalesce(p_bug,false),nullif(btrim(p_bug_text),''),
         jsonb_build_object('lang',p_context->>'lang','minutes',p_context->>'minutes','screen',p_context->>'screen','installed',p_context->>'installed','ua',left(p_context->>'ua',200)))
  returning * into row;
  return jsonb_build_object('id',row.id);
end $function$;

CREATE OR REPLACE FUNCTION private.subscribe_talent_simulated()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); row public.pro_profiles; mine public.venue_sessions;
begin
  if (private.setting('simulation'))::boolean is distinct from true then raise exception 'simulation_only'; end if;
  select * into row from public.pro_profiles where user_id=uid for update;
  if not found or row.status<>'approved' then raise exception 'pro_not_approved'; end if;
  mine := private.live_session(uid);
  if mine.id is null then raise exception 'pro_visit_required'; end if;
  if row.subscription_session=mine.id and row.subscription_until is not null and row.subscription_until>now() then
    return jsonb_build_object('subscription_until',row.subscription_until,'venue',mine.venue_name,'simulated',true,'already',true);
  end if;
  update public.pro_profiles set subscription_until=mine.expires_at, subscription_session=mine.id, updated_at=now() where user_id=uid returning * into row;
  insert into public.passes(user_id,venue_id,session_id,kind,simulated,amount_cents,expires_at) values(uid,mine.venue_id,mine.id,'talent_subscription',true,0,mine.expires_at);
  begin
    perform private.announce_talent(uid, mine);
  exception when others then
    raise warning 'talent alert skipped: %', sqlerrm;
  end;
  return jsonb_build_object('subscription_until',row.subscription_until,'venue',mine.venue_name,'simulated',true,'already',false);
end $function$;

CREATE OR REPLACE FUNCTION private.talent_alerts_on_visit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t record;
begin
  begin
    perform private.announce_talent(new.user_id, new);
    for t in select v.user_id from public.venue_sessions v
      where v.venue_id=new.venue_id and v.ended_at is null and v.expires_at>now() and v.user_id<>new.user_id loop
      if private.talent_listed(t.user_id) then perform private.send_talent_alert(new.user_id, new.id, t.user_id, new.venue_name); end if;
    end loop;
  exception when others then
    raise warning 'talent alert skipped: %', sqlerrm;
  end;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION private.talent_listed(p_pro uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists(select 1 from public.profiles p join public.pro_profiles t on t.user_id=p.user_id
    join public.venue_sessions s on s.id=t.subscription_session and s.user_id=p.user_id and s.ended_at is null and s.expires_at>now()
    where p.user_id=p_pro and p.account_type='pro' and t.status='approved' and t.subscription_until is not null and t.subscription_until>now()
      and private.profile_complete(p)
      and not exists(select 1 from private.account_restrictions r where r.user_id=p_pro and r.suspended))
$function$;

CREATE OR REPLACE FUNCTION private.talent_visibility_follows_visit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.pro_profiles set subscription_until=case when new.ended_at is not null then null else new.expires_at end
    where subscription_session=new.id;
  update public.passes set expires_at=case when new.ended_at is not null then least(expires_at,new.ended_at) else new.expires_at end
    where session_id=new.id and kind='talent_subscription';
  return new;
end $function$;

CREATE OR REPLACE FUNCTION private.unread_total(p_uid uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select (
    (select count(*) from public.introductions i where i.recipient_id=p_uid and i.status='pending' and not private.blocked_between(p_uid,i.sender_id))
  + (select count(*) from public.messages m join public.conversations c on c.id=m.conversation_id
       where (c.a_id=p_uid or c.b_id=p_uid) and m.sender_id<>p_uid
         and not private.blocked_between(p_uid,case when c.a_id=p_uid then c.b_id else c.a_id end)
         and m.created_at>coalesce((select r.read_at from public.conversation_reads r where r.conversation_id=c.id and r.user_id=p_uid),'epoch'::timestamptz))
  + (select count(*) from public.notifications n where n.user_id=p_uid and n.read_at is null))::integer
$function$;

CREATE OR REPLACE FUNCTION private.unregister_device(p_token text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member();
begin
  delete from public.app_devices where token=p_token and user_id=uid;
end $function$;

CREATE OR REPLACE FUNCTION private.venue_announce(p_body text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); vid uuid; row public.venue_announcements;
begin
  select venue_id into vid from private.venue_managers where user_id=uid limit 1;
  if vid is null then raise exception 'venue_required'; end if;
  if p_body is null or char_length(btrim(p_body)) not between 1 and 300 then raise exception 'message_length'; end if;
  insert into public.venue_announcements(venue_id,author_id,body) values(vid,uid,btrim(p_body)) returning * into row;
  return jsonb_build_object('id',row.id);
end $function$;

CREATE OR REPLACE FUNCTION private.venue_create_invite(p_days integer DEFAULT 7)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); vid uuid; token text; row private.venue_invites;
begin
  select venue_id into vid from private.venue_managers where user_id=uid limit 1;
  if vid is null then raise exception 'venue_required'; end if;
  if p_days is null or p_days not between 1 and 90 then raise exception 'invalid_duration'; end if;
  token := translate(encode(extensions.gen_random_bytes(32),'base64'),'+/=','-_');
  insert into private.venue_invites(venue_id,token_hash,expires_at) values(vid,encode(extensions.digest(token,'sha256'),'hex'),now()+make_interval(days=>p_days)) returning * into row;
  return jsonb_build_object('id',row.id,'token',token,'expires_at',row.expires_at);
end $function$;

CREATE OR REPLACE FUNCTION private.venue_delete_announcement(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); vid uuid;
begin
  select venue_id into vid from private.venue_managers where user_id=uid limit 1;
  update public.venue_announcements set expires_at=now() where id=p_id and venue_id=vid;
end $function$;

CREATE OR REPLACE FUNCTION private.venue_members()
 RETURNS TABLE(user_id uuid, display_name text, age integer, bio text, avatar_path text, since timestamp with time zone, height_cm smallint, department text, age_band text, veiled boolean, blur_path text, blur_data text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      and (wants is null or wants='everyone' or (wants='women' and p.gender='woman') or (wants='men' and p.gender='man'))
    order by case when open then s.started_at end desc nulls last, p.department nulls last, 9;
end $function$;

CREATE OR REPLACE FUNCTION private.venue_revoke_invite(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); vid uuid;
begin
  select venue_id into vid from private.venue_managers where user_id=uid limit 1;
  update private.venue_invites set revoked_at=now() where id=p_id and venue_id=vid and revoked_at is null;
  update public.venue_sessions set ended_at=now() where invite_id=p_id and venue_id=vid and ended_at is null;
end $function$;

CREATE OR REPLACE FUNCTION private.venue_room()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); mine public.venue_sessions;
begin
  mine := private.live_session(uid);
  if mine.id is null then raise exception 'no_live_session'; end if;
  return jsonb_build_object(
    'present',(select count(*) from public.venue_sessions s join public.profiles p on p.user_id=s.user_id where s.venue_id=mine.venue_id and s.ended_at is null and s.expires_at>now() and p.account_type<>'venue'),
    'announcements',coalesce((select jsonb_agg(jsonb_build_object('body',a.body,'created_at',a.created_at) order by a.created_at desc) from (select * from public.venue_announcements where venue_id=mine.venue_id and expires_at>now() order by created_at desc limit 3) a),'[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION private.venue_talents()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_person(); mine public.venue_sessions;
begin
  mine := private.live_session(uid);
  if mine.id is null then raise exception 'no_live_session'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('user_id',p.user_id,'display_name',p.display_name,'avatar_path',p.avatar_path,'business_name',t.business_name,'professional_name',t.professional_name,'category',t.category,'pitch',t.pitch,'website',t.website,'socials',t.socials,'city',t.city) order by s.started_at desc)
    from public.venue_sessions s join public.profiles p on p.user_id=s.user_id join public.pro_profiles t on t.user_id=s.user_id
    where s.venue_id=mine.venue_id and s.ended_at is null and s.expires_at>now() and s.user_id<>uid
      and p.account_type='pro' and t.status='approved' and t.subscription_until is not null and t.subscription_until>now()
      and t.subscription_session=s.id
      and private.profile_complete(p) and not private.blocked_between(uid,s.user_id)
      and not exists(select 1 from private.account_restrictions r where r.user_id=s.user_id and r.suspended)),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.venue_unlocked(p_uid uuid, p_venue uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p_uid is not null and p_venue is not null and (
    (private.setting('pass_rule') #>> '{}') is distinct from 'everyone'
    or exists(select 1 from public.passes p where p.user_id=p_uid and p.venue_id=p_venue and p.status='active' and p.kind='venue_pass' and p.expires_at>now()))
$function$;

CREATE OR REPLACE FUNCTION private.venue_update(p_hours text, p_contact text, p_duration integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_member(); vid uuid;
begin
  select venue_id into vid from private.venue_managers where user_id=uid limit 1;
  if vid is null then raise exception 'venue_required'; end if;
  if p_duration is null or p_duration not between 15 and 180 then raise exception 'invalid_duration'; end if;
  update private.venues set hours=nullif(btrim(p_hours),''), contact=nullif(btrim(p_contact),''), duration_minutes=p_duration where id=vid;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_audit(p_limit integer DEFAULT 100)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_audit(p_limit) $function$;

CREATE OR REPLACE FUNCTION public.admin_create_invite(p_venue uuid, p_days integer DEFAULT 30, p_minutes integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_create_invite(p_venue,p_days,p_minutes) $function$;

CREATE OR REPLACE FUNCTION public.admin_decide_pro(p_user uuid, p_approve boolean, p_decision text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_decide_pro(p_user,p_approve,p_decision) $function$;

CREATE OR REPLACE FUNCTION public.admin_decide_report(p_id uuid, p_status text, p_decision text, p_suspend boolean DEFAULT false)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_decide_report(p_id,p_status,p_decision,p_suspend) $function$;

CREATE OR REPLACE FUNCTION public.admin_decide_venue(p_id uuid, p_approve boolean, p_decision text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_decide_venue(p_id,p_approve,p_decision) $function$;

CREATE OR REPLACE FUNCTION public.admin_feedback()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_feedback() $function$;

CREATE OR REPLACE FUNCTION public.admin_members(p_search text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_members(p_search) $function$;

CREATE OR REPLACE FUNCTION public.admin_overview()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_overview() $function$;

CREATE OR REPLACE FUNCTION public.admin_passes()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_passes() $function$;

CREATE OR REPLACE FUNCTION public.admin_pro_profiles(p_status text DEFAULT 'pending'::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_pro_profiles(p_status) $function$;

CREATE OR REPLACE FUNCTION public.admin_refund_pass(p_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_refund_pass(p_id) $function$;

CREATE OR REPLACE FUNCTION public.admin_reports(p_status text DEFAULT 'open'::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_reports(p_status) $function$;

CREATE OR REPLACE FUNCTION public.admin_restrict(p_user uuid, p_suspended boolean, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_restrict(p_user,p_suspended,p_reason) $function$;

CREATE OR REPLACE FUNCTION public.admin_revoke_invite(p_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_revoke_invite(p_id) $function$;

CREATE OR REPLACE FUNCTION public.admin_save_venue(p_id uuid, p_name text, p_category text, p_duration integer, p_address text, p_active boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_save_venue(p_id,p_name,p_category,p_duration,p_address,p_active) $function$;

CREATE OR REPLACE FUNCTION public.admin_send_feedback(p_hours integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_send_feedback(p_hours) $function$;

CREATE OR REPLACE FUNCTION public.admin_two_step_required()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select coalesce(private.setting('admin_two_step'),'true'::jsonb) <> 'false'::jsonb $function$;

CREATE OR REPLACE FUNCTION public.admin_update_invite(p_id uuid, p_minutes integer DEFAULT NULL::integer, p_apply boolean DEFAULT true, p_days integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_update_invite(p_id,p_minutes,p_apply,p_days) $function$;

CREATE OR REPLACE FUNCTION public.admin_venue_applications(p_status text DEFAULT 'pending'::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_venue_applications(p_status) $function$;

CREATE OR REPLACE FUNCTION public.admin_venues()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_venues() $function$;

CREATE OR REPLACE FUNCTION public.admin_warn_member(p_report uuid, p_message text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_warn_member(p_report,p_message) $function$;

CREATE OR REPLACE FUNCTION public.app_settings_public()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.app_settings_public() $function$;

CREATE OR REPLACE FUNCTION public.apply_venue(p_name text, p_category text, p_address text, p_hours text, p_contact text, p_duration integer)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.apply_venue(p_name,p_category,p_address,p_hours,p_contact,p_duration) $function$;

CREATE OR REPLACE FUNCTION public.block_member(p_user uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.block_member(p_user) $function$;

CREATE OR REPLACE FUNCTION public.buy_pass_simulated()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.buy_pass_simulated() $function$;

CREATE OR REPLACE FUNCTION public.clear_places()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.clear_places() $function$;

CREATE OR REPLACE FUNCTION public.close_conversation(p_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.close_conversation(p_id) $function$;

CREATE OR REPLACE FUNCTION public.close_enquiry(p_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.close_enquiry(p_id) $function$;

CREATE OR REPLACE FUNCTION public.conversation_messages(p_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.conversation_messages(p_id) $function$;

CREATE OR REPLACE FUNCTION public.delete_account()
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.delete_account() $function$;

CREATE OR REPLACE FUNCTION public.delete_push_subscription(p_endpoint text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.delete_push_subscription(p_endpoint) $function$;

CREATE OR REPLACE FUNCTION public.end_conversation(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.end_conversation(p_id,p_reason) $function$;

CREATE OR REPLACE FUNCTION public.enquiry_block(p_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.enquiry_block(p_id) $function$;

CREATE OR REPLACE FUNCTION public.enquiry_report(p_id uuid, p_category text, p_details text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.enquiry_report(p_id,p_category,p_details) $function$;

CREATE OR REPLACE FUNCTION public.enquiry_thread(p_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.enquiry_thread(p_id) $function$;

CREATE OR REPLACE FUNCTION public.hide_place(p_venue uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.hide_place(p_venue) $function$;

CREATE OR REPLACE FUNCTION public.is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select coalesce((auth.jwt()->'app_metadata'->>'prod_admin') = 'true', false)
$function$;

CREATE OR REPLACE FUNCTION public.join_venue(p_token text)
 RETURNS venue_sessions
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.join_venue(p_token) $function$;

CREATE OR REPLACE FUNCTION public.leave_venue()
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.leave_venue() $function$;

CREATE OR REPLACE FUNCTION public.meeting_answer(p_conversation uuid, p_yes boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.meeting_answer(p_conversation,p_yes) $function$;

CREATE OR REPLACE FUNCTION public.my_account_type()
 RETURNS text
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_account_type() $function$;

CREATE OR REPLACE FUNCTION public.my_data_export()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_data_export() $function$;

CREATE OR REPLACE FUNCTION public.my_enquiries()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_enquiries() $function$;

CREATE OR REPLACE FUNCTION public.my_inbox()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_inbox() $function$;

CREATE OR REPLACE FUNCTION public.my_notifications(p_mark_read boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_notifications(p_mark_read) $function$;

CREATE OR REPLACE FUNCTION public.my_passes()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_passes() $function$;

CREATE OR REPLACE FUNCTION public.my_places()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ select private.my_places() $function$;

CREATE OR REPLACE FUNCTION public.my_pro_profile()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_pro_profile() $function$;

CREATE OR REPLACE FUNCTION public.my_venue()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.my_venue() $function$;

CREATE OR REPLACE FUNCTION public.notification_prefs()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.notification_prefs() $function$;

CREATE OR REPLACE FUNCTION public.preview_venue(p_token text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.preview_venue(p_token) $function$;

CREATE OR REPLACE FUNCTION public.push_status()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.push_status() $function$;

CREATE OR REPLACE FUNCTION public.register_device(p_token text, p_platform text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.register_device(p_token,p_platform) $function$;

CREATE OR REPLACE FUNCTION public.reply_enquiry(p_id uuid, p_body text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.reply_enquiry(p_id,p_body) $function$;

CREATE OR REPLACE FUNCTION public.report_member(p_user uuid, p_category text, p_details text DEFAULT NULL::text, p_conversation uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.report_member(p_user,p_category,p_details,p_conversation) $function$;

CREATE OR REPLACE FUNCTION public.respond_introduction(p_id uuid, p_accept boolean, p_reply text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.respond_introduction(p_id,p_accept,p_reply) $function$;

CREATE OR REPLACE FUNCTION public.save_member_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text, p_gender text)
 RETURNS profiles
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  select private.save_member_profile(p_name,p_birth_date,p_locale,p_accept_rules,p_bio,p_avatar_path,p_gender)
$function$;

CREATE OR REPLACE FUNCTION public.save_pro_profile(p_business text, p_professional text, p_category text, p_pitch text, p_website text, p_socials jsonb, p_city text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.save_pro_profile(p_business,p_professional,p_category,p_pitch,p_website,p_socials,p_city) $function$;

CREATE OR REPLACE FUNCTION public.save_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text DEFAULT NULL::text, p_avatar_path text DEFAULT NULL::text)
 RETURNS profiles
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.save_profile(p_name,p_birth_date,p_locale,p_accept_rules,p_bio,p_avatar_path) $function$;

CREATE OR REPLACE FUNCTION public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.save_push_subscription(p_endpoint,p_p256dh,p_auth) $function$;

CREATE OR REPLACE FUNCTION public.send_enquiry(p_pro uuid, p_message text, p_contact text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.send_enquiry(p_pro,p_message,p_contact) $function$;

CREATE OR REPLACE FUNCTION public.send_introduction(p_to uuid, p_message text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.send_introduction(p_to,p_message) $function$;

CREATE OR REPLACE FUNCTION public.send_message(p_conversation uuid, p_body text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.send_message(p_conversation,p_body) $function$;

CREATE OR REPLACE FUNCTION public.set_account_type(p_type text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_account_type(p_type) $function$;

CREATE OR REPLACE FUNCTION public.set_avatar_blur(p_path text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_avatar_blur(p_path) $function$;

CREATE OR REPLACE FUNCTION public.set_avatar_blur_data(p_data text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_avatar_blur_data(p_data) $function$;

CREATE OR REPLACE FUNCTION public.set_department(p_department text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_department(p_department) $function$;

CREATE OR REPLACE FUNCTION public.set_height(p_cm integer)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_height(p_cm) $function$;

CREATE OR REPLACE FUNCTION public.set_interest(p_interest text, p_consent boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_interest(p_interest,p_consent) $function$;

CREATE OR REPLACE FUNCTION public.set_notification_pref(p_group text, p_on boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_notification_pref(p_group,p_on) $function$;

CREATE OR REPLACE FUNCTION public.set_talent_alerts(p_on boolean, p_consent boolean)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.set_talent_alerts(p_on,p_consent) $function$;

CREATE OR REPLACE FUNCTION public.submit_feedback(p_score integer, p_change text, p_bug boolean, p_bug_text text, p_context jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.submit_feedback(p_score,p_change,p_bug,p_bug_text,p_context) $function$;

CREATE OR REPLACE FUNCTION public.subscribe_talent_simulated()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.subscribe_talent_simulated() $function$;

CREATE OR REPLACE FUNCTION public.unregister_device(p_token text)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.unregister_device(p_token) $function$;

CREATE OR REPLACE FUNCTION public.venue_announce(p_body text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.venue_announce(p_body) $function$;

CREATE OR REPLACE FUNCTION public.venue_create_invite(p_days integer DEFAULT 7)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.venue_create_invite(p_days) $function$;

CREATE OR REPLACE FUNCTION public.venue_delete_announcement(p_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.venue_delete_announcement(p_id) $function$;

CREATE OR REPLACE FUNCTION public.venue_members()
 RETURNS TABLE(user_id uuid, display_name text, age integer, bio text, avatar_path text, since timestamp with time zone, height_cm smallint, department text, age_band text, veiled boolean, blur_path text, blur_data text)
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select * from private.venue_members() $function$;

CREATE OR REPLACE FUNCTION public.venue_revoke_invite(p_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.venue_revoke_invite(p_id) $function$;

CREATE OR REPLACE FUNCTION public.venue_room()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.venue_room() $function$;

CREATE OR REPLACE FUNCTION public.venue_talents()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.venue_talents() $function$;

CREATE OR REPLACE FUNCTION public.venue_update(p_hours text, p_contact text, p_duration integer)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.venue_update(p_hours,p_contact,p_duration) $function$;

CREATE OR REPLACE FUNCTION private.record_purchase(p_user uuid, p_store text, p_product text, p_transaction text, p_amount_cents integer, p_currency text DEFAULT 'EUR'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare row public.purchases; mine public.venue_sessions; pass public.passes; pro public.pro_profiles; why text;
begin
  if p_user is null or p_transaction is null then raise exception 'purchase_invalid'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_store||':'||p_transaction,0));
  select * into row from public.purchases where store=p_store and transaction_id=p_transaction;
  if found then
    if row.user_id is distinct from p_user or row.product<>p_product then raise exception 'purchase_conflict'; end if;
    return jsonb_build_object('id',row.id,'granted',row.granted,'status',row.status,'note',row.note,'already',true);
  end if;
  if not exists(select 1 from auth.users u where u.id=p_user and (u.email_confirmed_at is not null or u.phone_confirmed_at is not null) and coalesce(u.is_anonymous,false)=false) then raise exception 'purchase_invalid'; end if;

  mine := private.live_session(p_user);
  if exists(select 1 from private.account_restrictions r where r.user_id=p_user and r.suspended) then why := 'suspended';
  elsif mine.id is null then why := 'no_visit';
  elsif p_product='venue_pass' then
    if exists(select 1 from public.profiles p where p.user_id=p_user and p.account_type<>'personal') then why := 'wrong_account';
    elsif exists(select 1 from public.passes x where x.user_id=p_user and x.venue_id=mine.venue_id and x.status='active' and x.kind='venue_pass' and x.expires_at>now() and not x.simulated) then why := 'already_active';
    else
      -- A simulated pass of the test period gives way to the paid one.
      update public.passes set status='expired' where user_id=p_user and venue_id=mine.venue_id and status='active' and kind='venue_pass' and simulated;
      insert into public.passes(user_id,venue_id,session_id,kind,simulated,amount_cents,expires_at)
        values(p_user,mine.venue_id,mine.id,'venue_pass',false,p_amount_cents,mine.expires_at) returning * into pass;
    end if;
  elsif p_product='pro_evening' then
    select * into pro from public.pro_profiles where user_id=p_user for update;
    if not found or pro.status<>'approved' or not private.is_pro(p_user) then why := 'pro_not_approved';
    elsif pro.subscription_session=mine.id and pro.subscription_until>now() and exists(select 1 from public.passes x where x.session_id=mine.id and x.user_id=p_user and x.kind='talent_subscription' and x.status='active' and not x.simulated) then why := 'already_active';
    else
      update public.passes set status='expired' where user_id=p_user and session_id=mine.id and kind='talent_subscription' and status='active' and simulated;
      update public.pro_profiles set subscription_until=mine.expires_at, subscription_session=mine.id, updated_at=now() where user_id=p_user;
      insert into public.passes(user_id,venue_id,session_id,kind,simulated,amount_cents,expires_at)
        values(p_user,mine.venue_id,mine.id,'talent_subscription',false,p_amount_cents,mine.expires_at) returning * into pass;
      begin perform private.announce_talent(p_user, mine);
      exception when others then raise warning 'talent alert skipped: %', sqlerrm; end;
    end if;
  else raise exception 'purchase_invalid';
  end if;

  -- The money was taken, so the purchase is always written down, granted or not: a purchase that could not be
  -- granted is the list of refunds to make.
  insert into public.purchases(user_id,store,product,transaction_id,amount_cents,currency,granted,note,venue_id,session_id,pass_id)
    values(p_user,p_store,p_product,p_transaction,p_amount_cents,upper(p_currency),why is null,why,mine.venue_id,mine.id,pass.id) returning * into row;
  return jsonb_build_object('id',row.id,'granted',row.granted,'status',row.status,'note',row.note,'already',false);
end $function$;

CREATE OR REPLACE FUNCTION private.refund_purchase(p_store text, p_transaction text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare row public.purchases;
begin
  select * into row from public.purchases where store=p_store and transaction_id=p_transaction for update;
  if not found then raise exception 'purchase_missing'; end if;
  if row.status='refunded' then return jsonb_build_object('id',row.id,'status','refunded','already',true); end if;
  update public.purchases set status='refunded', refunded_at=now() where id=row.id;
  if row.pass_id is not null then
    update public.passes set status='refunded', expires_at=least(expires_at,now()) where id=row.pass_id;
    if row.product='pro_evening' then
      update public.pro_profiles set subscription_until=null where user_id=row.user_id and subscription_session=row.session_id;
    end if;
  end if;
  return jsonb_build_object('id',row.id,'status','refunded','already',false);
end $function$;

CREATE OR REPLACE FUNCTION private.admin_purchases(p_limit integer DEFAULT 100)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin();
begin
  return coalesce((select jsonb_agg(x.row order by x.created_at desc) from (
    select p.created_at, jsonb_build_object('id',p.id,'created_at',p.created_at,'store',p.store,'product',p.product,'amount_cents',p.amount_cents,'currency',p.currency,
      'status',p.status,'granted',p.granted,'note',p.note,'refunded_at',p.refunded_at,'transaction',p.transaction_id,
      'venue',(select name from private.venues v where v.id=p.venue_id),
      'member',(select display_name from public.profiles f where f.user_id=p.user_id)) as row
    from public.purchases p order by p.created_at desc limit least(greatest(coalesce(p_limit,100),1),500)) x),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.record_purchase(p_user uuid, p_store text, p_product text, p_transaction text, p_amount_cents integer, p_currency text DEFAULT 'EUR'::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.record_purchase(p_user,p_store,p_product,p_transaction,p_amount_cents,p_currency) $function$;

CREATE OR REPLACE FUNCTION public.refund_purchase(p_store text, p_transaction text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.refund_purchase(p_store,p_transaction) $function$;

CREATE OR REPLACE FUNCTION public.admin_purchases(p_limit integer DEFAULT 100)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ select private.admin_purchases(p_limit) $function$;


CREATE OR REPLACE FUNCTION private.purchases_on()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return coalesce((private.setting('purchases'))::boolean, false);
exception when others then
  return false;
end $function$;

CREATE OR REPLACE FUNCTION private.push_collect()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  begin
    update private.push_log l set checked_at=now(), http_status=r.status_code,
      sent=case when j.b ? 'sent' then (j.b->>'sent')::int end,
      removed=case when j.b ? 'removed' then (j.b->>'removed')::int end,
      phones_sent=case when j.b ? 'phones' then (j.b->>'phones')::int end,
      phones_removed=case when j.b ? 'phonesRemoved' then (j.b->>'phonesRemoved')::int end,
      problem=case when r.timed_out then 'timeout'
                   when r.status_code is null then left(coalesce(r.error_msg,'no_answer'),120)
                   when r.status_code<>200 then left(coalesce(j.b->>'error','http_'||r.status_code),120) end
    from net._http_response r
    cross join lateral (select case when r.status_code is not null and left(ltrim(coalesce(r.content,'')),1)='{' and length(r.content)<2000
                                    then private.push_json(r.content) else '{}'::jsonb end as b) j
    where l.checked_at is null and l.request_id=r.id;
    -- pg_net forgets its answers after a few hours: a line still without answer after a day will never get one.
    update private.push_log set checked_at=now(), problem='answer_not_found' where checked_at is null and created_at<now()-interval '1 day';
    delete from private.push_log where created_at<now()-interval '30 days';
  exception when others then
    raise warning 'push_collect: %', sqlerrm;
  end;
end $function$;

CREATE OR REPLACE FUNCTION private.push_json(p text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
begin
  return p::jsonb;
exception when others then
  return '{}'::jsonb;
end $function$;

CREATE OR REPLACE FUNCTION private.push_totals(p_since timestamp with time zone)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'sends', count(*),
    'waiting', count(*) filter (where checked_at is null),
    'problems', count(*) filter (where problem is not null),
    'addressed', coalesce(sum(browsers+phones),0),
    'delivered', coalesce(sum(coalesce(sent,0)+coalesce(phones_sent,0)),0),
    'removed', coalesce(sum(coalesce(removed,0)+coalesce(phones_removed,0)),0),
    'refused', coalesce(sum(greatest(browsers+phones-coalesce(sent,0)-coalesce(phones_sent,0)-coalesce(removed,0)-coalesce(phones_removed,0),0)) filter (where checked_at is not null and problem is null),0),
    'last_ok', max(created_at) filter (where coalesce(sent,0)+coalesce(phones_sent,0)>0),
    'last_problem', max(created_at) filter (where problem is not null))
  from private.push_log where created_at>=p_since
$function$;

CREATE OR REPLACE FUNCTION private.admin_push_log(p_limit integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := private.require_admin(); res jsonb;
begin
  perform private.push_collect();
  select jsonb_build_object(
    'day', (select private.push_totals(now()-interval '1 day')),
    'week', (select private.push_totals(now()-interval '7 days')),
    'browsers', (select count(*) from public.push_subscriptions),
    'phones', (select count(*) from public.app_devices),
    'configured', exists(select 1 from vault.decrypted_secrets where name='push_hook_secret') and private.setting('push_function_url') is not null,
    'rows', coalesce((select jsonb_agg(x.row order by x.created_at desc) from (
      select l.created_at, jsonb_build_object('at',l.created_at,'kind',l.kind,'browsers',l.browsers,'phones',l.phones,'checked',l.checked_at is not null,
        'sent',l.sent,'removed',l.removed,'phones_sent',l.phones_sent,'phones_removed',l.phones_removed,'problem',l.problem) as row
      from private.push_log l order by l.created_at desc limit least(greatest(coalesce(p_limit,30),1),200)) x),'[]'::jsonb)) into res;
  return res;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_push_log(p_limit integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.admin_push_log(p_limit) $function$;


CREATE OR REPLACE FUNCTION private.test_entry_venue()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v text := private.setting('test_entry_venue') #>> '{}';
begin
  if v is null or (private.setting('simulation'))::boolean is distinct from true then return null; end if;
  return v::uuid;
exception when others then
  return null;  -- a setting that is not a place id switches the mode off, it never raises
end $function$;

CREATE OR REPLACE FUNCTION private.test_enter()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$;

CREATE OR REPLACE FUNCTION public.test_enter()
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ select private.test_enter() $function$;


-- On a fresh project, functions are open to everyone by default: close them first, then grant.
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;

grant execute on function private.admin_audit(p_limit integer) to authenticated;

grant execute on function private.admin_create_invite(p_venue uuid, p_days integer, p_minutes integer) to authenticated;

grant execute on function private.admin_decide_pro(p_user uuid, p_approve boolean, p_decision text) to authenticated;

grant execute on function private.admin_decide_report(p_id uuid, p_status text, p_decision text, p_suspend boolean) to authenticated;

grant execute on function private.admin_decide_venue(p_id uuid, p_approve boolean, p_decision text) to authenticated;

grant execute on function private.admin_feedback() to authenticated;

grant execute on function private.admin_members(p_search text) to authenticated;

grant execute on function private.admin_overview() to authenticated;

grant execute on function private.admin_passes() to authenticated;

grant execute on function private.admin_pro_profiles(p_status text) to authenticated;

grant execute on function private.admin_refund_pass(p_id uuid) to authenticated;

grant execute on function private.admin_reports(p_status text) to authenticated;

grant execute on function private.admin_restrict(p_user uuid, p_suspended boolean, p_reason text) to authenticated;

grant execute on function private.admin_revoke_invite(p_id uuid) to authenticated;

grant execute on function private.admin_save_venue(p_id uuid, p_name text, p_category text, p_duration integer, p_address text, p_active boolean) to authenticated;

grant execute on function private.admin_send_feedback(p_hours integer) to authenticated;

grant execute on function private.admin_update_invite(p_id uuid, p_minutes integer, p_apply boolean, p_days integer) to authenticated;

grant execute on function private.admin_venue_applications(p_status text) to authenticated;

grant execute on function private.admin_venues() to authenticated;

grant execute on function private.admin_warn_member(p_report uuid, p_message text) to authenticated;

grant execute on function private.app_settings_public() to authenticated;

grant execute on function private.apply_venue(p_name text, p_category text, p_address text, p_hours text, p_contact text, p_duration integer) to authenticated;

grant execute on function private.block_member(p_user uuid) to authenticated;

grant execute on function private.blocked_between(a uuid, b uuid) to authenticated;

grant execute on function private.buy_pass_simulated() to authenticated;

grant execute on function private.clear_places() to authenticated;

grant execute on function private.close_conversation(p_id uuid) to authenticated;

grant execute on function private.close_enquiry(p_id uuid) to authenticated;

grant execute on function private.co_present(viewer uuid, owner uuid) to authenticated;

grant execute on function private.conversation_messages(p_id uuid) to authenticated;

grant execute on function private.delete_account() to authenticated;

grant execute on function private.delete_push_subscription(p_endpoint text) to authenticated;

grant execute on function private.end_conversation(p_id uuid, p_reason text) to authenticated;

grant execute on function private.enquiry_block(p_id uuid) to authenticated;

grant execute on function private.enquiry_report(p_id uuid, p_category text, p_details text) to authenticated;

grant execute on function private.enquiry_thread(p_id uuid) to authenticated;

grant execute on function private.hide_place(p_venue uuid) to authenticated;

grant execute on function private.join_venue(p_token text) to authenticated;

grant execute on function private.leave_venue() to authenticated;

grant execute on function private.meeting_answer(p_conversation uuid, p_yes boolean) to authenticated;

grant execute on function private.my_account_type() to authenticated;

grant execute on function private.my_data_export() to authenticated;

grant execute on function private.my_enquiries() to authenticated;

grant execute on function private.my_inbox() to authenticated;

grant execute on function private.my_notifications(p_mark_read boolean) to authenticated;

grant execute on function private.my_passes() to authenticated;

grant execute on function private.my_places() to authenticated;

grant execute on function private.my_pro_profile() to authenticated;

grant execute on function private.my_venue() to authenticated;

grant execute on function private.notification_prefs() to authenticated;

grant execute on function private.photo_visible(viewer uuid, owner uuid) to authenticated;

grant execute on function private.preview_venue(p_token text) to authenticated;

grant execute on function private.push_status() to authenticated;

grant execute on function private.register_device(p_token text, p_platform text) to authenticated;

grant execute on function private.reply_enquiry(p_id uuid, p_body text) to authenticated;

grant execute on function private.report_member(p_user uuid, p_category text, p_details text, p_conversation uuid) to authenticated;

grant execute on function private.respond_introduction(p_id uuid, p_accept boolean, p_reply text) to authenticated;

grant execute on function private.save_member_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text, p_gender text) to authenticated;

grant execute on function private.save_pro_profile(p_business text, p_professional text, p_category text, p_pitch text, p_website text, p_socials jsonb, p_city text) to authenticated;

grant execute on function private.save_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text) to authenticated;

grant execute on function private.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text) to authenticated;

grant execute on function private.send_enquiry(p_pro uuid, p_message text, p_contact text) to authenticated;

grant execute on function private.send_introduction(p_to uuid, p_message text) to authenticated;

grant execute on function private.send_message(p_conversation uuid, p_body text) to authenticated;

grant execute on function private.set_account_type(p_type text) to authenticated;

grant execute on function private.set_avatar_blur(p_path text) to authenticated;

grant execute on function private.set_avatar_blur_data(p_data text) to authenticated;

grant execute on function private.set_department(p_department text) to authenticated;

grant execute on function private.set_height(p_cm integer) to authenticated;

grant execute on function private.set_interest(p_interest text, p_consent boolean) to authenticated;

grant execute on function private.set_notification_pref(p_group text, p_on boolean) to authenticated;

grant execute on function private.set_talent_alerts(p_on boolean, p_consent boolean) to authenticated;

grant execute on function private.submit_feedback(p_score integer, p_change text, p_bug boolean, p_bug_text text, p_context jsonb) to authenticated;

grant execute on function private.subscribe_talent_simulated() to authenticated;

grant execute on function private.unregister_device(p_token text) to authenticated;

grant execute on function private.venue_announce(p_body text) to authenticated;

grant execute on function private.venue_create_invite(p_days integer) to authenticated;

grant execute on function private.venue_delete_announcement(p_id uuid) to authenticated;

grant execute on function private.venue_members() to authenticated;

grant execute on function private.venue_revoke_invite(p_id uuid) to authenticated;

grant execute on function private.venue_room() to authenticated;

grant execute on function private.venue_talents() to authenticated;

grant execute on function private.venue_update(p_hours text, p_contact text, p_duration integer) to authenticated;

grant execute on function public.admin_audit(p_limit integer) to authenticated;

grant execute on function public.admin_audit(p_limit integer) to service_role;

grant execute on function public.admin_create_invite(p_venue uuid, p_days integer, p_minutes integer) to authenticated;

grant execute on function public.admin_create_invite(p_venue uuid, p_days integer, p_minutes integer) to service_role;

grant execute on function public.admin_decide_pro(p_user uuid, p_approve boolean, p_decision text) to authenticated;

grant execute on function public.admin_decide_pro(p_user uuid, p_approve boolean, p_decision text) to service_role;

grant execute on function public.admin_decide_report(p_id uuid, p_status text, p_decision text, p_suspend boolean) to authenticated;

grant execute on function public.admin_decide_report(p_id uuid, p_status text, p_decision text, p_suspend boolean) to service_role;

grant execute on function public.admin_decide_venue(p_id uuid, p_approve boolean, p_decision text) to authenticated;

grant execute on function public.admin_decide_venue(p_id uuid, p_approve boolean, p_decision text) to service_role;

grant execute on function public.admin_feedback() to authenticated;

grant execute on function public.admin_feedback() to service_role;

grant execute on function public.admin_members(p_search text) to authenticated;

grant execute on function public.admin_members(p_search text) to service_role;

grant execute on function public.admin_overview() to authenticated;

grant execute on function public.admin_overview() to service_role;

grant execute on function public.admin_passes() to authenticated;

grant execute on function public.admin_passes() to service_role;

grant execute on function public.admin_pro_profiles(p_status text) to authenticated;

grant execute on function public.admin_pro_profiles(p_status text) to service_role;

grant execute on function public.admin_refund_pass(p_id uuid) to authenticated;

grant execute on function public.admin_refund_pass(p_id uuid) to service_role;

grant execute on function public.admin_reports(p_status text) to authenticated;

grant execute on function public.admin_reports(p_status text) to service_role;

grant execute on function public.admin_restrict(p_user uuid, p_suspended boolean, p_reason text) to authenticated;

grant execute on function public.admin_restrict(p_user uuid, p_suspended boolean, p_reason text) to service_role;

grant execute on function public.admin_revoke_invite(p_id uuid) to authenticated;

grant execute on function public.admin_revoke_invite(p_id uuid) to service_role;

grant execute on function public.admin_save_venue(p_id uuid, p_name text, p_category text, p_duration integer, p_address text, p_active boolean) to authenticated;

grant execute on function public.admin_save_venue(p_id uuid, p_name text, p_category text, p_duration integer, p_address text, p_active boolean) to service_role;

grant execute on function public.admin_send_feedback(p_hours integer) to authenticated;

grant execute on function public.admin_send_feedback(p_hours integer) to service_role;

grant execute on function public.admin_two_step_required() to authenticated;

grant execute on function public.admin_two_step_required() to service_role;

grant execute on function public.admin_update_invite(p_id uuid, p_minutes integer, p_apply boolean, p_days integer) to authenticated;

grant execute on function public.admin_update_invite(p_id uuid, p_minutes integer, p_apply boolean, p_days integer) to service_role;

grant execute on function public.admin_venue_applications(p_status text) to authenticated;

grant execute on function public.admin_venue_applications(p_status text) to service_role;

grant execute on function public.admin_venues() to authenticated;

grant execute on function public.admin_venues() to service_role;

grant execute on function public.admin_warn_member(p_report uuid, p_message text) to authenticated;

grant execute on function public.admin_warn_member(p_report uuid, p_message text) to service_role;

grant execute on function public.app_settings_public() to authenticated;

grant execute on function public.app_settings_public() to service_role;

grant execute on function public.apply_venue(p_name text, p_category text, p_address text, p_hours text, p_contact text, p_duration integer) to authenticated;

grant execute on function public.apply_venue(p_name text, p_category text, p_address text, p_hours text, p_contact text, p_duration integer) to service_role;

grant execute on function public.block_member(p_user uuid) to authenticated;

grant execute on function public.block_member(p_user uuid) to service_role;

grant execute on function public.buy_pass_simulated() to authenticated;

grant execute on function public.buy_pass_simulated() to service_role;

grant execute on function public.clear_places() to authenticated;

grant execute on function public.clear_places() to service_role;

grant execute on function public.close_conversation(p_id uuid) to authenticated;

grant execute on function public.close_conversation(p_id uuid) to service_role;

grant execute on function public.close_enquiry(p_id uuid) to authenticated;

grant execute on function public.close_enquiry(p_id uuid) to service_role;

grant execute on function public.conversation_messages(p_id uuid) to authenticated;

grant execute on function public.conversation_messages(p_id uuid) to service_role;

grant execute on function public.delete_account() to authenticated;

grant execute on function public.delete_account() to service_role;

grant execute on function public.delete_push_subscription(p_endpoint text) to authenticated;

grant execute on function public.delete_push_subscription(p_endpoint text) to service_role;

grant execute on function public.end_conversation(p_id uuid, p_reason text) to authenticated;

grant execute on function public.end_conversation(p_id uuid, p_reason text) to service_role;

grant execute on function public.enquiry_block(p_id uuid) to authenticated;

grant execute on function public.enquiry_block(p_id uuid) to service_role;

grant execute on function public.enquiry_report(p_id uuid, p_category text, p_details text) to authenticated;

grant execute on function public.enquiry_report(p_id uuid, p_category text, p_details text) to service_role;

grant execute on function public.enquiry_thread(p_id uuid) to authenticated;

grant execute on function public.enquiry_thread(p_id uuid) to service_role;

grant execute on function public.hide_place(p_venue uuid) to authenticated;

grant execute on function public.hide_place(p_venue uuid) to service_role;

grant execute on function public.is_admin() to authenticated;

grant execute on function public.is_admin() to service_role;

grant execute on function public.join_venue(p_token text) to authenticated;

grant execute on function public.join_venue(p_token text) to service_role;

grant execute on function public.leave_venue() to authenticated;

grant execute on function public.leave_venue() to service_role;

grant execute on function public.meeting_answer(p_conversation uuid, p_yes boolean) to authenticated;

grant execute on function public.meeting_answer(p_conversation uuid, p_yes boolean) to service_role;

grant execute on function public.my_account_type() to authenticated;

grant execute on function public.my_account_type() to service_role;

grant execute on function public.my_data_export() to authenticated;

grant execute on function public.my_data_export() to service_role;

grant execute on function public.my_enquiries() to authenticated;

grant execute on function public.my_enquiries() to service_role;

grant execute on function public.my_inbox() to authenticated;

grant execute on function public.my_inbox() to service_role;

grant execute on function public.my_notifications(p_mark_read boolean) to authenticated;

grant execute on function public.my_notifications(p_mark_read boolean) to service_role;

grant execute on function public.my_passes() to authenticated;

grant execute on function public.my_passes() to service_role;

grant execute on function public.my_places() to authenticated;

grant execute on function public.my_places() to service_role;

grant execute on function public.my_pro_profile() to authenticated;

grant execute on function public.my_pro_profile() to service_role;

grant execute on function public.my_venue() to authenticated;

grant execute on function public.my_venue() to service_role;

grant execute on function public.notification_prefs() to authenticated;

grant execute on function public.notification_prefs() to service_role;

grant execute on function public.preview_venue(p_token text) to authenticated;

grant execute on function public.preview_venue(p_token text) to service_role;

grant execute on function public.push_status() to authenticated;

grant execute on function public.push_status() to service_role;

grant execute on function public.register_device(p_token text, p_platform text) to authenticated;

grant execute on function public.register_device(p_token text, p_platform text) to service_role;

grant execute on function public.reply_enquiry(p_id uuid, p_body text) to authenticated;

grant execute on function public.reply_enquiry(p_id uuid, p_body text) to service_role;

grant execute on function public.report_member(p_user uuid, p_category text, p_details text, p_conversation uuid) to authenticated;

grant execute on function public.report_member(p_user uuid, p_category text, p_details text, p_conversation uuid) to service_role;

grant execute on function public.respond_introduction(p_id uuid, p_accept boolean, p_reply text) to authenticated;

grant execute on function public.respond_introduction(p_id uuid, p_accept boolean, p_reply text) to service_role;

grant execute on function public.save_member_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text, p_gender text) to authenticated;

grant execute on function public.save_member_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text, p_gender text) to service_role;

grant execute on function public.save_pro_profile(p_business text, p_professional text, p_category text, p_pitch text, p_website text, p_socials jsonb, p_city text) to authenticated;

grant execute on function public.save_pro_profile(p_business text, p_professional text, p_category text, p_pitch text, p_website text, p_socials jsonb, p_city text) to service_role;

grant execute on function public.save_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text) to authenticated;

grant execute on function public.save_profile(p_name text, p_birth_date date, p_locale text, p_accept_rules boolean, p_bio text, p_avatar_path text) to service_role;

grant execute on function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text) to authenticated;

grant execute on function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text) to service_role;

grant execute on function public.send_enquiry(p_pro uuid, p_message text, p_contact text) to authenticated;

grant execute on function public.send_enquiry(p_pro uuid, p_message text, p_contact text) to service_role;

grant execute on function public.send_introduction(p_to uuid, p_message text) to authenticated;

grant execute on function public.send_introduction(p_to uuid, p_message text) to service_role;

grant execute on function public.send_message(p_conversation uuid, p_body text) to authenticated;

grant execute on function public.send_message(p_conversation uuid, p_body text) to service_role;

grant execute on function public.set_account_type(p_type text) to authenticated;

grant execute on function public.set_account_type(p_type text) to service_role;

grant execute on function public.set_avatar_blur(p_path text) to authenticated;

grant execute on function public.set_avatar_blur(p_path text) to service_role;

grant execute on function public.set_avatar_blur_data(p_data text) to authenticated;

grant execute on function public.set_avatar_blur_data(p_data text) to service_role;

grant execute on function public.set_department(p_department text) to authenticated;

grant execute on function public.set_department(p_department text) to service_role;

grant execute on function public.set_height(p_cm integer) to authenticated;

grant execute on function public.set_height(p_cm integer) to service_role;

grant execute on function public.set_interest(p_interest text, p_consent boolean) to authenticated;

grant execute on function public.set_interest(p_interest text, p_consent boolean) to service_role;

grant execute on function public.set_notification_pref(p_group text, p_on boolean) to authenticated;

grant execute on function public.set_notification_pref(p_group text, p_on boolean) to service_role;

grant execute on function public.set_talent_alerts(p_on boolean, p_consent boolean) to authenticated;

grant execute on function public.set_talent_alerts(p_on boolean, p_consent boolean) to service_role;

grant execute on function public.submit_feedback(p_score integer, p_change text, p_bug boolean, p_bug_text text, p_context jsonb) to authenticated;

grant execute on function public.submit_feedback(p_score integer, p_change text, p_bug boolean, p_bug_text text, p_context jsonb) to service_role;

grant execute on function public.subscribe_talent_simulated() to authenticated;

grant execute on function public.subscribe_talent_simulated() to service_role;

grant execute on function public.unregister_device(p_token text) to authenticated;

grant execute on function public.unregister_device(p_token text) to service_role;

grant execute on function public.venue_announce(p_body text) to authenticated;

grant execute on function public.venue_announce(p_body text) to service_role;

grant execute on function public.venue_create_invite(p_days integer) to authenticated;

grant execute on function public.venue_create_invite(p_days integer) to service_role;

grant execute on function public.venue_delete_announcement(p_id uuid) to authenticated;

grant execute on function public.venue_delete_announcement(p_id uuid) to service_role;

grant execute on function public.venue_members() to authenticated;

grant execute on function public.venue_members() to service_role;

grant execute on function public.venue_revoke_invite(p_id uuid) to authenticated;

grant execute on function public.venue_revoke_invite(p_id uuid) to service_role;

grant execute on function public.venue_room() to authenticated;

grant execute on function public.venue_room() to service_role;

grant execute on function public.venue_talents() to authenticated;

grant execute on function public.venue_talents() to service_role;

grant execute on function public.venue_update(p_hours text, p_contact text, p_duration integer) to authenticated;

grant execute on function public.venue_update(p_hours text, p_contact text, p_duration integer) to service_role;
grant execute on function private.admin_purchases(p_limit integer) to authenticated;
grant execute on function private.record_purchase(p_user uuid, p_store text, p_product text, p_transaction text, p_amount_cents integer, p_currency text) to service_role;
grant execute on function private.refund_purchase(p_store text, p_transaction text) to service_role;
grant execute on function public.admin_purchases(p_limit integer) to authenticated;
grant execute on function public.admin_purchases(p_limit integer) to service_role;
grant execute on function public.record_purchase(p_user uuid, p_store text, p_product text, p_transaction text, p_amount_cents integer, p_currency text) to service_role;
grant execute on function public.refund_purchase(p_store text, p_transaction text) to service_role;
grant execute on function private.admin_push_log(p_limit integer) to authenticated;
grant execute on function public.admin_push_log(p_limit integer) to authenticated;
grant execute on function public.admin_push_log(p_limit integer) to service_role;
grant execute on function private.test_enter() to authenticated;
grant execute on function public.test_enter() to authenticated;
grant execute on function public.test_enter() to service_role;
