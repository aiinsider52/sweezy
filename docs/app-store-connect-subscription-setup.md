# Sweezy Plus and Sweezy Business — App Store Connect setup

## Sweezy Plus: subscription group

- Reference name: `Sweezy Plus`
- Type: Auto-Renewable Subscription

## Products expected by app

| Plan | Product ID | Duration | Suggested Switzerland price |
|---|---|---|---|
| Monthly | `sweezy_plus_monthly` | 1 month | 4.95 CHF |
| Yearly | `sweezy_plus_yearly` | 1 year | 49.50 CHF |

Product IDs must match exactly. App loads localized price and currency from StoreKit.

## Sweezy Business: subscription group and boost

- Reference name of the group: `Sweezy Business`, separate from `Sweezy Plus`. One person can have both at the same time.

| Product | Product ID | Type | Duration | What it gives |
|---|---|---|---|---|
| Pro | `sweezy_business_pro_monthly` | Auto-Renewable Subscription | 1 month | Higher in the directory and map, 20 services, 5 offers, 90 days of insights, quotes and invoices |
| Business | `sweezy_business_max_monthly` | Auto-Renewable Subscription | 1 month | Everything in Pro with top priority, AI receptionist, team of 10, 50 services, 20 offers, a year of insights |
| Boost | `sweezy_business_boost_7d` | Consumable In-App Purchase | 7 days, does not renew | Page on top of the directory, map and guide tips, marked as an ad |

- **Prices are not decided yet.** The owner sets them in App Store Connect. The app shows only the price from StoreKit.
- Order inside the group: `sweezy_business_max_monthly` is level 1, `sweezy_business_pro_monthly` is level 2. Then a change from Pro to Business starts at once.
- The boost is not a subscription. Create it under In-App Purchases, not in the group.

Names for customers (display name up to 30 characters, description up to 45):

| Product ID | English | Ukrainian | German |
|---|---|---|---|
| `sweezy_business_pro_monthly` | Pro: More visibility, services and offers | Pro: Більше видимості, послуг та акцій | Pro: Mehr Sichtbarkeit, Leistungen, Aktionen |
| `sweezy_business_max_monthly` | Business: Pro plus AI receptionist and a team | Business: Усе з Pro, AI-рецепціоніст і команда | Business: Alles aus Pro, KI-Empfang und Team |
| `sweezy_business_boost_7d` | Boost for 7 days: On top for 7 days, marked as an ad | Підняти в топ на 7 днів: Сторінка вгорі 7 днів, позначка «Реклама» | 7 Tage nach oben: Seite 7 Tage oben, mit «Anzeige» |

The part before the colon is the display name, the part after it is the description.

## App Store Connect checklist

1. Accept Paid Apps Agreement, then complete banking and tax forms.
2. Create two subscription groups: `Sweezy Plus` and `Sweezy Business`.
3. Add the products above with exact IDs, types and durations, and the boost as a consumable.
4. Add Ukrainian, English, and German display names/descriptions for the groups and all products.
5. Configure price tiers and availability.
6. Add a 1-month introductory free trial to monthly plan. App only shows trial copy when StoreKit returns an active introductory offer.
7. Add a review screenshot to every product: the Plus screen, the business plans screen, the promotion screen. Review notes in `fastlane/metadata/review_information/notes.txt` say where each one is opened.
8. Submit all new products together with the app version. If the business products are not ready, first remove the business plans from the store description, release notes and review notes.
9. Test purchase, cancel, renewal, expiration, and Restore Purchases with Sandbox/TestFlight accounts.

## Before production launch

- Run database migration `alembic upgrade head` during backend deploy.
- Set backend environment:
  - `APPLE_IAP_ENABLED=true`
  - `APPLE_IAP_BUNDLE_ID=com.sweezy.mobile`
  - `APPLE_IAP_APP_APPLE_ID=<numeric App Store app ID>`
  - `APPLE_IAP_PRODUCT_IDS=sweezy_plus_monthly,sweezy_plus_yearly`
  - `APPLE_IAP_BUSINESS_PRODUCT_IDS=sweezy_business_pro_monthly,sweezy_business_max_monthly,sweezy_business_boost_7d` (this is the default)
  - `APPLE_IAP_ALLOW_SANDBOX=true` while testing; switch to `false` after Sandbox/TestFlight verification if desired.
  - `APPLE_IAP_ENABLE_ONLINE_CHECKS=true`
  - `APPLE_IAP_ROOT_CERTIFICATES_BASE64=<comma-separated base64 DER Apple root certificates>`
  - `STRIPE_SUBSCRIPTIONS_ENABLED=false` for iOS digital subscriptions.
- Download required Apple root certificates from Apple PKI. Convert each DER file with `base64 < certificate.cer | tr -d '\n'`; join values with commas. Never commit certificates or secrets.
- Configure App Store Server Notifications V2 production and sandbox URL (one URL for Plus and Business):
  `https://sweezy-api.onrender.com/api/v1/subscriptions/apple/notifications`
- Deploy backend, confirm migration `0031_apple_subscriptions` applied, then test authenticated transaction sync:
  `POST /api/v1/subscriptions/apple/transactions`.
- Confirm purchased user changes to `trial` or `premium` in `GET /api/v1/subscriptions/entitlements`.
- Test the business sync `POST /api/v1/business/plan/apple`. It answers 503 while `APPLE_IAP_ENABLED` is off.
- Confirm direct fourth free call to CV Improve/Translate returns HTTP 402; active Apple subscriber receives HTTP 200.
- Update Terms and Privacy URLs in App Store Connect.
- Never unlock Plus from client flags or payment callback without verified Apple transaction.

## Production acceptance tests

1. New monthly purchase with 1-month introductory offer.
2. Existing subscriber purchase without second trial.
3. Restore Purchases after reinstall and after login on another device.
4. Renewal, expiration, billing retry/grace period, refund/revocation, upgrade/downgrade.
5. Notification replay returns success without duplicate entitlement changes.
6. Purchase cannot be linked to a second Sweezy account.
7. Ask Sweezy and job application return 402 for free users and work for verified subscribers.
8. CV Improve/Translate enforce shared three-use quota on backend, not only device.
9. Business: buy Pro, change to Business, cancel, let it expire. The page keeps working on the free plan afterwards.
10. Business: Restore purchases after reinstall and after login on another device.
11. Boost: the button is off until the page is approved. A second boost adds 7 days to the running one.
12. Business plan refund: the page goes back to the free plan after the notification from Apple. A refunded boost keeps its 7 days, the backend does not take them back.

Backend verifies StoreKit transaction JWS and Notifications V2 with Apple's official server library. App sends `appAccountToken` equal to authenticated Sweezy user UUID, binding original Apple transaction to one account.
