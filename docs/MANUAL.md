# zonepad 사용 매뉴얼 — v1.1

- 대상 판: branch `v1` · 로컬 설치본 build `e806bad` (Release 미배포 · GitHub Release 는 `v0.1.0-prototype` 뿐)
- 목적: 마우스 없이 키보드만으로 focus 된 창을 「모니터 → 프리셋 → 구역」 순서로 항상 같은 자리에 놓는 macOS 수동 tiling 도구
- 환경: macOS 14 이상 · Apple Silicon / Intel · 모니터 여러 대 지원
- 범위: 설치본 `dd8ab13` 에 들어 있는 동작은 현재형 · 그 뒤 commit 에 들어갔거나 아직 구현 전인 동작은 「예정」 표시 · 20–23절 = v1.1 에서 더해진 기능 (설치본에 있음) · 21절 후원 링크 2개 (Task 6d) = 예정 (다음 설치)
- 설치본 build commit 확인: 1.2절

---

## 1. 설치

### 1.1 설치 script (권장 — 경고 없음)

```sh
curl -fsSL <install.sh 주소> | bash
```

- `<install.sh 주소>` = 배포 사이트가 공개하는 `install.sh` 주소 (공개 위치 미정 · 확정되면 이 줄을 갱신)
- 하는 일: `Zonepad.zip` 을 curl 로 받음 → SHA-256 확인 → `Zonepad.app` 을 `/Applications` (쓸 수 없으면 `~/Applications`) 에 교체 → 실행
- curl 로 받은 파일은 quarantine 표시가 붙지 않아 Gatekeeper 경고가 없음 · 보안 설정을 건드리지 않음
- 실패하면 아무것도 바꾸지 않음 · 체크섬이 맞지 않으면 중단
- 다시 실행 = 업데이트 (실행 중인 Zonepad 는 종료한 뒤 교체)
- 옵션: `--url <zip 주소>` · `--sha256 <hex>` · `--dest <폴더>` · `--dry-run` (계획만 출력) · `--no-open`
- 설치 뒤 `Zonepad.app` 실행 → 손쉬운 사용 승인 (2절)

### 1.1.1 dmg (브라우저로 받은 경우 — 경고 있음)

1. GitHub Release 의 `Zonepad-<version>.dmg` 내려받기 (프로토타입 `v0.1.0-prototype`: `Zonepad-0.1.0-<commit>.dmg` · v1.1 기능 없음)
2. dmg 를 열고 `Zonepad.app` 을 `Applications` 로 끌어 놓기
3. `Zonepad.app` 실행 → 「열 수 없음」 차단 창이 뜨면 「완료」
4. 시스템 설정 → 개인정보 보호 및 보안 → 아래쪽 보안 항목의 「그래도 열기」 클릭
5. 확인 창에서 「그래도 열기」 → 암호 또는 Touch ID 인증
6. 손쉬운 사용 승인 (2절)

- 브라우저 · AirDrop · 메시지로 받은 파일은 quarantine 표시가 붙어 이 절차가 필요 · 새 판을 받을 때마다 반복 예상
- 경고 없이 설치하려면 설치 script (1.1) 사용
- 임시(ad-hoc) 서명 CI dmg 는 설치할 때마다 손쉬운 사용 재승인 필요 · `zonepad-dev` 인증서 secret 이 설정된 CI 빌드는 승인 유지
- push 마다 CI 가 dmg · zip · checksum 을 만들어 artifact `Zonepad-dmg-<sha>` 로 올림 (원격 저장소 연결 뒤)

### 1.2 소스에서 빌드 (권장 — 권한이 빌드 사이에 유지됨 · v1.1 은 이 방법으로만)

```sh
scripts/create-dev-certificate.sh --yes   # 처음 한 번: 개발용 서명 인증서 zonepad-dev
scripts/build-app.sh                      # dist/Zonepad.app
scripts/install-local.sh                  # ~/Applications/Zonepad.app + ~/.local/bin/zonepad
open ~/Applications/Zonepad.app
```

- `zonepad-dev` 인증서로 서명하면 다시 빌드 · 설치해도 손쉬운 사용 승인이 유지됨
- 설치본이 임시 서명이면 `install-local.sh` 가 경고를 출력
- 설치본의 build commit 확인: `/usr/libexec/PlistBuddy -c 'Print :ZonepadBuildCommit' ~/Applications/Zonepad.app/Contents/Info.plist` · 또는 `zonepad doctor` 첫 줄 `build: <commit>`
- push 전 검사: `scripts/check-type-time.sh` (식 하나의 type-check 가 300 ms 를 넘으면 실패 · CI 도 `swift test` 앞에서 실행, spec §25.9) → `swift test` → `swift build -c release`
- README 시연 GIF 다시 만들기: `scripts/gen-demo.sh` → `docs/media/<이름>.gif` + 첫 프레임 `<이름>-still.png` (가로 800 px · 12 fps · 반복 · 파일당 2 MB 이하 검사) · 실제 overlay · 설정 창을 화면 밖에서 그림 — 화면 녹화 · 권한 · 사용자 조작 없음 · 로그인한 세션에서 실행 · 결과 파일을 commit · 장면의 키 · overlay 모양 · 설정 창이 바뀐 commit 에서 같이 실행 · CI 는 GIF 를 만들지 않음 (일반 `swift test` 의 `DemoGIFTests` 가 장면 키가 지금 키 표 · 기본 분할로 그 구역에 닿는지 확인, 어긋나면 실패, spec §28)
  - 장면 16개 (README 「How it works」 기능 순서): `place` 배치 · `merge` 병합 · `focus` 방향 focus · `multi` 다중 매핑 (11.2절) · `picker` 창 선택 화면 (11.1절) · `hints` 창 hint (11절) · `favorites` 즐겨찾기 순환 (10절) · `wildcard` 빈 모니터 + 최근 분할 (5 · 9절) · `swap` 고정 구역 맞바꿈 (12 · 20절) · `hotswap` 모니터 hotswap (25절) · `esc` 한 단계 뒤로 (7절) · `split-editor` 분할 편집기 · `monitor-order` 모니터 순서 편집기 (20절) · `settings` 설정 창 · `modes` 창 모드 + menu bar 아이콘 (23절) · `language` 언어 (14.1절)
  - 장면 정본: `Tests/ZonepadKitTests/Demo/DemoScenes.swift` (`DemoScene.tour`) · `SettingsDemo.swift` (`SettingsDemo.scripts`) · 이름 목록은 `scripts/gen-demo.sh` 의 `NAMES` 와 같게 유지
  - 창 선택 장면 (`multi` · `picker`) = zonepad 자체 카드 격자 (`[look] native = false`) · 실제 Mission Control 은 화면 밖에서 그릴 수 없음 · 카드 아이콘 = 글자 타일 · 미리보기 = 창 상자 그림 (실제 앱 아이콘 · 화면 내용 없음)
  - 일부만 다시 만들기: `ZONEPAD_WRITE_DEMO=1 ZONEPAD_DEMO_ONLY=multi,picker swift test --filter DemoGIFTests/testWriteDemoGIFs` (크기 검사는 `scripts/gen-demo.sh` 전체 실행에서)

## 2. 권한 — 손쉬운 사용

- 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용 → `Zonepad` 켜기
- 확인: `zonepad doctor` → `Accessibility: trusted` · `event tap: running`
- 권한이 없으면 키 가로채기를 멈추고 menu bar 아이콘에 「권한 없음」 표시
- 화면 기록 권한 불필요

## 3. 기본 흐름

```
alt+tab ──▶ 모니터 번호 ──번호──▶ 프리셋 화면 ──프리셋 키──▶ 구역 화면 ──구역 키──▶ 배치
             └─tab (빈 모니터) · alt 놓기─┘        └─tab (최근 분할)─┘
```

1. `alt+tab` (prefix) 한 번 → 모든 모니터에 번호가 바로 표시
2. 모니터 번호 `1` `2` `3` … → 그 모니터의 프리셋 화면 · `0` = 지금 창이 있는 모니터
3. 프리셋 키 `1 2 3 q w e a s d` → 구역 화면
4. 구역 키 → 손가락을 모두 떼면 배치

- 예: `alt+tab` → `2` → `3` → `1` = 2번 모니터를 4분할한 왼쪽 위에 배치
- 가장 짧은 경로 (와일드카드, 9절): `alt` 를 누른 채 `tab` `tab` → `alt` 놓기 → `tab` → `1` = 빈 모니터의 최근 분할 1번 구역
- 화면에 아무 입력이 없으면 3초 (`modal_timeout_ms`) 뒤 자동 종료
- prefix 를 두 번 눌러야 번호가 뜨게 하려면 설정 `[overlay] show_on_prefix = false`
- 반응 시간: `zonepad doctor` 의 `prefix → overlay: N ms` (마지막 prefix 의 키 입력 → 첫 화면 표시)

## 4. 키 표

