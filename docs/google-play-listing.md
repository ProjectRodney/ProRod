# Google Play: store page and forms (prepared 20 November 2026, texts updated 26 November 2026)

Package `fr.upzoneapp.app`, created in Google Play Console on 20 November 2026 (free app, default language French).
Everything below is a draft to copy into Play Console → « Terminer la configuration de votre appli ». The account
holder (the operator) is the one who declares it to Google: read each answer before saving, and correct anything that
is no longer true on the day. Answers describe the app as it is in the repository on this date.

Not in this file, on purpose (the repository is public): the reviewer's test account and password, the operator's
legal name and address.

## Links to give
- Privacy policy: https://upzoneapp.fr/confidentialite.html
- Account deletion: https://upzoneapp.fr/supprimer-mon-compte.html
- Child safety standards: https://upzoneapp.fr/protection-des-mineurs.html
- Website: https://upzoneapp.fr/
- Support e-mail: upzoneparis@gmail.com (chosen by the operator on 7 December 2026; shown publicly on Google Play and on the legal pages).

## Store listing (Fiche Play Store principale)

**App name** (30 max): `UPZONE`

**Short description** (80 max), French:
`Rencontre les personnes présentes dans ton lieu. Scanne, dis bonjour.`

English:
`Meet the people in the same venue as you. Scan the QR code and say hello.`

**Full description**, French:

```
UPZONE te permet de faire connaissance avec les personnes présentes dans le même lieu que toi : un bar, un club, un restaurant, un événement.

COMMENT ÇA MARCHE
1. Scanne le QR code affiché dans le lieu : tu arrives sur la liste des personnes présentes.
2. Dis bonjour à une personne présente.
3. Si elle accepte, la conversation s’ouvre. Vous discutez tant que vous êtes tous les deux sur place.

LE RESPECT D’ABORD
• Tu n’es visible que dans le lieu où tu as scanné, et seulement pendant ta visite.
• Personne ne doit de réponse à personne. Un refus ou un silence est une réponse.
• Avant le pass, les autres ne voient qu’une photo floutée, ton département et ta tranche d’âge.
• Fermer une conversation, bloquer et signaler sont disponibles pour tout le monde, gratuitement, à tout moment.
• Aucun selfie obligatoire. Ta date de naissance reste privée.

POUR LES PROFESSIONNELS ET LES ÉVÉNEMENTS
• Professionnels (DJ, photographe, coach, coiffeur…) : une fiche que vous rendez visible, le temps d’une visite, aux personnes présentes dans le même lieu que vous. Elles vous envoient une demande et vous leur répondez dans l’appli, à part des rencontres.
• Les personnes présentes ne sont prévenues de votre arrivée que si elles ont choisi de recevoir ces alertes.
• Événements et lieux : un QR code à l’entrée, des annonces pour les personnes présentes. Vous ne voyez que des chiffres, jamais les profils.

À SAVOIR
• Réservé aux adultes (18 ans et plus).
• Pendant la phase de test, les pass et la visibilité des professionnels sont simulés : rien n’est débité.
• UPZONE ne remplace ni le personnel du lieu ni les secours. En cas d’urgence en France, appelle le 112.
```

English:

```
UPZONE lets you meet the people who are in the same venue as you: a bar, a club, a restaurant, an event.

HOW IT WORKS
1. Scan the QR code displayed in the venue: you land on the list of people present.
2. Say hello to someone who is there.
3. If they accept, the conversation opens. You chat for as long as you are both there.

RESPECT FIRST
• You are only visible in the venue where you scanned, and only during your visit.
• Nobody owes anyone a reply. A refusal or a silence is an answer.
• Before the pass, others only see a blurred photo, your département and your age range.
• Ending a conversation, blocking and reporting are available to everyone, free of charge, at any time.
• No selfie required. Your date of birth stays private.

FOR PROFESSIONALS AND EVENTS
• Professionals (DJ, photographer, coach, hairdresser…): a sheet you make visible, for the length of a visit, to the people in the same venue as you. They send you a request and you answer inside the app, apart from the dating side.
• People present are told you have arrived only if they chose to receive these alerts.
• Events and venues: a QR code at the entrance, announcements for the people present. You only see numbers, never profiles.

GOOD TO KNOW
• Adults only (18 and over).
• During the test phase, passes and the visibility of professionals are simulated: nothing is charged.
• UPZONE does not replace venue staff or the emergency services. In an emergency in France, call 112.
```

