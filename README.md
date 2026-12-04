# zonepad

<!-- support:begin — generated from support.json by scripts/gen-support.sh; edit support.json, not this block -->
[![Sponsor on GitHub](https://img.shields.io/badge/Sponsor-GitHub-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/Bruce-BC)
[![Buy me a coffee on Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-ff5e5b?logo=kofi&logoColor=white)](https://ko-fi.com/sentim2)
<!-- support:end -->

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/place-still.png">
  <img src="docs/media/place.gif" width="800" alt="zonepad, keyboard only: alt+tab shows the monitor numbers, 2 picks the second monitor, 3 its 4-way split, q the bottom-left zone, and the Editor window moves there.">
</picture>

- macOS 전용, 키보드만으로 focus된 창을 「모니터 → 프리셋 → 구역」 순서로 항상 같은 자리에 놓는 경량 수동 tiling manager
- 설계 정본: `docs/superpowers/specs/2026-12-02-zonepad-design.md`
- 로컬 설치본 build `05e5e53` — 아래 설명은 그 판 기준 현재형 · 아직 설치본에 없는 동작만 「예정」
- 구현 상태: `docs/implementation-status.md` (사람 인수 전 항목은 모두 `미인수`)
- 무료 · 후원은 선택 (spec §26) — menu 「Sponsor… / 후원…」 · `zonepad support` · 후원은 기능 · 지원 · 업데이트 약속 없는 선물 · GitHub Sponsors (`Bruce-BC`) + Ko-fi (`sentim2`) · 주소 정본 = `support.json` 1곳 (README 위 badge · 앱 menu · 설정 창 · `FUNDING.yml` 이 따라감) (`docs/MANUAL.md` 21절)

## How it works

- Each GIF is drawn offscreen from the real overlay and settings window (not a screen recording) — the keys run through the real input machine · windows are plain labelled boxes · behaviour of the installed build `05e5e53` · remake with `scripts/gen-demo.sh` (spec §28)
- The window pickers here are zonepad's own card grid (`[look] native = false`); by default the same labels sit on the real Mission Control (MANUAL §20)
- Place (top GIF): `alt+tab` → monitor `2` → 4-way split `3` → zone `q` (bottom left)

### Merge zones

- on the 4-way split hold `1`, add `w` → whole-screen preview → release both = full screen (the smallest rectangle around the keys, §16.24)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/merge-still.png">
  <img src="docs/media/merge.gif" width="800" alt="On the 4-way split, holding 1 and then w previews the whole screen; releasing both keys places the Editor window full screen.">
</picture>

### Focus

- `alt+h` · `alt+j` · `alt+k` · `alt+l` = focus the window to the west · south · north · east

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/focus-still.png">
  <img src="docs/media/focus.gif" width="800" alt="Three windows side by side; alt+h moves the focus to the Editor on the left, alt+l back to the Browser and on to the Terminal.">
</picture>

### Multi-mapping (several windows at once)

- `alt+tab` → `g` → labels `1` `2` `3` → `space` → monitor `2` → thirds `a` → zones `1` `2` `3` — each zone key gives the next window in the right-edge deck its place; after the last one all picked windows move together (`f` lands the ones placed so far, MANUAL §11.2)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/multi-still.png">
  <img src="docs/media/multi.gif" width="800" alt="alt+tab, then g opens the window picker; 1, 2 and 3 pick the Editor, the Browser and the Terminal, space ends the picking; monitor 2, thirds, and the zone keys 1, 2, 3 give the three windows of the right-edge deck their places, then all three move side by side at the same time.">
</picture>

### Window picker

- ``alt+` `` → a label (`3`) raises and focuses that window → monitor `1` → halves `2` → zone `2` (MANUAL §11.1)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/picker-still.png">
  <img src="docs/media/picker.gif" width="800" alt="alt+backtick shows every window as a labelled card; 3 picks the Terminal at the back, which comes to the front; then monitor 1, halves and zone 2 put it on the right half.">
</picture>

### Window hints

- `alt+tab` → `f` → a label = focus that window, nothing moves (MANUAL §11)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/hints-still.png">
  <img src="docs/media/hints.gif" width="800" alt="alt+tab, then f puts a small label on every window; 3 focuses the Terminal and the session ends without moving anything.">
</picture>

### Favourites

- `alt+tab` → `` ` `` = favourite 1 previewed → `tab` `tab` = the next ones → `return` places it (MANUAL §10)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/favorites-still.png">
  <img src="docs/media/favorites.gif" width="800" alt="alt+tab, then backtick previews favourite 1 (1.2.1); tab steps to favourite 2 (2.3.1w) and 3 (2.a.3); return places the Editor in the right third of monitor 2.">
</picture>

### Wildcard and the recent split

- hold `alt`: `tab` `tab` = cursor on the empty monitor → let go of `alt` → `tab` = the recent split (`⇥ tab` mark; halves on a fresh start) → `1` (MANUAL §5, §9)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/wildcard-still.png">
  <img src="docs/media/wildcard.gif" width="800" alt="Holding alt, a second tab moves the cursor to the empty monitor 2; letting go of alt opens its splits with halves marked tab; tab picks halves and 1 places the Editor on the left half.">
</picture>

### Pinned zones and swap

- a window placed by zonepad pins its zone (`⇄` on the zone screen) → placing another window there swaps the two (default; overlap or block in Settings) (MANUAL §12, §20)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/swap-still.png">
  <img src="docs/media/swap.gif" width="800" alt="The Browser sits pinned in zone 1; alt+tab, 1, 3 shows zone 1 with a swap mark; 1 puts the Editor there and the Browser takes the Editor's old place.">
</picture>

### Monitor hotswap

- on the monitor numbers hold `1` and press `2` together (within 50 ms) → `⇄` under both numbers → let both go = the two monitors trade their windows, all at once — a window on a zone keeps its zone, any other keeps its place and size in proportion; the same chord again swaps them back (MANUAL §25)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/hotswap-still.png">
  <img src="docs/media/hotswap.gif" width="800" alt="The Editor sits on the left half of monitor 1, the Browser and the Terminal on monitor 2; alt+tab, then 1 and 2 pressed together show a swap mark under both numbers; releasing them moves the Editor to the left half of monitor 2 and the Browser and the Terminal to monitor 1, all at the same time.">
</picture>

### Step back with esc

- `esc` = one screen back: zones → splits → monitor numbers → closed (MANUAL §7)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/esc-still.png">
  <img src="docs/media/esc.gif" width="800" alt="alt+tab, 1, 3 opens the zone screen; esc goes back to the splits, esc again to the monitor numbers, and a third esc closes the overlay.">
</picture>

### Custom split editor

- `alt+tab` → `1` → `t` → slot `z` → `d` `d` = three columns → `space` → `space` → `e` × 4 = first column wider → `space` saves → `1` places (MANUAL §20, ZP-46)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/split-editor-still.png">
  <img src="docs/media/split-editor.gif" width="800" alt="From the split screen, t opens the split editor; slot z, two d presses make three columns, space twice reaches the widths, e widens the first column, space saves it and 1 places the Editor in the wide first column.">
</picture>

### Monitor order

- `alt+tab` → `r` → press the monitors in the new order (`2` `1`) → saved, numbers swap (MANUAL §20, ZP-47)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/monitor-order-still.png">
  <img src="docs/media/monitor-order.gif" width="800" alt="alt+tab, then r opens the monitor order editor; pressing 2 then 1 makes the right monitor number 1, saved at once, and the numbers come back in the new order.">
</picture>

### Settings window

- `⌘,` from the zonepad menu (or `zonepad settings`) → `tab` moves → `space` toggles → `esc` closes — keyboard only (MANUAL §14)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/settings-still.png">
  <img src="docs/media/settings.gif" width="800" alt="With the zonepad menu open, cmd+comma opens the settings window; tab moves the focus down to Wildcard, space turns it off, esc closes the window. No mouse.">
</picture>

### Window modes

- Settings `⌘4` → `→` Magnet → `→` Locked — one mode for every monitor; the menu bar icon gains a magnet or a lock (MANUAL §23)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/modes-still.png">
  <img src="docs/media/modes.gif" width="800" alt="In the settings window, cmd+4 opens Window modes; the right arrow switches Normal to Magnet and then Locked, and the zonepad menu bar icon changes with it.">
</picture>

### Language

- Settings General → `⇧⇥` (Language) → `→` 한국어 — the window, menus and overlay text switch at once, no restart (MANUAL §14.1)

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/language-still.png">
  <img src="docs/media/language.gif" width="800" alt="In the settings window, shift+tab reaches Language and the right arrow picks Korean; the window switches to Korean at once.">
</picture>

## 1. 빌드

- 요구: macOS 14 이상, Swift 6 toolchain
- release 빌드: `swift build --scratch-path .build --cache-path .build/spm-cache -c release` → `.build/release/zonepad`
- 시험: `swift test --scratch-path .build --cache-path .build/spm-cache`

## 2. `.app` 묶음

- 생성: `scripts/build-app.sh` → `dist/Zonepad.app` (`--dry-run`은 서명 identity와 경로만 출력)
- 묶음 값: `CFBundleIdentifier = dev.zonepad.Zonepad` · `CFBundleExecutable = zonepad` · `LSUIElement = true` · `LSMinimumSystemVersion = 14.0`
- 서명 identity: 환경변수 `ZONEPAD_SIGN_IDENTITY` → 없으면 keychain의 `zonepad-dev` → 없으면 ad-hoc(`-`)
- ad-hoc 서명은 빌드마다 손쉬운 사용 권한 재승인이 필요
- 점검: `scripts/check-bundle.sh dist/Zonepad.app` (Info.plist 값 · 실행 권한 · `codesign --verify` · `--help` 종료 코드 · `CFBundleShortVersionString` · `CFBundleVersion` = `zonepad --version` 값 `0.1.0`)
- 묶음 안 실행 파일: 인자 없음 또는 Launch Services · Xcode 가 붙이는 인자(`-psn_*`, `-NS<Key> <값>`)만 있으면 menu bar 앱, 그 밖의 인자는 CLI client

## 3. 자체 서명 인증서 (사용자 실행)

- 설계 §7.5 개입 1에 해당
- `scripts/create-dev-certificate.sh` — `--yes` 없이는 할 일만 출력하고 아무것도 만들지 않음
- 모르는 인자는 사용법만 출력하고 종료 코드 64
- `scripts/create-dev-certificate.sh --yes` — `/usr/bin/openssl`(시스템 LibreSSL, PATH 의 OpenSSL 3 는 `security import` 가 못 읽는 PKCS#12 를 만듦)로 `CN=zonepad-dev` 키·인증서(codeSigning, 10년) 생성 후 login keychain에 `security import ... -T /usr/bin/codesign`
- 신뢰 설정 불필요: `security find-identity -p codesigning` 에 `CSSMERR_TP_NOT_TRUSTED` 로 나와도 `build-app.sh` 가 이 identity 로 서명 · 지정 요구사항은 `certificate leaf` hash 로 빌드마다 같음
- 같은 identity와 같은 bundle ID(`dev.zonepad.Zonepad`)를 유지하면 재빌드 후에도 손쉬운 사용 승인이 유지된다는 보고가 있음 — 미검증(개발자 보고만, 설계 §7.3)
- 인증서 생성 뒤 `scripts/build-app.sh`를 다시 실행해 서명 변경

## 4. 설치 (사용자 실행)

- `scripts/install-local.sh --dry-run` — 계획된 경로만 출력
- 모르는 인자(예: `--dryrun` 오타)는 아무것도 하지 않고 종료 코드 64
- `scripts/install-local.sh` — `dist/Zonepad.app` → `~/Applications/Zonepad.app` 복사, `~/.local/bin/zonepad` symlink 생성
- `~/.local/bin/zonepad` 가 symlink 가 아닌 파일 · 폴더로 이미 있으면 아무것도 바꾸지 않고 종료 코드 1 (`--dry-run` 포함) — 그 파일을 직접 옮긴 뒤 다시 실행
- 실행 중이면 먼저 `zonepad quit`
- `~/.local/bin`이 PATH에 있어야 `zonepad` 명령 사용 가능

## 5. 손쉬운 사용(Accessibility) 승인

- 필요한 권한은 손쉬운 사용 1개 (키 가로채기 포함), Screen Recording 불필요
- 순서: `~/Applications/Zonepad.app` 실행 → 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용 → Zonepad 켜기
- 권한을 끄기 전에 `zonepad quit`로 앱을 먼저 종료 (실행 중 권한을 끄면 system 입력이 멈춘다는 보고)
- 승인 후 `zonepad doctor`로 권한 · Secure Input · 단축키 충돌 확인
- 로그인 시 자동 시작: menu bar의 「Start at Login / 로그인 시 실행」을 사용자가 직접 켬 (자동 등록 없음)

## 6. menu bar 상태

- 정상: 키 가로채기 동작 중
- 권한 없음: 손쉬운 사용 미승인
- Secure Input: 암호 입력란 등으로 키 입력 차단 중
- `config error (line N)`: 설정 오류, 직전 설정으로 계속 동작
- menu 항목: 「Reload Config / config 다시 읽기」 · 「Open Config / config 열기」 · 「Start at Login / 로그인 시 실행」 · 「Pin Placed Zones / 배치 구역 고정」 · 「Quit zonepad / zonepad 종료」
- 「Pin Placed Zones / 배치 구역 고정」: check 표시 = 지금 켜짐 여부 (`[pinning] enabled` 또는 menu · CLI 로 바꾼 값) · 누르면 반대로 바꿈 · 바꾼 값은 설정 파일보다 우선하고 앱 재시작 때 설정값으로 복귀

## 7. CLI

- socket: `$ZONEPAD_SOCKET`, 없으면 사용자별 임시 폴더(`getconf DARWIN_USER_TEMP_DIR`)의 `zonepad.sock` — `$TMPDIR` 와 무관해 shell 의 CLI 와 launchd 가 띄운 앱이 같은 경로 사용
- 앱이 이미 실행 중이면 두 번째 앱은 키 가로채기 · menu bar 항목 · 권한 점검을 시작하기 전에 종료
- 키 session 중 `zonepad place` 는 animation 방식(`ghost` · `live` · `none`)과 무관하게 즉시 이동 — 미리보기 판은 session 이 계속 사용
- `zonepad --help`
- `zonepad app` — menu bar 앱 모드 시작
- `zonepad place 1.3.12 [--app <이름>]` — 키 입력과 같은 엔진으로 배치 (모니터.프리셋.구역) · 구역은 격자 글자 · 숫자 둘 다 (`2.q.1w` = `2.q.15`) · 응답은 덮는 구역 전체 (`placed 2.q.12qw`)
- `zonepad focus west|east|north|south` · `zonepad focus monitor <n>`
- `zonepad list monitors|presets|windows|favorites [--json]` — `monitors` 에 방향 (`landscape` · `portrait`) 과 `empty` 열
- `zonepad pin on|off|status|clear` — 배치 구역 고정 켜기 · 끄기 · 상태 (켜짐 여부 · 값 출처 `config` 또는 `menu/cli` · 고정 개수) · 기록 전부 지우기
- `zonepad reload` · `zonepad doctor` · `zonepad quit`
- `zonepad language en|ko|status` — 인터페이스 언어 (spec §24.5): 기본 영어 · 한국어 선택 · 메뉴 · overlay 안내 · 알림 · 설정 창이 재시작 없이 바뀜 · CLI 응답 · doctor · log 는 영어 고정 · 설정 `[general] language` · 설정 창 General 탭 · 한국어 = 설정 창 General → Language → 한국어 또는 `zonepad language ko`
- `doctor` 첫 줄: `build: <commit>` (실행 중인 bundle 의 Info.plist `ZonepadBuildCommit` · 없으면 `build: unknown`, 예: `swift run`) — app 응답 · app 미실행 때 local 출력 모두 (§16.6b) · 대안: `PlistBuddy -c 'Print :ZonepadBuildCommit' ~/Applications/Zonepad.app/Contents/Info.plist`
- `doctor` 의 v1.1 줄: `prefix → overlay: N ms` (`overlay_delay_ms` 로 늦춘 시간은 따로 표기) · `wildcard: on|off`
- 오류 코드 · 보고서 (spec §21): CLI 실패 stderr `zonepad: ZE7xx …` (종료 코드 0/1/2/64 그대로) · `doctor` 의 `last_exit:` 줄 · `zonepad report [--since 24h|7d] [--out <dir>]` = log · doctor · 설정 (가림 처리) zip, 전송 없음 · 버그 보고 순서 `docs/BUG_REPORTING.md` · 양식 `.github/ISSUE_TEMPLATE/` · CI 실패 = `[CI] build-dmg failed on <branch>` issue (`docs/MANUAL.md` 22절)

## 8. 키 흐름

- 사용 매뉴얼: `docs/MANUAL.md` (v1.1 기준, 키 표 · esc 규칙 · 최근 분할 · 와일드카드 · 고정 · CLI · 설정)
- prefix(기본 `alt+tab`) 1회 = 모니터 번호 바로 표시 · `[overlay] show_on_prefix = false` 이면 2회
- 모니터 번호 화면
  - `1`–`9` · `0` (현재 모니터) = 모니터 선택
  - `tab` · `shift+tab` = 모니터 커서 다음 · 이전 (순환) · 첫 `tab` = 빈 모니터 (`[wildcard] enabled`, 기본 켜짐, 그 번호 아래 키캡 `⇥ tab`) · 빈 모니터가 없거나 끄면 다음 번호
  - 화살표 = 그 방향 (±45°) 의 가장 가까운 모니터로 커서 (순환 없음, 없으면 경고음)
  - 커서 확정 = `return`, 또는 prefix modifier(`alt`)를 누른 채 움직였으면 `alt` 놓기
  - `` ` `` (grave) = 즐겨찾기 순환 (`[favorites] list`) · 순환 안 `tab` · `shift+tab` = 다음 · 이전 · `return` 또는 `alt` 놓기 = 배치
  - `h j k l` = 그 방향 창으로 focus, 세션 유지 · 이후 배치 대상 = 새 focus 창
  - `f` = 창 hint (`[focus_control] labels`, 기본 `12345qwertasdfgzxcvb`) · label 키 = 그 창 focus 후 종료
  - `g` = 다중 매핑 (§17.8 ZP-55, `[multi] key`) — 아래 「다중 매핑」
- 프리셋 화면: `1 2 3 q w e a s d` · `tab` = 모니터와 무관하게 가장 최근 쓴 분할 (기록이 없고 와일드카드 켜짐이면 가로형 `2` · 세로형 `s`) · 화살표 + `return` = 커서 프리셋 · 커서 없이 `return` = 그 모니터 맨 앞 창 focus
- 구역 화면: 구역 키 (누른 채 병합 · 두 구역 = 감싸는 직사각형) · `tab` · `shift+tab` · 화살표 = 커서 (고정 구역: `block` 은 건너뜀 · `swap` · `overlap` 은 `tab` · `shift+tab` 만 빈 구역 뒤에, 화살표는 방향대로 고정 구역에 바로 감) · `return` = 커서 구역에 배치
- 구역 키 = 그 프리셋 격자에 적힌 글자 (4분할 `3` 은 `1 2` / `q w` — v1.1 · 이전 `1 2 / 3 4` · 6분할 `q` 는 `1 2 3` / `q w e`, `1+w` · `q+2` = 왼쪽 2/3 · `w+3` · `2+e` = 오른쪽 2/3) · 주소 · 격자 설정에서는 숫자 `4`–`9` = `q w e a s d` 와 같은 칸
- `esc` · `delete` = 한 단계 뒤로 (구역 → 프리셋 → 모니터 번호 → 종료 · 즐겨찾기 순환 · 창 hint → 모니터 번호)
- 배치 구역 고정 (`[pinning] enabled`, 기본 켜짐 · menu · `zonepad pin`): zonepad 로 놓은 창이 그 자리에 있는 동안 그 구역을 고정 · 기록은 앱 실행 중 메모리만
  - 고정 구역에 다시 배치 = `[pinning] on_occupied` (§16.23 ZP-69 · 기기 미확인) · `zonepad pin mode swap|overlap|block|status`
  - `"swap"` (기본): 구역에 번호 + ⇄ · 옮기는 창이 그 구역 · 고정 창은 옮기는 창이 있던 자리 · 고정 창 2개 이상 또는 이전 자리가 대상과 겹치면 그 배치만 겹쳐 배치
  - `"overlap"`: 번호 + 겹침 표시 · 고정 창 위에 겹쳐 배치 · 두 고정 유지
  - `"block"`: 이전 기본 동작 — 잠금 표시 · 그 구역 키 = 경고음 · 병합 거부
  - `swap` · `overlap` 의 `tab` · 즐겨찾기 순환 = 빈 구역 먼저 · 고정 구역은 뒤
- 전체 화면 창: 전체 화면을 끝낸 뒤 배치
- 즐겨찾기 = 설정 `[favorites] list` 만 (자동 목록 없음) · 최근 분할 기록은 앱 실행 중 메모리만 · 사용 기록 파일(`usage.json` 등) 없음
- 평소 방향 focus: `alt+h/j/k/l` (§20.3 ZP-100 · 이전 판 기본 `alt+a/s/w/d`)
- 창 선택 화면 (focus-control, §17 ZP-40): 대기 중 ``alt+` `` (`[focus_control] prefix`) → 모든 모니터에 그 모니터의 창 카드 격자 (열 = ceil(sqrt(n)) · 앱 아이콘 + 창 제목 · label `[focus_control] labels`, 21번째부터 label 없음 · 흐리게) → label 키 = 그 창 raise + focus → 그 창을 대상으로 모니터 번호 화면 (tab 커서 · 빈 모니터 · 화살표 · `alt` 놓기 그대로) · 창 선택 화면 `esc` · `delete` = 종료 · 그 외 키 = 경고음
  - 창 미리보기: `CGPreflightScreenCaptureAccess()` 가 참일 때만 ScreenCaptureKit 으로 150 ms 안에 받은 것 (권한 요청 API 는 호출 안 함) · 세션 안 `` ` `` = 즐겨찾기 순환 (대기 중 ``alt+` `` 와 구분)
- 다중 매핑 (§17.8 ZP-55): 모니터 번호 화면 `g` → 같은 창 카드 화면 (다중 선택) → label 키 = 고르기 · 다시 누르면 풀기 (카드 오른쪽 위 선택 순서 `1 2 3`, 고른 카드 밝은 테두리) → `return` (0개 = 경고음 · 1개 = 일반 단일 배치) → 모니터 번호 → 프리셋 → 구역 화면 오른쪽에 고른 창 카드 묶음 (맨 위 = 지금 놓을 창, 최대 `visible_cards` 장 + `+N`) → 구역 키 (병합 · 커서 + `return` 포함) 마다 맨 위 창 배치 · 카드는 구역으로 날아감 · 다음 카드가 맨 위
  - 이번 묶음에서 채운 구역 = 어둡게 + 앱 아이콘 · 다시 누르면 경고음 · 커서 건너뜀 (`allow_same_zone = true` 이면 허용)
  - `x` (`[multi] skip_key`) = 맨 위 창 건너뛰기 · 구역이 모자라면 경고음 + 프리셋 화면 · `esc` = 프리셋 화면 (남은 묶음 유지 → 다른 분할 · 다른 모니터로 이어서) · `0` = 맨 위 창의 모니터
  - 마지막 창 배치 → 종료 + 처음 고른 창 focus · 닫히거나 최소화된 창 = 조용히 빠짐 · 전체 화면 창 = 해제 뒤 비동기 배치 (묶음은 기다리지 않음) · 묶음 중 즐겨찾기 순환 (`` ` ``) 없음 · 키를 누를 때마다 `modal_timeout_ms` 다시 시작
  - 와일드카드 빈 모니터 판정 = 아직 놓지 않은 묶음 창 전부와 그 고정 기록 제외


### 8.0 Chromium 배치 수정 (§16.21 ZP-58)

- ego lite · Brave 등 Chromium 계열 창이 구역에 정확히 놓이도록: `AXEnhancedUserInterface` 임시 끄기 · 다른 모니터는 위치 먼저 · 0.15 / 0.4 / 0.8 초 확인 후 최대 3회 보정 · 대상 창 포착 AXFocusedWindow → AXMainWindow → 맨 앞 표준 창
- 진단: `zonepad debug window` (focus 된 창의 AX 상태 · 창 제목 없음) · `[debug] placement_trace = true` → `~/Library/Logs/Zonepad/placement.log` 에 `capture` · `enhancedUI` · `step` · `correct` · `settled` / `gave-up` 줄

### 8.1 왼손 키 (§20.1 ZP-56)

- 원칙: 숫자 밖 모든 동작을 왼손 키로 끝까지 · 오른손 키 (`return` · 화살표 · `delete` · `o` · `=`) 는 같은 동작의 별칭으로 남음
- 예외 — focus 키 `h j k l` (§20.3 ZP-100 · 이전 판 기본 = 세션 `a s w d` · 전역 `alt+a s w d`): 사용자 지시로 방향 focus 만 오른손 `h j k l` 이 기본 · `a s w d` 는 세션 안 별칭
- `space` = 세션 안 확정 (`return` 과 같음: 모니터 · 프리셋 · 구역 커서 · 즐겨찾기 순환 · 다중 선택 끝) · 세션 밖 `space` 는 삼키지 않음 · 전역 단축키 · prefix 에는 안 씀
- 세션 안 방향 focus: 모니터 번호 화면 `h j k l` (서 · 남 · 북 · 동) · 별칭 `a s w d` (§20.3)
  - 별칭 비켜섬: 사용자가 모니터 번호 화면에 적은 키 (`session_focus` · `multi` · `order` · `notice` · `unlock` · `confirm` · prefix 키) 와 겹치는 별칭은 그 방향만 꺼짐 + 경고 · 적은 값이 이김 · prefix 글자 (`prefix = "alt+a"`) 면 그 키 = prefix 반복
- 평소 방향 focus 기본값: `alt+h` `alt+j` `alt+k` `alt+l` · 별칭 없음 (설정 파일에 `[focus]` 표를 직접 적었으면 그 값 유지 · 예전 `alt+a s w d` 도 그대로)
- 특수 문자 주의: `alt+h` (˙) · `alt+j` (∆) · `alt+k` (˚) · `alt+l` (¬) 등 `alt`+글자 chord 는 macOS 특수 문자 입력 자리 → 켜 두면 그 문자 입력 불가 (`å ß ∑ ∂` 는 다시 입력됨) · 설정 창 Keys 탭에서 그 칸 `x` 로 끄거나 `[focus]` 표에서 `ctrl+alt+…` 로 바꿈 · `zonepad doctor` 충돌 목록 아래 `warning: alt+letter chords …` 한 줄
- 모니터 순서 편집 `r` (별칭 `o`) · 분할 편집기 `t` (별칭 `=`) — 두 편집기 (spec §16.17 · §16.18, `docs/MANUAL.md` 20절)

| 화면 | 동작 | 왼손 키 (기본) | 별칭 |
|---|---|---|---|
| 평소 | prefix · 창 선택 화면 | `alt+tab` · ``alt+` `` | — |
| 평소 | 방향 focus | `alt+h j k l` (§20.3) | `[focus]` 설정 |
| 모니터 번호 | 확정 | 숫자 · `alt` 놓기 · `space` | `return` |
| 모니터 번호 | 커서 | `tab` · `shift+tab` | 화살표 |
| 모니터 번호 | 세션 안 방향 focus | `h j k l` (§20.3) | `a s w d` |
| 모니터 번호 | 즐겨찾기 · 창 hint · 다중 매핑 | `` ` `` · `f` · `g` | — |
| 모니터 번호 | 모니터 순서 편집 | `r` | `o` |
| 프리셋 | 프리셋 · 최근 분할 | `1 2 3 q w e a s d` · `tab` | — |
| 프리셋 | 커서 확정 | `space` | `return` |
| 프리셋 | 분할 편집기 | `t` | `=` |
| 구역 | 구역 · 다중 건너뛰기 | 격자 글자 · `x` | — |
| 구역 | 커서 · 커서 자리 배치 | `tab` · `shift+tab` · `space` | 화살표 · `return` |
| 창 선택 | 창 고르기 · 다중 선택 끝 | label · `space` | — · `return` |
| 모든 화면 | 한 단계 뒤로 | `esc` | `delete` |

- 설정 `[keys]` (기본값)

```toml
[keys]
confirm = "space"                       # 세션 안 확정
multi = "g"                             # 모니터 번호 화면 다중 매핑 (옛 이름 [multi] key 도 읽음 · 둘 다 적으면 [keys] 우선 + 경고)
order = "r"                             # 모니터 번호 화면 순서 편집
split_editor = "t"                      # 프리셋 화면 분할 편집기
session_focus = ["h", "j", "k", "l"]    # 서 · 남 · 북 · 동 (§20.3 · 별칭 a s w d)
notice = "b"                            # 모니터 번호 화면에서 떠 있는 알림 (ZE901) 에 답 → return = 보고서 · x = 닫기 · esc = 뒤로
```

- 검증: 같은 화면 (모니터 번호 · 프리셋 · 구역 · 창 선택) 안에서 한 키가 두 동작 = 설정 오류 (줄 번호) · 별칭 · 고정 키 (숫자 · `tab` · 화살표 · `` ` `` · `f` · 구역 글자 · label · `[multi] skip_key` · prefix 키) 포함 · 같은 동작끼리 (예: `confirm = "return"`) 는 허용
- 분할 편집기 · 순서 편집기 안의 키 (`w a s d` · `q e` · `x` · `z` · `c`) 는 `docs/MANUAL.md` 20절

## 9. 설정 `~/.config/zonepad/config.toml`

- 저장 시 자동 반영(파일 시스템 변경 알림, 주기 조회 없음 — 파일 · `~/.config/zonepad` 가 아직 없으면 가장 가까운 상위 폴더를 감시하다 생기면 반영), 오류 시 직전 설정 유지 + 줄 번호 알림
- `~/.config` 가 없으면 `~` 를 감시하다 `~/.config` · `~/.config/zonepad` · `config.toml` 이 생기는 대로 따라감
- 제자리 저장은 마지막 쓰기 뒤 약 75 ms 기다렸다 읽음(반쯤 쓴 파일 미적용) · symlink 대상 변경(`ln -sf`) · 상위 폴더 이름 변경도 감지
- session 중 바뀐 설정(overlay 모양 · animation 포함)은 session 이 끝난 뒤 적용
- 파일이 있는데 `[focus]` 표가 없으면 방향 focus chord 비활성
- 기본값은 아래와 같음

```toml
prefix = "alt+tab"
modal_timeout_ms = 3000
merge_release_grace_ms = 80
overlay_delay_ms = 0
gap = 1
cursor_follows_focus = false
reserved = ["ctrl+a", "ctrl+space", "ctrl+alt+space", "cmd+space", "alt+space"]

[focus]
west = "alt+h"
south = "alt+j"
north = "alt+k"
east = "alt+l"

[monitors]
order = "left-to-right"      # 또는 display UUID 배열

[overlay]
show_on_prefix = true        # false = prefix 2회 눌러야 번호 표시
dim = 0.25
label_white = 0.92
label_alpha = 0.85           # 숫자 투명도 0.3–1
outline_width = 0.5          # 숫자 테두리, 글자 크기의 % (0 = 없음, 0–10)

[animation]
mode = "ghost"               # ghost · live · none
duration_ms = 250

[favorites]
list = []                    # 예: ["1.3.12", "2.q.12"] · 중복 제거 · 최대 9개

[pinning]
enabled = true
on_occupied = "swap"         # swap · overlap · block (§16.23)

[focus_control]
labels = "12345qwertasdfgzxcvb"   # 1–20개 · 중복 없음
prefix = "alt+grave"               # 창 선택 화면 · prefix · [focus] 와 같은 조합 = 설정 오류

[wildcard]
enabled = true

[multi]
enabled = true
key = "g"                    # 모니터 번호 화면에서 다중 선택 · 숫자 · tab · 화살표 · ` · f · o · return · esc · delete · prefix 키 · 직접 적은 [keys] session_focus 키와 겹치면 설정 오류 · session_focus 를 안 적었을 때의 기본 h j k l · 별칭 a s w d 와 겹치면 그 방향만 비켜섬 + 경고
skip_key = "x"               # 구역 화면에서 맨 위 창 건너뛰기 · 구역 글자 1 2 3 q w e a s d 4–9 · tab · 화살표 · return · esc · delete 와 겹치면 설정 오류
allow_same_zone = false
visible_cards = 5            # 오른쪽 묶음에 보이는 카드 수 1–8

[look]
native = true                # 창 선택 화면 = 실제 Mission Control 위 label (§20.2 단계 A) · false = 항상 zonepad 카드 격자

[placement]
target_fullscreen = "exit"   # 전체 화면 앱이 떠 있는 모니터로 매핑 = 그 앱을 전체 화면에서 빼낸 뒤 배치 (§16.22) · "refuse" = 거절 · 그 밖의 값 = 설정 오류

[debug]
placement_trace = false      # true = ~/Library/Logs/Zonepad/placement.log (창 제목 없음)

[presets.q]
name = "sixths"
grid = ["123",
        "qwe"]

[presets.w]
name = "main-left"
grid = ["1 1 2",
        "1 1 3"]
```

- `merge_release_grace_ms`: 손가락을 한꺼번에 뗄 때의 순서 차이 보정
- `reserved`: `doctor`가 prefix · `[focus]` 키와 대조
- 격자 글자: `1 2 3 q w e a s d` (= 칸 1–9) · 숫자 `4`–`9` 도 같은 칸 · 공백 없는 줄 `"123"` 은 한 글자 = 한 칸
- 격자 검증: 각 구역의 칸이 직사각형이 아니거나 읽을 수 없는 격자 = 그 프리셋만 제거 (경고)
- 한 격자에 같은 칸을 두 글자로 (예: `4` 와 `q`) 쓰면 설정 오류 (줄 번호) — 직전 설정 유지
- 6분할 즐겨찾기가 있고 격자가 기본값이면 경고 `favorites: q zones follow 123/qwe since v1.1` (자동 변환 없음)
- 선택 항목 `cols` · `rows`: 열 · 행 비율 (생략 시 균등)
- prefix 문법: `modifier+키` chord만
- prefix · `[focus]` chord 는 `ctrl` · `alt` · `cmd` 중 하나 이상 필요 — `shift+a` 처럼 shift 만 쓰면 일반 입력을 가로채므로 설정 오류(줄 번호)
- `modal_timeout_ms` 는 1 이상 — 0 이하는 설정 오류(줄 번호)
- `doctor` 충돌 목록: prefix · `[focus]` 끼리 같은 chord(예: `west` = `east`)도 포함

## 10. animation 방식

- `ghost`: 반투명 판이 목표 구역으로 spring 이동, 실제 창은 끝에 한 번 이동 (기본값 제안)
  - 구역 선택 중의 미리보기 판과 같은 판 — 손가락을 떼면 판이 있는 자리에서 출발, 이미 목표에 있으면 창만 즉시 이동 후 판 fade
- `live`: 실제 창을 주사율에 맞춰 조금씩 이동, 미리보기 판은 fade
- `none`: 즉시 이동, 전체 흐름이 animation 없이 동작 — 미리보기 판은 spring 없이 표시, 배치 때 즉시 숨김
- macOS 「동작 줄이기」: 창 이동은 `none`, overlay 는 fade 만
- `overlay_delay_ms` 안에 입력이 끝나면 overlay · 미리보기 판 없이 창 animation 만
- animation 중 다음 prefix · focus · CLI 요청은 기다리지 않음 — 진행 중 animation 을 최종 상태로 즉시 끝내고 처리
- 기본값은 Ghostty · VS Code · Brave에서 `ghost`와 `live`를 비교한 뒤 사용자가 결정 (설계 §5.10)

## 11. yabai · skhd 제거 (설계 §16.1)

- 이 Mac 에서 executor 가 수행 완료: 서비스 등록 해제 · Homebrew 삭제 · 설정 파일 백업 후 삭제 (백업 `~/.config/zonepad/backup/yabai-skhd-20261202/`)
- 사용자 수행 (root 비밀번호 · Recovery 필요, agent 가 대신하지 않음)
  - `sudo rm /private/etc/sudoers.d/yabai`
  - `sudo rm -rf /Library/ScriptingAdditions/yabai.osax`
  - `sudo nvram -d boot-args`
  - 시스템 설정 → 손쉬운 사용 목록에서 yabai · skhd 항목 삭제
  - Recovery 에서 `csrutil enable` (SIP 원복)

## 12. 인수 시험 — 실행 경로 3개 (설계 §8.1)

- [ ] 1. 배치: prefix → 모니터 번호 → 프리셋 → 구역으로 focus된 창이 3개 모니터의 지정 구역에 놓임
  - [ ] 4분할 1+2 허용
  - [ ] 4분할 1+q 허용 (§16.24 `1 2 / q w` · 이전 1+3)
  - [ ] 4분할 1+w = 전체 (감싸는 직사각형, 이전 1+4) · q+w = 아래 절반
  - [ ] 6분할 `1+w` = 왼쪽 2/3 · `w+3` = 오른쪽 2/3
- [ ] 2. 관찰: prefix 1회로 3개 모니터에 번호 표시 (`show_on_prefix = false` 이면 2회)
  - [ ] 이어서 번호를 누르면 1번 경로로 연결
  - [ ] `esc`로 취소
  - [ ] 무입력(timeout)으로 취소
- [ ] 3. yabai 없는 운용: yabai · skhd 제거 상태에서 방향 focus와 배치만으로 창 전환 · 이동
  - [ ] 재로그인 후 자동 시작 (Start at login을 켠 경우)
- 판정: 자동 시험과 별도로 사용자가 직접 확인한 뒤에만 완료

### 12.1 추가 기기 확인 (사람)

- [ ] prefix `alt+tab` 2회 입력(alt 를 떼었다 다시 누르는 경우 포함)이 Claude desktop Quick Entry 단축키 「alt 두 번 tap」을 함께 띄우지 않는지 — 겹치면 `prefix` 변경
- [ ] 다른 앱 창으로 focus 이동(`alt+h/j/k/l` · 프리셋 단계 `enter`) 시 그 앱이 실제로 앞으로 오는지
- [ ] `~/.local/bin/zonepad` symlink 를 인자 없이 실행했을 때 help 출력인지 앱 모드인지 확인
- [ ] 모니터 번호 화면에서 `alt` 를 누른 채 `tab` 으로 커서를 옮기고 `alt` 를 놓으면 그 모니터의 프리셋 화면이 뜨는지 (flagsChanged 경로)
- [ ] menu bar 「Pin Placed Zones / 배치 구역 고정」 check 표시와 `zonepad pin status` 가 같은지
- [ ] 미리보기 판이 구역 번호 · 경계선을 가리지 않는지, 판 → 창 이동이 이어져 보이는지 (`ghost` · `live`)

## 13. 알려진 한계

- Secure Input(암호 입력란 등) 동안 키 가로채기가 막힘 — menu bar에 표시
- 손쉬운 사용 권한을 끄기 전에 앱을 먼저 종료
- `alt+tab`은 AltTab · AeroSpace의 기본값 — 설치하면 `prefix` 변경 필요
- 키 timestamp 단위(mach tick 또는 nanosecond) 확인은 첫 실행 때 자동 보정
- 다른 앱 창으로의 focus 이동: AX `kAXFrontmostAttribute` 설정 + raise, `NSRunningApplication.activate()` 는 보조 — 그래도 앱이 올라오지 않으면 보고
- 로그인 시 자동 시작 · 실제 menu bar 표시 · 권한 상실 시 해제 동작은 앱 실행 전이라 미검증

<!-- copyright:begin — generated from support.json by scripts/gen-support.sh; edit support.json, not this block -->
Copyright © 2026 Bruce Kang (https://github.com/Bruce-BC). All rights reserved.
<!-- copyright:end -->
