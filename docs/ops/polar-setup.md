> **중지 — 후원 전환 2026-12-03**
> Sales and payments stopped (user directive 2026-12-03): zonepad is distributed free with the license check off; a Support / Sponsor button replaces Buy. Kept for the record only — do not act on this runbook. Source of truth: spec §26.

# Polar setup runbook

- Scope: spec §18.3–18.5 (app behaviour, test keys, secrets), §18.10 (Mac seats, customer portal), §19.5 steps 5, 6, 10 and 11, §19.12 (products and prices)
- Owner: **the user** does every step on polar.sh (sign-up, identity, payout account, products, real payments). Claude prepares this runbook and the app-side code only. Nothing here has been done yet.
- Facts below were read from Polar's public docs on 2026-12-02; each line cites its page. Re-check anything marked `(미확보 — …)` on the seller dashboard.
- Secrets rule: the Polar access token never goes into a file, a commit, a chat or a log (§18.5). See section 7.

## 1. Facts this runbook relies on

| Topic | What Polar's docs say | Source |
|---|---|---|
| Merchant of record | Polar calculates, collects and remits sales tax and VAT worldwide | https://polar.sh/docs/introduction · https://polar.sh/docs/merchant-of-record/supported-countries |
| Korea payouts | South Korea is listed (Asia and Pacific), payouts via Stripe Connect Express | https://polar.sh/docs/merchant-of-record/supported-countries |
| Fees (Starter plan, free) | 5% + $0.50 per transaction; +1.5% for cards issued outside the US; payout fees are Stripe's, passed through; paid plans lower the rate (Pro $20/mo 3.8% + $0.40) | https://polar.sh/docs/merchant-of-record/fees |
| Minimum product price | (미확보 — not stated on the fees page; only per-method minimums on the payment-methods page) | https://polar.sh/docs/merchant-of-record/fees |
| Checkout payment methods | Cards, Apple Pay, Google Pay, Link, plus regional methods (e.g. Korean cards, Kakao Pay, Naver Pay, Samsung Pay in KRW; Alipay/WeChat Pay; iDEAL; Amazon Pay and Cash App Pay in the US). PayPal is not supported | https://polar.sh/docs/features/checkout/payment-methods |
| Products | One-time price or recurring (day/week/month/year) | https://polar.sh/docs/features/products |
| Cancel at period end | "keeps the subscription `active`, with its benefits, until `current_period_end`" | https://polar.sh/docs/features/subscriptions/manage |
| Refunds | Seller refunds in full or part from dashboard, CLI or API. One-time orders: a `revoke_benefits` choice removes the benefit (license key). Subscription refunds cannot revoke benefits — revoke the subscription to end them now. Polar may refund on the seller's behalf up to 60 days after purchase to prevent disputes | https://polar.sh/docs/features/refunds · https://polar.sh/docs/features/subscriptions/manage · https://polar.sh/docs/merchant-of-record/fees |
| License key settings | prefix, expiry (TTL + timeframe), activation limit, usage limit; option **"Enable user to deactivate instances via Polar"** (API `properties.activations.enable_customer_admin`, off by default); customers can rotate their own key | https://polar.sh/docs/features/benefits/license-keys |
| Public license endpoints (no token) | `POST /v1/customer-portal/license-keys/activate` · `/validate` · `/deactivate`; all need `key` and `organization_id`; activate takes `label`, optional `conditions`, `meta` and returns an activation `id`; validate takes `activation_id`, optional `benefit_id`; deactivate takes `activation_id` | https://polar.sh/docs/features/benefits/validate-license-keys |
| Manual grant | Dashboard: Customers → Grant benefit. API `POST /v1/benefit-grants/` (API version 2027-01). Manual grants last until revoked | https://polar.sh/docs/features/benefits/introduction |
| Key admin | Dashboard License Keys tab; CLI `polar license_keys list`, `polar license_keys update <id> --status disabled`; revoking a grant (`DELETE /v1/benefit-grants/{id}`) sets the key to `revoked` | https://polar.sh/docs/features/benefits/license-keys |
| Sandbox | Dashboard https://sandbox.polar.sh, API https://sandbox-api.polar.sh/v1; separate account, organization and tokens; test card `4242 4242 4242 4242`, any future expiry, any CVC | https://polar.sh/docs/integrate/sandbox |
| Access tokens | Organization Access Token (OAT): Settings → Access Tokens or `polar auth token`; per-resource read/write scopes; expiry 1–365 days or none; shown once; "Never expose an OAT in client-side code, public repos, or logs." | https://polar.sh/docs/integrate/oat |
| Account review | Automated first review; chargeback rate must stay under 0.4%; do not run test purchases with real cards — use a free product or a 100% discount code | https://polar.sh/docs/merchant-of-record/account-reviews · https://polar.sh/docs/merchant-of-record/acceptable-use/introduction |

