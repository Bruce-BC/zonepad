> **중지 — 후원 전환 2026-12-03** (판매 단계만)
> Sales steps stopped (user directive 2026-12-03): steps 1 (price, provider, Mac count), 5, 6, 10, the Buy part of 11, refunds in 12, and the "Terms that must read the same everywhere" table no longer apply — zonepad is free with the license check off and a Support / Sponsor button replaces Buy. Steps 0, 2, 4, 7 (EULA and privacy only), 8, 9 and the issue repo stay open. Gate and state will be rewritten after spec §26 is committed.

# zonepad launch checklist

- Source: spec §19.5 (steps 0–12), with §18.9, §19.8, §19.12, §21.6 and §22
- State as of **2026-12-02** (lane O). Update the State column with a date and evidence whenever a step moves.
- **Gate:** no public sale until steps **0, 2, 4, 6 and 7** all show `done` (§19.5).
- External actions (accounts, payments, domain, publishing, repository creation, trademark filing) happen only after the user confirms each one. Claude never signs up or pays on the user's behalf.

## Steps

| # | Step | Owner | Evidence to attach | State (2026-12-02) |
|---|---|---|---|---|
| 0 | v1 acceptance: the user passes the 3 run paths of spec §8.1 on their own Mac | user | acceptance note with the installed build commit (`zonepad doctor` → `build:`) | **open** — `docs/implementation-status.md` marks paths "사람 미인수" |
| 1 | Decisions: payment provider, price, sales form, Mac count, name, domain | user | DIRECTIVES.md §4 lines | **partly done** — Polar first choice · $30 one-time with every 1.x update · $9.99/year · 2 Macs · 7-day trial · 14-day refund decided; name and domain wait on step 2 |
| 2 | Name and trademark search, domain purchase | user (Claude prepared the checklist) | filled result table in [`name-check.md`](name-check.md) + screenshots; domain registrar receipt (no card data) | **open** — checklist ready (`ecaf6ef`); searches not run |
| 3 | Apple Developer Program | — | — | **skipped by decision** — not joining; fixed self-signed certificate `zonepad-dev` (§19.8) |
| 4 | Install script (§19.8) + CI signing with `zonepad-dev` (certificate and password only as GitHub Actions secrets) | Claude (user enters secrets) | clean-Mac run: `xattr -l` shows no quarantine, first launch without warning, Accessibility kept after an update | **open** — app plan Task 7, not built; push-time dmg build exists (ZP-37) but CI not yet run |
| 5 | Polar seller account → products, license keys, sandbox | user | sandbox products and three benefits exist; IDs recorded per [`polar-setup.md`](polar-setup.md) §4–5 | **open** — runbook ready (`407e2bf`); no account yet |
| 6 | App: 7-day trial + license (§18, §18.8) — sandbox buy → key → activate → revoke | Claude | automated tests + sandbox runs T1–T7 in [`polar-setup.md`](polar-setup.md) §8 | **open** — ZP-50–54 "미구현" (app plan Task 6) |
| 7 | Legal documents: EULA, privacy, refund — drafts → user confirms | Claude draft · user confirms | user sign-off line in each file; expert review note | **drafted** — [`../legal/eula.md`](../legal/eula.md), [`../legal/privacy.md`](../legal/privacy.md), [`../legal/refund.md`](../legal/refund.md) (`b7530f3`); `TODO(user)` placeholders and user confirmation open |
| 8 | Icon (§19.4) and website (§19.3, §22) — build and deploy | Claude · user picks | public URL; keyboard-only walk; Lighthouse accessibility score | **in progress** — icon drafts A/B/C in `design/icon/drafts/` await the user's pick; lane S working in `~/Developer/zonepad-site` (repo initialised, copy not yet written at time of check) |
| 9 | Public download: signed build at a public location, no login | Claude | download URL works logged out; SHA-256 published next to the install script | **open** |
| 10 | One real purchase + one refund | user, after approval | key email; refund confirmation; key revoked | **open — decision needed**: Polar's account-review guidance says not to test with real cards (use a free product or 100% discount code) — see lane O report |
| 11 | Launch: tag `v1.0.0`, site public, hand out test keys (§18.4) | user, after approval | tag; live site; test-key count in `polar-setup.md` §6 | **open** |
| 12 | Operations: support, refunds, update notices | user · Claude helps | issue repo live ([`issues-repo/`](issues-repo/README.md), `32c9c32`); refund handling per `polar-setup.md` §9 | **open** — issue repo kit ready; `Bruce-BC/zonepad-issues` not created (user decision) |

## Lane outputs

| Lane | Output | Path |
|---|---|---|
| O1 | Legal drafts | `docs/legal/eula.md` · `docs/legal/privacy.md` · `docs/legal/refund.md` |
| O2 | Name · trademark · domain checklist | `docs/ops/name-check.md` |
| O3 | Polar setup and test-key runbook | `docs/ops/polar-setup.md` |
| O4 | Public issue repo kit | `docs/ops/issues-repo/` |
| O5 | This checklist | `docs/ops/launch-checklist.md` |
| S1–S6 | Copy deck, page, demo, pricing, icon, publish prep | `~/Developer/zonepad-site/` (`copy/en.md`, `index.html`, `assets/`, `README.md`) |

## Terms that must read the same everywhere

Check the website pricing block, the Polar product descriptions and the legal drafts against this list before step 8 goes public.

| Term | Value | EULA | Refund | Privacy | Polar runbook | Site (§22.4 draft) |
|---|---|---|---|---|---|---|
| Trial | 7 days, no account, no card | §1 | intro | §1 (sends nothing) | — | "Free for 7 days. No account, no card." |
| One-time | $30, perpetual use | §2.1 | ✓ | — | §5 | "Buy once — $30." |
| Updates (one-time) | every 1.x version; 2.0 not included | §2.1 | Related | — | §5 | "Every 1.x update included." |
| Macs | 2 at a time, self-service seat release | §2.3 | Related | §1 (device label) | §4 | "Use it on 2 Macs." / customer-portal line |
| Subscription | $9.99/year, updates while subscribed, ends with the paid year | §2.2 | ✓ | — | §5 | "…the app stops at the end of the paid year." |
| Refund | 14 days, no questions, via Polar | §7 | ✓ | — | §9 | "14-day refund, no questions asked." |
| Payment | Polar (merchant of record) | intro | ✓ | §4 | §1 | "Checkout by Polar. Pay with card, Apple Pay or Google Pay…" |
| Never write | "lifetime updates", "forever", "all future features", dated feature promises | none found | none found | none found | none found | lane S checks its copy |
