# Real payments: what is in place and what the operator still has to do (26 November 2026)

Nothing takes money yet. This file lists the pieces, in the order they have to be done. The operator answers for every
account below (RevenueCat, Google Play, Apple, Supabase): keys and secrets are typed by the operator in those
dashboards, never sent in a chat and never put in this repository.

## How a payment will work
1. In the phone app, the member taps the purchase button. Apple's or Google's own payment window opens.
2. RevenueCat checks the purchase with the store, then calls the server function `revenuecat-webhook`.
3. The function asks the database to record it (`record_purchase`, service key only). The database switches the pass or
   the professional's visibility on, for the visit that is live. A phone can never do this by itself.
4. A refund made by the store arrives the same way and stops what was bought (`refund_purchase`).

## Done
- Database: `db/2026-11-26-purchases.sql`, installed on the project and verified (`db/verify-purchases.sql`: PASS).
- Server function: `supabase/functions/revenuecat-webhook/index.ts` (in the repository, **not deployed yet**).
- RevenueCat project (created 26 Nov 2026), set up from this repository's identifiers:
  - apps « UPZONE Android » (`fr.upzoneapp.app`) and « UPZONE iPhone » (`com.upzone.app`);
  - products `upzone_venue_pass` and `upzone_pro_evening`, one-time and consumable, on both apps;
  - offering `default` with the two packages;
  - webhook « UPZONE Supabase » towards the server function, limited to purchases and refunds, **switched off** until
    the steps below are done.

## Update of 4 December 2026: the purchase buttons are built, and hidden
- Phone app: `mobile/shop.js` + `react-native-purchases` (RevenueCat). It only opens the store's payment window, for the
  account that is open. It needs **a new build**: the app installed today cannot sell, and because the new build has a
  new native part, remote updates (`mobile-update`) no longer reach the app installed before it.
- Pages: one button everywhere the pass is offered (« Obtenir mon pass · price ») and one for professionals (« Être
  visible ce soir · price »). The price is the store's own text. After the store accepts, the page waits for the server
  to switch the pass on; it never does so itself, and never offers a second payment while the pass is on its way.
- Server switch: `db/2026-12-04-purchases-switch.sql` (install once), then `db/purchases-on.sql` / `db/purchases-off.sql`.
  Off (the default): nobody sees a purchase button and nothing changes. On: phone apps that can sell show the button;
  browsers and older apps keep the simulated pass while « simulation » is on.
- Verified here: 26 automated tests with a pretend store, the switch on a local database (`db/verify-purchases-switch.sql`:
  PASS), eleven cases in a browser with a pretend phone app. **Not verified: a real purchase on a real phone.**

### Order of the steps (Google Play)
1. Install `db/2026-12-04-purchases-switch.sql` in Supabase (changes nothing by itself). **Done on 4 December 2026**: `db/verify-purchases-switch.sql` answered PASS on ProRod; the switch is off.
2. Build the Android app (workflow « Android build ») and upload the `.aab` to the closed test in Play Console.
   Google only lets in-app products be created once a version declaring the billing permission has been uploaded
   (Play Console Help, « Create an in-app product »); the purchase library adds that permission.
3. Play Console → Monetise → create `upzone_venue_pass` and `upzone_pro_evening` at the operator's prices, and activate them.
4. Play Console → Settings → Licence testing: add the testers' Google accounts (their purchases are not charged).
5. Run `db/purchases-on.sql`. Testers on the new app now see the real button; a test purchase grants the pass because
   `REVENUECAT_ALLOW_SANDBOX` is still `true`.
6. Check the test below, then follow « The day payments become real ».

## The day payments become real (public release)
In this order, by the operator:
1. Supabase → project ProRod → Edge Functions → Secrets → delete `REVENUECAT_ALLOW_SANDBOX`. From then on a test
   purchase must grant nothing: check it with one licence-test purchase (the pass must NOT arrive). If it still
   arrives, redeploy the function `revenuecat-webhook` and check again.
2. Run `db/test-entry-off.sql` (nobody enters the test place by opening the app any more).
3. Switch « simulation » off: `update private.app_settings set value='false' where key='simulation';` (no more free
   simulated pass anywhere).
4. `db/purchases-on.sql` stays on.
5. Before that day, by the operator and a lawyer: the payment rule (never by gender), the sale terms — including the
   consumer's 14-day right of withdrawal and its exception for digital content supplied at once with the buyer's
   express consent (Code de la consommation, art. L221-28, 13°) —, RevenueCat added to the privacy policy and to
   Google's « Data safety » form, a public contact address for refunds.

## To do, by the operator
### 1. Supabase
1. Edge Functions → deploy `revenuecat-webhook` from the repository, with « Verify JWT » off.
2. Edge Functions → Secrets → `REVENUECAT_WEBHOOK_AUTH`: a long random value (24 characters at least) that you invent.
3. For the test period only, also `REVENUECAT_ALLOW_SANDBOX` = `true`, so that the stores' test purchases are accepted.
   Remove it before the public release: with it, a test purchase grants a real pass.

### 2. RevenueCat
1. Integrations → Webhooks → « UPZONE Supabase » → « Authorization header »: the same value as `REVENUECAT_WEBHOOK_AUTH`.
2. Switch the webhook on.
3. Check who owns the RevenueCat account: it should be the company that operates UPZONE.

### 3. Google Play
1. Play Console → set up the payments profile (bank and tax details) and accept the terms for paid content.
2. Monetise → In-app products → create `upzone_venue_pass` and `upzone_pro_evening` (one-time products), with the
   prices decided by the operator. The identifiers must be exactly these.
3. Give RevenueCat access to Play: a service account, whose file is uploaded in RevenueCat → « UPZONE Android ».
   RevenueCat's own guide is linked on that page.
4. Play Console → licence testing: add the testers' Google accounts, so that their purchases are not charged.
5. Declarations to update on that day: `docs/google-play-listing.md`, section « The day payments become real ».

### 4. Apple
1. App Store Connect → Agreements → accept the Paid Apps agreement, with bank and tax details.
2. Create the two in-app purchases, type consumable, with the same identifiers and the prices decided.
3. Create an In-App Purchase key and give it to RevenueCat → « UPZONE iPhone ».

### 5. In the app (DZOFT)
- Purchase buttons in the phone apps, through RevenueCat's component. This is native code: it needs a new build sent to
  the stores, it cannot be pushed as a remote update.
- The members' payment rule is still to be decided by the operator. No rule or price may depend on gender.
- Before the public release: remove `REVENUECAT_ALLOW_SANDBOX`, replace the « simulation » wording, add RevenueCat to
  the privacy policy (purchase data is processed by RevenueCat) and to Google's and Apple's data declarations.

## Testing, once steps 1 to 4 are done
A licence tester buys each product once on a test phone, inside a place. Expected: the pass (or the visibility) is on
within a few seconds; the purchase appears in the administrator's list; a second purchase in the same visit is recorded
as « not granted » (to refund); a refund from Play Console switches the pass off.