## 2. Order of work

1. Sandbox first (section 3 to 6 in sandbox) → app license code tested against sandbox (§19.5 step 6)
2. Then production: same settings, new IDs (sandbox and production IDs and tokens do not cross)
3. Production real-payment test only after the user approves it (section 8)

## 3. Account and organization (user)

- [ ] Create the sandbox account at https://sandbox.polar.sh (user; no real identity needed for sandbox — (미확보 — sandbox KYC rules not read))
- [ ] Create the organization `zonepad` — note its **organization ID** (public; the app embeds it per §18.5)
- [ ] Production later: sign up at polar.sh, complete identity and business details, connect a Stripe Connect Express payout account in Korea (user types identity, tax and bank details directly; never in chat)
- [ ] Check on the dashboard and write down here: enabled payment methods, minimum price, refund request path for buyers — §18.10 「가입 전 확인」

## 4. Benefits (license keys)

Create **three separate license-key benefits** so the app can tell key types apart by `benefit_id` (§18.3 rules differ per type):

| Benefit name | Prefix [제안] | Activation limit | Expiry | Customer self-deactivate | Usage limit | Attached to |
|---|---|---|---|---|---|---|
| `zonepad-perpetual` | `ZP` | 2 | none | **on** | none | one-time product |
| `zonepad-subscription` | `ZPS` | 2 | none (ends when the subscription ends) | **on** | none | yearly product |
| `zonepad-test` | `ZPT` | 1 or 2 (§18.10) | 30 days (§18.4) | on | none | not attached; granted by hand (section 6) |

- [ ] Record the three benefit IDs in the app's public constants (app code — not this lane; app reads them as public info, §18.5)
- [ ] Turn on "Enable user to deactivate instances via Polar" on every benefit — this is what makes Mac seats fully self-service (§18.10, no developer email)
- Whether the test-key expiry counts from the grant date or from first activation: (미확보 — license-keys page lists TTL only) → check in sandbox and note here

## 5. Products

| Product | Price | Billing | Benefit | Visible on checkout |
|---|---|---|---|---|
| zonepad | $30 | one-time | `zonepad-perpetual` | yes |
| zonepad — yearly | $9.99 | recurring, every 1 year | `zonepad-subscription` | yes |

- [ ] Product description wording follows §18.9-3: "Buy once — $30. Use it on 2 Macs. Every 1.x update included." / "Or $9.99/year — every update while you're subscribed. Cancel anytime; the app stops at the end of the paid year." Never "lifetime updates", "forever", "all future features", dated promises
- [ ] Checkout link for each product → hand to lane S as the Buy button URL (`TODO(user)` placeholder on the site until then)
- [ ] Receipt / benefit email shows the license key (§19.5 step 5 "키 메일") — confirm in a sandbox purchase

## 6. Test keys (§18.4, ZP-52)

Keys for testers, reviewers and friends. Always the `zonepad-test` benefit — never the perpetual one.

