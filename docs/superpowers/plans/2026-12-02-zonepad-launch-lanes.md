# zonepad launch lanes (site · ops) Implementation Plan

> **For agentic workers:** each lane runs as its own Claude session (`fleet new zonepad --kind claude --cwd <dir> --role <lane>`), not as an Agent subagent. Steps use checkbox (`- [ ]`) syntax for tracking. Status: **planned only — do not launch until the user says so** (2026-12-02).

**Goal:** Run the non-development launch work — homepage and administrative documents — in two parallel lanes that never touch the app's code.

**Architecture:** Lane S builds a static one-page site in its own folder and later its own public repo; lane O writes legal and operations documents under `docs/legal/` and `docs/ops/` in this repo. Both report to the head session, which batches user decisions.

**Tech Stack:** Site: plain HTML + CSS + a small vanilla JS file, no framework, no trackers, GitHub Pages. Docs: Markdown.

**Spec:** `docs/superpowers/specs/2026-12-02-zonepad-design.md` §22 (this plan), with §18.3, §18.8–18.10, §19.2–19.5, §19.7, §19.12 and §21.5–21.6 for facts.

## Global Constraints

- Copy is English only; H1 `Stay on the home row.`; subtitle `Tiling for people who think arrow keys are too far away.` (exact)
- Prices and terms: $30 one-time, 2 Macs, every 1.x update included; $9.99/year subscription; 7-day free trial, no account or card; 14-day refund; checkout by Polar (MoR)
- Never write: "lifetime updates", "forever", "all future features", dated feature promises (§18.9-3)
- Do not copy wooshy.app's text, images, mascot or colour scheme (§19.2); take only its structure: short page, mascot hero, live demo, few buttons, legal footer
- The site works by keyboard alone: visible focus ring, logical tab order, skip link, every control reachable without a pointer
- No analytics, no third-party scripts or fonts loaded at runtime (self-host fonts), light and dark themes
- Lanes never edit `Sources/`, `Tests/`, `docs/superpowers/` or `DIRECTIVES.md`; spec changes go to the head as proposals in the lane report
- External actions (creating a repo, signing up to Polar, buying a domain, publishing, trademark filing) are prepared only; the user confirms each before it happens; no secrets in chat or files
- Commits: only the lane's own paths, staged by name, never `git add -A`; suffix `[claude-executor]`; trailers `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and the session line

## Review Focus

- A keyboard-only visitor can reach Buy, Download and every FAQ answer, and sees where focus is at every step (check with Tab only, no pointer)
- The pricing block and the refund/EULA documents state the same terms (2 Macs, 1.x updates, 14-day refund, subscription ends with the paid year)
- Dark mode keeps keycaps and focus rings legible
- The page reads correctly with JS disabled (demo falls back to a static keycap row)
- Phone width (375 px) has no horizontal scroll

---

## Lane S — site (`~/Developer/zonepad-site`)

### Task S1: Copy deck

**Files:** Create `copy/en.md`
- [ ] Turn §22.3–22.4 drafts into final copy for every section (hero, 4 steps, differentiators, permission line, pricing, FAQ ≤ 5 from §19.3-6, footer); keep H1 and subtitle exact
- [ ] Check every sentence against the "never write" list and the terms in Global Constraints; list each check in the lane report
- [ ] Hand the deck to the head for one user review round (head batches it)

### Task S2: Page skeleton and theme

**Files:** Create `index.html`, `assets/site.css`, `assets/fonts/` (self-hosted, licence file included)
- [ ] Sections in §19.3 order; semantic landmarks; skip link; `:focus-visible` ring; `prefers-color-scheme` tokens on `:root`
- [ ] Check: Tab walks hero → demo → steps → pricing → download → FAQ → footer in order; 375 px has no horizontal scroll; Lighthouse accessibility ≥ 95 (record the number)

### Task S3: Keycap demo

**Files:** Create `assets/demo.js`, extend `assets/site.css`
- [ ] Animated keycap sequence `⌥ ⇥` → `2` → `q` → `1` with a miniature three-monitor diagram that lights the chosen monitor, preset and zone; loops; respects `prefers-reduced-motion` (static row); without JS shows the static row
- [ ] Slot for a real screen recording (added only after the user approves a recording of their screen)

### Task S4: Pricing, download, FAQ, footer

**Files:** Modify `index.html`, `assets/site.css`
- [ ] Pricing with the one-time purchase first and the subscription as one line; Buy button links to a placeholder Polar checkout URL marked `TODO(user)`; Download points to the release asset placeholder
- [ ] Footer links: Privacy · EULA · Refund (to lane O's published docs) · Bug report guideline (§21.5) · Contact

### Task S5: Icon and mascot

- [ ] After the user picks an icon from `design/icon/drafts/` (A/B/C), render it at hero size and as favicon; until then use a neutral placeholder

### Task S6: Publish preparation

- [ ] Write `README.md` with the GitHub Pages steps (repo `Bruce-BC/zonepad-site`, Pages from `main` root, custom domain later)
- [ ] Stop and hand to the head: repo creation and the first push need user confirmation

## Lane O — ops (`docs/legal/`, `docs/ops/` in this repo)

### Task O1: Legal documents (drafts)

**Files:** Create `docs/legal/eula.md`, `docs/legal/privacy.md`, `docs/legal/refund.md`
- [ ] EULA from §18.9-4; privacy from §18.9-5 and §21 (no analytics, no auto upload, license check only); refund 14 days via the MoR
- [ ] Header on each: "Draft — not legal advice; user confirms; expert review recommended before launch"
- [ ] Cross-check the terms against lane S's pricing block; list mismatches

### Task O2: Name, trademark and domain checklist

**Files:** Create `docs/ops/name-check.md`
- [ ] Step-by-step searches for USPTO, WIPO Global Brand Database and KIPRIS for `zonepad`, with what a clean result looks like and where to record it; domain candidates from §19.7 with how to check availability; the user runs the searches and the purchase

### Task O3: Polar setup runbook

**Files:** Create `docs/ops/polar-setup.md`
- [ ] Products: one-time $30 with license keys (2 activations) and subscription $9.99/year; test mode first; customer portal seat release (§18.10); payment methods to confirm on the seller dashboard; where the API key goes (GitHub Actions secret or local keychain, never a file)
- [ ] Test-key runbook from §18.4 (issue, list, revoke)

### Task O4: Public issue repo kit (§21.6)

**Files:** Create `docs/ops/issues-repo/README.md`, `docs/ops/issues-repo/ISSUE_TEMPLATE/` (copies matching §21.5)
- [ ] Ready to drop into `Bruce-BC/zonepad-issues` once the user decides to create it

### Task O5: Launch checklist

**Files:** Create `docs/ops/launch-checklist.md`
- [ ] §19.5 steps 0–12 as a checklist with owner, evidence to attach and current state; links to O1–O4 and lane S outputs

## Head duties

- [ ] Launch both lanes only after the user's go (two `fleet new` calls, report paths noted)
- [ ] Show lane progress in the progress line (e.g. `site 2/6 · ops 1/5`)
- [ ] Batch user decisions from both lanes into one message: final copy, icon, legal drafts, repo creation, Polar signup