| 화면 | 키 | 동작 |
|---|---|---|
| 평소 | `alt+tab` | 세션 시작, 모니터 번호 표시 |
| 평소 | `alt+h` `alt+j` `alt+k` `alt+l` | 서 · 남 · 북 · 동 방향 창으로 focus (기본값 · 이전 판 기본 = `alt+a s w d`) |
| 평소 | ``alt+` `` | 창 선택 화면 (11.1절) |
| 모니터 번호 | `1`–`9` · `0` | 모니터 선택 (`0` = 현재 모니터) |
| 모니터 번호 | `tab` · `shift+tab` | 모니터 커서 다음 · 이전 번호 (끝에서 처음으로 순환) · 첫 `tab` = 빈 모니터 (9절) |
| 모니터 번호 | `←` `→` `↑` `↓` | 그 방향 (±45°) 의 가장 가까운 모니터로 커서 · 없으면 경고음 (순환 없음) |
| 모니터 번호 | `return` | 커서 모니터 확정 |
| 모니터 번호 | `alt` 놓기 | `alt` 를 누른 채 커서를 옮겼으면 확정 |
| 모니터 번호 | `` ` `` (grave) · ``shift+` `` | 즐겨찾기 순환 시작 — grave = 첫 항목 · shift = 마지막 항목 (10절) |
| 모니터 번호 | `h` `j` `k` `l` · 별칭 `a` `s` `w` `d` | 그 방향 창으로 focus, 세션 유지 (11절) |
| 모니터 번호 | `f` | 창 hint (11절) |
| 모니터 번호 | `g` | 다중 매핑 (11.2절) |
| 프리셋 | `1 2 3 q w e a s d` | 프리셋 선택 |
| 프리셋 | `tab` | 가장 최근 쓴 프리셋 선택 (모니터 무관, 5절) · 예정 (Task 3k, 설치본 `e806bad` 에 없음): 화살표 커서가 보이면 커서의 프리셋 |
| 프리셋 | `←` `→` `↑` `↓` | 프리셋 커서 이동 (`1 2 3 / q w e / a s d` 배열) |
| 프리셋 | `return` | 설치본 `e806bad`: 커서가 있으면 그 프리셋 · 없으면 그 모니터의 맨 앞 창으로 focus 만 이동 (배치 없음) · 예정 (Task 3k): `tab` 과 같음 — 커서의 프리셋 · 커서가 없으면 최근 분할 · 둘 다 없으면 경고음 · 세션 계속 (모니터 focus 는 `alt+h j k l` · `zonepad focus monitor N`) |
| 구역 | 구역 키 | 구역 선택 · 누른 채 다른 키를 더하면 병합 (6절) |
| 구역 | `tab` · `shift+tab` · 화살표 | 구역 커서 (미리보기 판) 이동 · 고정 구역 건너뜀 |
| 구역 | `return` | 커서 구역에 배치 |
| 모든 화면 | `esc` · `delete` | 한 단계 뒤로 (7절) |

- 키는 물리 위치 기준 — 한글 입력 상태에서도 같은 키로 동작
- 예정 (Task 3k, 설치본 `e806bad` 에 없음): 숫자 패드 Enter (노트북 `fn+return`) = 세션 안 모든 화면에서 `return` 과 같음
- 커서 표시: 커서 모니터 번호에 둥근 링 · 그 모니터는 밝게 · 나머지 모니터는 더 어둡게 · 링은 첫 `tab` · 화살표에서 나타남
- 숫자 · label: 얇고 부드러운 검은 테두리 (`[overlay] outline_width`) · 약간 투명한 흰색 (`[overlay] label_alpha`)

## 5. 최근 분할 — 프리셋 화면의 `tab`

- 모니터 번호를 고르면 프리셋 화면에서 (모니터와 무관하게) 가장 최근에 쓴 프리셋 칸이 둥근 테두리로 강조되고 칸 아래에 키캡 `⇥ tab` 표시
- `tab` = 그 프리셋 선택 → 바로 구역 화면
- 예정 (Task 3k): `return` · `space` · 숫자 패드 Enter 도 `tab` 과 같음 · 화살표로 커서를 옮겼으면 넷 다 커서의 프리셋
- 기록 = 키보드 · CLI · 즐겨찾기로 배치한 마지막 프리셋
- 기록이 없을 때: 와일드카드 켜짐 (기본) = 모니터 방향 기본값 (가로형 `2` 좌우 · 세로형 `s` 위아래) · 와일드카드 꺼짐 = 강조 없음, `tab` = 경고음
- 프리셋 화면 화살표: 첫 화살표 = 최근 분할 칸 (없으면 `1`) 에 커서 · 없는 프리셋 건너뜀 · 가장자리 경고음
- 기록은 앱이 켜져 있는 동안만 · 앱을 다시 켜면 비어 있음 · 횟수는 세지 않음

## 6. 구역 병합

- 첫 번째로 누른 구역 키가 기준 · 그 키를 누른 채 다른 키를 누르면 합친 모양이 미리보기로 보이고, 떼면 풀림
- 모든 손가락을 뗀 순간의 모양으로 배치
- 설치본 `e806bad`: 기준 키를 떼는 순간 모양이 정해지고 그 뒤 누른 키는 무시
- 예정 (Task 3k, 설치본에 없음): 기준 키를 뗄 때 다른 구역 키가 눌려 있으면 그중 먼저 누른 키가 새 기준 · 뗀 키는 모양에서 빠짐 · 이어서 누르는 키는 새 기준과 합쳐 미리보기 · 기준 키만 남아 떼면 배치 (`merge_release_grace_ms` 안에 뗀 키 포함)
  - 예: 4분할 `1↓ 2↓ 1↑ w↓` = `2+w` 오른쪽 절반 미리보기 → `w` · `2` 를 떼면 그 자리 · `1↓ 2↓` 뒤 거의 함께 떼면 그대로 `1+2` 위 절반
- 두 구역 이상을 누르면 그 구역들을 감싸는 가장 작은 직사각형으로 병합 (대각선도 허용)
- 감싸는 직사각형에 고정 구역 (12절) 이 들어가면 거부 (경고음)
- 구역 키 = 그 프리셋 격자에 적힌 글자 · 구역 화면의 번호 · 고정 표시 · 커서 순서 = 격자 읽는 순서 (위 → 아래, 왼 → 오른)

| 프리셋 | 배열 | 예 |
|---|---|---|
| `3` 4분할 | `1 2 / q w` (v1.1 · 이전 `1 2 / 3 4`) | `1+2` = 위 절반 · `q+w` = 아래 절반 · `1+q` = 왼쪽 절반 · `2+w` = 오른쪽 절반 · `1+w` · `2+q` = 전체 |
| `q` 6분할 | `1 2 3 / q w e` | `1+w` · `q+2` = 왼쪽 2/3 · `w+3` · `2+e` = 오른쪽 2/3 · `1+e` · `q+3` = 전체 · `1+3` = 위 줄 · `q+e` = 아래 줄 · `1+q` = 왼쪽 1/3 |

- 6분할에서 숫자 `4`–`6` 은 구역 키 아님 (격자에 적힌 글자만)
- 4분할 `1 2 / q w`: 구역 화면에서 `3` · `4` = 경고음 (없는 구역) · 6분할과 같은 손 모양 (위 줄 숫자 · 아래 줄 `q w`)
  - 예전 주소 (`2.3.24` 처럼 4분할에 숫자 `3` · `4`) 는 새 글자로 (`2.3.2w`) — `3` → `q` · `4` → `w`
  - 즐겨찾기에 예전 주소가 있으면 설정을 읽을 때 경고 한 줄 (`favorites: preset 3 zones follow 12/qw since v1.1 — 3 → q, 4 → w`) · 자동 변환 없음
  - 설정 창에서 즐겨찾기를 추가 · 이동 · 삭제해도 손대지 않은 항목은 파일에 적힌 그대로 다시 씀 (예전 숫자 · 6분할 예전 주소 포함) · 고친 항목만 새 표기
  - 경고는 `layouts.toml` 의 분할까지 합친 뒤 판단 — `layouts.toml` 이 preset 3 을 `12/34` 로 두면 경고 없음
  - `zonepad place` · 설정 창 즐겨찾기 입력에서 예전 주소 = 배치 · 저장 거절 + 새 표기 안내 (`zone 4 is now w (try 2.3.w)`) — 다른 칸에 조용히 놓지 않음
  - 예전 키를 계속 쓰려면 `config.toml` 에 `[presets.3]` `grid = ["12", "34"]` 한 줄 → 그 격자 그대로 (숫자 `3` · `4` 가 예전 자리)
- 6분할 직후: 프리셋으로 누른 `q` 를 떼는 것은 구역 입력 아님 (구역 `q` 는 새로 누를 때만)

## 7. `esc` · `delete` — 한 단계 뒤로

| 지금 화면 | 누르면 |
|---|---|
| 구역 | 프리셋 화면 (누르던 병합 · 커서 · 미리보기 판은 버림) |
| 프리셋 | 모니터 번호 화면 |
| 즐겨찾기 순환 | 모니터 번호 화면 (배치 없음) |
| 창 hint | 모니터 번호 화면 |
| 모니터 번호 | 종료 |

- 이전 단계로 가면 모니터 · 프리셋 · 구역 커서 모두 초기화
- 바로 그만두기: `esc` 를 여러 번, 또는 3초 기다리기

## 8. 기본 프리셋

| 키 | 이름 | 배열 |
|---|---|---|
| `1` | single | 전체 |
| `2` | halves | 좌 · 우 |
| `3` | quarters | 2×2 |
| `q` | sixths | `1 2 3 / q w e` |
| `w` | main-left | `1 1 2 / 1 1 3` (왼쪽 큰 칸 + 오른쪽 2칸) |
| `e` | main-top | `1 1 / 1 1 / 2 3` (위 큰 칸 + 아래 2칸) |
| `a` | thirds | 세로 3등분 |
| `s` | rows-2 | 가로 2등분 |
| `d` | rows-3 | 가로 3등분 |

- 설정 `[presets.<키>]` 로 바꾸기 (14절)

## 9. 와일드카드 — 빈 모니터와 모니터 커서

- 기본 켜짐 · 끄기 `[wildcard] enabled = false`
- 모니터 번호 화면의 첫 `tab` = 커서가 빈 모니터로 · 그 번호 아래 키캡 `⇥ tab` 미리 표시
- 빈 모니터 기준: 옮길 창을 뺀 다른 창 · 고정 구역이 모니터 사용 영역의 10 % 넘게 겹치지 않은 모니터
- 빈 모니터가 여럿이면 옮길 창이 없는 모니터 → 번호 작은 순
- 빈 모니터가 없거나 와일드카드를 끄면 키캡 없음 · 첫 `tab` 도 다음 번호
- 커서 확정: `return` · `alt` 를 누른 채 움직였으면 `alt` 놓기 · 움직이지 않았으면 `alt` 를 놓아도 그대로
- `zonepad list monitors` 에 방향 (`landscape` · `portrait`) 과 `empty` 열 · `zonepad doctor` 에 `wildcard: on|off`

## 10. 즐겨찾기 순환

- 모니터 번호 화면에서 `` ` `` (grave, `1` 왼쪽 키) → `[favorites] list` 1번 미리보기 · ``shift+` `` = 마지막부터
- 미리보기: 대상 모니터의 구역 화면 + 해당 구역 강조 + 미리보기 판 + 이름표 `★n 1.3.12`
- 순환 안에서 `tab` = 다음 · `shift+tab` = 이전 (끝에서 처음으로)
- 확정: `return` · `alt` 를 누른 채 grave 를 눌렀으면 `alt` 놓기 (cmd+tab 방식)
- 숫자 키 = 순환을 버리고 그 모니터의 프리셋 화면 · `esc` = 모니터 번호 화면
- `alt` 를 누르고 있는 동안은 시간 초과 없음
- 목록: 설정 순서 · 중복 제거 · 최대 9개 · 지금 모니터 수 · 프리셋으로 풀 수 없는 주소와 고정 구역을 덮는 주소는 제외 · 목록이 비면 grave = 경고음
- 확인: `zonepad list favorites`

## 11. 세션 안 focus · 창 hint

- 모니터 번호 화면의 `h j k l` (별칭 `a s w d`) = 그 방향 창으로 focus, 세션 유지 · 이후 번호 · 프리셋 · 구역으로 배치하는 대상 = 새 focus 창 · 모니터 커서 링은 사라짐
- 화살표는 focus 가 아니라 모니터 커서 (9절)
- `f` = 보이는 창마다 가운데에 label 표시 (앞 창부터) · label 키 = 그 창 focus 후 세션 종료 · 없는 label = 경고음 · `esc` = 모니터 번호 화면
- label 키 집합: 설정 `[focus_control] labels` (기본 `12345qwertasdfgzxcvb`, 최대 20개 · 21번째 창부터 label 없음)

### 11.1 창 선택 화면 (focus-control, §17 ZP-40)

- 대기 중 ``alt+` `` → 모든 모니터에 그 모니터의 창 카드 격자 (앱 아이콘 + 창 제목 · 카드 위 label `12345qwertasdfgzxcvb`, 한영 무관 · 21번째 창부터 label 없음, 흐리게) → label 키 = 그 창 최상단 + focus → 그 창을 대상으로 모니터 번호 화면 → 프리셋 → 구역
- 창 선택 화면 `esc` · `delete` = 종료 · 그 외 키 = 경고음 · 모니터 번호 화면 `esc` = 종료 (focus 는 고른 창에 유지)
- 단축키 변경: `[focus_control] prefix` (기본 `"alt+grave"`, `prefix` · `[focus]` 와 같은 조합 = 설정 오류)
- 창 미리보기: 화면 기록 권한이 이미 허용된 경우만 (zonepad 는 권한을 요청하지 않음) · 없으면 아이콘 + 제목

### 11.2 다중 매핑 (§17.8 ZP-55)

