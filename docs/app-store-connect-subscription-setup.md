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

- Group: `Sweezy Business`, separate from `Sweezy Plus`. One person can have both at the same time.
- Base country Switzerland. Multiseat purchases off, Family Sharing off.

| Level | Product ID | Reference name | Type | Switzerland | Euro countries | Introductory offer |
|---|---|---|---|---|---|---|
| 1 | `sweezy_business_max_monthly` | Business Monthly | subscription, 1 month | CHF 29.00 | EUR 29.99 | free, 2 weeks |
| 1 | `sweezy_business_max_yearly` | Business Yearly | subscription, 1 year | CHF 290.00 | EUR 299.99 | free, 2 weeks |
| 2 | `sweezy_business_pro_monthly` | Pro Monthly | subscription, 1 month | CHF 19.00 | EUR 19.99 | free, 2 weeks |
| 2 | `sweezy_business_pro_yearly` | Pro Yearly | subscription, 1 year | CHF 190.00 | EUR 199.99 | free, 2 weeks |
| | `sweezy_business_boost_7d` | Boost 7 days | consumable | CHF 9.00 | EUR 8.99 | |

- Level 1 above level 2: a change from Pro to Business starts at once.
- The introductory offers have no end date and count in all countries.
- The boost is not a subscription. Create it under In-App Purchases, not in the group.
- The app shows only prices from StoreKit. While a product is missing in the store, its card says "Not on sale yet".

What the plans give (this is what `PLAN_LIMITS` on the server allows, nothing else may be promised):

| | Free | Pro | Business |
|---|---|---|---|
| Services / offers | 3 / 0 | 20 / 5 | 50 / 20 |
| Insights | 7 days | 90 days | 365 days |
| Place in the directory | usual | above Free | above Pro |
| Documents | no | yes | yes |
| AI receptionist | no | no | yes, 300 automatic answers a month |
| Team | no | no | 10 people |

Names for customers (display name up to 30 characters, description up to 45):

| Product ID | Language | Display name | Description |
|---|---|---|---|
| `sweezy_business_pro_monthly` | uk | Pro на місяць | Більше видимості, послуг та акцій |
| | en | Pro Monthly | More visibility, services and offers |
| | de | Pro 1 Monat | Mehr Sichtbarkeit, Leistungen, Aktionen |
| `sweezy_business_pro_yearly` | uk | Pro на рік | Більше видимості, послуг та акцій |
| | en | Pro Yearly | More visibility, services and offers |
| | de | Pro 1 Jahr | Mehr Sichtbarkeit, Leistungen, Aktionen |
| `sweezy_business_max_monthly` | uk | Business на місяць | Усе з Pro, AI-рецепціоніст і команда |
| | en | Business Monthly | Pro plus AI receptionist and a team |
| | de | Business 1 Monat | Alles aus Pro, KI-Empfang und Team |
| `sweezy_business_max_yearly` | uk | Business на рік | Усе з Pro, AI-рецепціоніст і команда |
| | en | Business Yearly | Pro plus AI receptionist and a team |
| | de | Business 1 Jahr | Alles aus Pro, KI-Empfang und Team |
| `sweezy_business_boost_7d` | uk | Підняти в топ на 7 днів | Сторінка вгорі 7 днів, позначка «Реклама» |
| | en | Boost for 7 days | On top for 7 days, marked as an ad |
| | de | 7 Tage nach oben | Seite 7 Tage oben, mit «Anzeige» |

### Launch price: offer codes

One offer with one custom code per subscription. The prices also stand in `backend/app/services/business_launch.py` (`OFFERS`) and must be the same in both places.

| Subscription | Offer reference name | Custom code | Payment | CHF | EUR | USD (Ukraine) | Expiration date to enter |
|---|---|---|---|---|---|---|---|
| Pro Monthly | `launch-pro-month` | `START80PRO` | pay as you go, 1 month | 3.80 | 3.99 | 3.99 | 1 March 2027 |
| Pro Yearly | `launch-pro-year` | `START90PROYEAR` | pay up front, 1 year | 19.00 | 19.99 | 19.99 | start day + 30 days |
| Business Monthly | `launch-business-month` | `START80BIZ` | pay as you go, 1 month | 5.80 | 5.99 | 5.99 | 1 March 2027 |
| Business Yearly | `launch-business-year` | `START90BIZYEAR` | pay up front, 1 year | 29.00 | 29.99 | 29.99 | start day + 30 days |

