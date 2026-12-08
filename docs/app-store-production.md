# App Store: preparing the public release (prepared 8 December 2026)

Draft for the operator, who declares everything to Apple in his own name. **Nothing here has been sent to Apple, no
build has been made, and « Add for Review » must not be pressed until the blockers below are settled.**
App Store Connect app: `ascAppId` 6834860822 (`mobile/eas.json`), bundle `com.upzone.app` (`mobile/identity.json`).

Sources read on 8 December 2026 (Apple's own pages): App Review Guidelines
(developer.apple.com/app-store/review/guidelines), « Age ratings values and definitions », « Manage European Union
Digital Services Act trader requirements », « Platform version information », « App information », « Screenshot
specifications ». Some passages came back summarised rather than word for word: re-read the live page on the day.

## Blockers: decisions before submitting

1. **Content filter (guideline 1.2).** Apple requires, for apps where users post content, « A method for filtering
   objectionable material from being posted to the app », besides reporting, blocking and « Published contact
   information ». UPZONE has reporting, blocking, the automatic pause and moderation, but **no filter**, and it promises
   that no message is read or analysed. Two ways out, to be decided by the operator (and his lawyer for the wording):
   - a short list of forbidden words refused at sending (automatic, nothing stored, no person reads), and the privacy
     policy changed from « aucun message n'est lu ni analysé » to « aucun message n'est lu par une personne ; un filtre
     automatique refuse certains mots » ;
   - or submit without it and explain the safety features in the review notes, with a real risk of rejection.
2. **Repackaged website (guideline 4.2).** Apple wants more than « a repackaged website ». In favour: native QR
   scanner, in-app purchases, phone notifications. Against: **the iPhone build has no UPZONE notifications yet**
   (`applePush` is off, see `docs/app-push-setup.md` step 6). Turning them on before submitting makes the app clearly
   « app-like ». Dating apps are also a category where Apple asks for « a meaningfully different or improved
   experience » (4.3): the review notes must say what is different (only people in the same venue, by QR code).
3. **Paid pass (guideline 3.1.1, 2.1(b)).** The pass unlocks a feature, so it must be an Apple in-app purchase (it is:
   RevenueCat). Apple wants in-app purchases « visible to the reviewer and functional »: the products must exist in
   App Store Connect, be attached to the version, and the purchase switch must be on while the reviewer tests. The
   switch is shared with Android (`db/purchases-on.sql`): decide the day. Before that: the « Paid Apps » agreement,
   tax and bank forms, the In-App Purchase key given to RevenueCat (`docs/payments-setup.md`), the lawyer's review of
   the sale terms. No gender-based price, ever.
4. **EU trader status (Digital Services Act).** Every developer must declare « trader » or « not a trader ». A company
   selling passes is very likely a trader (his own assessment, Apple « can't determine » it). A trader's **address,
   phone and e-mail are shown publicly** on the App Store in the EU.
5. **Public contact and legal notices.** The support URL « must lead to actual contact information (legal address,
   email address, telephone number) ». The site has no « mentions légales » page yet (the lawyer, question 7). The contact address
   upzoneparis@gmail.com is on the legal pages since 8 December 2026.

## Text for App Store Connect

Limits (Apple): name 2–30 characters, subtitle 30, promotional text 170, description 4000, keywords 100 bytes,
review notes 4000 bytes. Metadata must suit a 4+ audience even though the app is 18+ (guideline 2.3.8).

- **Name:** `UPZONE`
- **Subtitle** FR: `Rencontres dans ton lieu` · EN: `Meet people where you are`
- **Promotional text** FR: `Scanne le QR code du lieu, vois qui est là, dis bonjour. La conversation s’ouvre seulement si l’autre accepte.`
  EN: `Scan the venue’s QR code, see who is here, say hello. The chat opens only if the other person accepts.`
- **Description:** the Google Play description (`docs/google-play-listing.md`), with the « À savoir » line about the
  test phase replaced by the wording chosen for the pass on launch day (free during the launch, or paid).
- **Keywords** FR: `rencontre,bar,club,soirée,événement,QR,lieu,discussion,sortir,Paris` (EN: `meet,bar,club,party,event,QR,venue,chat,nightlife,Paris`)
- **Support URL:** a page with the legal contact details (see blocker 5). **Privacy policy URL:**
  https://upzoneapp.fr/confidentialite.html
- **Category:** Lifestyle (Social Networking possible).
- **Screenshots:** `design/app-store/1206x2622/` (iPhone with Dynamic Island, medium, the size Apple's page lists as
  required) and `design/app-store/` (1290 × 2796, large). Invented data, no real person.

## Age rating

Answer honestly (guideline 2.3.6). Entered on 8 December 2026: « Dating and Relationships » yes, alcohol or tobacco
references « Infrequent » (venue types « Bar / pub », « Chicha »), social media, user-generated content, messaging and
advertising yes. Apple calculated **13+** from these answers (not 18+ as expected), so the rating was set with
« Override to Higher Age Rating » → **18+**: Apple requires it when the terms set an age minimum (UPZONE: 18). Also yes: user-generated content, messaging and chat. No:
unrestricted web access (links outside UPZONE open in Safari), contests, shared location (the venue is shown, never a
position). Age: declared by date of birth at sign-up, 18 minimum, refused by the server below that.

## App Privacy (« nutrition label »)

Same facts as the Google data-safety form: contact info (e-mail, phone), user content (photos, profile text,
messages), identifiers (user ID; device push token once notifications are on), purchases (once payments are real,
through RevenueCat), sensitive info (the optional « who do you want to see » choice). Linked to the user, not used for
tracking, no advertising. Account deletion inside the app: yes (guideline 5.1.1(v)), plus
https://upzoneapp.fr/supprimer-mon-compte.html.

## Review information

- **Demo account:** a personal account with a complete profile that « must not expire », typed into App Store
  Connect by the operator, never in this repository. No two-step code on it.
- **Notes for review** (draft, English):
  > UPZONE lets adults meet people who are physically in the same venue (bar, club, event). Members enter a venue by
  > scanning the QR code displayed there; they appear only in that venue's list, only during their visit. For review,
  > opening the app with the demo account enters our test venue « Test Upzone » directly, so no QR code is needed.
  > A hello opens a chat only if the other person accepts. Safety: block, report and end a conversation everywhere;
  > a report blocks the person for the reporter; three reports from different people remove a person from that venue's
  > list until a moderator checks; moderators can warn or suspend. Contact: [operator's support e-mail].
  > The venue pass is an in-app purchase [product name]; [how to reach the buy button].
- Keep `test_entry` on while Apple reviews (the reviewer is not in a venue); `db/test-entry-off.sql` only the day the
  app is public on both stores.

## Order of the day (once the blockers are settled)
1. Merge the production work (`prod-prep`) after the operator's go, then the iPhone build (workflow « iPhone build »,
   tick « submit » → TestFlight). It is a new native build (no test reminders, purchases): over-the-air updates do not
   reach 1.0.0 (6).
2. Try it on a real iPhone from TestFlight: sign in, scan, list, hello, chat, report, delete an account, buy in the
   sandbox.
3. Fill App Store Connect (texts, screenshots, age rating, App Privacy, trader status, review information), attach the
   in-app purchases to the version, purchase switch on.
4. Only then « Add for Review », on the operator's explicit go.