- 진입: 모니터 번호 화면 `g` (`[multi] key`, 왼손 자리) → 창 카드 화면 (다중 선택)
- label 키 = 고르기 · 다시 누르면 풀기 · 카드 오른쪽 위 선택 순서 번호 · 풀면 뒤 번호가 당겨짐
- 고른 카드 = 밝은 테두리 · 안 고른 카드 = 조금 더 어둡게
- `return`: 0개 = 경고음 · 1개 = 일반 단일 배치 · 2개 이상 = 묶음
- 창 카드 화면 `esc` = 종료 (선택 버림)
- 묶음 뒤 모니터 번호 → 프리셋 → 구역 화면 · 오른쪽 가장자리에 고른 창 카드 묶음 (맨 위 = 지금 놓을 창 · 밝은 테두리 · 최대 5장 + `+N`)
- 구역 키 (병합 · `tab` · 화살표 + `return` 포함) = 맨 위 창의 자리만 정함 · 창은 아직 안 움직임 · 그 구역 = 어둡게 + 앱 아이콘 · 다음 카드가 맨 위 · 같은 구역 화면 유지
- 마지막 카드의 자리를 정하면 = 고른 창 전부가 한꺼번에 동시에 움직임 (animation 이 모든 창에서 같이 시작 · `animation = none` 이면 모두 즉시) · 여러 모니터에 나눠 정한 자리도 이때 함께
- `f` (`[multi] finish_key`) = 구역 · 프리셋 화면에서 지금까지 자리 정한 창만 한꺼번에 배치하고 끝 · 남은 창은 그대로 · 정한 창 0개 = 경고음
- 취소 (모니터 번호 화면의 마지막 `esc` · 무입력 시간 초과) = 정한 자리 버림 · 아무 창도 안 움직임
- 이번 묶음에서 채운 구역 = 어둡게 + 앱 아이콘 · 다시 누르면 경고음 · 커서 건너뜀
- `x` (`[multi] skip_key`) = 맨 위 창 건너뛰기 (그 창은 그대로)
- 구역이 모자람 = 경고음 + 프리셋 화면 자동 복귀 · 다른 분할 선택 가능
- `esc` = 프리셋 화면 · 정한 자리 + 남은 묶음 유지 · 다시 `esc` = 모니터 번호 → 다른 모니터에서 이어서 자리 정함
- `0` = 맨 위 창이 있는 모니터 (그 번호로 고정)
- 한꺼번에 배치 = 세션 종료 · 처음 고른 창 focus
- 닫히거나 최소화된 창 = 조용히 빠짐 · 전체 화면 창 = 한꺼번에 배치할 때 해제 뒤 배치 (다른 창은 기다리지 않음)
- 고정 구역 · 전체 화면 앱 모니터 규칙 (20 · 12절) = 한꺼번에 배치할 때 창마다 적용 · 묶음 창끼리는 맞바꾸지 않음 · `refuse` 로 거절된 창만 제자리
- 묶음 중 즐겨찾기 순환 (`` ` ``) 없음 · 키를 누를 때마다 무입력 시간 다시 시작
- 와일드카드 빈 모니터 = 묶음 창 전부 제외
- 설정: `[multi] enabled = true` · `key = "g"` · `skip_key = "x"` · `finish_key = "f"` · `allow_same_zone = false` · `visible_cards = 5` (1–8) · 화면 키와 겹치면 설정 오류 (줄 번호)
- 창 카드 화면 보완: 다시 열 때 카드가 창 자리에서 다시 날아옴 · 미리보기 카드 아이콘 64 pt + 어두운 띠 · 아주 작은 창도 카드 최소 160 × 120 pt

## 12. 배치 구역 고정

- 켜짐 (기본) 이면 zonepad 로 배치한 창이 그 자리에 있는 동안 그 영역을 고정
- 구역 화면에서 고정 영역과 10 % 넘게 겹치는 구역은 번호 대신 잠금 표시 · 그 구역 키 = 경고음 · 구역 커서 · 즐겨찾기 순환에서 제외 · 고정 구역을 포함한 병합 = 거부
- 고정 해제: 그 창이 닫힘 · 창 위치 · 크기가 4 px 넘게 달라짐 · 그 창을 다시 배치 (옮기는 창 자신의 고정은 계산에서 뺌)
- 켜고 끄기: 설정 `[pinning] enabled` · CLI `zonepad pin on|off` · menu bar 「Pin Placed Zones / 배치 구역 고정」
- menu · CLI 로 바꾼 값은 설정보다 우선 · 앱을 다시 켜면 설정값으로 복귀
- 기록은 앱 실행 중 메모리만 · `zonepad pin clear` = 기록 전부 삭제
- 고정 구역에 다시 배치 = 두 창 맞바꿈 (기본) · 겹쳐 배치 · 막기 중 선택 (20절 「고정 구역에 재할당」) — 이 절의 「잠금 표시 · 경고음 · 병합 거부」는 `block` 값의 동작

## 13. 전체 화면 창

- macOS 전체 화면 창도 배치 가능: 전체 화면을 먼저 끝낸 뒤 구역에 배치
- `0` (현재 모니터) = 전체 화면을 끝내기 전에 창이 있던 모니터
- 전체 화면이 끝나지 않으면 경고음 · 창은 그대로
- 전체 화면을 끝낸 직후 배치가 구역에 정확히 맞지 않는 경우가 있음 (16절 · 20절)
- 다른 모니터에 전체 화면 앱이 떠 있을 때 그 모니터로 매핑하면 전체 화면 앱이 튕겨져 나오고 창은 그 구역에 보이게 놓임 — 창이 전체 화면 뒤로 넘어가지 않음 (20절 · `[placement] target_fullscreen`)

## 14. 설정

### 14.1 설정 창 — 주 경로

- 열기: 메뉴 막대 「Settings… / 설정…」 (`cmd+,`) · CLI `zonepad settings`
- 원칙: 모든 option 을 파일을 열지 않고 키보드만으로 변경 · 파일 (`config.toml` · `layouts.toml`) 은 저장 형식 · 아래 14.3 은 고급 사용자용
- 탭 8개 (`cmd+1`–`cmd+8`): General · Keys · Layouts · Window modes · Monitors · Appearance · Advanced · Support
- 언어 (예정 · Task 11b, §24.5 ZP-89): General 탭 「Language」 `←` `→` = English (기본) · 한국어 · 바꾸는 즉시 메뉴 · overlay 안내 · 알림 · 설정 창 문구가 바뀜 (재시작 없음)
  - CLI 응답 · `zonepad doctor` · log · 오류 코드 · 설정 파일 오류 문구 = 영어 고정 (script · 버그 보고 비교용) · macOS 언어는 따르지 않음
  - 설정 창 = 탭 이름 · 항목 이름 · 설명 · 저장 · 되돌리기 안내 = 선택한 언어 · 저장 거절 사유 안 config 오류 내용 = 영어 · 설정 값 그대로인 선택지 (Exit · Refuse · Swap · Overlap · Block · Info · Debug 등) = 영어 그대로 · 창 모드 이름 (일반 · 마그넷 · 고정) 은 번역
  - 설정 `[general] language = "en"` (기본) · `"ko"` · 그 밖의 값 = 설정 오류 (줄 번호) · CLI `zonepad language en|ko|status`
  - 설치본 `8db7d31` = 메뉴 · 알림 한국어 · 설정 창 영어 · 언어 칸 없음
  - Task 11b 설치 뒤 메뉴 · 알림이 영어 (기본) 로 바뀜 · 한국어 유지 = 설정 창 General → Language → 한국어 (`←` `→`) 또는 `zonepad language ko` · 떠 있는 알림도 바로 바뀜
- 키
  - `tab` · `shift+tab` = 다음 · 이전 칸 (탭 안 모든 칸 순회 · 끝에서 처음으로) · `↑` `↓` = 목록이 아닌 칸에서 같은 이동
  - 켜기 / 끄기 칸 = `space` · 선택 칸 = `←` `→` (`a` `d`) · 숫자 칸 = `←` `→` 한 단계 · `return` = 직접 입력
  - 단축키 칸 = `space` 로 녹화 시작 → 다음 chord · `esc` 취소 · `delete` (`x`) 비우기 (끌 수 있는 키 = 꺼짐 · 나머지 = 기본값) · 녹화 중에는 zonepad prefix 도 창으로 전달 · 창이 키보드를 잃으면 (`cmd+tab` 등) 녹화 끝 · macOS · 모든 앱의 chord (`cmd+w` · `cmd+q` · `cmd+tab` · `cmd+space` · `cmd+h` · `cmd+m` · `` cmd+` `` · 편집 `cmd+c/v/x/z/a` 등) 는 녹화 거절 (안내 문구 · 녹화 계속)
  - 글자 칸 (창 label · issue 저장소 · reserved) = `return` 입력 · `return` 저장 · `esc` 취소 · `tab` 저장 후 다음
  - `shift+x` · `cmd+delete` = 그 칸 기본값 (목록 칸 = 즐겨찾기 · 분할 slot 에서는 `cmd+delete` 만 · `shift+x` 는 거절 — `x` = 한 항목 삭제와 shift 하나 차이) (파일에서 그 줄 삭제 · `[multi] key` 옛 이름 줄도 삭제) · `cmd+z` = 마지막 변경 되돌리기 (창이 열려 있는 동안 · 그 key 만 이전 값으로 · 창 밖에서 고친 다른 줄은 유지) · `esc` · `cmd+w` = 닫기 → 창을 열기 전 앞에 있던 앱으로 키보드 복귀
  - 키를 누르고 있으면 반복 입력은 이동 (`tab` · `↑` `↓` · 목록 선택 · 분할 편집기 커서) 만 · 값 변경 · 녹화 · 확정은 한 번
- 저장: 칸을 바꾸는 즉시 · 저장 버튼 없음 · 바꾼 key 의 줄만 고침 (주석 · 순서 · 모르는 key 보존) · 새 key 는 그 table 끝 · 기본값으로 되돌리면 그 줄 삭제
- 검증: 저장 전에 앱과 같은 parser 로 결과를 읽음 → 오류면 파일 그대로 · 그 칸 아래 빨간 줄 (`ZE402` 값 · `ZE403` 키 충돌) · 「Saved」 는 파일이 실제로 바뀐 때만 (같은 값 = 「No change」)
- 파일이 있는데 읽을 수 없으면 (UTF-8 아님 · 읽기 권한 없음) 앱과 같은 「cannot read」 오류 · 저장 · 되돌리기 · `cmd+z` 모두 거절 · 파일 bytes 그대로
- `cmd+z` 는 그 key 를 창 밖에서 다시 고쳤으면 거절 (「changed outside the window」) · 저장 직후 다시 읽은 파일이 다르면 (그사이 다른 저장) 그 파일 그대로 두고 오류 표시
- 창을 닫으면 창이 열려 있는 동안 마지막으로 쓴 다른 앱으로 키보드 복귀 · 그 앱이 종료됐으면 zonepad 숨김
- 파일 자체가 깨져 있으면 (손 편집 오류) 저장 거절 · 「config.toml itself has an error (ZE 코드, 줄)」 안내 · 그 칸 탓으로 표시하지 않음
- 창이 고칠 수 없는 형태: inline table (`overlay = { dim = 0.3 }`) · 루트의 점 key 로 table 을 연 경우 → 저장 거절 · 「edit config.toml directly」 안내 · 파일 그대로
- 메뉴 · CLI 로 바꾼 값 (배치 구역 고정 on/off · `pin mode` · 창 모드 `modes.json`) 은 그 칸에 주황 안내 · 설정 창에서 값을 바꾸면 그 key 의 메뉴 · CLI 값만 버림 (안내 문구도 그 범위를 표시) · `cmd+z` 로 되돌리면 메뉴 · CLI 값도 복귀
- Layouts 탭: 12칸 (`1 2 3 / q w e / a s d / z x c`) 그림 · 화살표 (`w a s d`) 로 칸 선택 · `return` = 창 안 분할 편집기 (overlay 편집기와 같은 키 · 같은 `layouts.toml`) · `r` 이름 · `v` 빈 `z x c` 칸으로 복사 · `x` 지우기 (`z x c` = 비움 · 9칸 = 기본값) · `config.toml` 의 `[presets.<칸>]` 이 정한 칸은 자물쇠 표시 · `x` = 그 table 삭제
- Layouts 탭 즐겨찾기: `↑` `↓` (`w` `s`) 선택 · `alt+↑/↓` 이동 · `delete` (`x`) 삭제 · `return` = 수정 또는 「Add favourite…」 에 주소 입력
- Window modes 탭: 창 모드 하나 (`←` `→` = Normal · Magnet · Locked · 모든 모니터에 적용 — 모니터별 모드 없음) · 고정 구역 재할당 (`on_occupied`)
- Monitors 탭: 모니터 번호 규칙 (Custom · Left to right · Top to bottom) · 실제 배치 그림 + 순서 목록 (`alt+↑/↓` 이동 즉시 저장 · `x` 자동 순서) · 고정 규칙이면 목록 잠김 → Custom 선택으로 풀기 · 「Show」 = 모니터 번호 잠깐 표시
- Advanced 탭: 배치 구역 고정 · placement trace · log 수준 · issue 저장소 · 보고서 만들기 · 설정 파일 Finder 에서 보기
  - 추측 조정값 (spec §32 ZP-110 — 실기 측정 전 [제안] 값 · 기본값 = 지금 동작 · 바꾸면 다음 세션부터): hotswap 함께 누름 간격 (`hotswap.chord_ms` 50 ms) · 함께 뗌 간격 (`release_ms` 100 ms) · 전체 화면 해제 대기 (`fullscreen_timeout_ms` 3250 ms) · 전체 화면 뒤에 있던 창 (`fullscreen_revealed` keep · swap) · 테두리 빛 세기 (`glow_strength` 0.55) · 빛 꺼짐 (`glow_fall_ms` 120 ms) · 판 덮개 (`animation.plate_cover` 0.6) · 판 걷힘 (`animation.reveal_fade_ms` 120 ms)
- Support 탭: GitHub Sponsors · Ko-fi 버튼 (주소가 정해지기 전에는 숨김) · 앱 판 · build commit
- `zonepad doctor` 에 `settings: prefix … · animation … · window mode … · on_occupied …` 한 줄
- 빠진 key = 기본값: `config.toml` 이 있어도 적지 않은 key 는 기본값 · `[focus]` 없는 config 에서 `alt+h/j/k/l` 전역 focus 단축키가 켜짐 (§20.3 ZP-100 · `˙ ∆ ˚ ¬` 입력 불가 · 이전 판 기본 `alt+a/s/w/d` 의 `å ß ∑ ∂` 입력은 돌아옴 · 끄려면 설정 창 Keys → 그 칸 `x`) · 방향 하나를 끄려면 `west = ""` · `[keys] notice` · `unlock` · `mode_cycle` 도 `""` = 꺼짐
- 기본 focus 방향은 사용자가 쓴 chord 에 비켜섬: 파일에 없는 방향의 기본 chord 가 `prefix` · `[focus_control] prefix` · `[keys] mode_cycle` · `reserved` · 파일에 쓴 다른 방향과 같으면 그 방향만 꺼짐 + 경고 (예: `[focus_control] prefix = "alt+j"` → south 꺼짐) · 파일에 쓴 방향끼리 같으면 west → south → north → east 순서의 앞 방향만 그 chord · 뒤 방향은 꺼짐 + 경고 · 비켜선 칸에서 `cmd+delete` = 「기본값은 … 이 사용 중」 안내
- 세션 안 focus 키도 비켜섬 (§20.3) — 오류 아님 · 경고 한 줄씩
  - 기본 `h j k l`: `[keys] session_focus` 를 적지 않았는데 모니터 번호 화면에서 사용자가 쓴 키 (prefix 키 · `multi` · `order` …) 와 같으면 그 방향은 별칭 (`a s w d`) 만
  - 별칭 `a s w d` (어느 경우에나): 사용자가 적은 키 (`session_focus` 의 다른 방향 · `multi` · `order` · `notice` · `unlock` · `confirm` · prefix 키) 와 같으면 그 방향의 별칭만 꺼짐 · 적은 값이 이김 · prefix 글자 (`prefix = "alt+a"`) 면 모니터 번호 화면의 `a` = prefix 반복 (focus 아님)

