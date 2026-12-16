-- UPZONE: list every place and every account, to choose what is test data before db/remove-test-data.sql.
-- READ ONLY: changes nothing. Run in the Supabase SQL editor of the ProRod project; each block is one result table.
-- The results contain e-mail addresses: look at them on screen, never copy them into Git or a chat.

-- 1. Places
select v.name as place, v.category, v.active,
  (select count(*) from public.venue_sessions s where s.venue_id = v.id) as visits,
  (select count(distinct s.user_id) from public.venue_sessions s where s.venue_id = v.id) as people,
  (select max(s.started_at) from public.venue_sessions s where s.venue_id = v.id)::date as last_visit,
  (select count(*) from public.reports r where r.venue_id = v.id and r.status = 'open') as open_reports,
  (select count(*) from public.purchases p where p.venue_id = v.id) as purchases
from private.venues v order by v.name;

-- 2. Accounts (newest first)
select u.email, u.phone, p.display_name as name, p.account_type,
  coalesce(u.raw_app_meta_data->>'prod_admin', '') = 'true' as admin,
  u.email like '%.test@example.invalid' as fictional,
  u.created_at::date as created, u.last_sign_in_at::date as last_sign_in,
  (select string_agg(distinct v.name, ', ') from public.venue_sessions s join private.venues v on v.id = s.venue_id where s.user_id = u.id) as places,
  (select count(*) from public.reports r where (r.reporter_id = u.id or r.reported_id = u.id) and r.status = 'open') as open_reports
from auth.users u left join public.profiles p on p.user_id = u.id
order by u.created_at desc;