Before the public release: remove the « phase de test / … are simulated » line if payments have become real, and do not
write any price in the listing until the operator has fixed it.

**Graphics**
- Icon 512 × 512: `public/assets/upzone-icon-512.png`.
- Feature graphic 1024 × 500: `design/google-play/feature-graphic-1024x500.png`.
- Phone screenshots, 1080 × 1920, in `design/google-play/` (`screenshot-1-scan.png` to `screenshot-4-profil.png`):
  the scan screen, « Le lieu » during a visit, the veiled list of people, « Profil ». They are taken from the real
  app with invented data only (the venue, the member « Camille » and the silhouettes are fictional, no real person).
  Retaken on 7 December 2026 (current header with the member's photo; the pass button without the « simulation »
  mention, to match the wording chosen for the public release). Retake them if the screens change. Alt texts: « Écran pour scanner le QR code du lieu », « Le lieu pendant une
  visite, avec le temps restant », « Personnes présentes, voilées avant le pass », « Profil du membre ».

**Category**: Application → `Rencontres` (Dating). Tags: leave Google's suggestions that fit.

## App content (Contenu de l'appli)

**Privacy policy**: the link above.

**App access (Accès à l'appli)**: « Tout ou partie des fonctionnalités sont limitées ». Give Google a test account
(e-mail and password, without two-step verification) and say in the instructions:
« Sign in with e-mail and password. To join a venue without being on site, open this link in the app: <test venue link>. »
Create a test venue and a long-lived QR link for the review. Keep the credentials out of the repository.

**Ads (Annonces)**: No, the app contains no ads.

**Content rating (Classification du contenu)**: category « Réseau social / communication » (or « Rencontres » if
offered). Answer truthfully:
- Users can interact and exchange messages: yes.
- Users can share user-generated content (profile photo, text): yes; reporting and blocking exist: yes; moderation: yes.
- Shares the user's current and precise location with other users: **yes** (answer given on 20 November 2026). The app
  never uses GPS, but people in a venue learn that the member is in that same venue right now, which is what the
  question asks.
- Violence, sexual content, drugs, gambling, profanity provided by the app itself: no.
- Digital purchases: no for now (passes are simulated).

**Target audience (Audience cible)**: 18 and over only. The app is not designed for children.

**News app**: no. **Health**, **Financial features**, **Government**: no.

**Data safety (Sécurité des données)**
- Does the app collect or share user data: yes (collects). Shared with third parties: no (hosting, e-mail/SMS sending and
  on-request translation are service providers working for the operator).
- Encrypted in transit: yes. Users can request deletion: yes (link above).
- Data collected, all for « App functionality » and « Account management »; safety items also for « Fraud prevention,
  security and compliance »:

| Google category | Data | Required | Notes |
|---|---|---|---|
| Personal info · Name | display name | required | shown to people in the same venue |
| Personal info · Email address | sign-in e-mail | required unless phone sign-in | never shown to members |
| Personal info · Phone number | sign-in phone | optional | only if phone sign-in is used |
| Personal info · Other info | date of birth (age), département, height | date of birth required, height optional | birth date private; age shown |
| Personal info · Sexual orientation | « Qui souhaites-tu voir ? » with gender | optional, explicit consent | private, only filters the member's own list |
| Photos and videos · Photos | profile photo | required for person accounts | visible in the venue after the pass; blurred before |
| Messages · Other in-app messages | hellos, conversations, and exchanges between a member and a professional | when used | readable by the two people; moderation sees a conversation or an exchange only with a report |
| App activity · Other user-generated content | bio, reports, feedback, pro sheet, announcements | when used | |
| App activity · App interactions | venue visits (place, start, end) | required to use a venue | « Mes lieux », safety |
| Device or other IDs | notification subscription of the phone | optional | only if notifications are turned on; removed at sign-out |

- Not collected: approximate location, contacts, calendar, financial info (payments are simulated),
  health, audio, files, web browsing, advertising ID.
- If Google asks about « Advertising or marketing »: the optional « Alertes talents » tell a member, who turned them on,
  that a professional is in the venue. No data is given to advertisers. Declare it only if the form's wording covers
  in-app promotional messages; when in doubt, declare it.

**Government ID / age verification**: the app asks for the date of birth and refuses under 18; it does not check an
identity document.

## Dating apps: points Google looks at
- Adults only, stated in the listing and enforced at sign-up (date of birth).
- User-generated content: in-app reporting, blocking, and moderation with a way to remove users. All exist.
- Child safety standards: Google asks social and dating apps for published standards against child sexual abuse and
  exploitation, an in-app way to report, action on child sexual abuse material, compliance with child safety laws and
  a named contact person (Play Console Help, « Child Safety Standards policy »; it applies to every Dating app, adults
  only or not). The standards page is the link above; the operator still has to read it (it states what the operator
  commits to do), fill in the contact address, and name the contact person in Play Console.
- Account deletion link: the page above.

## Closed test (Tests fermés)
- 12 testers at least, opted in for 14 days in a row, before « Demander à publier en production ».
- Each tester needs a Google account and an Android phone, and must accept the invitation link and install the app.
- Keep a short note of what testers reported and what was fixed: Google asks about it in the production request.

## What was declared in Play Console on 20 November 2026
Filled in by DZOFT with the operator's account; the operator answers for these declarations and should re-read them.
- Ads: no. To review the day professionals really pay to be listed (paid promotion inside the app).
- Advertising ID: no (the shell contains no advertising or analytics component).
- Content rating (category « Social ou Communication »): social, used for dating **yes**, public nudity no, public
  graphic violence no, precise location shared **yes**, digital purchases **no** (simulated; change when payments are
  real), blocking yes, reporting yes, conversation moderation yes (requires someone who really reviews reports),
  limited to invited friends no. Result: 18+ (PEGI 18, USK 18, ESRB 17+, Korea 19+).
- Target audience: 18 and over only; access limited for users Google identifies as minors.
- Data safety: collected, never shared; encrypted in transit; account creation by e-mail and password (plus other
  methods: e-mail code, passkey); both deletion links point to the deletion page. Data types: exact location (the venue
  visited), name, e-mail address, user ID, sexual orientation (optional), other info, in-app messages (optional), photos,
  app interactions, other user-generated content (optional). Purposes: app functionality, plus account management for
  identity data and fraud prevention / security for messages, visits, content and user ID; « advertising or marketing »
  also ticked for exact location because of the opt-in talent alerts. « Device or other IDs » not declared on 20 November: web
  notifications do not work inside the Android shell. **To declare before publishing a build with the push service**
  (23 Nov 2026, `docs/app-push-setup.md`): Device or other IDs → collected, not shared, optional, purpose « app
  functionality » (the phone's address for notifications, removed at sign-out).
- Government, financial features, health: none.
- Child safety standards: the link above, the developer account's address as contact, both conditions ticked (in-app
  reporting; compliance with child safety laws and reporting to the authorities, which is the operator's commitment).
- Store listing: category « Rencontres »; icon, feature graphic and four screenshots labelled as created or modified
  with AI.
- Closed test « Alpha »: version 1.0.0 (4), tester list by e-mail, managed publishing on. Countries were set to all
  regions; narrow to France before production.

## Changes since the declarations of 20 November 2026 (written 26 November 2026)
Nothing below has been declared to Google by DZOFT: these are the points for the operator to re-read in Play Console,
because the declarations are made in the operator's name.
- **Phone notifications.** Build 1.0.0 (9), sent to the closed test, contains the push service. The « Device or other
  IDs » declaration described above is therefore due; check in Play Console → Data safety that it has been made.
- **Exchange between a member and a professional** (26 Nov): messages are already declared (« in-app messages »); the
  row of the table above now names these exchanges. No new data type.
- **Professionals visible per evening** (26 Nov): still simulated, nothing charged, so « digital purchases: no » stays
  true for now.
- **Listing texts**: the French and English descriptions above were updated on 26 Nov (scan lands on the list,
  professionals' visibility per visit, exchange inside the app, opt-in alerts). To copy into Play Console if the
  operator agrees with them.
- **Screenshots**: the four screenshots still match the screens. Retake « Le lieu » if a screenshot of the list right
  after the scan is preferred.

## The day payments become real
To change in Play Console on that day, not before:
- Content rating → digital purchases: **yes**.
- Data safety → financial info: Google's own billing handles the card; declare what the app itself receives
  (a purchase reference). To check against the form's wording on the day.
- Ads: a professional paying to be shown to people present is paid promotion inside the app. Re-read the « Ads »
  declaration and the listing with that in mind, and label the sheet and the alert (« Sponsorisé ») if the operator
  decides so.
- Payments policy: in the Android app, access to in-app features must be paid through Google Play's billing system
  (Play Console Help, « Payments », read on 26 November 2026); the operator must first accept the paid-apps terms and
  fill in bank and tax details in the developer account.
- Listing: remove the « simulated » line; the price shown by Google comes from the product created in Play Console.
- No rule or price may depend on gender (see `CLAUDE.md`).

## iPhone (App Store)
- Screenshots 1290 × 2796 in `design/app-store/` (same four screens, invented data only). They show the button
  « Obtenir mon pass (simulation) »: fine for TestFlight, to retake before an App Store submission, where Apple does not
  accept « simulated payments » wording (see `mobile/README.md`).
- App Store Connect asks whether the operator is a « trader » under the EU Digital Services Act: the operator's own
  declaration (address, phone and e-mail then shown publicly). Same answer as on Google Play.
- Builds are sent to TestFlight from the workflow « iPhone build (Expo) » (options « submit » or « submit_latest »).
- Paid visibility of professionals: App Review Guideline 3.1.3(g) (read on 26 November 2026) says that buying advertising
  displayed in the same app must use in-app purchase. The same descriptions as above can be used for the App Store
  listing once the « simulated » line is removed.

### What was declared in App Store Connect on 3 December 2026
Entered on the operator's account, on screen with DZOFT's guidance; nothing was submitted for review (the app stays at
« 1.0 Prepare for Submission »).
- **Digital Services Act**: trader. The address, phone number and e-mail entered there are shown publicly on the App
  Store page in the EU: the operator checks that they are the company's professional details.
- **Labels and markings URL** (optional): left empty.
- **Regulated medical device**: no.
- **Privacy policy URL**: `https://upzoneapp.fr/confidentialite.html`. **User privacy choices URL** (optional):
  `https://upzoneapp.fr/supprimer-mon-compte.html`.
- **App Privacy** (published): the app collects data. Eleven data types, each « App Functionality », linked to the
  user's identity, **not** used for tracking: Name, Email Address, Phone Number, Sensitive Info (gender and
  « Qui souhaites-tu voir ? »), Emails or Text Messages, Photos or Videos, Other User Content, User ID, Device ID,
  Product Interaction (venue visits), Other Data (date of birth, département, height). Same content as the Google Play
  data safety form.
- To change the day payments become real: add « Purchases », and review the answers for the purchase tool's code
  (RevenueCat), which Apple counts as the developer's responsibility.
- Still asked by Apple before any review: a build, the contact information for App Review, a primary category, the
  description, keywords and support URL (the public contact address is still to be chosen by the operator), French to
  add as a language (the listing is in English (U.S.) only).