### 14.2 설정 표 (설정 등록부에서 생성 — 손으로 고치지 않음)

<!-- settings-table:begin -->
| key | tab | default | values | help |
|---|---|---|---|---|
| `prefix` | general | alt+tab | ctrl/alt/cmd + key | The chord that starts a zonepad session (shows the monitor numbers). |
| `overlay.show_on_prefix` | general | true | true · false | Off: the first prefix arms silently and a second one shows the numbers. |
| `wildcard.enabled` | general | true | true · false | First tab on the monitor numbers jumps to an empty monitor; preset tab falls back to its orientation default. |
| `placement.target_fullscreen` | general | exit | exit · refuse | exit: pop the full-screen app out and place · refuse: leave both as they are. |
| `gap` | general | 1 | 0–40 | Points between placed windows and the screen edge. |
| `cursor_follows_focus` | general | false | true · false | The mouse pointer moves to the window zonepad focuses. |
| `modal_timeout_ms` | general | 3000 | 500–30000 | A session with no key for this long ends by itself. |
| `look.native` | general | true | true · false | Off: the window picker always uses zonepad's own replica. |
| `multi.enabled` | general | true | true · false | The multi key on the monitor numbers picks several windows to place one by one. |
| `multi.allow_same_zone` | general | false | true · false | A zone already filled in this batch may take another window. |
| `multi.visible_cards` | general | 5 | 1–8 | Cards in the right-edge deck; the rest show as +N. |
| `hotswap.enabled` | general | true | true · false | Two monitor keys pressed together on the monitor numbers swap the two monitors' windows. |
| `general.language` | general | en | en · ko | Language of menus, overlay notes, notices and this window (CLI, doctor and logs stay English). |
| `focus_control.prefix` | keys | alt+` | ctrl/alt/cmd + key | The chord that opens the window picker (focus-control). |
| `focus.west` | keys | alt+h | ctrl/alt/cmd + key · "" = off | Global chord: focus the window to the west. |
| `focus.south` | keys | alt+j | ctrl/alt/cmd + key · "" = off | Global chord: focus the window below. |
| `focus.north` | keys | alt+k | ctrl/alt/cmd + key · "" = off | Global chord: focus the window above. |
| `focus.east` | keys | alt+l | ctrl/alt/cmd + key · "" = off | Global chord: focus the window to the east. |
| `keys.mode_cycle` | keys | (off) | ctrl/alt/cmd + key · "" = off | Global chord: every monitor goes normal → magnet → locked. |
| `keys.confirm` | keys | space | one key | Confirms inside a session, like return. |
| `keys.multi` | keys | g | one key | On the monitor numbers: open the multi picker. |
| `keys.order` | keys | r | one key | On the monitor numbers: open the monitor order editor. |
| `keys.split_editor` | keys | t | one key | On the preset screen: open the split editor. |
| `keys.session_focus` | keys | h, j, k, l | 4 keys | On the monitor numbers: focus west, south, north, east (a s w d also work unless a key you set takes one). |
| `keys.notice` | keys | b | one key · "" = off | On the monitor numbers: select a pending notice. |
| `keys.unlock` | keys | (off) | one key · "" = off | On the monitor numbers: release the window from the locked mode. |
| `multi.skip_key` | keys | x | one key | On the zone screen: drop the deck's top window. |
| `multi.finish_key` | keys | f | one key | On the zone or preset screen: move the windows placed so far, all at once, and end. |
| `focus_control.labels` | keys | 12345qwertasdfgzxcvb | text | Label keys of the window picker and hints, front to back (1–20 distinct keys). |
| `reserved` | keys | ctrl+a, ctrl+space, ctrl+alt+space, cmd+space, alt+space | chords | Chords doctor checks zonepad's own chords against. |
| `multi.key` | — | g | old name of keys.multi | Read for older files; the Keys tab writes keys.multi and removes this line. |
| `presets.*` | layouts | (none) | name · grid · cols · rows | The 12 slots: edit, rename, copy or clear a split. |
| `favorites.list` | layouts | (none) | zone addresses | Zone addresses the grave key cycles through (monitor.preset.zones, e.g. 1.3.12). |
| `window_mode.default` | window_modes | normal | normal · magnet · locked | Every monitor: normal = move freely · magnet = snap to zones · locked = stay where placed. |
| `pinning.on_occupied` | window_modes | swap | swap · overlap · block | swap: trade places · overlap: on top · block: refuse. |
| `monitors.order` | monitors | custom | custom · left-to-right · top-to-bottom · UUID array | custom: the order list below · left-to-right or top-to-bottom: fixed (the list is locked). |
| `animation.mode` | appearance | ghost | ghost · live · none | ghost: a plate travels · live: the window moves · none: at once. |
| `animation.duration_ms` | appearance | 250 | 0–2000 | How long a move takes. |
| `overlay.dim` | appearance | 0.25 | 0–1 | How much the rest of the screen darkens. |
| `overlay.label_white` | appearance | 0.92 | 0–1 | How white the numbers are. |
| `overlay.label_alpha` | appearance | 0.85 | 0.3–1 | Opacity of the numbers and labels. |
| `overlay.outline_width` | appearance | 0.5 | 0–10 | Outline width as a percentage of the font size; 0 = none. |
| `overlay_delay_ms` | appearance | 0 | 0–2000 | Wait before the numbers show; a session finished sooner shows nothing. |
| `pinning.enabled` | advanced | true | true · false | Zones a placed window covers are locked for the next placements. |
| `merge_release_grace_ms` | advanced | 80 | 0–500 | Keys released within this time count as released together. |
| `hotswap.chord_ms` | advanced | 50 | 20–200 | The second monitor key counts as pressed together when it goes down this soon after the first. |
| `hotswap.release_ms` | advanced | 100 | 20–400 | Both monitor keys let go within this time swap; a later release goes to the preset screen. |
| `hotswap.fullscreen_timeout_ms` | advanced | 3250 | 1000–10000 | How long a window may take to leave full screen before the hotswap gives up. |
| `hotswap.fullscreen_revealed` | advanced | keep | keep · swap | keep: windows that show once full screen ends stay · swap: they go too. |
| `hotswap.glow_strength` | advanced | 0.55 | 0.1–1 | Peak opacity of the warm edge glow while two monitors are chosen. |
| `hotswap.glow_fall_ms` | advanced | 120 | 0–500 | How long the edge glow takes to go out. |
| `animation.plate_cover` | advanced | 0.6 | 0–1 | Plate opacity while it hides a hotswap's windows landing. |
| `animation.reveal_fade_ms` | advanced | 120 | 0–500 | How long the plates fade once a hotswap's windows are all set. |
| `debug.placement_trace` | advanced | false | true · false | Log each placement's frames to ~/Library/Logs/Zonepad/placement.log (no titles). |
| `debug.log_level` | advanced | info | info · debug | debug: more lines in the app log. |
| `report.issues_repo` | advanced | (off) | text | owner/name of the GitHub repository bug reports open; empty = the guideline only. |
<!-- settings-table:end -->

### 14.3 고급: 설정 파일 `~/.config/zonepad/config.toml`

- 저장하면 바로 반영 · 오류가 있으면 직전 설정 유지 + 줄 번호 알림 · 세션 중 바뀐 설정은 세션이 끝난 뒤 적용

```toml
prefix = "alt+tab"
modal_timeout_ms = 3000
gap = 1

[focus]
west = "alt+h"
south = "alt+j"
north = "alt+k"
east = "alt+l"

[overlay]
show_on_prefix = true      # false = prefix 두 번 눌러야 번호 표시
dim = 0.25                 # 배경 어둡기
label_white = 0.92         # 숫자 흰색 정도
label_alpha = 0.85         # 숫자 투명도 (0.3–1)
outline_width = 0.5        # 숫자 테두리 두께, 글자 크기의 % (0 = 없음, 0–10)

[animation]
mode = "ghost"             # ghost · live · none
duration_ms = 250

[favorites]
list = ["1.3.12", "2.q.12"]     # 즐겨찾기 순환 (10절)

[pinning]
enabled = true             # 배치 구역 고정 (12절)
on_occupied = "swap"       # 고정 구역에 재할당: swap · overlap · block (20절)

[focus_control]
labels = "12345qwertasdfgzxcvb"   # 창 hint 키 (11절) · 1–20개 · 중복 없음 · 잘못된 값 = 설정 오류

[wildcard]
enabled = true             # 빈 모니터 첫 tab · 방향 기본값 (9절)

[debug]
placement_trace = false    # 배치 진단 기록 (16절)

[presets.q]
name = "sixths"
grid = ["123",
        "qwe"]
