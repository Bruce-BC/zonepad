> **Draft — not legal advice; user confirms; expert review recommended before launch.**
> Section to insert into `docs/legal/privacy.md` once that file's payment and license clauses are removed (spec §26). Source: spec §21.4 (masking), §21.9 (ZP-77–78), §24.5 (language). Lines marked `[제안]` go beyond spec §21.9 and need the head's or user's confirmation. Not yet in any installed build.

# Insert A — replaces the "Short version" line of `privacy.md`

Short version: **zonepad has no analytics. It sends nothing over the network unless you turn on automatic crash reports, which are off unless you say yes.**

# Insert B — new section "Automatic crash reports (optional, off by default)"

## Automatic crash reports (optional, off by default)

zonepad can send a crash report automatically when it quits unexpectedly, so the bug can be found and fixed. **It does this only if you agree.** If you never answer, or answer no, nothing is sent.

### When you are asked

- Once, either by the install script (when it runs in an interactive Terminal) or in the last step of the first-run guide — whichever comes first. You are not asked twice.
- If the install script runs without a Terminal to answer in (for example piped from another command), the answer is recorded as **no**.

### When a report is sent

- Only after zonepad ends abnormally (a crash, or being killed while running). The report is sent the next time zonepad starts.
- A normal quit, logout or restart sends nothing.
- At most 3 reports a day from one installation, each at most 256 KB.
- If sending fails (no network, service down), the report waits in `~/Library/Application Support/Zonepad/outbox/` and is retried once on the next start. Unsent reports are deleted after 7 days.

### What is sent

| Item | Example |
|---|---|
| zonepad build | `f8858bf` |
| macOS version | `26.1` |
| Error codes | `ZE901` |
| The end of zonepad's own logs (`zonepad.log`, `placement.log`), with the same masking as `zonepad report`: home paths replaced with `~`, email addresses and key-like strings masked | `ERROR ZE301 placement=42 target=1920x1080@0,0 …` |
| A summary of the macOS crash report: the call stack of the crashed thread | function names and offsets inside zonepad and system libraries |
| A random installation ID, created when zonepad is installed; not derived from your Mac's hardware; a new install gets a new ID | `3c0e…` |

### What is never sent

- Window titles, the list of your apps or windows, screen contents, or keys you type
- Your name, user name, email address or any account details
- Hardware identifiers (serial number, hardware UUID) or anything derived from them
- Your settings file, files from your Mac other than zonepad's own logs, or license keys

### Where it goes

- zonepad sends the report over HTTPS to a small relay service run for zonepad on Cloudflare Workers. zonepad itself holds no GitHub password or token.
- The relay files the report as an issue in a **private** GitHub repository that only the zonepad developer can read. Reports are never posted publicly. Repeat crashes with the same signature are added as a count to the existing issue instead of a new one.
- Cloudflare and GitHub process the request under their own privacy policies (TODO(user): links). Like any web request, Cloudflare sees your IP address to deliver it. `[제안]` The relay does not write your IP address into the report or keep it.

### How long it is kept

- A report is deleted **90 days after the issue it belongs to is resolved**.
- `[제안]` To have your reports deleted sooner, send us your installation ID (shown by `zonepad report auto status`) through the contact in section 9.

### Turning it on or off

You can change your answer at any time; the change applies at once.

- Settings window → Advanced → **Send crash logs automatically**
- zonepad menu bar → **Send crash logs automatically** (toggle)
- Terminal: `zonepad report auto off` (or `on`, or `status`)
- Settings file: `[report] auto_send = false` in `~/.config/zonepad/config.toml`

`[제안]` Turning it off also deletes any reports still waiting in the outbox.

If you keep it off, you can still send a report yourself: `zonepad report` (or **Report a bug…** in the menu) makes a zip on your Mac, and you decide whether to attach it to a public issue (section 3).

### Legal basis

Automatic crash reports are sent only with your consent. You can withdraw it at any time as described above; withdrawing does not affect reports sent before.

# Insert C — in-app consent text (spec §24.5: English default, Korean option)

The privacy policy itself stays English only (spec §24.5: site = English). The question shown in the app and the install script follows the interface language setting:

| Key | en (default) | ko |
|---|---|---|
| `consent.crash.title` | Send crash logs automatically? | 충돌 기록을 자동으로 보낼까요? |
| `consent.crash.body` | When zonepad quits unexpectedly, it sends its own log (no window titles, no personal data) so the bug can be fixed. You can change this anytime in Settings. | zonepad 가 예기치 않게 종료되면 zonepad 자체 기록만 보내 버그를 고치는 데 씁니다 (창 제목 · 개인정보 없음). 설정에서 언제든 바꿀 수 있습니다. |
| `consent.crash.yes` (return) | Send automatically | 자동으로 보내기 |
| `consent.crash.no` (esc) | Don't send | 보내지 않기 |
| `menu.crash.autosend` | Send crash logs automatically | 충돌 기록 자동 보내기 |
| `consent.crash.link` `[제안]` | What is sent? | 무엇을 보내나요? |

- The install script asks before the app's language is set, so it asks in English only `[제안]`, e.g. `Send crash logs automatically when zonepad quits unexpectedly? No window titles or personal data. [y/N]`
- `[제안]` `consent.crash.link` opens this section of the privacy policy, so people can read the list before answering.
