# Release Guide

Version 2.5 is free to download and has **In‑App Purchases**: Sweezy Plus, business plans and a boost.
The products must be submitted in App Store Connect together with the app version.

## Backend / chat reliability

- `render.yaml`: API + admin + Redis Key Value on **starter** (always-on), same `oregon` region
- Chat Redis listener auto-resubscribes with backoff (`backend/app/services/chat_realtime.py`)
- Keep `PUSH_NOTIFICATIONS_ENABLED=false` until APNs `.p8` secrets are set, then:
  - `./scripts/enable-apns-push.sh` (checks secrets) → flip flag → redeploy
  - Device QA: `docs/chat-production-runbook.md`

## App Store Connect

1. Create app "Sweezy", bundle id `com.sweezy.mobile`
2. Add the products from `docs/app-store-connect-subscription-setup.md`: Sweezy Plus (month, year), Sweezy Business (Pro, Business) and the boost
3. Fill App Privacy from `docs/asc-app-privacy-answers.md` + `PrivacyInfo.xcprivacy`
4. URLs (also in `fastlane/metadata/`):
   - Privacy: https://www.sweezy.world/privacy
   - Terms: https://www.sweezy.world/terms
   - Support: https://www.sweezy.world/support
5. Screenshots: `./scripts/capture-journey-screenshots.sh` → `fastlane/metadata/<locale>/screenshots/`
6. Review notes: `fastlane/metadata/review_information/notes.txt` (where the purchases are, what to test, how AI works)

Store texts live in `fastlane/metadata/`, this is what `fastlane deliver_metadata` sends.
`sweezy/fastlane/metadata/` is a copy: change both, `StoreDeclarationsTests` compares them.

As of 26.12.2026 only the two Sweezy Plus products exist in App Store Connect. The business products still have to be created.
If they are not submitted with 2.5, remove the business plans from the descriptions, release notes and review notes first.

## Business accounts (In‑App Purchases)

Business pages, the directory, bookings and reviews are free. Paid placement uses five products,
the four plans in a separate subscription group **Sweezy Business**. Prices, free days, launch codes and the
exact steps are in `docs/app-store-connect-subscription-setup.md`:

| Product ID | Type | Effect |
|---|---|---|
| `sweezy_business_pro_monthly`, `sweezy_business_pro_yearly` | Auto‑renewable, 1 month / 1 year | Plan **Pro**: higher in the directory, 20 services, 5 offers, 90‑day insights, documents |
| `sweezy_business_max_monthly`, `sweezy_business_max_yearly` | Auto‑renewable, 1 month / 1 year | Plan **Business**: above Pro in the directory, AI receptionist (300 automatic answers a month), team of 10, 50 services, 20 offers |
| `sweezy_business_boost_7d` | Consumable | 7 days at the top of directory, map and guide tips, labelled «Реклама/Anzeige» |

Backend must verify purchases server-side, otherwise `/business/plan/apple` answers 503:
`APPLE_IAP_ENABLED=true`, `APPLE_IAP_APP_APPLE_ID`, `APPLE_IAP_ROOT_CERTIFICATES_BASE64`
(product IDs default to the table above via `APPLE_IAP_BUSINESS_PRODUCT_IDS`).
Set the App Store Server Notifications V2 URL to `https://sweezy-api.onrender.com/api/v1/subscriptions/apple/notifications`
so renewals, refunds and expirations reach the business plan.

Launch partners can get a free plan without a purchase: admin → Businesses → *Launch plan grant*.

Order for the launch price: deploy the server, create products and offers, test with sandbox codes, app approval,
create the four custom codes, release, redeem one code for real, then set `BUSINESS_LAUNCH_STARTS_ON` to the day sales
open and `BUSINESS_LAUNCH_OFFER_ENABLED=true`. Without the switch the app shows the 14 free days and the normal price.

## Secrets (iOS)

- Add `SENTRY_DSN` and `AMPLITUDE_API_KEY` to Info.plist / xcconfig
- Configure `fastlane/Appfile` (or `FASTLANE_USER` / team env vars)

## Build & upload

```bash
bundle install
bundle exec fastlane tests
bundle exec fastlane upload          # binary → TestFlight
bundle exec fastlane deliver_metadata
```

Full device matrix: `docs/testflight-smoke-checklist.md`

## QA before submit

- [ ] Journey language switch uk/en/de
- [ ] Guides/checklists load from API
- [ ] Experts/events never leak `contact_value` publicly
- [ ] Account deletion path works
- [ ] Chat WS on two devices (push optional until APNs live)