```

- 주소 형식 `모니터.프리셋.구역` — 예: `1.3.12` = 1번 모니터 · 4분할 · 1+2 (위 절반)
- 주소의 구역은 격자 글자 · 숫자 둘 다 (`2.q.1w` = `2.q.15`, 숫자 `4`–`9` = `q w e a s d` 와 같은 칸)
- 격자: `[presets.q] grid` 를 직접 적었으면 그 격자 그대로 (숫자 격자도 동작) · 공백 없는 줄 `"123"` 은 한 글자 = 한 칸
- 한 격자에 같은 구역을 두 글자로 (`4` 와 `q`) 쓰면 설정 오류 (줄 번호)
- 즐겨찾기 경고: 6분할 즐겨찾기가 있고 격자가 기본값이면 `favorites: q zones follow 123/qwe since v1.1` 경고 한 줄 · 자동 변환 없음 (옛 `2.q.1234` = 새 격자의 `1 2 3 q`)
- 전체 키 목록과 검증 규칙: `README.md` 9절

## 15. animation

- `ghost` (기본): 반투명 판이 목표 구역으로 spring 이동, 실제 창은 끝에 한 번 이동
- `live`: 실제 창이 화면 주사율에 맞춰 이동
- `none`: 즉시 이동
- macOS 「동작 줄이기」를 켜면 창 이동은 즉시, overlay 는 fade 만

## 16. CLI `zonepad`

| 명령 | 동작 |
|---|---|
| `zonepad place 2.3.1 [--app Safari]` | 키 입력과 같은 엔진으로 배치 (지정 앱의 창 또는 focus 창) · 응답은 덮는 구역 전체 (`2.q.1w` → `placed 2.q.12qw`) |
| `zonepad focus west\|east\|north\|south` | 방향 focus |
| `zonepad focus monitor 2` | 모니터 focus |
| `zonepad list monitors\|presets\|windows\|favorites [--json]` | 목록 · `monitors` 에 방향 · `empty` 열 |
| `zonepad pin on\|off\|status\|clear` | 배치 구역 고정 켜기 · 끄기 · 상태 (켜짐 여부 · 값 출처 · 고정 개수) · 기록 지우기 |
| `zonepad doctor` | 권한 · 설정 · 단축키 충돌 · `prefix → overlay: N ms` · `wildcard: on\|off` |
| `zonepad doctor --conflicts [--json]` | 다른 키 매핑 · 창 관리 도구 충돌 목록 (예정 · Task 12, 24절) · 앱 없이 CLI 가 읽기만 |
| `zonepad reload` · `zonepad quit` | 설정 다시 읽기 · 앱 종료 |
| `zonepad settings` | 설정 창 열기 (14.1) |
| `zonepad language en\|ko\|status` | 인터페이스 언어 (예정 · Task 11b, 14.1) · `config.toml` 의 `[general] language` 를 고치고 다시 읽음 · 응답은 영어 |

- Mission Control 진단 (§20.2 spike): `zonepad debug mc-dump [--overlay] [--out <path>]` → Mission Control 을 잠시 열어 Dock AX tree · overlay 층을 기록하고 닫음 · 결과 `~/Library/Logs/Zonepad/mc-dump-*.json` · 같은 이름 `.txt` 요약 · 창 제목은 `--titles` 때만
- QC 시험 창 (예정 · Task 12, 24.4): `zonepad debug qc-windows [--kinds free,fixed,min,cells,async]` → zonepad 가 시험 창을 하나씩 띄워 실제 배치 경로로 옮긴 뒤 frame 대조 · 창이 화면에서 움직임 · 끝나면 시험 창 닫힘
- 배치 진단 기록: `[debug] placement_trace = true` → 배치마다 시작 · 전체 화면 해제 확인 읽기 · 적용 frame · 0.2 · 0.5 · 1.0 초 뒤 frame · Space 전환 시각을 `~/Library/Logs/Zonepad/placement.log` 에 한 줄씩 · 창 제목은 기록 안 함 · 끄면 파일 안 만듦

## 17. menu bar

- 상태 표시: 정상 · 권한 없음 · Secure Input · 설정 오류 (줄 번호)
- 항목: 「Reload Config / config 다시 읽기」 · 「Open Config / config 열기」 · 「Start at Login / 로그인 시 실행」 · 「Quit zonepad / zonepad 종료」
- 「Settings… / 설정…」 (`cmd+,`) — 설정 창 (14.1)
- 메뉴 이름: 이 매뉴얼은 「영어 / 한국어」 둘 다 표기 · 영어 = 기본 (예정 · Task 11b 설치 뒤) · 한국어 = `[general] language = "ko"` · 설치본 `8db7d31` = 한국어만
- 「Pin Placed Zones / 배치 구역 고정」 항목: check 표시 = 지금 켜짐 여부 · 누르면 켜기 / 끄기

## 18. 문제 해결

| 증상 | 확인 · 조치 |
|---|---|
| `alt+tab` 에 반응 없음 | `zonepad doctor` → `Accessibility: trusted` · `event tap: running` 인지 · 아니면 손쉬운 사용 다시 켜기 |
| 번호가 늦게 뜸 | `zonepad doctor` 의 `prefix → overlay: N ms` · `overlay_delay_ms` 가 0 인지 |
| 새로 빌드한 뒤 권한이 풀림 | 임시 서명 설치 — `scripts/create-dev-certificate.sh --yes` 후 다시 빌드 · 설치 |
| 비밀번호 입력 중 반응 없음 | Secure Input 중에는 macOS 가 키 가로채기를 막음 (menu bar 에 표시) |
| 기대한 기능이 없음 | 설치본 build commit 확인 (1.2절) |
| 설정이 안 먹힘 | menu bar 의 오류 줄 번호 · `zonepad doctor` |
| 구역 키가 경고음 | 고정 구역 (12절) — `zonepad pin status` · 필요하면 `zonepad pin clear` |
| 전체 화면에서 옮긴 창이 구역에 안 맞음 | `[debug] placement_trace = true` 로 재현 1회 → `placement.log` 전달 |
| 예기치 못한 종료 · 오동작 (22절) | 보고서 zip (`zonepad report` · menu 「Report a Bug… / 버그 보고…」) → `docs/BUG_REPORTING.md` 순서로 issue |
| 매핑한 창이 사라짐 (다른 모니터에 전체 화면 앱) | 설치본은 전체 화면 앱을 먼저 튕겨 냄 (20절) · `target_fullscreen = "refuse"` 면 배치 거절 · 이전 판에서 넘어간 창은 그 모니터의 데스크톱 Space 에 있음 → `ctrl+←` 로 데스크톱으로 가면 보임 |

## 19. 알려진 한계

- 모니터 이동 직후 약 0.6초 동안 `zonepad list windows` 에서 그 창이 빠질 수 있음 (배치 결과는 정상)
- 최근 분할 · 고정 기록은 앱 재시작 시 사라짐
- 전체 화면을 끝낸 직후의 배치가 구역에서 어긋날 수 있음 (원인 진단 중 · 수정 예정, 20절 끝)
- zonepad 가 배치 도중 비정상 종료되면 Chromium 계열 앱의 `AXEnhancedUserInterface` 가 꺼진 채 남을 수 있음 → 그 앱을 다시 시작하면 원래대로

## 20. v1.1 에서 더해진 기능 (설치본 `8db7d31` 에 있음)

- 고정 구역에 재할당 — 맞바꿈 · 겹침 · 막기 (§16.23 ZP-69 · 기기 미확인) — 12절의 「막기」가 기본이 아니게 됨
  - 설정 `[pinning] on_occupied = "swap"` (기본) · `"overlap"` · `"block"` · 그 밖의 값 = 설정 오류 (줄 번호) · `[pinning] enabled = false` 면 고정 기록이 없어 세 값 모두 같음
  - `swap`: 고정 구역에 번호 + `⇄` 표시 (잠금 대신) · 그 구역 키 · 커서 `return` = 배치 → 옮기는 창은 그 구역 · 그 구역의 고정 창은 옮기는 창이 있던 자리 (다른 모니터면 그 모니터) · 두 창 고정 기록 갱신 · 경고음 없음
    - 옮기는 창이 다른 고정 구역에 있던 창이면 두 구역을 그대로 맞바꿈
    - 옮기는 창이 전체 화면 · 화면 밖이었으면 고정 창은 그 모니터 사용 영역 안으로 맞춤
    - 병합한 구역이 고정 창 2개 이상과 겹치면 그 배치만 겹쳐 배치 · 미리보기에 이름표 「고정 창 N개 — 겹쳐 배치」 (규칙 [제안], 사용자 확인 전)
    - 옮기는 창이 있던 자리가 대상 구역과 겹치면 (예: A = 1 · B = 2 고정, A 를 1-2 병합으로) 그 배치만 겹쳐 배치 · 이름표 「자리 겹침 — 겹쳐 배치」 (규칙 [제안], 사용자 확인 전)
    - 즐겨찾기 순환의 이름표에도 같은 안내가 붙음 (`★1 2.3.12 · 고정 창 2개 — 겹쳐 배치`)
    - 고정 구역에 커서 · 미리보기가 오면 다른 빈 구역처럼 밝게 (lock-on) · ⇄ 는 숫자와 같은 흰색 · 테두리
    - 맞바꾸기 직전에 두 창의 진행 중 확인 · 보정을 끝내고 실제 frame 을 다시 읽어 상대 창 · 자리 결정 · Chromium 계열 창의 enhanced UI 는 그동안 다시 켜지지 않음
    - 고정 창이 닫혔거나 이동을 거부하면 옮기는 창 배치는 유지 (결과적으로 겹침) · 경고음 없음 · `placement_trace` 에 `swap-failed` (또는 그 창의 `gave-up`) 줄
    - 옮기는 창은 지금처럼 animation · 고정 창은 animation 없이 바로 이동 (두 창 동시 animation 은 미구현)
  - `overlap`: 번호 + 겹침 표시 (겹친 사각형 2개) · 옮기는 창을 그 구역 위에 배치 · 기존 고정 창은 아래에 그대로 · 두 고정 기록 유지
  - `block`: 12절 그대로 (잠금 표시 · 경고음 · 병합 거부)
  - `swap` · `overlap` 에서 구역 `tab` · 즐겨찾기 순환 = 빈 구역 먼저 · 고정 구역은 그 뒤 (12절의 「제외」 대신) · 구역 키 · 화살표는 고정 구역에 바로 감
  - 다중 매핑: 묶음의 각 창도 같은 규칙 · 묶음 안에서 방금 놓은 창과는 맞바꾸지 않음 (「이미 채운 구역」)
  - CLI `zonepad pin mode swap|overlap|block|status` — 응답 `on_occupied: <값> (config|cli)` · 앱 재시작 시 설정값 복귀 · 고정 꺼짐이면 「효과 없음」 한 줄 추가
  - 설정 창 Window modes 탭 「Placing onto a pinned zone」

- 전체 화면 앱이 떠 있는 모니터로 매핑 (§16.22 ZP-59 · 기기 미확인) — 창이 전체 화면 뒤로 넘어가지 않음
  - 대상 모니터에 전체 화면 앱이 떠 있으면 그 앱이 전체 화면에서 튕겨져 나옴 → 매핑한 창이 그 모니터 구역에 보이게 배치되고 focus 받음 · 튕겨 나온 앱은 macOS 가 놓는 자리 그대로
  - 3초 안에 전체 화면이 안 끝나거나 전체 화면인지 확실하지 않으면 창을 옮기지 않음 · 경고음 (안 보이는 곳으로 보내지 않음)
  - 와일드카드 (9절): 전체 화면 앱이 떠 있는 모니터는 빈 모니터로 고르지 않음
  - 다중 매핑 · 즐겨찾기 · CLI `place` 도 같음 · CLI 응답 `leaving full screen on monitor N, then placing <주소>`
  - 다중 매핑: 같은 모니터로 가는 창이 여럿이어도 전체 화면 해제 요청은 1회
  - 해제를 기다리는 창에 새 배치 · 새 세션이 시작되면 이전 대기는 끝남 (그 창을 나중에 옮기지 않음)
  - 옮기는 창도 전체 화면이면 둘 다 끝난 뒤 배치
  - 설정 `[placement] target_fullscreen = "exit"` (기본) · `"refuse"` = 배치 거절 · 그 밖의 값 = 설정 오류 (줄 번호)
  - `refuse`: 창은 제자리 · 대상 모니터 쪽으로 최대 24 pt 밀렸다 돌아오는 짧은 animation (`[animation] mode = "none"` · 「동작 줄이기」면 생략) + 경고음 · 전체 화면 앱은 그대로 · 다중 매핑에서는 그 창이 덱 맨 위에 남아 다른 모니터로 다시 고름 (덱의 마지막 창은 예외 — 세션이 이미 끝나 창만 제자리) · CLI 응답 `target monitor N is showing a full-screen app (target_fullscreen = refuse)` (exit code 1)
  - 진단 (`placement_trace`): `target-fullscreen` 줄 — 모니터 번호 · display id · 전체 화면 앱 pid · 결과 (`exited` · `timeout` · `ambiguous` · `none` · `refused`) · 해제 실패 · 판정 애매 = `code=ZE307` · 창 제목 없음

- Chromium 계열 (ego lite · Brave · Chrome) 배치 수정 (§16.21 ZP-58) — 모든 앱 같은 경로
  - `AXEnhancedUserInterface` 가 켜진 앱 = 배치 · 확인 동안만 끄고 끝나면 (실패 · 종료 포함) 다시 켬 · 꺼져 있거나 없는 앱은 안 건드림
  - 다른 모니터로 가는 배치 = 위치 → 크기 → 위치 순서 · 같은 모니터 = 크기 → 위치 → 크기 (지금 그대로)
  - 배치 0.15 · 0.4 · 0.8 초 뒤 frame 확인 → 2 px 넘게 어긋나면 다시 적용 · 최대 3회 · 끝까지 어긋나면 그대로 둠 (경고음 없음) · ghost · live animation 끝의 적용도 같은 경로
  - 대상 창 포착: AXFocusedWindow 없음 → AXMainWindow → 앱의 맨 앞 표준 창 순서로 대체
  - 구역 고정 기록 = 확인 · 보정이 끝난 실제 frame
  - 배치 진단 기록 (`placement_trace`) 의 0.2 · 0.5 · 1.0 초 읽기 → 위 확인 읽기로 대체 · `capture` / `capture-failed` (포착 결과 · 실패 이유) · `enhancedUI` · 요청 단계마다 읽은 frame (`step`) · `correct` · `settled` / `gave-up` 줄 추가
  - `zonepad debug window` = focus 된 창의 앱 이름 · pid · AXFocusedWindow / AXMainWindow 유무 · 표준 창 수 · 크기 · 위치 settable · `AXEnhancedUserInterface` · frame · 포착 경로 출력 · 창 제목 없음

- 실제 Mission Control 위의 창 선택 (§20.2 ZP-57 단계 A · 기기 미확인) — 창 선택 화면 (11.1절) · 다중 매핑 창 화면 (11.2절) 이 zonepad 카드 격자 대신 macOS Mission Control 을 그대로 열고 label 만 얹음
  - ``alt+` `` · 모니터 번호 화면 `g` → Mission Control 열림 → 썸네일이 자리 잡으면 (최대 0.6초) 썸네일 가운데에 label (`12345qwertasdfgzxcvb`, 모니터 → 위 → 아래 → 왼쪽 → 오른쪽 순서) · 배경은 어둡게 하지 않음
  - label 키 = 그 썸네일 누르기 (macOS 가 그 창을 앞으로 가져오고 Mission Control 을 닫음) → 그 창을 대상으로 모니터 번호 화면 · 누르기가 거절되면 zonepad 가 Mission Control 을 닫고 그 창을 앞으로
  - 다중: label 키 = 고르기 (썸네일 테두리 + 오른쪽 위 순서 번호) · `space` (별칭 `return`) = 선택 끝 → Mission Control 닫고 모니터 번호 화면 · 창 목록과 짝을 못 찾은 썸네일 = 흐린 label · 누르면 경고음 (제목이 없고 같은 모니터에 같은 비율 창이 여럿이면 좌우 · 상하 위치 순위가 둘 다 맞을 때만 짝)
  - `esc` (별칭 `delete`) · 무입력 시간 초과 = Mission Control 닫고 종료
  - Mission Control 이 안 열리거나 0.6초 안에 썸네일이 자리 잡지 않음 = Mission Control 닫고 지금의 카드 격자로
  - Space 목록 (위쪽 데스크톱 줄) 에는 label 없음
  - 설정 `[look] native = true` (기본) · `false` = 항상 지금의 카드 격자
  - 권한: 손쉬운 사용만 (화면 기록 불필요)
  - 진단: `zonepad debug mc-dump` 요약에 `bridge thumbnails (mc.windows): N` 과 썸네일마다 크기 · 제목 길이 · 짝 찾은 규칙 (`title` · `order-aspect` · `none`) 한 줄 · 창 제목 글자는 기록 안 함