| Action | Dashboard | CLI / API |
|---|---|---|
| Issue | Customers → (create or pick customer) → Grant benefit → `zonepad-test` | `POST /v1/benefit-grants/` (API version 2027-01) · planned `scripts/license-admin.sh issue --label <alias> --days <n>` (예정 — app repo Task 6, not built) |
| List | License Keys tab | `polar license_keys list` · planned `scripts/license-admin.sh list` (예정) → last 4 chars · label · issued · expires · activations · status |
| Disable (reversible) | License Keys tab → status disabled | `polar license_keys update <id> --status disabled` |
| Revoke (final) | revoke the benefit grant | `DELETE /v1/benefit-grants/{id}` |

- Labels and aliases: a nickname only (e.g. `tester-03`) — no names or email addresses in our ledger or labels (§18.4). Polar itself needs a customer email to grant to; that stays inside Polar.
- Expiry required (default 30 days). Keep a running count here: issued / active / revoked — (none yet)
- Alternative from Polar's own guidance: a hidden free product or a 100%-off discount code with limited redemptions. Not preferred: the key would be a perpetual one unless the free product carries `zonepad-test`.

## 7. Where the access token goes

- Create an OAT only when a script needs it, with the smallest scopes (`license_keys:read`, `license_keys:write`, benefit grants as needed — exact scope names (미확보 — read on the token screen)), and an expiry (e.g. 90 days).
- Local use: store it in the login Keychain, entered at a prompt so it never appears in shell history:
  - `security add-generic-password -s zonepad-polar-oat -a "$USER" -w` (macOS prompts for the value)
  - use: `ZONEPAD_LICENSE_API_KEY="$(security find-generic-password -s zonepad-polar-oat -w)" scripts/license-admin.sh list` (script 예정)
- CI use: GitHub Actions secret `ZONEPAD_LICENSE_API_KEY` only (§18.5)
- Never: in `config.toml`, `.env`, any tracked file, a chat, an issue, or the app bundle. The app uses only the public `/v1/customer-portal/license-keys/*` endpoints, which need no token.
- Lost or leaked token: revoke it on the Access Tokens screen, create a new one, update the Keychain item / Actions secret.

## 8. Tests

| # | Where | Steps | Pass when |
|---|---|---|---|
| T1 | sandbox | buy one-time with card 4242… → key email → `zonepad license activate <key>` on Mac A | key arrives; app shows licensed; portal lists Mac A |
| T2 | sandbox | activate on Mac B, then Mac C | B works; C gets the "2 Macs in use — manage devices" message (ZE603) |
| T3 | sandbox | free Mac A in the customer portal → activate Mac C | C works; portal shows B and C |
| T4 | sandbox | refund T1 order with revoke benefits on | key status revoked; app shows unlicensed on next check |
| T5 | sandbox | buy yearly → cancel at period end | app stays licensed until period end (§18.3 + 14-day offline grace) |
| T6 | sandbox | refund a yearly charge → revoke the subscription | key stops validating; app unlicensed on next check |
| T7 | sandbox | grant `zonepad-test` → activate → disable → re-check | disabled key → unlicensed; expiry date shown |
| T8 | production | one real $30 purchase + refund (§19.5 step 10) | **only after user approval** — see decision below |

- Conflict to resolve: §19.5 step 10 asks for one real-card purchase and refund; Polar's account-review guidance says not to run test purchases with real cards and to use a free product or a 100% discount code instead → reported to the head as a decision (lane report 「결정 필요」).

## 9. Refund handling (matches `docs/legal/refund.md`)

- One-time order within 14 days: dashboard → order → refund in full → **revoke benefits on**
- Yearly charge within 14 days: refund the charge → **revoke the subscription now** (a subscription refund alone does not remove the key)
- Cancel without refund: buyer does it in the portal; benefits stay until period end
- No developer email loop for seats or lost keys: the customer portal handles key lookup, key rotation, Mac seat release and subscription cancel (§18.10)
