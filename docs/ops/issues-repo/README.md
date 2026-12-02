# zonepad — bug reports and ideas

This repository is where zonepad users report bugs and suggest features. zonepad's source code is private; this repository holds no code — only issues.

- Website and manual: TODO(user) — site URL
- License keys, Mac seats, refunds and billing: Polar customer portal (TODO(user) — portal URL). Please don't post license details here.

## Reporting a bug

1. **Search first.** Look for an open issue with the same error code (`ZE…`) or the same symptom. If you find one, add a comment and your report there.
2. **Make a report.** Run `zonepad report` in Terminal, or choose **Report a bug…** from the zonepad menu bar icon. zonepad builds a zip in `~/Library/Logs/Zonepad/reports/` and shows it in Finder. Nothing is uploaded automatically.
3. **Check the zip.** Open it and look through the files (`summary.md`, `doctor.txt`, `zonepad.log`, `config.toml`, crash reports). Home paths are replaced with `~`, and license keys and email addresses are masked, but you decide what you share.
4. **Open an issue** with the **Bug report** form and drag the zip into it. One bug per issue.

### Title

`[ZE301] 4-zone placement lands 5 px off — Brave`

- Start with the error code in brackets. No code? Use `[no-code]`.
- Then what went wrong, then the app involved.

### What to include

The form asks for each of these:

- What you did — the keys you pressed, in order (for example `alt+tab` → `2` → `q` → `1`)
- What you expected, and what happened instead
- Every time, sometimes, or once
- Error code
- Build — the first line of `zonepad doctor`
- macOS version
- Your monitors — how many, sizes, arrangement
- The app whose window misbehaved (for example Brave, ego lite)
- A short screen recording, if you can

### Please don't

- Post your license key, order number or email address. Billing and license problems go to the Polar customer portal.
- Put several bugs in one issue.

### Error code areas

| Codes | Area |
|---|---|
| ZE1xx | Accessibility permission and window access |
| ZE2xx | Keyboard input |
| ZE3xx | Window placement |
| ZE4xx | Settings |
| ZE5xx | Overlay and monitors |
| ZE6xx | License and trial |
| ZE7xx | Command-line tool |
| ZE9xx | Crashes, hangs and internal errors |

## Suggesting a feature

Use the **Feature request** form. zonepad is a keyboard-only manual tiling tool, so ideas that keep both hands on the keyboard fit best.

## What to expect

Replies are best effort, with no fixed response time. When a bug is reproduced and fixed, the fix is linked here and the issue is closed. Duplicates of the same error code are merged into the oldest issue.

---

## 한국어 요약

- 버그 보고 전: 같은 오류 코드 (`ZE…`) 의 issue 검색 · 있으면 그 issue 에 댓글
- `zonepad report` (또는 메뉴 막대 **Report a bug…**) → zip 생성 · 자동 업로드 없음
- zip 을 열어 공개해도 되는 내용인지 확인 → **Bug report** 양식으로 새 issue · zip 끌어다 놓기
- 제목 `[ZE301] 증상 — 앱 이름` · 오류 코드 없으면 `[no-code]`
- 라이선스 키 · 주문 번호 · 이메일은 쓰지 않음 (라이선스 · 결제 문제는 Polar 고객 portal)
- 응답은 best-effort · 기한 없음