- 커스텀 분할 편집기 (§16.17 ZP-46 · 기기 화면 미확인) — 설정 파일을 열지 않고 키보드만으로 분할을 만들어 칸에 저장
  - 여는 길: 프리셋 화면 `t` (별칭 `=`) · menu 「Edit Splits… / 분할 편집…」 · CLI `zonepad preset edit <키>`
  - 라이선스 검사 없음 (무료 빌드, 21절) — 체험 종료 차단 없음
  - menu · CLI = focus 된 창의 모니터 (창 없으면 모니터 1) 위에 열림 · zonepad 세션이 화면에 떠 있으면 열리지 않음
  - 1단계 칸 고르기: 프리셋 카드에 4번째 줄 `z x c` (사용자 칸, 비어 있으면 점선) 추가 · 칸 키 = 그 칸 편집 · 기본 9칸 (`1 2 3 q w e a s d`) 도 덮어쓰기 가능
  - 2단계 크기: `d` · `a` = 열 추가 · 빼기 · `s` · `w` = 행 추가 · 빼기 (최대 6열 × 4행) · 새 칸 = 아직 안 쓴 가장 작은 구역 번호 · `x` = 그 칸 비우기 (사용자 칸은 빈 칸 · 기본 9칸은 기본 분할로 복귀) · 별칭 화살표 · `h j k l`
  - 3단계 구역: `w a s d` 커서 · `shift` + 방향 = 선택 넓히기 · `1`–`9` = 선택 칸을 그 구역으로 · `x` (별칭 `delete`) = 선택 칸 비우기 · 빈 칸 · 직사각형이 아닌 구역 = 빨간 테두리 · 그 상태로 다음 단계 거절 (경고음)
  - 4단계 비율: `q` · `e` = 커서 열 좁히기 · 넓히기 (0.25 단위, 0.25–4) · `shift+q` · `shift+e` = 행 · 별칭 `[` `]` · 열 · 행 위에 비율 숫자
  - `space` (별칭 `return`) = 다음 단계 · 4단계에서 저장 → 저장한 분할의 구역 화면으로 바로 이어짐 (대상 창이 있으면 그대로 배치)
  - `esc` = 한 단계 뒤로 · 크기 단계의 `esc` = 저장 안 한 편집 버리고 들어온 화면 (프리셋 화면) 으로 · menu · CLI 로 열었으면 종료
  - 저장 위치: `~/.config/zonepad/layouts.toml` (앱이 관리, 원자적 쓰기) · 기존 칸을 고치면 구역 글자 (`q w e` 등) 유지 · 새 칸은 숫자
  - `config.toml` 의 `[presets.<키>]` 가 같은 칸을 정하면 `config.toml` 우선 → 그 칸 편집 거절 (세션 = 경고음 · CLI = 오류 문구) · 앱 시작 · 다시 읽기 때 `layouts.toml` 의 가려진 칸은 경고
  - `layouts.toml` 이 깨져 있으면 무시하고 `config.toml` 만으로 동작 (경고 한 줄) · 두 파일 모두 바뀌면 자동으로 다시 읽음
  - 다중 매핑 도중에는 열리지 않음 (경고음) · 무입력 60초 = 종료
- 모니터 순서 편집기 (§16.18 ZP-47 · 기기 화면 미확인) — 모니터 번호를 원하는 순서로
  - 여는 길: 모니터 번호 화면 `r` (별칭 `o`) · menu 「Monitor Order… / 모니터 순서…」 · CLI `zonepad monitors order <번호…>` · `zonepad monitors order reset`
  - 편집 화면: 모든 모니터에 지금 번호 · 새 1번이 될 모니터의 지금 번호부터 차례로 누르기 → 누른 모니터에 새 번호 원 · 마지막 모니터까지 누르면 자동 저장
  - `space` (별칭 `return`) = 일부만 눌러도 저장 (누른 모니터가 앞 · 나머지는 이전 순서로 뒤, 하나도 안 눌렀으면 경고음) · `z` (별칭 `delete`) = 마지막 누름 되돌리기 · `c` = 기본 순서로 복귀 (저장) · `esc` = 저장 안 하고 모니터 번호 화면으로 (menu 로 열었으면 종료)
  - 저장 즉시 새 번호로 모니터 번호 화면 · 최근 분할 · 빈 모니터 다시 계산
  - CLI: 지금 번호를 새 순서대로 (예 `zonepad monitors order 2 1 3`) · 각 모니터 1회 · 일부만 적으면 나머지는 뒤로 · 응답 = 새 순서 목록 (`번호  이름  UUID`)
  - 저장 위치: `layouts.toml` 의 `[monitors] order = [UUID…]` · 없는 모니터는 건너뜀 · 목록에 없는 새 모니터는 왼쪽 → 오른쪽 순서로 뒤에
  - 설정 `[monitors] order` — `config.toml` 우선
    - 안 적음 · `"custom"` = `layouts.toml` 에 저장한 순서 · 저장한 순서가 없으면 왼쪽 → 오른쪽
    - `"left-to-right"` · `"top-to-bottom"` (위 → 아래, 같은 높이면 왼쪽 → 오른쪽) · UUID 목록 = 그 순서로 고정 · 순서 편집기 (`r` · menu · CLI) 거절 · 저장 없음 · `layouts.toml` 의 순서는 쓰이지 않음 (경고 한 줄)
    - 거절 문구 (CLI): `[monitors] order is set in config.toml, which wins over the editor; remove it (or set order = "custom") to use monitors order` · 세션 = 경고음 · menu = 아무 화면도 안 열림
  - `zonepad list monitors`: 첫 줄 `monitors  order: <left-to-right · custom (layouts.toml) · left-to-right (config.toml) · top-to-bottom (config.toml) · uuids (config.toml)>` · 줄마다 `번호  이름  UUID  …` · JSON 에 `name`
  - 다중 매핑 도중에는 열리지 않음 (경고음) · 무입력 60초 = 종료
- 왼손 키 (§20.1 ZP-56) — 숫자 밖 모든 동작을 왼손 키로 끝까지 · 오른손 키는 같은 동작의 별칭으로 남음
  - `space` = 세션 안 확정 (`return` 과 같음) — 모니터 커서 · 프리셋 커서 · 구역 커서 · 즐겨찾기 순환 · 다중 선택 끝 · 세션 밖 `space` 는 그대로 입력
  - focus 키 `h j k l` (§20.3 ZP-100 · 이전 판 기본 = 세션 `a s w d` · 전역 `alt+a s w d`) — 왼손 원칙의 예외 (사용자 지시)
  - 세션 안 방향 focus: 모니터 번호 화면 `h j k l` (서 · 남 · 북 · 동) · `a s w d` 는 별칭 (사용자가 적은 키와 겹치면 그 방향 별칭만 꺼짐, 14.1)
  - 평소 방향 focus 기본값: `alt+h` `alt+j` `alt+k` `alt+l` · 별칭 없음 (설정 파일 `[focus]` 표를 직접 적었으면 그 값 유지 · 예전 `alt+a s w d` 도 그대로)
  - 주의: `alt+h` · `alt+j` · `alt+k` · `alt+l` 은 macOS 특수 문자 (˙ · ∆ · ˚ · ¬) 자리 → 켜 두면 그 문자 입력 불가 (`å ß ∑ ∂` 는 다시 입력됨) · 설정 창 Keys 탭에서 그 칸 `x` 로 끄거나 `[focus]` 표에서 바꿈 · `zonepad doctor` 충돌 목록 아래 경고 한 줄
  - 다중 매핑 `g` 그대로 · 모니터 순서 편집 `r` (별칭 `o`) · 분할 편집기 `t` (별칭 `=`) — 두 편집기는 위 항목
  - 키 표 요약

    | 화면 | 동작 | 왼손 키 (기본) | 별칭 |
    |---|---|---|---|
    | 평소 | 방향 focus | `alt+h j k l` (§20.3) | `[focus]` 설정 |
    | 모니터 번호 | 확정 | 숫자 · `alt` 놓기 · `space` | `return` |
    | 모니터 번호 | 커서 | `tab` · `shift+tab` | 화살표 |
    | 모니터 번호 | 세션 안 방향 focus | `h j k l` (§20.3) | `a s w d` |
    | 모니터 번호 | 다중 매핑 · 순서 편집 | `g` · `r` | — · `o` |
    | 프리셋 | 커서 확정 · 분할 편집기 | `space` · `t` | `return` · `=` |
    | 구역 | 커서 · 커서 자리 배치 | `tab` · `shift+tab` · `space` | 화살표 · `return` |
    | 창 선택 (다중) | 선택 끝 | `space` | `return` |
    | 분할 편집기 | 커서 · 선택 넓히기 | `w a s d` · `shift` | 화살표 · `h j k l` |
    | 분할 편집기 | 좁히기 · 넓히기 (`shift` = 행) | `q` · `e` | `[` · `]` |
    | 분할 편집기 | 칸 비우기 | `x` | `delete` |
    | 순서 편집기 | 되돌리기 · 기본 순서 | `z` · `c` | `delete` · — |
    | 모든 화면 | 한 단계 뒤로 | `esc` | `delete` |

  - 설정 `[keys]`: `confirm = "space"` · `multi = "g"` · `order = "r"` · `split_editor = "t"` · `session_focus = ["h", "j", "k", "l"]` (§20.3) · `notice = "b"` (모니터 번호 화면에서 떠 있는 알림에 답하기, 22절 · 적지 않았는데 다른 설정이 이미 `b` 를 쓰면 알림 키만 꺼지고 경고) · 같은 화면 안 두 동작에 같은 키 = 설정 오류 (줄 번호) · `[multi] key` 는 `[keys] multi` 의 옛 이름으로 계속 읽음 (둘 다 적으면 `[keys]` 우선 + 경고)
- 무료 · 라이선스 없음 (§26 ZP-66 · 기기 미확인) — 결제 중단 (2026-12-03) · 자세히 21절
  - 체험 · 라이선스 키 · 기기 수 제한 · 체험 종료 차단 없음 · 모든 기능 제한 없음
  - menu 「License… / 라이선스…」 · 「Deactivate This Mac / 이 Mac 해제」 · 「Manage Devices… / 기기 관리…」 · 라이선스 상태 줄 없음
  - `zonepad doctor` 마지막 줄 `license: not required (free build)` · `zonepad license …` 도 같은 줄 · 종료 코드 0
  - `~/Library/Application Support/Zonepad/license.json` 을 읽지도 쓰지도 않음 · 이전 개발판이 만든 파일은 그대로 남음 (지워도 됨)
- 전체 화면 해제 뒤 배치 보정 (예정 · §16.19 ZP-48 — 설치본에는 진단 기록만): Space 전환 대기 · 배치 뒤 다시 읽어 보정 (최대 2회) · 앱 최소 크기 대응 (배치 진단 기록 결과로 확정)

## 21. 무료 · 후원

- zonepad 는 무료 · 모든 기능 제한 없음 · 라이선스 키 · 체험 기간 없음
- 후원은 선택 — 마우스로 손을 뻗을 일을 덜어 줬다면 커피 한 잔 정도
- 후원 여부는 앱 동작과 무관 · 후원 확인 · 후원자 전용 기능 · 후원 독촉 알림 없음
- 후원은 대가 없는 선물 — 기능 · 지원 · 업데이트 약속 없음
- 여는 길: 설정 창 Support 탭 버튼 (menu 「zonepad 정보」) · CLI `zonepad support` → 후원 page 를 기본 브라우저로 엶 — menu 막대 메뉴에는 후원 항목 없음 (spec §26.7, 설치본 다음 build 부터)
- 후원 서비스: GitHub Sponsors (설정 Support 탭 · `zonepad support`) + Ko-fi (README · 사이트) — spec §26.4
- 현재 후원 주소: GitHub Sponsors `https://github.com/sponsors/Bruce-BC` · Ko-fi `https://ko-fi.com/sentim2`
- 앱 안 팝업 · 실행 횟수 기반 안내 없음
- 후원 interface (spec §26.6 · 설치본 `e806bad`)
  - menu 맨 아래 Quit 바로 위: 「Sponsor… / 후원…」 (GitHub Sponsors) · 「Buy Me a Coffee… / 커피 한 잔 사기…」 (Ko-fi) · 주소가 빈 항목은 숨김
  - menu 「About zonepad / zonepad 정보」 = 설정 창 Support 탭 (판 · build · 두 링크 버튼, `tab` · `return`)
  - CLI `zonepad support` = GitHub Sponsors · `zonepad support ko-fi` = Ko-fi · 빈 주소 = `support link not set` · `ko-fi link not set` (종료 코드 1)
  - README 맨 위 badge 2개 · 공개 저장소용 `docs/public-repo/.github/FUNDING.yml` (`github:` · `ko_fi:`) — 빈 주소 = 그 badge · 줄 없음
  - 주소 정본 1곳: 저장소 `support.json` (`{"github_sponsors": "…", "ko_fi": "…"}`) — 값 = `https://github.com/sponsors/<이름>` · `https://ko-fi.com/<이름>` · 고친 뒤 `scripts/build-app.sh` (안에서 `scripts/gen-support.sh` 가 README · FUNDING.yml 갱신 · 앱 묶음에 복사) → 설치
  - 형식이 틀린 값 = 앱은 숨김 (log `support-link-hidden`) · `build-app.sh` 는 경고만 내고 계속 (그 링크는 README · FUNDING.yml · 앱에서 숨김) · 엄격 검사 = 로컬 `scripts/gen-support.sh --check` (CI 에서는 안 씀) — 깨진 링크는 어디에도 안 나옴

