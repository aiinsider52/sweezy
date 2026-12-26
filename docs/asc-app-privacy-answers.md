# App Store Connect — App Privacy answers

Fill ASC **App Privacy** to match `sweezy/sweezy/Resources/PrivacyInfo.xcprivacy`, the privacy screen in the app
(`privacy.*` texts) and the live privacy page. Change all of them together.

**Privacy Policy URL:** https://www.sweezy.world/privacy  
**Tracking:** No for every type (`NSPrivacyTracking = false`)  
**Linked to the user:** Yes for every type. The server keeps the data with the account.

## Data collected

| Section in ASC | Data type | Purposes | What it is in Sweezy |
|---|---|---|---|
| Contact Info | Name | App Functionality | Name in the profile, contact person of a business, customers a business adds, a job application sent inside Sweezy |
| Contact Info | Email Address | App Functionality | Sign-in and codes, contact on listings, events and business pages |
| Contact Info | Phone Number | App Functionality | Contact on listings, events and business pages, customers a business adds, a job application sent inside Sweezy |
| Contact Info | Physical Address | App Functionality | Address of a business or an event |
| Location | Coarse Location | App Functionality | Country, canton and city from the profile, listings and events |
| User Content | Emails or Text Messages | App Functionality | Chat messages. With the AI receptionist on, recent messages also go to OpenAI |
| User Content | Photos or Videos | App Functionality | Photos of listings and photos sent in a chat, avatar, logo and cover of a business. Not the photo of a letter |
| User Content | Audio Data | App Functionality | Voice messages sent in a chat |
| User Content | Other User Content | App Functionality | Listings, events, bookings, reviews, reports, job applications with their letters and notes, the CV of an application sent inside Sweezy, suggested places, questions to experts, texts sent to AI (also what is said in the speaking trainer, as text) |
| Search History | Search History | App Functionality | Keywords of saved job alerts |
| Identifiers | User ID | App Functionality, Analytics | Account ID, Apple or Google sign-in ID |
| Identifiers | Device ID | App Functionality, Analytics | Push token, random install ID in the statistics |
| Purchases | Purchase History | App Functionality, Analytics | Product, status and transaction ID of Plus, business plans and boost. A keyed hash of the App Store download number, to give a free boost only once |
| Usage Data | Product Interaction | App Functionality, Analytics | Opened screens and actions (only with consent), number of free uses spent |
| Usage Data | Advertising Data | Analytics | Which Apple Search Ads campaign led to the install (only with consent) |
| Diagnostics | Crash Data | App Functionality | Sentry crash reports, see below |
| Diagnostics | Performance Data | Analytics | Smoothness of scrolling (only with consent) |
| Other Data | Other Data Types | App Functionality | Residence status and language from the profile |

Notes:

- **Texts sent to AI** (letter, CV, application kit, interview answers, conversations in the speaking trainer) are not stored by our server. They are declared
  because they leave the phone and we do not control how long OpenAI keeps them.
- **Photos and voice messages of a chat** are kept with the message. Deleted ones leave the server after 7 days, or when an
  open report about them is closed. They are not sent to OpenAI. In the chat the microphone is used only while a voice message is recorded.
- **Speaking trainer:** speech becomes text on the phone. No audio is written to a file or sent, so it adds nothing to Audio Data, which is
  declared for the voice messages of the chat. The
  server keeps counters only: scene, level, number of answers and times, with the account. This belongs to Product Interaction.
- **Crash Data:** the Sentry package is not linked in the project now, so no crash report leaves the phone. The type stays
  declared because the code sends the user ID as soon as the package is added.
- **Free boost and free days:** the server keeps keyed hashes of the App Store download number, UID, phone and address of a
  business for up to 24 months, also after the account is deleted, only to prevent a second free use. No new data type:
  phone, address and purchases are declared above. A keyed hash is still personal data, do not call it anonymous. The same
  sentence is in the app (Settings, privacy) and must be on https://www.sweezy.world/privacy before the free boost is on.
- **Residence status:** Apple's list has no exact type for it. It is declared as Other Data. Decide with a lawyer whether it
  belongs to Sensitive Info instead, and then change the manifest too.

## Not collected (declare "No" unless the product changes)

- Precise Location: the phone works out distances itself, exact coordinates are not sent
- Contacts: the address book is never read
- Payment Info: Apple handles payments, we never see a card
- Financial Info: tax and Krankenkasse answers stay on the phone
- Health, Browsing History

CV, letters, deadlines and documents stay on the phone. The CV goes to our server only when a person sends an application
inside Sweezy and agrees to it. The file is deleted when the application is withdrawn. Applications by email or on the page of
an employer leave from the phone and do not pass our server. Level, words and the last conversation of the speaking trainer stay
on the phone too. Appointments are also copied to the user's own iCloud.

## Third parties that receive data

- OpenAI: texts for AI features, and listings, events and business pages for the check before they go live
- Apple: sign-in, purchases, push notifications, maps
- Google: sign-in with Google (if enabled)
- Resend: emails with sign-in codes
- Render: hosting
- Sentry: crash reports, once the package is linked

## Checklist before submit

- [ ] ASC App Privacy matches this table
- [ ] Privacy / Terms / Support URLs open in Safari
- [ ] `PrivacyInfo.xcprivacy` shipped in the binary
- [ ] The privacy policy on the website names the same data
- [ ] Review notes describe the purchases and the AI features
