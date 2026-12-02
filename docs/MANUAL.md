# zonepad 사용 매뉴얼 — v0.1.0 프로토타입

- 대상 판: tag `v0.1.0-prototype`
- 목적: 마우스 없이 키보드만으로 focus 된 창을 「모니터 → 프리셋 → 구역」 순서로 항상 같은 자리에 놓는 macOS 수동 tiling 도구
- 환경: macOS 14 이상 · Apple Silicon / Intel · 모니터 여러 대 지원
- 범위: 이 문서는 프로토타입에 실제로 들어 있는 동작만 설명 · 아직 연결되지 않은 기능은 「10. 다음 버전」

---

## 1. 설치

### 1.1 dmg (GitHub Release)

1. Release `v0.1.0-prototype` 에서 `Zonepad-0.1.0-<commit>.dmg` 내려받기
2. dmg 를 열고 `Zonepad.app` 을 `Applications` 로 끌어 놓기
3. 처음 한 번 quarantine 해제: `xattr -dr com.apple.quarantine /Applications/Zonepad.app`
4. `Zonepad.app` 실행 → 손쉬운 사용 승인 (2절)

- CI dmg 는 임시(ad-hoc) 서명 · 새 판을 설치할 때마다 손쉬운 사용 재승인 필요

### 1.2 소스에서 빌드 (권장 — 권한이 빌드 사이에 유지됨)

```sh
scripts/create-dev-certificate.sh --yes   # 처음 한 번: 개발용 서명 인증서 zonepad-dev
scripts/build-app.sh                      # dist/Zonepad.app
scripts/install-local.sh                  # ~/Applications/Zonepad.app + ~/.local/bin/zonepad
open ~/Applications/Zonepad.app
```

- `zonepad-dev` 인증서로 서명하면 다시 빌드 · 설치해도 손쉬운 사용 승인이 유지됨
- 설치본이 임시 서명이면 `install-local.sh` 가 경고를 출력
- 설치본의 build commit 확인: `/usr/libexec/PlistBuddy -c 'Print :ZonepadBuildCommit' ~/Applications/Zonepad.app/Contents/Info.plist`

## 2. 권한 — 손쉬운 사용

- 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용 → `Zonepad` 켜기
- 확인: `zonepad doctor` → `Accessibility: trusted` · `event tap: running`
- 권한이 없으면 키 가로채기를 멈추고 menu bar 아이콘에 「권한 없음」 표시

## 3. 기본 흐름

```
alt+tab ──▶ 모니터 번호 표시 ──번호──▶ 프리셋 화면 ──프리셋 키──▶ 구역 화면 ──구역 키──▶ 배치
```

1. `alt+tab` (prefix) 한 번 → 모든 모니터에 번호가 바로 표시
2. 모니터 번호 `1` `2` `3` … → 그 모니터의 프리셋 화면 · `0` = 지금 창이 있는 모니터
3. 프리셋 키 `1 2 3 q w e a s d` → 구역 화면
4. 구역 키 `1`–`9` → 손가락을 모두 떼면 배치

- 예: `alt+tab` → `2` → `3` → `1` = 2번 모니터를 4분할한 왼쪽 위에 배치
- 화면에 아무 입력이 없으면 3초 (`modal_timeout_ms`) 뒤 자동 종료
- 예전처럼 prefix 를 두 번 눌러야 번호가 뜨게 하려면 설정 `[overlay] show_on_prefix = false`

## 4. 키 표

| 화면 | 키 | 동작 |
|---|---|---|
| 평소 | `alt+tab` | 세션 시작, 모니터 번호 표시 |
| 평소 | `alt+h` `alt+j` `alt+k` `alt+l` | 서 · 남 · 북 · 동 방향 창으로 focus |
| 모니터 번호 | `1`–`9` · `0` | 모니터 선택 (`0` = 현재 모니터) |
| 프리셋 | `1 2 3 q w e a s d` | 프리셋 선택 |
| 프리셋 | `tab` | 가장 최근 쓴 프리셋 선택 (모니터 무관, 5절) |
| 프리셋 | `return` | 그 모니터의 맨 앞 창으로 focus 만 이동 (배치 없음) |
| 구역 | `1`–`9` | 구역 선택 · 누른 채 다른 키를 더하면 병합 (6절) |
| 구역 | `tab` · `shift+tab` | 미리보기 판을 다음 · 이전 구역으로 이동 |
| 구역 | `return` | `tab` 으로 고른 구역에 배치 |
| 모든 화면 | `esc` · `delete` | 한 단계 뒤로 (7절) |