## 22. 문제가 생겼을 때 — 오류 코드 · 보고서

- 오류 코드 `ZE` + 3자리 (spec §21.1) — 첫 자리 = 영역: 1 권한 · 2 입력 · 3 배치 · 4 설정 · 5 overlay · 모니터 · 6 라이선스 · 7 CLI · 9 비정상 종료 · 내부
  - CLI 실패는 코드가 있든 없든 전부 stderr — 첫 줄 `zonepad: ZE701 app is not running (socket …)` 또는 `zonepad: <내용>` · 성공만 stdout (이전 판은 실패 문구도 stdout) · 종료 코드는 그대로 (0 성공 · 1 실패 · 2 앱 실행 중 아님 · 3 · 64 사용법)
  - `--json` 실패 응답에 `"code"` 필드 · `zonepad doctor` 의 설정 오류 줄에도 코드 (`config error (line 4) ZE402: …`)
- 앱 log `~/Library/Logs/Zonepad/zonepad.log` (Console.app 에서도 `app.zonepad`) — 한 줄 예: `2026-12-02T23:10:04.512+09:00 ERROR ZE301 placement=- pid=… app="Brave Browser" target=… actual=… retries=3 build=…`
  - 창 제목 · 입력한 키 · 라이선스 키 · 이메일은 기록 안 함 · 홈 폴더는 `~`
  - 1 MB 넘으면 `zonepad.log.1` … `.3` 으로 돌림 (`placement.log` 도 같음)
  - 자세한 기록: `[debug] log_level = "debug"`
- 비정상 종료 감지: 다음 실행 때 알림 창 1회 「zonepad quit unexpectedly last time (ZE901) / 지난번 zonepad 비정상 종료 (ZE901)」 · 버튼 「Make Report / 보고서 만들기」 · 「Close / 닫기」 — 앞의 앱을 가리지 않는 떠 있는 창 · 키보드를 가져가지 않음 (다른 앱에서 누른 `return` 이 답이 되지 않음) · 마우스로 버튼 (첫 클릭에 동작) 또는 키보드로 prefix → 모니터 번호 화면에서 `b` → `return` (또는 `space`) = 보고서 만들기 · `x` = 닫기 · `esc` = 모니터 번호 화면으로 돌아감 (알림 그대로) · `show_on_prefix = false` 면 prefix 2번 · 알림 문구의 키 안내는 설정을 바꾸면 따라 바뀜 · 닫으면 다시 묻지 않음 (다음 비정상 종료 때 다시)
  - 알림이 떠 있는 동안에도 단축키 · `zonepad doctor` · CLI 그대로 동작 (클릭을 기다리지 않음)
  - 답하기 전까지 menu 맨 위에 「Last Run Quit Unexpectedly — Make Report… / 지난번 비정상 종료 — 보고서 만들기…」
  - `zonepad doctor` 줄 `last_exit: clean` 또는 `last_exit: abnormal 2026-12-02T23:01 (ZE901, crash report: found|none)` — 앱이 꺼진 상태 (`kill -9` 등) 의 crash report 는 macOS 가 crash 때만 남김 (`none` 이 정상)
  - 앱이 2초 넘게 멈추면 log 에 ZE902 (멈춘 시간 포함)
- 보고서 `zonepad report [--since 24h|7d] [--out <폴더>]` · menu 「Report a Bug… / 버그 보고…」 · 비정상 종료 알림 버튼 — 셋 다 같은 zip
  - 결과 `~/Library/Logs/Zonepad/reports/zonepad-report-<build>-<시각>.zip` · Finder 에서 선택된 상태 · 안의 파일 목록 출력
  - 내용: `summary.md` (build · macOS · 모니터 크기와 배율 · 기간 안 오류 코드 상위 10개 · issue 초안) · `doctor.txt` · `zonepad.log` · `placement.log` (있으면) · `config.toml` (`[license]` 값 가림) · `crash/*.ips` (최근 3개)
  - 네트워크 전송 · 자동 업로드 없음 · 앱이 꺼져 있어도 `zonepad report` 동작 (Finder 표시 · 지난 비정상 실행의 crash report 는 `--since` 보다 오래돼도 포함)
  - 업데이트 (`install.sh` · `install-local.sh`) 는 실행 중인 앱을 `zonepad quit` 로 정상 종료 → 업데이트 뒤 거짓 「비정상 종료」 알림 없음
  - 못 넣은 파일은 `summary.md` 「not included」 에 이유와 함께 · zip 자체를 못 쓰면 이유 출력 · 종료 코드 1
- issue 올리기: `docs/BUG_REPORTING.md` (검색 → 보고서 → 내용 확인 → 「버그 보고」 양식 · 제목 `[ZE301] …` / `[no-code] …`)
  - issue 를 받을 공개 저장소는 미정 (spec §21.6) — 그동안 menu 「Report a Bug… / 버그 보고…」 는 zip 과 이 가이드만 엶 · `[report] issues_repo = "owner/name"` 를 넣으면 양식 화면을 build · macOS · 오류 코드가 채워진 채 엶

## 23. 창 모드 — 일반 · 마그넷 · 고정

- 대상: zonepad 로 배치한 창만 · 배치한 적 없는 창은 어느 모드에서도 마우스로 자유
- 모드는 앱 전체에 하나 · 모든 모니터가 같은 모드 · 기본 `normal` (모니터별 모드는 v1.1 에서 없앰 — spec §23.6)

| 모드 | 마우스로 끌어 놓기 | 마우스로 크기 조절 |
|---|---|---|
| 일반 `normal` (기본) | 자유 | 자유 |
| 마그넷 `magnet` | 놓는 순간 커서 아래 구역에 붙음 · 끄는 동안 그 구역을 overlay 로 표시 · 구역 경계 근처 (구역 크기의 15 % 안) = 두 구역 병합 · `shift` 를 누른 채 놓기 = 이번 한 번 자유 | 놓은 뒤 각 변이 20 pt 안의 구역 경계로 맞춰짐 · 그보다 먼 변은 그대로 |
| 고정 `locked` | 끄는 동안 창은 따라 움직이고 「Locked」 표시 · 놓는 순간 기억한 자리로 되돌아감 | 같음 |

- 마그넷 기준 분할 = 그 모니터에서 마지막으로 쓴 프리셋 (모드는 하나지만 기준 분할은 모니터마다 따로) · 아직 배치한 적 없는 모니터에 놓기 = 자유 · 다른 모니터로 끌면 그 모니터의 기준 분할
- 고정: 배치가 끝난 frame 을 `~/Library/Application Support/Zonepad/locks.json` 에 기억 (앱 재시작 뒤 유지 · 창 제목 없음)
  - 모니터 위치 · 해상도를 바꾸면 기억한 자리도 그 모니터를 따라 이동 · 분리한 모니터의 기억은 삭제
  - 재시작 몇 초 뒤 이미 닫힌 창의 기억만 정리
  - 마우스 버튼을 누르고 있는 동안은 되돌리지 않음 · 창 테두리 바로 바깥 (크기 조절 자리) 을 잡아 끌어도 같음
  - 놓은 뒤 창의 바뀜이 멈추면 (0.25 초 조용 · 최대 1.5 초) 한 번 되돌림 (§23.7 ZP-101 · 이전 판 = 놓는 순간 확인)
  - 앱이 스스로 바꾼 frame 도 바뀜이 멈추면 (0.25 초 조용 · 최대 1.5 초) 한 번 되돌림 (이전 판 = 1 초 안에 되돌림) · 같은 창이 10 초 안에 5번 넘게 되돌려지면 고정 해제 + log `ZE305` (한 묶음 = 1번)
  - macOS 기본 타일 (창을 화면 위 끝으로 끌어 절반 배치 등) 로 놓은 경우 (§23.7 ZP-101 · 이전 판은 타일 도중 여러 번 되돌리며 버벅임 · 사용자 기기 확인 2026-12-03): macOS 가 창을 옮기는 frame 이 다 끝날 때까지 기다렸다가 한 번만 되돌림 — 바뀜이 0.25 초 멈추면 끝 (최대 1.5 초 · 버튼을 누르고 있는 동안은 기다림) · `ZE305` 횟수도 이 묶음 하나에 1
  - 마그넷 모드도 같음: 놓은 뒤 창이 자리를 잡으면 구역에 한 번 붙임
  - 진단: 설정 창 Advanced 「Log level」 = debug → 문제를 다시 재현 → menu 「Report a Bug… / 버그 보고…」 → 보고서의 `zonepad.log` 에 `trace=lock event=change|echo|burst-end|restore|ze305|reconfigure-hold|reconfigure-end` 줄 (pid · 앱 이름 · frame 숫자 · 창 제목 없음)
    - 끝나면 「Log level」 을 info 로 되돌림 (debug 는 log 가 많음)
    - 부록 — 설정 파일로 켜기: `config.toml` 의 `[debug] log_level = "debug"`
  - 키보드로 다시 배치 · 맞바꿈 (12절 `swap`) = 새 자리를 기억
  - 풀기: menu 「Unlock This Window / 이 창 고정 풀기」 · `zonepad unlock` · 모니터 번호 화면의 `[keys] unlock` (기본 없음 — 설정해야 동작) · 창 닫힘 · 앱 종료 · 모니터 분리 · 고정 아닌 모드로 바꿈
  - 허용: 최소화 · 전체 화면 · 다른 Space (돌아오면 기억한 자리 확인 · 다투기 횟수에 안 셈)
  - 고정된 창을 키보드로 다른 모니터 · 전체 화면 모니터로 옮기는 중에는 되돌리지 않음
  - 고정 모드의 창은 `[pinning] enabled = false` 여도 자기 구역을 고정한 것으로 취급
- 모드 바꾸기 (`~/Library/Application Support/Zonepad/modes.json` 에 저장 · 앱 재시작 뒤에도 유지 · 설정값과 같게 되돌리거나 `zonepad mode --reset` 이면 다시 config.toml 따름)
  - menu 「Window Mode / 창 모드」 → Normal · Magnet · Locked 세 항목 (check = 지금 모드 하나)
  - CLI `zonepad mode normal|magnet|locked` · `zonepad mode status` (`Mode: Magnet (saved)` — 모드 하나 + 출처 `config` · `saved`) · `zonepad mode --reset` · `--monitor` 인자는 없앰 (`--monitor was removed — the mode applies to every monitor`)
  - 단축키 `[keys] mode_cycle` (기본 없음) — 세션 밖에서 모든 모니터를 일반 → 마그넷 → 고정 순환 + 잠깐 `Mode: Magnet` 표시
  - 고정으로 바꾸면 모든 모니터의 이미 배치된 창을 지금 자리로 기억 · 고정에서 벗어나면 기억 지움
- 설정 (계속 유지하려면 여기에)

```toml
[window_mode]
default = "normal"      # normal · magnet · locked — 모든 모니터

[keys]
unlock = "v"            # 모니터 번호 화면에서 대상 창 고정 풀기 (기본 없음 · 모니터 번호 화면 키와 겹치면 ZE403)
mode_cycle = "ctrl+alt+m"   # 모드 순환 (기본 없음 · ctrl · alt · cmd 중 하나 필요 · prefix · focus · focus_control 과 겹치면 ZE403)
```

- 예전 config 의 `[window_mode] per_monitor` 는 오류 아님 → 경고 한 줄 (`window_mode.per_monitor is ignored since v1.1 — one mode for every monitor`) + 무시 · 예전 `modes.json` 의 모니터별 값은 읽을 때 버리고 모드 하나만 남겨 다시 씀
- menu bar 아이콘: 일반 = 기본 모양 · 마그넷 = 오른쪽 아래 자석 · 고정 = 자물쇠 (세 가지 · menu 첫 줄 `Mode: Magnet`) · 권한 없음 · Secure Input · 설정 오류가 있으면 그 아이콘이 먼저
  - Secure Input 아이콘이 자물쇠에서 다른 경고 모양으로 바뀜 (고정 모드와 구별)
