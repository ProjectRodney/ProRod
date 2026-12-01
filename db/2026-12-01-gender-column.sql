-- UPZONE — 1 December 2026: the « gender » column of public.profiles was missing from the repository.
--
-- Found during the screen audit: db/functions.sql writes it (save_member_profile) and reads it (venue_members, for the
-- member's own « Qui souhaitez-vous voir ? » filter), but no schema file created it. It exists on the live project,
-- where it was added directly, so nothing is broken there; but a database rebuilt from this repository had no such
-- column, and saving a profile or listing a venue failed. The repository is meant to be handed to the client, so the
-- schema has to be able to rebuild the project on its own.
--
-- Safe to run again, and a no-op on the live project.
--
-- Data protection: the gender is private. It is never returned to another member, never used for pricing, and with
-- « Qui souhaitez-vous voir ? » it reveals sexual orientation (GDPR art. 9), which is why that choice has its own
-- explicit consent. The column is only readable through the owner's own row (policy own_profile) and by the
-- SECURITY DEFINER functions.
begin;

alter table public.profiles add column if not exists gender text;

do $$ begin
  if not exists (select 1 from pg_constraint where conrelid='public.profiles'::regclass and conname='profiles_gender_check') then
    alter table public.profiles add constraint profiles_gender_check
      check (gender is null or gender in ('woman','man','non_binary','another_identity','prefer_not_to_say'));
  end if;
end $$;

-- The same values the server already enforces in private.save_member_profile: if the live column holds anything else,
-- stop rather than silently drop the constraint.
do $$ declare bad int; begin
  select count(*) into bad from public.profiles
   where gender is not null and gender not in ('woman','man','non_binary','another_identity','prefer_not_to_say');
  if bad > 0 then raise exception 'profiles.gender holds % value(s) outside the allowed list', bad; end if;
end $$;

commit;