- Customer eligibility: new subscribers only. Introductory offer and code together: **Yes**, so the free days come first. An offer cannot be edited after it was created.
- Countries: Switzerland, Ukraine and the euro countries of `OFFERS`: Austria, Belgium, Bulgaria, Croatia, Cyprus, Estonia, Finland, France, Germany, Greece, Ireland, Italy, Latvia, Lithuania, Luxembourg, Malta, Netherlands, Portugal, Slovakia, Slovenia, Spain.
- If a price point is missing, take the next lower one: at most 20 % of the normal price for a month, at most 10 % for a year. Then change `OFFERS` too.
- Auto-renew on. Limit 5,000 redemptions per code.

**Last day of the yearly codes.** `START90PROYEAR` and `START90BIZYEAR` must work up to the same last day as the server's yearly offer: `BUSINESS_LAUNCH_STARTS_ON` plus 29 days (30 days with the start day). Apple ends a code at 00:00 Pacific time on the expiration date, which is 09:00 in Zurich. So enter the day **after** the last day. Sales start 1 January 2027: last day 30 January, expiration date 31 January.

If the start of sales moves, change both places on the same day:

1. Render: `BUSINESS_LAUNCH_STARTS_ON` to the new day. The server moves the yearly end by itself.
2. App Store Connect: the expiration of a custom code cannot be edited. Deactivate `START90PROYEAR` and `START90BIZYEAR`, then create both again under the same name with the new expiration date.

The monthly codes keep 1 March 2027. An offer may be shown for two months at most (Swiss price rules), otherwise the server hides it.

### Try it in Xcode

`sweezy/sweezyTests/SweezyBusiness.storekit` has all five products, the free days and the four launch offers. To use it in the simulator: Product, Scheme, Edit Scheme, Run, Options, StoreKit Configuration. The shared scheme does not name a file on purpose.

## App Store Connect checklist

1. Accept Paid Apps Agreement, then complete banking and tax forms.
2. Create two subscription groups: `Sweezy Plus` and `Sweezy Business`.
3. Add the products above with exact IDs, types and durations, and the boost as a consumable.
4. Add Ukrainian, English, and German display names/descriptions for the groups and all products.
5. Configure price tiers and availability.
6. Add a 1-month introductory free trial to monthly plan. App only shows trial copy when StoreKit returns an active introductory offer.
7. Add a review screenshot to every product: the Plus screen, the business plans screen (month and year), the promotion screen. Review notes in `fastlane/metadata/review_information/notes.txt` say where each one is opened.
8. Submit all new products together with the app version. If the business products are not ready, first remove the business plans from the store description, release notes and review notes.
9. Test purchase, cancel, renewal, expiration, and Restore Purchases with Sandbox/TestFlight accounts.

## Before production launch

- Run database migration `alembic upgrade head` during backend deploy.
- Set backend environment:
  - `APPLE_IAP_ENABLED=true`
  - `APPLE_IAP_BUNDLE_ID=com.sweezy.mobile`
  - `APPLE_IAP_APP_APPLE_ID=<numeric App Store app ID>`
  - `APPLE_IAP_PRODUCT_IDS=sweezy_plus_monthly,sweezy_plus_yearly`
  - `APPLE_IAP_BUSINESS_PRODUCT_IDS`: leave it out, the default has all five products. If it is set by hand, add the two yearly ones, or yearly purchases are refused.
  - `FREE_CLAIM_HASH_KEY=<random, at least 32 bytes>` for the free 3-day boost. Never change it later.
  - `BUSINESS_LAUNCH_STARTS_ON=<day sales open>`, `BUSINESS_LAUNCH_OFFER_ENABLED=true` only after a launch code worked in the live store.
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
9. Business: buy Pro, change to Business, change to a year, cancel, let it expire. The page keeps working on the free plan afterwards.
10. Business: Restore purchases after reinstall and after login on another device.
11. Boost: the button is off until the page is approved. A second boost adds 7 days to the running one.
12. Launch codes: with 10 sandbox codes per offer check free days, launch price once, normal price. Close the app during the redemption and open it again: the plan arrives by itself.
13. Business plan refund: the page goes back to the free plan after the notification from Apple. A refunded boost keeps its 7 days, the backend does not take them back.

Backend verifies StoreKit transaction JWS and Notifications V2 with Apple's official server library. App sends `appAccountToken` equal to authenticated Sweezy user UUID, binding original Apple transaction to one account.
