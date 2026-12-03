# zonepad 버그 보고 가이드 · Bug reporting guide

> spec §21.5 ZP-74 · 응답은 best-effort, 기한 없음 · 보고서는 이 Mac 에서만 만들어지고 자동으로 보내지지 않음
>
> issue 를 받을 공개 저장소는 아직 정해지지 않음 (spec §21.6, 예정) — 그때까지 양식 파일과 이 문서는 소스 저장소에만 있음

## 한국어

### 보고 순서

1. 같은 오류 코드 (`ZE…`) · 같은 증상의 issue 가 이미 있는지 검색 — 있으면 그 issue 에 댓글 + 보고서 zip
2. 보고서 만들기: 메뉴 막대 「버그 보고…」 또는 `zonepad report` (기간 바꾸기: `--since 7d` · 저장 폴더: `--out <폴더>`)
   - 결과: `~/Library/Logs/Zonepad/reports/zonepad-report-<build>-<시각>.zip` · Finder 에서 선택된 상태로 열림
   - 앱이 꺼져 있어도 `zonepad report` 는 동작 (비정상 종료 직후 등)
3. zip 을 풀어 파일마다 남에게 보이기 싫은 내용이 없는지 확인 — 홈 폴더는 `~`, 이메일 · 라이선스 키 형식은 `<redacted>` 로 이미 가려짐 · 창 제목 · 입력한 글자는 처음부터 기록 안 함
4. 「버그 보고」 양식으로 새 issue → zip 을 끌어다 놓아 첨부 (URL 로는 첨부 불가)

### 제목

- `[ZE301] 4분할 배치가 구역보다 5px 어긋남 — Brave`
- 오류 코드가 없으면 `[no-code] …`

### 본문 필수 항목

- 무엇을 했는지 — 누른 키 순서, 예: `alt+tab` → `2` → `q` → `1`
- 기대한 결과 · 실제 결과
- 매번 / 가끔
- 오류 코드 (`zonepad doctor` · 알림 · 보고서 `summary.md` 의 「error codes」)
- build — `zonepad doctor` 첫 줄 `build: …`
- macOS 판 · 모니터 구성 (보고서 `summary.md` 에 있음)
- 관련 앱 (예: Brave · ego lite)
- 화면 녹화 (선택)

### 하지 말 것

- 라이선스 키 · 주문 번호 · 이메일을 본문에 쓰지 않음
- issue 하나에 버그 하나

### 오류 코드 영역

| 첫 자리 | 영역 |
|---|---|
| ZE1xx | 권한 · 손쉬운 사용 (AX) |
| ZE2xx | 입력 · event tap |
| ZE3xx | 배치 |
| ZE4xx | 설정 (`config.toml`) |
| ZE5xx | overlay · 모니터 |
| ZE6xx | 라이선스 (무료 빌드에서는 쓰지 않음) |
| ZE7xx | CLI · socket |
| ZE9xx | 비정상 종료 · 내부 |

- 전체 표: spec §21.1 · `zonepad` 소스 `Sources/ZonepadCore/ErrorCode.swift`

## English

1. Search for an issue with the same error code (`ZE…`) or symptom first; if there is one, comment there and attach your report.
2. Make a report: menu bar **버그 보고…** (Report a bug…) or `zonepad report [--since 7d] [--out <dir>]`. The zip lands in `~/Library/Logs/Zonepad/reports/` and is shown in Finder. Nothing is uploaded.
3. Unzip it and check every file. Your home folder is already `~`, emails and license-key patterns are `<redacted>`, window titles and typed text are never logged.
4. Open a new issue with the **Bug report** form and drag the zip in.

- Title: `[ZE301] short description — app`, or `[no-code] …` when there is no code.
- Include: the keys you pressed in order, expected vs actual, every time or sometimes, the error code, the `build:` line of `zonepad doctor`, macOS version, monitors, related apps.
- Never post license keys, order numbers or email addresses. One bug per issue.
- Replies are best-effort, with no deadline.