- 마우스 이벤트는 마그넷 · 고정일 때만 듣기 전용으로 받음 · 일반이면 지금처럼 키보드만 · `zonepad doctor` 줄 `mode: magnet (saved) · mouse: listening` (모드 · 출처 `config|saved` · `listening|off`) · `settings:` 줄 `window mode <모드>`
- `locks.json` · `modes.json` 을 읽을 수 없으면 `.corrupt` 로 옮기고 빈 상태로 시작 (log `ZE404`) · 쓰기 실패 log `ZE405`
- 확인 전: 입력 모니터링 권한 창이 뜨는지 (손쉬운 사용 권한만으로 충분할 것으로 예상)

## 24. 다른 도구와 함께 쓰기 (예정 · Task 12 — 설치본 `e806bad` 에 없음)

- 충돌 종류 (spec §25.5): K1 같은 단축키 선점 · K2 키를 바꿈 (Karabiner-Elements 등) · K3 같은 창을 둘이 움직임 (yabai · AeroSpace · Rectangle 등 · macOS 15 가장자리 타일) · K4 다른 키 가로채기 (Hammerspoon · skhd 등) · K5 Secure Input (1Password 등) · K6 macOS 단축키
- 위험도: 높음 = 기본 설정 그대로 zonepad 핵심 동작을 막음 · 중간 = 특정 설정에서만 · 정보 = 설치만 됨 또는 남은 설정 파일

### 24.1 충돌 검사

- `zonepad doctor --conflicts` (앱이 꺼져 있어도 됨 · `--json` 가능) · 설정 창 Advanced 「Conflict check / 충돌 검사」 → 「Check now / 지금 검사」 · 앱 시작 · 설정 변경 때 자동 (결과가 바뀔 때만 `zonepad.log` 의 `event=conflict-check` 줄 · 화면 경고는 아직 없음) · 검사는 main 밖에서 (설정 창은 「Checking… / 검사 중…」 뒤 결과)
- 보는 것 (읽기만 · 쓰기 · 전송 없음): 실행 중 앱 · `/Applications` · `~/Applications` 의 알려진 도구 · macOS 단축키 · 가장자리 타일 설정 · 설정 파일 skhd `~/.config/skhd/skhdrc` → 없으면 `~/.skhdrc` · AeroSpace `~/.aerospace.toml` → 없으면 `~/.config/aerospace/aerospace.toml` · `~/.config/karabiner/karabiner.json` · `~/.hammerspoon/init.lua` (zonepad chord 와 겹치는 키만 남김 · 나머지 내용은 기록 안 함)
- 설정 파일의 겹침: 그 파일을 읽는 도구가 실행 중 = 높음 · 설치만 = 중간 · 둘 다 아님 (남은 파일) = 정보 · 한 mode 안에서만 쓰는 키 (skhd `mode < …` · AeroSpace main 아닌 mode) = 한 단계 낮춤
- Raycast · BetterTouchTool · Keyboard Maestro · Alfred 의 단축키는 읽지 않음 → 실행 중이면 「자체 단축키 확인」 안내만
- 출력 예: `high   K1  AltTab alt+tab (prefix) — Change zonepad's chord in Settings → Keys, or turn it off in AltTab.` · 끝에 `files: .skhdrc none · …` (`none` = 파일 없음 · `read` · `unreadable`)
- `zonepad doctor` 에 요약 1줄 `other tools: conflicts: N (high …, medium …, info …) · checked 16:05:12` (마지막 자동 검사 결과와 그 시각 · doctor 를 부를 때마다 다음 결과를 새로 검사) · `--conflicts` 끝 줄 `window mode: magnet (saved)` (`saved` = menu · CLI 로 바꾼 모드 · `config` = config.toml)

### 24.2 해결

| 경고 | 할 일 |
|---|---|
| 높음 K1 (같은 chord) | 설정 창 Keys 에서 zonepad prefix · focus chord 바꾸기 또는 그 도구의 단축키 끄기 |
| K2 (키를 바꿈) | Karabiner 규칙이 zonepad 키 (`alt` · `tab` 등) 를 바꾸는지 확인 |
| 높음 K3 (자동 tiling 도구 실행 중) | 창 관리 도구는 하나만 — 그 도구 종료 또는 일시 중지 |
| K3 macOS 가장자리 타일 + 마그넷 모드 | 시스템 설정 → 데스크탑 및 Dock 의 가장자리 타일 끄기 또는 마그넷 모드 끄기 |
| K5 Secure Input | 그 앱이 Secure Input 을 켠 동안 zonepad 키 못 받음 (menu bar 에 표시) |
| K6 macOS 단축키 | 시스템 설정 → 키보드 → 키보드 단축키에서 끄기 또는 zonepad chord 바꾸기 |

### 24.3 prefix 시험

- 설정 창 Advanced 「Prefix test / prefix 시험」 → 「Press the prefix… / prefix 눌러 보기…」 → 5초 안에 prefix 누르기 (그 키는 zonepad 가 삼킴 · 세션 안 열림)
- 결과: `Received alt+tab — the prefix reaches zonepad.` (정상) · `Received …, not alt+tab.` (prefix 를 눌렀다면 키 매핑 도구가 바꾸는 중일 수 있음, K2 · 아니면 다시 시험) · `Nothing reached zonepad in 5 s.` (prefix 를 눌렀다면 다른 앱이 먼저 가져가는 중일 수 있음, K1 · K4 · 아니면 다시 시험) — 원인을 단정하지 않음
- 손쉬운 사용 권한이 없거나 zonepad 키 tap 이 멈춰 있으면 시험 안 함 → `The key test needs Accessibility permission and zonepad's key tap running — see zonepad doctor.`

### 24.4 창 싸움 · QC 시험 창

- 배치가 끝난 창을 다른 도구가 다시 움직이면 `zonepad.log` 에 `WARN ZE306 … tools=<실행 중 K3 도구> cause=tool` 1줄 (배치 1번에 최대 1줄 · K3 도구가 없으면 `tools=- cause=unknown`) · zonepad 는 전처럼 1–3회 바로잡음 · 마우스 버튼을 누른 동안의 이동 (사용자 끌기) · zonepad 가 같은 창에 1 초 안에 요청한 frame 이 늦게 온 경우 · 늦게 온 animation 단계는 ZE306 아님 · 배치 시작 자리로 되돌림 · 같은 앱 다른 창의 자리로 옮김은 ZE306
- `zonepad debug qc-windows` — 키보드만으로 실행하는 순서:
  1. Terminal 에서 `zonepad doctor` → `build:` 가 Task 12 commit 이후인지 확인
  2. `zonepad debug qc-windows` (약 1분 · 시험 창 5개가 차례로 떠서 4분할 1 · 4분할 w · 오른쪽 반 · 대각 `1w` (전체) 로 옮겨짐 · 그동안 키보드 · 마우스 안 건드림)
  3. 끝 줄 `qc-windows: N/20 passed` · `FAIL` 줄이 있으면 그 줄과 `zonepad.log` 의 ZE3xx 줄을 보고서 (`zonepad report`) 와 함께 issue 로
- `min` (최소 크기 = 화면의 0.6 배) · `cells` (칸 단위) 시험 창은 원래 구역에 딱 맞지 않음 → 판정이 그만큼 봐줌 · `zonepad.log` 에 ZE301 · ZE302 가 남는 것은 정상
- `FAIL … not exercised (AX bypassed the override)` = `min` · `cells` · `async` 시험 창이 흉내 내는 동작을 그 배치에서 한 번도 거치지 않음 (macOS 가 다른 경로로 창을 옮김) → 그 줄은 판정 없음 · issue 에 그 줄 그대로
- 시험 창의 배치는 최근 분할 (`tab`) · 마그넷 기준 분할에 기록되지 않음 (시험 중 직접 한 배치는 기록됨) · 시험 창의 구역 고정 · 고정 모드 기억은 시험 창과 함께 사라짐

## 25. 모니터 hotswap (§30 ZP-108 · v1.1 Task 15 — 기본 동작 설치본 `058370d` · 수정 1차 · 2차 (§30.10) 설치본 `6046820` · §30.11 버벅임 수정 (묶음 착지 · 판 뒤 한 번 보임) · §30.11.4 전체 화면 간헐 실패 수정은 설치본 `d039de4` 에 있음 — 실기 확인 전)

- 두 모니터의 창 묶음을 한 번에 맞바꿈 — 창마다 prefix → 모니터 → 분할 → 구역을 반복하지 않음
- 입력: prefix → 모니터 번호 화면에서 모니터 키 A 를 누른 채 50 ms 안에 다른 모니터 키 B → 두 모니터 가장자리에 옅은 황색 빛 (간접조명처럼 안쪽으로 흐려짐 · 고르는 동안만 · 움직임 · 깜빡임 없음) + 두 번호 아래 `⇄` → 두 키를 거의 함께 뗌 (뗀 간격 100 ms 안) = 실행 · 세션 끝
  - 순서 무관 (A ⇄ B = B ⇄ A) · `0` = 지금 창의 모니터
  - 한 키를 먼저 떼고 다른 키를 더 오래 누름 = hotswap 취소 · 나중에 뗄 (아직 누른) 모니터의 분할 화면
  - A 의 분할 화면 = A 를 누른 채 50 ms 지난 뒤 (그 전에 A 를 떼거나 다른 키를 누르면 바로) — 분할 키 입력은 지연 없이 바로 동작 · 50 ms 뒤의 B · A 를 뗀 뒤의 B = 분할 키 (전과 같음)
  - `show_on_prefix = false` 의 대기 단계 · 즐겨찾기 순환 중 숫자에서도 같음
- 맞바꾸는 창: 두 모니터에 보이는 창 전부 (창 가운데가 그 모니터 안) · 최소화 · 다른 Space 창 제외 · 다른 모니터 창 그대로
- 자리
  - 구역에 맞는 창 (어느 분할의 어느 구역 · 병합 구역과 각 변 4 pt 안) = 상대 모니터의 같은 구역 (방향 · 해상도가 달라도)
  - 그 밖의 창 = 크기 그대로 · 창 가운데의 화면 (menu bar · Dock 뺀 영역) 안 비율 위치 · 상대 화면 안으로 밀어 넣음 · 상대 화면보다 큰 변만 그 크기로 줄임
  - 크기를 못 바꾸는 창 = 위치만 · 최소 크기 제약 = 앱이 정한 크기
- 모든 창이 함께 움직임 (다중 매핑 동시 배치와 같은 animation) · focus 그대로
- 전체 화면 창 (전체 화면에서 menu bar 가 보이는 설정 포함): 전체 화면 해제 → 창마다 해제 끝 (같은 창 크기 3회 · 약 3 s 상한) → 창 목록 다시 읽어 맞바꿈 → 그 창은 상대 모니터에서 다시 전체 화면 · 상한 안에 안 끝나면 경고음 · 아무것도 안 옮김
- 고정 모드 (23절) 창의 기억 · 구역 고정 기록 (12절) = 새 자리로 갱신 → 고정 모드가 원래 모니터로 되돌리지 않음 · 최근 분할 (5절) 기록 없음
- 되돌리기: 같은 chord 다시 = 원래대로 (구역 창 정확히 · 그 밖의 창 1 pt 안)
- 경고음
  - 번호 화면으로 돌아감: 같은 모니터 둘 (A+A · `0` 과 지금 모니터 번호) · 없는 번호 · 모니터 1개뿐 · `0` 을 풀 수 없음
  - 아무것도 안 옮김 · 세션 끝: 두 모니터 중 하나라도 화면을 덮는 창을 판정 불가 (13절) · 전체 화면 해제가 상한 안에 안 끝남 · 두 모니터 모두 창 없음
  - `⇄` 대기 중 다른 키 = 경고음 · `esc` = 번호 화면으로 (아무것도 안 옮김)
- 다중 매핑 묶음 진행 중 (11.2절) = chord 꺼짐 (B 는 분할 키)
- 설정 (14절): `[hotswap] enabled = true` — 설정 창 General 「Monitor hotswap」 · 조정값은 Advanced (§32 ZP-110): `chord_ms = 50` (20–200 ms, 「Hotswap: together within (ms)」 · 잘 안 잡히면 늘림) · `release_ms = 100` (20–400 ms, 순차 뗌이 hotswap 으로 잡히면 줄임) · `fullscreen_timeout_ms = 3250` · `fullscreen_revealed = keep` (`swap` = 해제로 드러난 창도 맞바꿈) · `glow_strength = 0.55` · `glow_fall_ms = 120` · `[animation] plate_cover = 0.6` · `reveal_fade_ms = 120`