- 키는 물리 위치 기준 — 한글 입력 상태에서도 같은 키로 동작

## 5. 최근 분할 — 프리셋 화면의 `tab`

- 모니터 번호를 고르면 프리셋 화면에서 (모니터와 무관하게) 가장 최근에 쓴 프리셋 칸이 둥근 테두리로 강조되고 칸 아래에 키캡 `⇥ tab` 표시
- `tab` = 그 프리셋 선택 → 바로 구역 화면
- 기록이 없으면 강조 없음, `tab` = 경고음
- 기록은 앱이 켜져 있는 동안만 · 앱을 다시 켜면 비어 있음 · 횟수는 세지 않음

## 6. 구역 병합

- 첫 번째로 누른 구역 키가 기준 · 그 키를 누른 채 다른 키를 누르면 합친 모양이 미리보기로 보이고, 떼면 풀림
- 모든 손가락을 뗀 순간의 모양으로 배치
- 합친 모양이 직사각형일 때만 허용

| 프리셋 | 배열 | 허용 예 | 거부 예 |
|---|---|---|---|
| `3` 4분할 | `1 2 / 3 4` | `1+2` (위 절반) · `1+3` (왼쪽 절반) · `1+2+3+4` | `1+4` · `2+3` |
| `q` 6분할 | `1 2 5 / 3 4 6` | `1+2+3+4` (왼쪽 큰 구역) · `5+6` | `1+3+5` |

## 7. `esc` · `delete` — 한 단계 뒤로

| 지금 화면 | 누르면 |
|---|---|
| 구역 | 프리셋 화면 (누르던 병합 · 미리보기 판은 버림) |
| 프리셋 | 모니터 번호 화면 |
| 모니터 번호 | 종료 |

- 바로 그만두기: `esc` 를 여러 번, 또는 3초 기다리기

## 8. 기본 프리셋

| 키 | 이름 | 배열 |
|---|---|---|
| `1` | single | 전체 |
| `2` | halves | 좌 · 우 |
| `3` | quarters | 2×2 |
| `q` | sixths | `1 2 5 / 3 4 6` |
| `w` | main-left | `1 1 2 / 1 1 3` (왼쪽 큰 칸 + 오른쪽 2칸) |
| `e` | main-top | `1 1 / 1 1 / 2 3` (위 큰 칸 + 아래 2칸) |
| `a` | thirds | 세로 3등분 |
| `s` | rows-2 | 가로 2등분 |
| `d` | rows-3 | 가로 3등분 |

- 설정 `[presets.<키>]` 로 바꾸기 (9절)

## 9. 설정 `~/.config/zonepad/config.toml`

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
list = ["1.3.12", "2.q.1234"]   # 다음 버전에서 ` (grave) 순환에 사용 (15절) · 지금은 zonepad list favorites 로 확인만

[pinning]
enabled = true             # 다음 버전에서 구역 잠금에 사용 (15절)

[focus_control]
labels = "12345qwertasdfgzxcvb"   # 다음 버전: 창 hint 키 (15절) · 1–20개 · 중복 없음 · 잘못된 값 = 설정 오류

[presets.q]
name = "sixths"
grid = ["1 2 5",
        "3 4 6"]
