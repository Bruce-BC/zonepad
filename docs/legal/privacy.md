> **Draft — not legal advice; user confirms; expert review recommended before launch.**
> Source: spec §18.3, §18.5, §18.8, §18.9-5, §18.10, §19.6-5, §21.2–21.4. Placeholders marked `TODO(user)` must be filled before publishing.

# zonepad Privacy Policy

_Last updated: TODO(user) — date of publication_

Short version: **zonepad has no analytics and uploads nothing on its own. The only thing it sends over the network is a license check.**

This policy is published by **TODO(user): licensor legal name** ("we", "us") and covers the zonepad app for macOS, its command-line tool, and the zonepad website.

## 1. What the app sends

The app connects to the network only to activate, check and deactivate a license key. It talks to Polar's license service (polar.sh). Each request contains:

| Sent | Why |
|---|---|
| Your license key | to check that it is valid |
| Polar's public organization ID for zonepad | to tell Polar which seller the key belongs to |
| An activation ID issued by Polar when you activate a Mac | to check or free that Mac's seat |
| A device label: your Mac model plus the first 6 characters of a one-way hash (for example `MacBookPro18,1 · 3fa2c1`) | so you can tell your Macs apart in the customer portal |
| A device identifier: a one-way SHA-256 hash of your Mac's hardware UUID combined with an app-specific salt | so re-installing on the same Mac does not use another seat; the hardware UUID itself never leaves your Mac |
| The app version | to apply the right license rules |

Checks happen when the app starts and about once every 24 hours. During the free trial, and when you have no license, the app sends nothing.

The app does **not** send: which windows you have, window titles, app names, keystrokes, screen contents, usage counts, crash reports, logs, IP-based location lookups, or any advertising identifier. It contains no analytics or tracking code.

TODO(user): confirm the device-identifier wording against the shipped implementation (spec §18.9-5 says "random instance ID", §18.10 says salted hash of the hardware UUID — see lane report).

## 2. What stays on your Mac

| Stored | Where | Purpose |
|---|---|---|
| License key, activation ID, device identifier | the app's own Keychain item | keep your license active offline |
| Trial start time and last run time | the app's own Keychain item | count the 7-day trial |
| Settings | `~/.config/zonepad/config.toml` | your layouts and shortcuts |
| App log | `~/Library/Logs/Zonepad/` and the macOS unified log | troubleshooting; never contains window titles, typed keys, license keys or email addresses; rotated at about 1 MB, at most 4 files |
| Bug-report archives you create | `~/Library/Logs/Zonepad/reports/` | only when you run `zonepad report` or choose "Report a bug…" |

Deleting the app and its Keychain item removes this data. We cannot see or delete it remotely.

## 3. Bug reports

- `zonepad report` builds a zip file on your Mac. It is **never uploaded automatically**. Before it is created, home paths are replaced with `~`, and license keys and email addresses are masked.
- If you attach that zip to a GitHub issue, it becomes public on GitHub under GitHub's terms. Open the zip and check it before you attach it. Do not paste license keys, order numbers or email addresses into an issue.

## 4. Purchases

- Polar is the merchant of record. When you buy, Polar collects and processes your name, email address, billing country, payment details and tax information under **Polar's own privacy policy** (TODO(user): link).
- We receive from Polar what we need to run sales: your email address, what you bought, its status (paid, refunded, cancelled), your license key and its activations. We do not receive full card numbers.
- We use this information only to deliver and manage your license, to handle refunds, and to send notices about your purchase (for example, the end-of-sales notice in section 6 of the EULA). We do not send marketing email unless you opt in, and we do not sell or share it.

## 5. The website

- The website is a static page hosted on GitHub Pages. It uses **no cookies, no analytics and no third-party scripts or fonts**.
- GitHub, as the host, may log technical data such as IP addresses to operate and secure the service, under GitHub's privacy statement (TODO(user): link). We do not receive those logs.
- Clicking "Buy" takes you to Polar's checkout, which is covered by Polar's privacy policy.

## 6. How long we keep data

- License and purchase records are kept by Polar for as long as the license exists and as long as Polar's legal and tax obligations require.
- If we stop selling zonepad, you can ask us to delete your activation records once the license-check-free final version is published (EULA section 6).

## 7. Your rights

- You can ask us what data we hold about you, ask us to correct or delete it, or object to its use, by contacting us (section 9). Some purchase data must be kept by Polar for tax and accounting law.
- You can free your Mac seats and view your keys yourself in Polar's customer portal.
- Depending on where you live (for example the EU, UK, California or Korea), you may have further rights under local law, including the right to complain to a data protection authority.

## 8. Children

zonepad is not directed at children under 13 (or the age required by local law), and we do not knowingly collect their data.

## 9. Changes and contact

- If this policy changes, we update the date above and post the new version on the website.
- Contact: TODO(user) — support address or contact page.

© 2026 Bruce Kang
