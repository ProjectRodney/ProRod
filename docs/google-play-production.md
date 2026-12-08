# Google Play: production request and release (prepared 7 December 2026)

Draft for the operator, who submits it in his own name. Nothing here has been sent to Google.
Source of the questions: Play Console Help, « App testing requirements for new personal developer accounts »
(answer 14151465, read on 7 December 2026). The form has three sections: « About your closed test », « About your
app/game », « About your production readiness ». Google says review « usually takes seven days or less », and may ask
for more testing if there were fewer than 12 opted-in testers or « insufficient tester engagement ».

Marked **[to confirm]**: facts only the operator knows. Do not send an answer you cannot stand behind.

## Before pressing « Apply for production »
- 12 testers still opted in, 14 days in a row (the dashboard counter). Nobody leaves the test before the answer.
- Play Console → **Pre-launch report** of the latest closed-test version: no crash. Read it and keep a screenshot.
- Play Console → **App access**: the reviewer's account works today (sign in, no two-step code), and the
  instructions say how to join a venue. Google lists working test credentials as a common reason for rejection.
  While `test_entry` is on, opening the app puts the reviewer in « Test Upzone » with a pass: say so in the
  instructions. Credentials never go in this repository.
- Play Console → **Data safety**: « Device or other IDs » declared (due since build 1.0.0 (9), see
  `docs/google-play-listing.md`).

## Section 1: About your closed test

**How easy was it to recruit testers?** The operator's answer (7 December): somewhat difficult. Choose the option
closest to « difficult ». Reason he gives: finding Android testers was possible, finding reliable people who
open the app every day was the hard part.

**Tester engagement** (did testers use all features; did their use match what you expect in production):
> Testers were people from our target audience: adults who go out to bars, clubs and events in the Paris area
> **[to confirm]**. They signed up, completed a profile with a photo, joined a test venue through its QR code or link,
> looked at the people present, sent and answered hellos, chatted, and used blocking and reporting. Professional and
> event accounts were also tested (a professional profile, a venue's QR codes and announcements).
> Difference from production: testers were not all physically in the same venue at the same time. To let them test
> every day, a test mode let them enter a test venue when opening the app, and the pass was free (simulated). In
> production, members enter only by scanning the venue's QR code on site; the test mode is switched off on release day.

**Summary of feedback and how it was collected:**
> Feedback came through the app itself (the operator checked in with testers inside the app, and the « Donner mon
> avis » form), then WhatsApp voice messages for the details. Main points reported and fixed during the test:
> - On some Samsung phones (Galaxy S21) the photo chosen as profile picture could not be read: the app now copies the
>   photo in small pieces and offers to pick it from the files if the gallery fails (21–22 November).
> - The QR scanner could show a black picture after the camera permission question: fixed (25 November).
> - Some testers did not find the sign-in button: the sign-in screen was simplified (27 November).
> - On a slow network the app sometimes showed the welcome screen to a member who was already signed in: it now waits
>   for the network instead (1 December).
> - At opening, intermediate screens flashed before the list of people: the app now goes straight to the list
>   (5 December).
> - A member already in a venue now opens the app directly on the people present, without passing through other
>   screens (27 November).

## Section 2: About your app

**Target audience:**
> Adults (18 and over) in France who go out to bars, clubs, restaurants and events and want to meet people who are in
> the same place at the same time, with consent. Also venues and event organisers (a QR code at the entrance) and
> independent professionals (DJs, photographers, hairdressers, coaches) who want to be found by the people present.

**Value for users:**
> UPZONE shows you only the people who are in the same venue as you, and only during your visit. You say hello; the
> conversation opens only if the other person accepts, and you can write only while you are both there. Nobody owes a
> reply, nothing is visible outside the venue, no selfie is required, the date of birth stays private, and blocking,
> reporting and ending a conversation are free for everyone. Venues get a simple way to break the ice in their place
> without seeing anyone's profile.

**Estimated installs in the first year:** the operator's own estimate; he finds it hard to give one (one event can
bring 800 people, another far fewer). Google says this answer is not shown publicly and does not affect visibility.
Pick the range that contains a cautious count of the events already planned.

## Section 3: About your production readiness

**Changes made based on the closed test:** the list of section 1, plus:
> The public version removes the test reminders and asks for notifications only when the person chooses to turn them
> on. Notifications never show a name or a message on the lock screen.

**How you decided the app is ready:**
> All issues reported by testers are fixed and were checked again with the testers who reported them **[to confirm]**.
> Each change is covered by automated tests (265 tests run before every publication) and by a daily automatic check of
> the live site on Android, iPhone and desktop screens. The pre-launch report shows no crash **[to confirm on the day]**.
> Safety features (block, report, end a conversation, moderation by an administrator who can warn or suspend an
> account) were tested with real accounts. The app is limited to adults and its content rating is 18+.

## After Google grants production access (release day)
In this order. Steps 1–4 need the operator's accounts.
1. Decide the pass at launch: **free during the launch** (simulation on, no purchase) or **paid** (all of
   `docs/payments-setup.md` first, lawyer included). This changes the wording of the button, of the listing and
   of the store declarations.
2. Android build of the public version (workflow « Android build »), then upload the `.aab` to **Production**
   (not to the closed test). Countries: **France** only.
3. Store listing: copy the texts of `docs/google-play-listing.md`; replace the « phase de test … simulés » line by the
   wording that matches step 1; upload the four new screenshots of `design/google-play/` (7 December 2026).
4. Public contact e-mail and the person who handles reports: chosen and written in Play Console.
5. The day the app is visible to the public (not before: the reviewer may still need it):
   `db/test-entry-off.sql` in Supabase (project ProRod). After it, nobody enters « Test Upzone » by opening the app.
6. Before 12 December nothing to do for the old test reminders: they end on that date on testers' phones, and the
   public version removes any that are left.

## What changed in the phone app for the public version (7 December 2026)
- No more test reminders (two a day until 12 December) and no « Rappels du test » category; any left on a tester's
  phone are removed at the first opening.
- Android: a band proposes notifications once per opening while they are off (« Active les notifications pour savoir
  quand quelqu’un te dit bonjour ou t’écrit. » · « Plus tard » / « Activer »). The phone's question is asked only
  after « Activer ».
- Unchanged: the camera permission (only one), the notification settings, purchases (hidden while the server switch is
  off), remote updates.
- It needs a new build: purchases and the removal are native changes. Verified here by 265 automated tests (a pretend
  phone runs the app's opening) and Expo's computed configuration. **Not verified: on a real phone.**