```

- 주소 형식 `모니터.프리셋.구역` — 예: `1.3.12` = 1번 모니터 · 4분할 · 1+2 (위 절반)
- 전체 키 목록과 검증 규칙: `README.md` 9절

## 10. animation

- `ghost` (기본): 반투명 판이 목표 구역으로 spring 이동, 실제 창은 끝에 한 번 이동
- `live`: 실제 창이 화면 주사율에 맞춰 이동
- `none`: 즉시 이동
- macOS 「동작 줄이기」를 켜면 창 이동은 즉시, overlay 는 fade 만

## 11. CLI `zonepad`

| 명령 | 동작 |
|---|---|
| `zonepad place 2.3.1 [--app Safari]` | 키 입력과 같은 엔진으로 배치 (지정 앱의 창 또는 focus 창) |
| `zonepad focus west\|east\|north\|south` | 방향 focus |
| `zonepad focus monitor 2` | 모니터 focus |
| `zonepad list monitors\|presets\|windows\|favorites [--json]` | 목록 |
| `zonepad pin on\|off\|status\|clear` | 배치 구역 고정 켜기 · 끄기 · 상태 · 기록 지우기 (지금은 기록만, 잠금 표시는 다음 버전) |
| `zonepad doctor` | 권한 · 설정 · 단축키 충돌 점검 |
| `zonepad reload` · `zonepad quit` | 설정 다시 읽기 · 앱 종료 |

## 12. menu bar

- 상태 표시: 정상 · 권한 없음 · Secure Input · 설정 오류 (줄 번호)
- 항목: 설정 다시 읽기 · 설정 열기 · 로그인 시 시작 · 종료

## 13. 문제 해결

| 증상 | 확인 · 조치 |
|---|---|
| `alt+tab` 에 반응 없음 | `zonepad doctor` → `Accessibility: trusted` · `event tap: running` 인지 · 아니면 손쉬운 사용 다시 켜기 |
| 새로 빌드한 뒤 권한이 풀림 | 임시 서명 설치 — `scripts/create-dev-certificate.sh --yes` 후 다시 빌드 · 설치 |
| 비밀번호 입력 중 반응 없음 | Secure Input 중에는 macOS 가 키 가로채기를 막음 (menu bar 에 표시) |
| 기대한 기능이 없음 | 설치본 build commit 확인 (1.2절) |
| 설정이 안 먹힘 | menu bar 의 오류 줄 번호 · `zonepad doctor` |

## 14. 알려진 한계 (프로토타입)

- 모니터 번호 화면에서 `h j k l` · 화살표는 focus 만 옮기고, 이어서 배치하면 세션을 시작할 때의 창이 움직임 → 다음 버전에서 새 focus 창을 대상으로
- 모니터 번호 화면의 `tab` 은 경고음뿐 (모니터 이동은 다음 버전, 15절) · `f` (창 번호) 는 화면 연결 전 · 반응 없음
- 모니터 이동 직후 약 0.6초 동안 `zonepad list windows` 에서 그 창이 빠질 수 있음 (배치 결과는 정상)
- 최근 분할 기록은 앱 재시작 시 사라짐

## 15. 다음 버전 (예정, 프로토타입에 없음)

- 즐겨찾기 순환: 모니터 번호 화면에서 `` ` `` (grave, 1 왼쪽 키) → `[favorites] list` 1번 미리보기 · 순환 안에서 `tab` = 다음 · `shift+tab` = 이전 · alt 를 놓거나 `return` 으로 확정 · `esc` = 모니터 번호 화면 (모니터 번호 화면의 `tab` 은 즐겨찾기가 아니라 모니터 이동, 아래)
- 창 번호 hint: 모니터 번호 화면에서 `f` → 앞에서부터 창마다 label 키 표시 → 고르면 그 창 focus · 키 집합 = 설정 `[focus_control] labels` (기본 `12345qwertasdfgzxcvb`, 최대 20개 · 21번째 창부터 label 없음)
- 세션 안 방향 focus 후 그 창을 바로 배치
- 배치 구역 고정: 배치한 창의 자리를 잠가 다른 창 배치 때 제외 · menu bar 「배치 구역 고정」 toggle
- prefix 반응 시간 측정 (`zonepad doctor` 의 `prefix → overlay: N ms`) · `build:` 표시
- focus-control: `alt+`` → 모든 창을 카드 격자로 펼쳐 키로 고른 뒤 바로 배치 단계로
- 와일드카드 (기본 켜짐 · `[wildcard] enabled = false` 로 끄기): `alt+tab` → `tab` = 커서가 빈 모니터로 → alt 놓기 = 확정 → `tab` = 최근 분할 → 구역 키
- 빈 모니터 기준: 옮길 창을 뺀 다른 창 · 고정 구역이 모니터 사용 영역의 10 % 넘게 겹치지 않은 모니터 · 여럿이면 옮길 창이 없는 모니터 → 번호 작은 순 · 없으면 첫 `tab` 도 다음 번호
- 빈 모니터 표시: 모니터 번호 화면에서 첫 `tab` 이 갈 모니터 번호 아래 키캡 `⇥ tab` · 빈 모니터가 없거나 와일드카드를 끄면 키캡 없음
- 최근 분할은 모니터 무관 · 아직 배치 기록이 없을 때만 모니터 방향 기본값 (가로형 `2` 좌우 · 세로형 `s` 위아래)
- 모니터 화면 tab: `tab` · `shift+tab` = 모니터 커서 다음 · 이전 번호 (끝에서 처음으로 순환) · alt 를 누른 채 움직였으면 alt 놓기 = 확정 · `return` = 확정 · 움직이지 않았으면 alt 를 놓아도 그대로 (프로토타입은 이 화면 `tab` = 경고음)
- 커서 표시: 커서 모니터 번호에 둥근 링 · 그 모니터는 밝게 · 나머지 모니터는 더 어둡게
- 커스텀 분할: 프리셋 화면 `=` → 키보드로 격자 크기 · 구역을 그려 `z x c` 칸에 저장 · 모니터 순서: 모니터 화면 `o` → 원하는 순서대로 번호 누르기 (지금은 설정 파일 `[presets.<키>]` · `[monitors] order` 로만 가능)
- 화살표 선택: 모니터 번호 화면 ← → ↑ ↓ = 그 방향 (±45°) 의 가장 가까운 모니터로 커서 이동 · 그쪽에 모니터가 없으면 경고음 (순환 없음) · return = 확정 (세션 안 방향 focus 는 `h j k l` 만)
- 프리셋 화면 화살표: 첫 화살표 = 최근 분할 칸 (없으면 `1`) 에 커서 · 이후 `1 2 3 / q w e / a s d` 배열 위 이동 · 없는 프리셋 건너뜀 · 가장자리 경고음 · return = 커서 프리셋 선택 (커서 없이 return 은 기존대로 그 모니터 앞 창 focus)
- 구역 화면 화살표: `tab` 커서와 같은 커서를 격자 위 방향으로 이동 · 고정 구역 건너뜀 · return = 배치
- `esc` 로 이전 단계에 가면 모니터 · 프리셋 · 구역 커서 모두 초기화
- `zonepad list monitors` 에 방향 (`landscape` · `portrait`) 과 `empty` 열 · `zonepad doctor` 에 `wildcard: on|off`
- 대각 병합: 두 구역을 누르면 감싸는 직사각형으로 — 4분할 `1+4` = 전체 · 6분할은 아래 `1 2 3 / q w e` 항목 (프로토타입에서는 6절 표대로 `1+4` 거부)
- 배치 진단 기록: 설정 `[debug] placement_trace = true` (기본 false) → 배치마다 시작 · 전체 화면 해제 확인 읽기 · 적용 frame · 0.2 · 0.5 · 1.0 초 뒤 frame · Space 전환 시각을 `~/Library/Logs/Zonepad/placement.log` 에 한 줄씩 · 창 제목은 기록 안 함 · 끄면 파일 안 만듦 (전체 화면 해제 뒤 어긋남 원인 확인용)
- 6분할 `q` 구역 키: 위 줄 `1 2 3` · 아래 줄 `q w e` (키보드 손 모양 그대로, 한영 무관) · 6분할에서 숫자 `4`–`6` 은 구역 키 아님 (프로토타입은 `1 2 5 / 3 4 6`)
- 6분할 2/3 분할: `1+w` · `q+2` = 왼쪽 2/3 · `w+3` · `2+e` = 오른쪽 2/3 · `1+e` · `q+3` = 전체 · `1+3` = 위 줄 · `q+e` = 아래 줄 · `1+q` = 왼쪽 1/3
- 6분할 직후: 프리셋으로 누른 `q` 를 떼는 것은 구역 입력 아님 (구역 `q` 는 새로 누를 때만)
- 구역 화면의 번호 · 고정 표시 · `tab` · 화살표 커서 순서 = 격자 글자 · 읽는 순서 (위 → 아래, 왼 → 오른)
- 주소 · CLI: 구역을 격자 글자로 표기 (`2.q.12qw`) · 입력은 글자 · 숫자 둘 다 (`2.q.1w` = `2.q.15`) · `zonepad place` 응답은 덮는 구역 전체 (`2.q.1w` → `placed 2.q.12qw`)
- 격자 설정: `[presets.q] grid` 를 직접 적었으면 그 격자 그대로 (숫자 격자도 동작) · 공백 없는 줄 `"123"` 은 한 글자 = 한 칸 · 한 격자에 같은 구역을 두 글자로 (`4` 와 `q`) 쓰면 설정 오류 (줄 번호)
- 즐겨찾기 경고: 6분할 즐겨찾기가 있고 격자가 기본값이면 `favorites: q zones follow 123/qwe since v1.1` 경고 한 줄 · 자동 변환 없음 (옛 `2.q.1234` = 새 격자의 `1 2 3 q`)
