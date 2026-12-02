# zonepad 설계 문서

- 작성일 2026-12-02 · 상태: 사용자 승인(2026-12-02, 「writing-plans부터 구현까지 진행」 지시) · 작업 키 `zonepad-design` → 구현 `zonepad-v1`
- 이름 `zonepad`는 임시 작업명 — 변경 가능
- 표기: **[사용자]** 사용자가 말한 것 · **[제안]** 작성자가 채운 것(뒤집을 수 있음) · **[확인]** 이 Mac에서 직접 확인한 사실
- 사실 확인 조사 원문: `docs/research/2026-12-02-facts.md`

## 0. 한 줄 정의와 핵심 지표

- 정의: macOS 전용, 키보드만으로 focus된 창을 「모니터 → 프리셋 → 구역」 순서로 항상 같은 자리에 놓는 경량 수동 tiling manager
- 지표 1: 통과한 실행 경로 수 — §8.1의 3개 중
- 지표 2: 구현하고 시험한 요구사항 수 — §8.2의 ZP 항목 중

## 1. 의도와 이유

- [사용자] 화면 확인이 힘들고 마우스를 쓰는 상황이 불편함
- [사용자] 최종 상태: yabai를 지우고 키보드만으로 멀티모니터 tiling
- [제안] 해석: yabai의 bsp 자동 배치는 창 개수·순서에 따라 자리가 바뀌어 결과를 눈으로 확인해야 함 — 같은 키 순서가 항상 같은 결과를 내면 확인이 필요 없음
- [확인] 현재 환경: yabai(bsp + scripting addition) + skhd 약 60개 binding, 모니터 3대(왼쪽 LG FHD · 가운데 LG FHD · 오른쪽 내장), macOS 26.6.1, Swift 6.3.2

## 2. 목표 · 비목표 · 반목표

### 목표

- 4단계 흐름(관찰 → 모니터 결정 → 프리셋 결정 → 구역 매핑)으로 창 배치 [사용자]
- 구역 병합: 4분할에서 가로·세로 긴 구역, 6분할에서 큰 구역 [사용자]
- prefix가 herdr·터미널 agent·기존 도구와 겹치지 않고 설정으로 변경 가능 [사용자]
- yabai 없이 일상 운용 가능: 배치 + 창 focus 이동 [사용자 목표에서 도출]
- 가벼운 실행: 대기 중 CPU 0%, 메모리 40 MB 이하, 키 입력부터 창 이동 시작까지 100 ms 이하(측정 목표값) [제안]
- 지금 고르는 대상에 lock-on 되는 overlay 표현과 macOS다운 창 이동 animation [사용자]
- 가벼운 개발: Xcode project 없이 SwiftPM, 외부 의존성 1개 이하 [제안]

### 비목표 — v1에서 만들지 않음

- Space 전환 · 창을 다른 Space로 이동 [사용자 — 추천안 채택] — 이 중 Space 전환은 향후 update(§15)에서 다룸
- 창 자동 배치(새 창이 뜰 때 자리 지정) · bsp류 자동 tiling
- 창 swap · resize 단축키 · layout 저장과 복원 · 앱별 규칙
- 마우스 drag 배치 · 창 테두리
- 애니메이션은 비목표에서 제외 — 2026-12-02 사용자 지시로 범위에 포함(§5.10)

### 반목표 — 동작해도 실패로 보는 것

- 사용자가 지정하지 않은 다른 창이 움직임
- 같은 키 순서가 상황에 따라 다른 자리에 창을 놓음
- SIP 해제나 비공개 API 주입이 필요함
- 터미널 agent(Claude Code · Codex) · herdr · tmux의 키를 가로챔
- overlay가 focus를 빼앗아 배치 대상 창이 바뀜
- animation이 끝날 때까지 다음 키 입력을 기다리게 함
- 화면의 실제 밝기 · 색 설정을 바꿈 — 비정상 종료 시 어두운 화면이 남음

## 3. 제약 — 이 Mac에서 확인한 것

| 키 | 점유자 | 근거 |
|---|---|---|
| `ctrl+a` | herdr prefix · tmux | `~/.config/herdr/config.toml:5` · `~/.tmux.conf:47` |
| `ctrl+space` · `ctrl+alt+space` | macOS 입력 소스 전환 | symbolic hotkey 60 · 61 |
| `cmd+space` | Raycast | `raycastGlobalHotkey = Command-49` |
| Caps Lock | 한/영 전환 | `TISRomanSwitchState = 1` |
| `ctrl+←` `ctrl+→` `ctrl+↑` | Space 이동 · Mission Control | symbolic hotkey 79 · 81 · 32 |
| `alt` · `shift+alt` · `ctrl+alt` + hjkl · 숫자 등 약 60개 | skhd → yabai | `~/.config/skhd/skhdrc` — yabai 제거 시 반납 |
| `ctrl+글자` · `esc` · `shift+tab` | 터미널 agent · vim · readline | 전역 prefix 후보에서 제외 |
| `alt+space` · `alt` 두 번 tap | ChatGPT 앱 launcher 기본값 · Claude desktop Quick Entry 기본값 | 조사 6절 — 2026-07 이후 새 ChatGPT desktop 앱의 기본값은 미확인 |

- 키보드 3종 연결(내장 · Bluetooth GK993B · Logitech receiver) — 오른쪽 modifier 배열이 달라 modifier 단독 tap은 기본값으로 부적합
- 코드 서명 인증서 0개 — ad-hoc 서명은 코드가 바뀌는 빌드마다 손쉬운 사용 권한 재승인 필요(조사 3절), §7.3 참조
- Space: 내장 3개 · 외장 각 1개, 공개 API로는 창을 다른 Space로 못 보냄
- 모니터 번호: yabai 번호(2 · 3 · 1)가 물리 위치와 어긋남

## 4. 접근 방식

| 안 | 내용 | 얻는 것 | 잃는 것 |
|---|---|---|---|
| A. native Swift menu bar 앱 **(선택)** | AppKit + Accessibility API + CGEventTap, SwiftPM 단일 실행 파일 | 가장 가볍고 chord 병합 · overlay · CLI를 모두 직접 제어, SIP 불필요 | 직접 작성할 코드가 가장 많음 |
| B. Hammerspoon 위의 Lua script | `hs.hotkey.modal` · `hs.window` · `hs.canvas` 조합 | 하루 안에 시제품, 컴파일 없음 | Hammerspoon 상주(메모리 · Lua 경유 지연), 독립 앱이 아님 |
| C. skhd mode + `yabai --grid` | 이미 설치된 도구의 mode 기능으로 4단계 흉내 | 코드 0줄 | yabai 제거 목표와 충돌, 동시 누름 병합 · 구역 overlay 불가 |

- 선택 근거: 최종 상태가 「yabai 제거 + 독립 앱」이라 C 탈락, 「가볍게」가 요구라 B 탈락
- 제외: Electron · Tauri(webview 상주), Rust(overlay에 어차피 AppKit 필요)
- C의 쓸모: Swift 착수 전에 키 순서의 손맛만 확인하는 버리는 시험용 — 선택 사항

### 키 입력 계층 [제안]

- 1차 구현: CGEventTap — 이 Mac에서 skhd가 같은 방식으로 `alt` 계층을 잡고 있어 동작 근거 있음, 키를 뗀 시점 감지와 modal 중 키 삼킴 가능
- 대안: Carbon `RegisterEventHotKey` — macOS 26.6.1에서 `alt+tab`과 modifier 없는 키의 등록은 성공(조사 1절 로컬 실측, 키 전달은 미측정)
  - 대안으로만 두는 이유: 등록 뒤 `alt` 계열 전달이 끊긴다는 보고, 일부 앱의 내장 터미널에서 무시된다는 보고
- 입력 계층은 protocol 뒤에 두어 교체 가능하게 함, 착수 첫 작업에서 두 방식을 작은 시험으로 비교 후 확정
- 공통 한계: Secure Input 중에는 두 방식 모두 prefix 뒤의 숫자 · 글자 키를 받지 못함(조사 2절)
- 위험: 키 가로채기가 켜진 채 손쉬운 사용 권한을 끄면 system 전체 입력이 멈춘다는 보고 — 대응은 §7.2

## 5. 동작 설계

### 5.1 용어

- 모니터 번호: 물리 위치 왼쪽부터 1 · 2 · 3 (x 좌표 오름차순, 같으면 위쪽 먼저) [제안]
- 프리셋: 모니터를 나누는 틀, 키 9개 `1 2 3 / q w e / a s d`에 하나씩 [사용자]
- 구역: 프리셋 안의 칸, 번호 1–9 [사용자]
- 주소: `모니터.프리셋.구역` — 예 `1.3.12` = 1번 모니터 · 4분할 · 구역 1+2. 키 순서 · CLI 인자 · 설정이 같은 표기를 씀 [제안]

### 5.2 키 흐름

```
대기 ──prefix──▶ 준비 ──prefix──▶ 관찰 (모든 모니터에 번호 표시)
                  │ 1..N 또는 0      │ 1..N 또는 0
                  ▼                  ▼
               모니터 n 선택: 프리셋 고르기 화면 ──enter──▶ 모니터 n으로 focus 이동, 대기
                  │ 1 2 3 q w e a s d
                  ▼
               구역 선택: 모니터 n 위에 구역 번호 표시
                  │ 번호를 누르고(여러 개 동시 가능) 모두 뗌
                  ├─ 합친 모양이 직사각형 → 창 배치, 대기
                  └─ 아니면 빨간 표시, 구역 선택 유지
```

- 오버뷰(0단계, 관찰 전): 향후 update — §15 [사용자]
- 관찰: prefix 2회로 모니터별 번호 표시 [사용자]
- 모니터 결정: prefix 다음 번호 [사용자], `0` = 창이 지금 있는 모니터 [제안]
- 프리셋 결정: `1 2 3 q w e a s d` [사용자]
- 구역 매핑: 번호 1–9 [사용자]
- 배치 대상: prefix를 누른 순간 focus된 창, 이후 단계에서 바뀌지 않음 [제안]
- `esc` 취소 · `backspace` 한 단계 뒤로 · 단계 진입 후 3초 안에 유효한 입력이 없으면 취소(설정값) [제안]
- modal 중에는 모든 키를 삼킴, 그 단계에 없는 키(범위 밖 모니터 번호 · 프리셋에 없는 구역 · 거부된 프리셋의 키 · 무관한 글자)는 거부 표시 후 상태 유지 — 잘못 친 나머지 키가 터미널 agent 등으로 새지 않음 [제안]
- 취소는 `esc`와 시간 초과뿐, 시간은 단계 진입 시점부터 재고 거부된 키로는 늘어나지 않음 [제안]
- modal 중 `alt`가 눌린 채여도 같은 키로 인식 — prefix에서 손을 늦게 떼도 동작 [제안]
- 매번 4단계를 모두 거침, 모니터가 프리셋을 기억하지 않음 — 같은 4타가 항상 같은 자리 [제안]
- 키는 글자가 아닌 물리 위치(keycode)로 인식 — 한글 입력 상태에서도 동일 [제안]

### 5.3 기본 프리셋 9종

| 키 | 이름 | 구역 배치 | 출처 |
|---|---|---|---|
| `1` | 분할 없음 | `1` | [사용자] |
| `2` | 좌우 2분할 | `1 2` | [사용자] |
| `3` | 4분할 | `1 2` / `3 4` | [사용자] |
| `q` | 6분할 | `1 2 5` / `3 4 6` | [사용자] |
| `w` | 비대칭(가로) | 왼쪽 2/3 큰 칸 1 + 오른쪽 1/3 위 2 · 아래 3 | [사용자] 비대칭 · [제안] 비율 |
| `e` | 비대칭(세로) | 위 2/3 큰 칸 1 + 아래 1/3 왼쪽 2 · 오른쪽 3 | [사용자] 세로용 비대칭 · [제안] 모양 |
| `a` | 3열 | `1 2 3` | [제안] |
| `s` | 상하 2분할 | `1` / `2` | [제안] |
| `d` | 3행 | `1` / `2` / `3` | [제안] |

- 사용자가 말한 프리셋 번호 1–6을 키 `1 2 3 q w e` 순서에 대응시킴 [제안]
- 프리셋 자리는 이 9개 키로 고정, 설정 파일에서 각 자리의 모양을 교체 — 9개 밖의 키에는 둘 수 없음 [제안]
- 모양은 글자 격자로 적음(§5.8)

### 5.4 구역 병합

- ~~규칙: 누른 구역들을 합친 모양이 빈칸 없는 직사각형이면 허용~~ → §16.11 ZP-41 「감싸는 직사각형」 으로 대체 (2026-12-02 사용자 지시)
- 4분할(`1 2` / `3 4`): 1+2 가로 긴 칸 · 3+4 · 1+3 세로 긴 칸 · 2+4 허용, ~~1+4 · 2+3 거부~~ → §16.11: 1+4 · 2+3 = 전체
- 6분할(`1 2 5` / `3 4 6`): 1+2+3+4 왼쪽 큰 칸 [사용자], 그 밖에 2+5 · 4+6 · 5+6 · 1+2+5 · 3+4+6 · 2+4+5+6 · 전체도 같은 규칙으로 허용 [제안]
- 거부 시 창은 그대로, 구역 선택 상태 유지

#### 입력 — 기준 키와 미리보기

- 첫 번째로 눌린 번호 키가 기준 키로 고정, 누르고 있는 동안 그 구역은 항상 선택에 포함 [사용자]
- 기준 키를 누른 채 다른 번호를 누르면 합친 모양을 미리 보여 주고, 그 키를 떼면 풀림 — 선택 = 기준 키 + 지금 눌려 있는 키 [사용자]
- 손가락을 모두 뗐을 때 결정된 모양으로 창 배치, 그 전까지 실제 창은 움직이지 않음 [사용자]

| 손가락 상태(4분할, 기준 키 1) | 미리보기 |
|---|---|
| 1 누름 | 구역 1 |
| 1을 누른 채 2 누름 | 1+2 가로 긴 칸 |
| 2를 뗌, 1 유지 | 구역 1로 되돌아감 |
| 1을 누른 채 3 누름 | 1+3 세로 긴 칸 |
| 1을 누른 채 2 · 3 · 4 누름 | 전체 |
| 모두 뗌 | 마지막에 결정된 모양으로 창 배치 |

- 결정 시점 [제안]: 기준 키를 떼는 순간의 선택
  - 손가락을 한꺼번에 뗄 때의 순서 차이 보정: 기준 키를 떼기 직전 80 ms 안에 뗀 키는 눌려 있던 것으로 봄(설정 `merge_release_grace_ms`)
  - 풀고 싶으면 다른 키를 떼고 기준 키를 80 ms 넘게 유지
  - 기준 키를 먼저 떼도 그 순간의 선택으로 결정, 남은 키는 무시하고 모두 떼면 배치
- 단일 구역은 한 키를 눌렀다 뗌 — 추가 키나 대기 시간 없음
- 누른 채 `esc`는 배치 없이 취소 [제안]
- ~~직사각형이 아닌 조합이 잠깐 생길 때: 직전의 유효한 모양 유지, 결정되면 거부~~ → §16.11 로 불필요 (모든 조합이 감싸는 직사각형으로 확정)
- 키를 누르고 있는 동안에는 무입력 취소 시간이 흐르지 않음 [제안]
- 미리보기 표현: 밝게 남는 부분(§5.5)과 창이 놓일 자리를 나타내는 반투명 판이 spring으로 늘어났다 줄어듦(§5.10) [제안]

### 5.5 overlay

- 원칙 [사용자]: 지금 고르는 대상에 lock-on — 번호는 약간 흰색, 모니터의 나머지 부분은 밝기를 약간 낮춤
- 번호: 순백이 아닌 약간 흰색(초기값 흰색 92%) + 얇은 어두운 그림자 — 밝은 배경에서도 읽힘 [제안]
- 어둡게 하기: 반투명 검정 막(초기값 25%)을 덮고 대상 부분만 뚫어 둠, 화면의 실제 밝기 설정은 바꾸지 않음 [제안]
- 단계별 lock-on [제안]

| 단계 | 원래 밝기로 남는 부분 | 어두워지는 부분 | 번호 |
|---|---|---|---|
| 관찰 | 없음 | 모든 모니터 전체 | 각 모니터 가운데 큰 번호 |
| 프리셋 고르기 | 선택한 모니터 | 다른 모니터 | 선택한 모니터에 3×3 축소 그림과 키 글자 |
| 구역 선택 | 누르고 있는 구역 — 누르기 전에는 선택한 모니터 전체 | 다른 모니터 + 누르지 않은 구역 | 구역마다 번호와 경계선 |
| 오버뷰(§15) | label이 붙은 화면 항목 | 나머지 | 항목마다 label |

- 거부된 입력은 해당 칸에 빨간 테두리
- overlay 창은 focus를 받지 않고 마우스를 통과시킴, 모든 Space에 표시
- `overlay_delay_ms` 설정으로 표시 지연 가능 — 손에 익으면 화면 깜빡임 없이 사용 [제안]
- macOS 「투명도 줄이기」 · 「대비 증가」 설정을 따름 — 막을 더 진하게, 테두리를 더 굵게 [제안]
- 단계 전환의 움직임은 §5.10

### 5.6 창 배치

- 대상 영역: 모니터의 menu bar · Dock 제외 영역
- 간격: 바깥 · 안쪽 1 px 기본(현재 yabai 값과 동일), 설정 가능 [제안]
- 이미 창이 있는 구역에 놓으면 겹쳐 쌓음, 기존 창은 건드리지 않음 [제안]
- 크기를 못 바꾸는 창은 구역 왼쪽 위에 맞춰 위치만 이동
- 최소 크기 등으로 결과가 구역과 다르면 그대로 수용, 다시 시도하지 않음
- native 전체 화면 창은 배치하지 않고 알림음

### 5.7 focus 이동 [제안]

- 방향 focus: `alt+h/j/k/l` — 현재 skhd 습관 유지, 모니터 경계를 넘어감
- 모니터 focus: prefix → 모니터 번호 → `enter`
- 같은 자리에 겹친 창 사이 전환은 macOS 기본 `cmd+tab` · `` cmd+` `` 사용
- 방향 focus 4개는 설정에서 삭제 가능 — 삭제 시 전역 점유 키는 prefix 하나
- mouse cursor는 옮기지 않음(방향 focus · 모니터 focus · 다른 모니터로 배치 모두) — 현재 yabai 설정 `mouse_follows_focus off`와 동일, 설정 `cursor_follows_focus`로 변경
- 창이 없는 모니터에 `enter`는 무동작 + 알림음 — 빈 모니터로 창을 보내는 일은 배치 흐름으로 충분

### 5.8 prefix와 설정 파일

- 기본 prefix: `alt+tab` [제안]
  - §3 표의 어느 점유자와도 겹치지 않음, AltTab 앱 미설치 [확인]
  - `tab 1 2 3 q w e a s d`가 모두 왼손 왼쪽 위에 모여 전체 흐름이 한 손으로 끝남
  - prefix 2회 = `alt`를 누른 채 `tab` 두 번
  - `alt+tab`은 AltTab 앱과 AeroSpace의 기본값(조사 6절) — 이 Mac에는 둘 다 미설치 [확인], 설치하면 prefix 변경 필요
- v1의 prefix 문법은 `modifier+키` chord만 — 대안 예 `ctrl+;`
- modifier 단독 tap · Caps Lock 재매핑(F18)은 v1 제외(§11) — 이 Mac에서는 Caps Lock이 한/영 키
- 설정 경로 `~/.config/zonepad/config.toml`, 저장 시 자동 반영, 오류 시 직전 설정 유지 + 줄 번호 알림

```toml
prefix = "alt+tab"
modal_timeout_ms = 3000
merge_release_grace_ms = 80  # 손가락을 한꺼번에 뗄 때의 순서 차이 보정
overlay_delay_ms = 0
gap = 1
cursor_follows_focus = false
reserved = ["ctrl+a", "ctrl+space", "ctrl+alt+space", "cmd+space", "alt+space"]  # doctor가 prefix · [focus] 키와 대조

[focus]                      # 지우면 전역 점유 키는 prefix 하나
west = "alt+h"
south = "alt+j"
north = "alt+k"
east = "alt+l"

[monitors]
order = "left-to-right"      # 또는 display UUID 배열로 고정

[overlay]
dim = 0.25                   # 나머지 부분을 어둡게 하는 정도
label_white = 0.92           # 번호의 흰색 정도

[animation]
mode = "ghost"               # ghost · live · none
duration_ms = 250

[presets.q]
name = "sixths"
grid = ["1 2 5",
        "3 4 6"]

[presets.w]
name = "main-left"
grid = ["1 1 2",             # 같은 번호가 차지한 칸 전체가 그 구역
        "1 1 3"]
```

- 격자 검증: 각 번호의 칸이 직사각형이어야 함, 번호는 1–9, 위반 시 그 프리셋만 거부
- 선택 항목 `cols` · `rows`로 열 · 행 비율 지정, 생략 시 균등

### 5.9 CLI

- `zonepad place 1.3.12 [--app <이름>]` — 키 입력과 같은 엔진으로 배치
- `zonepad focus west|east|north|south` · `zonepad focus monitor <n>`
- `zonepad list monitors|presets|windows --json`
- `zonepad reload` · `zonepad doctor` · `zonepad quit`
- 실행 중인 앱에 Unix socket으로 전달 — 손쉬운 사용 권한은 앱 하나만 보유
- 용도: script · agent가 창을 배치, 키 입력 없이 엔진을 자동 시험

### 5.10 움직임(animation)

- 요구 [사용자]: 화면 이동 과정에서 macOS 느낌이 나도록, 유려한 animation library로 aesthetic하게 구현
- 해석 [제안]: 「화면 이동」 = 창이 구역으로 옮겨지는 과정 + overlay의 단계 전환, Space 전환(§15)은 macOS 자체 움직임 사용

#### 창 이동 방식

| 방식 | 동작 | 얻는 것 | 잃는 것 |
|---|---|---|---|
| `ghost` **(기본값 제안)** | zonepad가 그린 창 모양의 반투명 판이 현재 자리에서 목표 구역으로 spring 이동, 실제 창은 끝에 한 번 이동 | 어떤 앱이든 같은 부드러움, 추가 권한 없음 | 실제 창이 미끄러지는 것은 아님 |
| `live` | 실제 창의 위치 · 크기를 화면 주사율에 맞춰 조금씩 변경 | 창 자체가 미끄러져 가장 macOS다움 | 앱에 따라 끊김, 이동 중 CPU 사용 |
| `none` | 즉시 이동 | 가장 빠름 | 움직임 없음 |
| 창 서버 직접 변형 | 비공개 API로 창 자체를 변형 | 가장 부드러움 | SIP 해제 필요 — 반목표라 제외 |

- 세 방식을 교체 가능한 부품으로 두고 설정 `animation.mode`로 선택
- 기본값 확정: 착수 시 `ghost`와 `live`를 이 Mac의 주요 앱(Ghostty · VS Code · Brave)에서 비교 시험한 뒤 사용자가 보고 결정
- `live`에서 한 frame 처리가 예산을 연속으로 넘기면 즉시 최종 위치로 건너뜀
- 움직임 곡선: spring, 과하게 튀지 않는 값(초기값 250 ms 안팎) — 수치는 사용자가 보고 조정
- 다른 모니터로 가는 이동은 모니터 경계에서 끊기지 않게 이어 그림
- 구역 선택 중의 미리보기 판(§5.4)과 같은 부품 — 손가락을 떼면 판이 있는 자리로 창 이동

#### overlay 전환

- 어두운 막은 서서히 나타나고 사라짐(초기값 150 ms)
- 단계가 바뀔 때 밝은 부분이 spring으로 좁혀짐: 전체 → 선택한 모니터 → 누른 구역 — lock-on이 조여 드는 느낌
- 번호는 살짝 커지며 나타남

#### 규칙

- animation은 입력을 막지 않음 — 진행 중에 다음 prefix가 오면 즉시 최종 상태로 끝내고 새 입력 처리
- macOS 「동작 줄이기」가 켜져 있으면 창 이동은 `none`, overlay는 fade만
- `overlay_delay_ms` 안에 입력이 끝나면 overlay 없이 창 이동 animation만 실행
- 착수 순서: §8.1의 3개 경로를 `none`으로 통과한 뒤 animation 착수 — 기본 동작이 animation에 의존하지 않음

#### animation library 후보

| 후보 | 종류 | 의존성 | 걸리는 것 | 판단 |
|---|---|---|---|---|
| Core Animation (`CASpringAnimation`) | macOS 내장 | 0 | 진행 중 목표 변경 처리를 직접 작성 | 1순위 — macOS 자체가 쓰는 엔진 |
| SwiftUI animation (spring 계열 preset) | macOS 내장 | 0 | overlay를 SwiftUI로 작성해야 함 | 1순위와 함께 시험 |
| Wave 0.3.3 | 외부 library(MIT) | +1 | 마지막 release 2025-02, 이후 정체 | 미채택 |
| Motion 0.1.5 | 외부 library(BSD-2) | +1 | 마지막 release 2024-04, 이후 정체 | 미채택 |

- 원칙: 움직임 수식을 직접 짜지 않고 library 사용 [사용자 요구에서 도출]
- 선택 [제안]: macOS 내장만으로 구성 — 외부 후보 2종은 release가 멈췄고 내장으로 같은 기능이 됨(조사 7절)
  - `ghost`와 overlay: Core Animation의 spring
  - `live`: SwiftUI의 `Spring` 값 계산 + 화면 주사율 맞춤 기능(둘 다 macOS 14 이상)
  - 「동작 줄이기」 조회도 내장 기능
- 의존성 상한 1개(§2) 유지
- 기존 도구의 선례(조사 7절): 실제 창 animation은 Rectangle이 실험 기능 · 기본 꺼짐, AeroSpace 없음, Amethyst 거절, yabai는 SIP 부분 해제 + 화면 기록 권한 필요
- `live`의 위험: Electron · Chromium 계열에서 끊김 보고 — 이 Mac의 VS Code · Brave가 해당, `ghost`를 기본값으로 두는 근거

## 6. 구조

| 부분 | 담당 | 시험 |
|---|---|---|
| `ZonepadCore` (AppKit 없음) | 격자 해석 · 병합 판정 · 구역 → 좌표 계산 · 주소 해석 · 키 흐름 상태 기계 · 설정 모델 · 방향 focus 선택 | `swift test`, 권한 불필요 |
| `ZonepadApp` | 키 입력(CGEventTap) · 창 조회와 이동(Accessibility API) · 모니터 번호와 좌표 변환 · overlay · socket 서버 · menu bar 표시 | 수동 점검표 + CLI 경유 자동 시험 |
| `zonepad` CLI | 같은 실행 파일의 client 동작 | CLI 왕복 시험 |

- 창 상태를 추적하지 않음: 키가 눌린 순간에만 focus된 창과 모니터를 조회 — 창별 감시 · 창 목록 유지 없음
- 이 선택이 대기 중 CPU 0%와 적은 코드량의 근거
- animation은 `ZonepadApp` 안의 교체 가능한 부품 — `none`으로도 전체 흐름이 동작

## 7. 설치 · 권한 · 전환

### 7.1 빌드와 설치

- `swift build -c release` 후 script로 `Zonepad.app` 묶음 생성(Dock 아이콘 없는 menu bar 앱)
- 로그인 시 자동 시작 등록, menu bar 아이콘으로 상태 표시(정상 · 권한 없음 · Secure Input으로 키 입력 차단)

### 7.2 권한

- 손쉬운 사용(Accessibility) 권한 1개만 필요 — 키 가로채기도 이 권한에 포함(조사 2절, Apple 개발자 지원 발언)
- 암호 입력란 등 Secure Input 동안 키 가로채기가 막힘 — skhd와 같은 한계, menu bar에 표시
- 실행 중 손쉬운 사용 권한을 끄면 system 전체 입력이 멈춘다는 보고 — 권한을 끄기 전에 앱을 먼저 종료하도록 안내, 앱은 권한 상실을 감지하면 즉시 키 가로채기를 해제(효과 미검증)

### 7.3 개발 중 권한 유지

- ad-hoc 서명은 코드가 바뀌는 빌드마다 권한 재승인 필요(조사 3절, Apple 기술 문서)
- 고정된 자체 서명 인증서 + 고정 bundle ID + `.app` 묶음으로 권한 유지 — 근거가 개발자 보고 2건뿐이라 착수 시 1회 시험으로 확인
- macOS 26에서 `.app` 묶음이 아닌 실행 파일은 손쉬운 사용 목록 추가가 거부된다는 보고 — `.app` 묶음 필수

### 7.4 yabai 전환 — 사용자 실행 단계

1. 병행 시험: `yabai --stop-service`와 `skhd --stop-service`로 중지만 함(되돌리기 `--start-service`)
2. §8.1의 3개 경로를 사용자가 직접 확인
3. skhdrc의 yabai 줄 정리 — `alt+c` · `alt+b` 앱 실행 2줄의 유지 여부 결정
4. yabai 삭제 · sudoers의 `yabai --load-sa` 항목 제거 · SIP 원복
- 3 · 4단계는 삭제라서 사용자가 직접 실행, 앱이나 agent가 대신 하지 않음

### 7.5 개발 중 시험과 사용자 개입 지점 [제안]

- builder는 사용자의 yabai · skhd service를 직접 중지 · 시작하지 않음
- 개입 1 — 권한 준비: 자체 서명 인증서 생성 script의 실행 승인, 시스템 설정에서 손쉬운 사용 승인
- 개입 2 — 인수 시험: 사용자가 yabai · skhd를 중지한 뒤 §8.1의 3개 경로 확인
- 개입 1 전: Core 시험만 수행(권한 불필요)
- 개입 1과 2 사이: CLI로 배치 엔진 시험 — yabai가 관리하지 않는 창만 대상, `[focus]` 직접 chord를 끈 설정으로 실행(skhd의 `alt+hjkl`과 겹침 방지)
- App 계층의 최종 판정은 개입 2에서만

## 8. 완료 기준

### 8.1 작동되어야 하는 것 — 실행 경로 3개

1. 배치: prefix → 모니터 번호 → 프리셋 → 구역으로 focus된 창이 3개 모니터의 지정 구역에 놓임, 4분할 1+2 · 1+3 허용과 1+4 = 전체 (§16.11), 6분할 1+2+3+4 · 1+4 = 1234 · 2+6 = 2456 포함
2. 관찰: prefix 2회로 3개 모니터에 번호 표시, 이어서 번호를 누르면 1번 경로로 연결, `esc`와 무입력으로 취소
3. yabai 없는 운용: yabai · skhd 중지 상태에서 방향 focus와 배치만으로 창 전환 · 이동, 재로그인 후 자동 시작

- 제외 범위: §2 비목표 전부
- 판정: 자동 시험 통과와 별도로 사용자가 3개 경로를 직접 해 본 뒤에만 완료
- lock-on 표현과 animation(ZP-15–18)은 3개 경로 통과 뒤에 착수, 사용자가 눈으로 보고 승인해야 완료

### 8.2 요구사항

| ID | 요구사항 | 절 |
|---|---|---|
| ZP-01 | prefix 인식과 설정 변경 | 5.8 |
| ZP-02 | 관찰 overlay | 5.2 · 5.5 |
| ZP-03 | 물리 위치 순 모니터 번호, `0` = 현재 모니터, 모니터 연결 변경 시 재계산 | 5.1 |
| ZP-04 | 프리셋 고르기 화면과 기본 9종 | 5.3 |
| ZP-05 | 구역 표시와 단일 구역 배치 | 5.2 · 5.6 |
| ZP-06 | 직사각형 규칙의 구역 병합: 기준 키 고정 · 누르는 동안 매핑됐다 풀리는 미리보기 · 모두 뗄 때 배치 | 5.4 |
| ZP-07 | 취소 · 뒤로 · 무입력 취소 · modal 중 키 삼킴 | 5.2 |
| ZP-08 | 배치 엔진: 간격 · 크기 제약 · 전체 화면 예외 | 5.6 |
| ZP-09 | 방향 focus와 모니터 focus | 5.7 |
| ZP-10 | TOML 설정: 격자 검증 · 자동 반영 · 오류 시 직전 설정 유지 | 5.8 |
| ZP-11 | CLI: place · focus · list · reload · quit | 5.9 |
| ZP-12 | 물리 키 기준 인식(한글 입력 상태 동작) | 5.2 |
| ZP-13 | menu bar 상태 표시와 로그인 시 자동 시작 | 7.1 |
| ZP-14 | `doctor`: 권한 · Secure Input 점검, prefix와 `[focus]` 키를 macOS 단축키 및 설정의 `reserved` 목록과 대조 — 다른 도구의 설정 파일은 읽지 않음 | 5.8 · 5.9 |
| ZP-15 | overlay lock-on 표현: 약간 흰 번호 · 대상 밖 어둡게 · 단계별 밝은 부분 | 5.5 |
| ZP-16 | 창 이동 animation: `ghost` · `live` · `none` 교체와 설정 | 5.10 |
| ZP-17 | overlay 전환 animation: 막의 fade · 밝은 부분이 좁혀지는 움직임 | 5.10 |
| ZP-18 | animation 규칙: 입력을 막지 않음 · 「동작 줄이기」 준수 · `live`의 건너뛰기 | 5.10 |

- 구현 상태표는 착수 시 `docs/implementation-status.md`에 이 ID로 생성

## 9. 벤치마크

| 대상 | 가져올 요소 | 가져오지 않을 요소 |
|---|---|---|
| tmux `display-panes` | 번호를 띄우고 번호 키로 고르는 관찰 단계의 원형, prefix 문법 | `ctrl` 기반 prefix |
| Hammerspoon `hs.grid` | 화면에 격자를 띄우고 키보드로 칸을 골라 영역 지정 | Lua runtime 상주 |
| PowerToys FancyZones | 사용자 정의 구역, 구역 번호 표시, 인접 구역에 걸쳐 놓기 | 마우스 drag 중심 조작, 두 구역을 감싸는 최소 사각형으로 합치는 방식(사용자 규칙은 1+4 불가) |
| yabai | `--grid 행:열:x:y:w:h` 격자 표기, 창 이동 시 앱별 예외 처리 | bsp 자동 배치, scripting addition, SIP 해제 |
| skhd | mode(modal) 개념, 글 설정과 즉시 반영 | 창 관리와 분리된 별도 상주 프로그램 |
| AeroSpace | TOML 설정 + CLI, SIP 불필요 원칙, 조회 명령 | i3식 tree 자동 tiling, 가상 workspace(이후 검토) |
| Rectangle | 1/2 · 1/3 · 2/3 좌표 계산, 창 이동 지연을 피하는 Accessibility 우회 | 동작마다 전역 단축키를 하나씩 쓰는 방식 |
| Moom 4 | 단축키로 조작 화면을 띄운 뒤 한 글자 키로 동작 실행, 저장한 배치 복원(이후 검토) | 마우스 popup |
| Amethyst | 화면 번호를 직접 지정해 창 보내기 | 자동 layout |
| Loop | 이동 전에 목표 자리를 보여 주는 미리보기와 부드러운 전환 | 마우스 중심 조작 |
| macOS 기본 tiling | 배치 미리보기와 창 이동의 움직임 — animation의 기준 감각 | 모니터 지정 · 사용자 구역이 없는 조작 방식 |

- 대상별 버전 · license · macOS 26 지원은 조사 4절 — SIP 해제가 필요한 것은 yabai의 선택 기능뿐

## 10. library 후보

| 용도 | 후보 | 걸리는 것 | 판단 |
|---|---|---|---|
| 설정 해석 | TOMLDecoder 0.4.5 · mattt/swift-toml 2.3.1 | 외부 의존성 1개 추가 | TOML 채택 — 1순위 TOMLDecoder(순수 Swift, AeroSpace가 사용), 작은 시험 후 확정 |
| 설정 해석 | Foundation JSON5 (`allowsJSON5`, macOS 12+) | 의존성 0개, 격자 표기가 덜 읽힘 | TOML library가 막힐 때의 대안 |
| 전역 단축키 | HotKey · KeyboardShortcuts | Carbon 기반 — 키 뗌 감지 · modal 삼킴에 부적합 | 직접 작성(CGEventTap), library로 안 되는 이유는 동시 누름 병합 |
| 창 조작 | AXSwift · Swindler | 유지 정체 · 중단, 창 추적 기능이 설계상 불필요 | 직접 작성 — 필요한 호출이 focus 조회와 위치 · 크기 설정뿐 |

- 버전 · 유지 상태 출처: 조사 5절 — TOMLKit은 정체 상태라 후보에서 제외

## 11. 이후 검토 — 개발자용 확장

| 기능 | 내용 |
|---|---|
| 오버뷰(0단계) | Mission Control의 화면마다 번호를 매겨 키로 전환 — 사용자 지정 향후 update, 상세 §15 |
| 이름 붙인 배치 | `zonepad apply coding` — 앱별 주소 목록을 한 번에 적용, prefix 뒤 글자 키에 연결 |
| 앱 규칙 | 새 창이 뜨면 정해 둔 주소로 배치 |
| 모니터 구성별 복원 | 외장 모니터 재연결 시 직전 주소로 복귀 |
| event hook | 배치 · 모니터 변경 시 shell 명령 실행 |
| 구역 주소로 focus | 구역 선택에서 `shift+번호` = 그 구역의 창으로 이동 |
| 겹친 창 순환 · swap | 같은 구역 창 전환, 구역 맞바꿈 |
| 순차 병합 입력 | 동시 누름이 안 되는 키보드용 — 번호를 차례로 누르고 `enter` |
| 가상 workspace | Space 대체(AeroSpace 방식) |
| modifier 단독 tap prefix | 오른쪽 modifier 한 번 = prefix, 두 번 = 관찰 · Caps Lock 재매핑 포함 |
| herdr · fleet 연동 | 새 터미널 창을 script에서 `zonepad place`로 배치 |

- 추가 순서는 v1 인수 후 backlog에서 결정

## 12. 미검증 — 착수 전 확정할 것

- 조사로 해소: 키 가로채기 권한 종류 · ad-hoc 서명의 재승인 필요 · library 버전 · ChatGPT(기존 앱)와 Claude desktop의 단축키 기본값
  - 원문 `docs/research/2026-12-02-facts.md` — 사실 105줄(확인 67 · 보고 31 · 미확인 7)
- 남음: 고정 자체 서명 인증서로 권한이 유지되는지(개발자 보고뿐)
- 남음: 2026-07 이후 새 ChatGPT desktop 앱의 단축키 기본값
- 남음: Carbon 방식의 키 전달 안정성(등록 성공만 실측)
- 남음: 권한 상실 시 입력 정지 위험에 대한 대응의 효과
- 남음: `ghost`와 `live`의 실제 체감과 앱별 끊김 — 착수 시 비교 시험
- 조사로 해소: animation library 후보의 버전 · 유지 상태, 기존 도구의 창 이동 방식(조사 7절)
- 남음: Mission Control이 열린 동안에도 전역 단축키가 동작한다는 보고 — v1에서 prefix를 막을지 시험 후 결정
- 조사 7 · 8절의 한계: GitHub 등은 검색 요약 경유라 원문 직접 확인이 아님
- 성능 목표값(CPU · 메모리 · 지연)은 구현 후 측정 전까지 목표일 뿐임
- 오버뷰(§15)의 구현 경로 5개 — Mission Control 감지 · Spaces bar 조회 · 전환 · overlay 표시 · 키 전달, 모두 macOS 26.6.1에서 미검증

## 13. 결정 기록

### 사용자가 정한 것

- macOS 전용 멀티모니터 tiling, 4단계 흐름, prefix 2회 = 모니터 번호 표시
- 프리셋 키 `123qweasd`, 구역 번호 1–9
- 4분할 `12/34`의 1-2 · 1-3 병합 허용과 1-4 불가, 6분할 `125/346`의 1234 큰 구역
- prefix 충돌 회피와 설정 변경 가능
- yabai 제거, 키보드만 사용
- Space는 추천안(미관여)
- 병합 입력: 첫 번째로 눌린 키가 기준으로 고정, 누른 채 다른 키를 누르고 떼는 대로 가로 · 세로 · 전체가 매핑됐다 풀리는 것을 보여 주고, 손가락을 다 뗐을 때 결정된 모양으로 배치
- overlay는 대상에 lock-on: 번호는 약간 흰색, 모니터의 나머지 부분은 밝기를 약간 낮춤
- 화면 이동은 macOS 느낌이 나게 유려한 animation library로 구현
- 향후 update로 오버뷰(0단계) 추가: `ctrl+↑`의 Mission Control 위쪽 화면 전부에 0-9 A-Z 번호, 선택 시 그 화면으로 전환 후 관찰부터 시작

### 작성자가 고른 것

| 항목 | 고른 안 | 뒤집는 법 |
|---|---|---|
| 기본 prefix | `alt+tab` | 설정 `prefix` |
| 병합의 결정 시점 | 기준 키를 떼는 순간 + 직전 80 ms 보정 | 설정 `merge_release_grace_ms` |
| 직사각형이 아닌 중간 조합 | 직전의 유효한 모양 유지, 그대로 결정되면 거부 | 설계 수정 |
| 누른 채 취소 | `esc` | 설계 수정 |
| 프리셋 기억 | 기억하지 않고 매번 4단계 | 설계 변경 필요 — 승인 전에 지적 |
| 겹침 처리 | 겹쳐 쌓음 | swap 추가(§11) |
| 방향 focus | `alt+h/j/k/l` 직접 chord | 설정 `[focus]` 삭제 · 변경 |
| 모니터 번호 | 왼쪽부터 1 · 2 · 3 | 설정 `monitors.order` |
| 프리셋 `w e a s d` 모양 | §5.3 표 | 설정 `[presets.*]` |
| 설정 형식 | TOML | 대안 JSON5 |
| 구현 방식 | native Swift + SwiftPM | §4의 B안 |
| 키 입력 계층 | CGEventTap | protocol 뒤 교체 |
| CLI 전달 | Unix socket | builder 재량 |
| 이름 · 위치 | `zonepad` · `~/Developer/zonepad` | 폴더 이름 변경 |
| 잘못된 키 처리 | 거부 표시 후 상태 유지, 취소는 `esc` · 시간 초과뿐 | 설계 변경 필요 — 승인 전에 지적 |
| prefix 문법 범위 | v1은 `modifier+키` chord만 | 단독 tap 추가(§11) |
| mouse cursor | focus · 배치 때 옮기지 않음 | 설정 `cursor_follows_focus` |
| 프리셋 자리 수 | 9개 키 고정, 모양만 교체 | 설계 변경 필요 — 승인 전에 지적 |
| 충돌 점검 범위 | 설정의 `reserved` 목록 + macOS 단축키 | 목록에 키 추가 |
| 시험 중 yabai · skhd | builder가 건드리지 않음, 사용자 개입 2회(§7.5) | §7.5 수정 |
| 어둡게 하는 방법 | 반투명 검정 막 25%, 실제 화면 밝기는 불변 | 설정 `overlay.dim` |
| 번호 색 | 흰색 92% + 어두운 그림자 | 설정 `overlay.label_white` |
| 단계별 lock-on 범위 | §5.5 표 | 설계 수정 |
| 「화면 이동」의 범위 | 창 이동 + overlay 전환, Space 전환은 macOS 자체 | 설계 수정 |
| 창 이동 방식 기본값 | `ghost`, 비교 시험 후 사용자가 확정 | 설정 `animation.mode` |
| animation library | macOS 내장만 사용, 외부 2종 미채택 | §5.10 표 수정 |
| 지원 최소 macOS | 14 이상 — 내장 spring과 주사율 맞춤 기능의 요건 | `live`를 빼면 낮출 수 있음 |
| animation 착수 순서 | v1 범위에 포함하되 3개 경로 통과 뒤 | §5.10 규칙 수정 |
| 오버뷰 label 순서 | `1–9 0 A–Z`, 모니터 번호 순 · bar 안 왼쪽부터 | 설정 `overview.labels` |
| 오버뷰 시작 조건 | `ctrl+↑` 키가 아닌 Mission Control 열림 감지 | 설계 변경 필요 — 착수 전 지적 |
| 오버뷰 착수 시점 | v1 인수 후, 경로 시험 통과 시 | backlog 순서 조정 |

## 14. builder에게 맡기는 것

- overlay의 글꼴 · 크기 · 세부 색조(약간 흰 번호와 어두운 막은 §5.5로 고정), menu bar 아이콘 모양
- spring 수치와 막 농도의 초기값 — 사용자가 눈으로 보고 조정
- 방향 focus의 후보 점수 계산식
- socket 메시지 형식, 로그 형식
- 창 목록과 Accessibility 창 객체의 대조 방법(pid + 좌표 대조를 기본으로, 비공개 API는 쓰지 않음)
- 지원 최소 macOS는 14 이상 범위에서 결정(개발 · 검증 기준은 26.6.1)

## 15. 향후 update 1 — 오버뷰(0단계)

- 상태: v1 범위 밖, v1 인수 후 착수 · 요구사항 ID는 ZP-20번대 예약
- v1의 완료 기준(§8)과 지표에는 포함하지 않음

### 15.1 사용자 요구 [사용자]

- 위치: 0번 순서, 관찰 전
- `ctrl+↑`로 Mission Control이 뜨면 위쪽에 떠 있는 화면 전부에 번호를 매김, 글자는 0-9 A-Z
- 번호를 고르면 Mission Control에서 그 화면으로 전환하고 관찰부터 시작

### 15.2 해석과 흐름 [제안]

- 「위쪽에 떠 있는 화면」 = Mission Control 상단 Spaces bar의 항목(Desktop과 전체 화면 앱), 모든 모니터의 bar 포함

```
대기 ──ctrl+↑──▶ Mission Control 표시 ──▶ 오버뷰: Spaces bar 항목마다 label
                                            │ label 키 (0-9 A-Z)
                                            ▼
                               그 Space로 전환, Mission Control 닫힘
                                            ▼
                               관찰 (모니터 번호 표시) ──▶ 이후 v1의 4단계 그대로
```

- label 순서: 모니터 번호 순, 각 bar 안에서 왼쪽부터 `1 2 … 9 0 A … Z` 36개
  - 숫자 줄 배열과 같고 현재 skhd의 `alt+0` = 10번째 습관과 일치
  - `0`부터 시작하는 순서는 설정 `overview.labels`로 변경
- 이 Mac의 현재 구성 예: 왼쪽 LG `1` · 가운데 LG `2` · 내장 `3 4 5`
- 37번째 항목부터는 label 없음
- 시작 조건: `ctrl+↑` 키가 아니라 Mission Control이 열린 사실을 감지 — trackpad gesture · F3으로 열어도 동작, `ctrl+↑` 자체는 macOS 동작 그대로
- 오버뷰 중 label 키만 삼키고 `esc` · 방향키 등은 Mission Control로 통과
- 전환 후 자동으로 관찰 상태 진입, 취소 · 무입력 규칙은 v1과 동일
- Mission Control에서 Space 전환 없이 창을 직접 고르면 개입하지 않음
- Spaces bar가 접힌 상태(이름만)와 펼친 상태(축소 화면) 모두에서 label 위치 재계산

### 15.3 v1 범위와의 관계

- §2 비목표 중 「Space 전환」만 이 update에서 해제, 「창을 다른 Space로 이동」은 계속 비목표
- 반목표 유지: SIP 해제 · Dock에 code 주입 금지 — 공개 Accessibility 경로로 안 되면 보류

### 15.4 구현 경로 후보 [제안 · 전부 미검증]

| 필요한 것 | 후보 경로 | 근거 · 위험 |
|---|---|---|
| Mission Control 열림 · 닫힘 감지 | Dock의 Accessibility tree에 Mission Control 항목이 있는지 확인 | Rectangle이 채택한 방식(보고), yabai가 쓰는 Dock 알림은 문서화되지 않았고 macOS 27에서 끊김 |
| Spaces bar 항목의 개수와 위치 | Dock의 Accessibility tree에서 항목 조회 | Mission Control이 완전히 열린 뒤에만 항목이 생김 — 열림 직후 대기 필요 |
| Space 전환 | 해당 항목에 Accessibility 누름 동작 | Hammerspoon 문서에 같은 방식 기재, 대안인 macOS 「데스크탑 N으로 전환」 단축키는 이 Mac에서 꺼져 있고 전체 화면 앱에 못 씀 |
| label 표시 | Mission Control 위에 뜨는 overlay 창 | 손쉬운 사용 권한만으로 구현한 사례 4건(macOS 26 대응 2건, 보고), 필요한 창 높이 값은 미확인 |
| label 키 입력 | v1의 키 입력 계층 재사용 | Mission Control 중에도 키를 받고 삼킬 수 있다는 보고(macOS 14 · 15 · 26) |

- 근거 수준: 위 내용은 조사 8절 — 대부분 개발자 보고이고 macOS 26.6.1 직접 시험은 없음
- 큰 위험: macOS 27에서 Mission Control이 Dock 밖으로 옮겨져 위 경로가 전부 끊긴다는 보고(5개 project 일치) — macOS 버전별 분기 필요, OS update 때마다 재시험

### 15.5 착수 조건

1. v1 인수 완료
2. 위 5개 경로를 버리는 시험으로 macOS 26.6.1에서 확인
3. 하나라도 공개 경로로 안 되면 사용자에게 보고 후 보류 또는 대안 결정
- 대안: Mission Control을 쓰지 않는 zonepad 자체 Space 목록 화면

### 15.6 요구사항(예약)

| ID | 요구사항 |
|---|---|
| ZP-20 | Mission Control 열림 · 닫힘 감지 |
| ZP-21 | 모든 모니터의 Spaces bar 항목에 label 표시(최대 36개) |
| ZP-22 | label 키로 해당 Space 전환 |
| ZP-23 | 전환 후 관찰 상태 자동 진입 |
| ZP-24 | 설정: 기능 켜기 · 끄기, label 글자 순서 |

### 15.7 완료 기준(예약)

- 실행 경로: `ctrl+↑` → label 표시 → label 키 → 그 Space로 전환 → 모니터 번호 표시 → 번호 · 프리셋 · 구역으로 창 배치까지 한 번에 통과
- 내장 모니터 Space 3개 + 외장 2대 구성에서 label 5개 확인
- 판정: 사용자가 직접 해 본 뒤에만 완료

## 16. v1.1 — 2026-12-02 사용자 지시 6건

- 개발 목적 (2026-12-02 사용자 지시): 마우스 조작 없이 키보드만으로 모든 tiling 을 할 수 있는 앱 — §16 의 모든 항목은 마우스 없이 끝까지 되는지로 판정
- 상태: v1 위에 추가 · 요구사항 ID ZP-30번대 · 같은 branch `v1`
- 근거: 사용자 직접 지시 6건 (DIRECTIVES §4 2026-12-02 항목)
- 바뀌는 전제: §5.2 「prefix 1회 = 아무것도 안 보이는 대기」 → prefix 1회에 모니터 번호 바로 표시 · prefix 2회째(tab)는 즐겨찾기 순환으로 재배정
- 기존 키 흐름(번호 → 프리셋 → 구역 · 병합 누르기 · esc · delete · return)은 그대로

### 16.1 ZP-30 yabai · skhd 제거

- 이 Mac에서 executor가 수행: 서비스 등록 해제 · Homebrew 삭제 · 설정 파일 백업 후 삭제 (백업 `~/.config/zonepad/backup/yabai-skhd-20261202/`)
- 사용자 수행 (root 비밀번호 · Recovery 필요): `sudo rm /private/etc/sudoers.d/yabai` · `sudo rm -rf /Library/ScriptingAdditions/yabai.osax` · `sudo nvram -d boot-args` · 시스템 설정 손쉬운 사용 목록에서 yabai · skhd 항목 삭제 · Recovery 에서 `csrutil enable`
- §7.4 3 · 4단계의 「사용자만 삭제」 전제를 대체

### 16.2 ZP-31 prefix 즉시 반응

- prefix 1회 keyDown 에서 곧바로 관찰 화면(모니터 번호) 표시 · 설정 `[overlay] show_on_prefix = true` (false = 이전 동작)
- 첫 frame 까지 막는 일 없음: 대상 창 AX 조회는 overlay 를 그린 뒤 · overlay panel 은 앱 시작과 화면 구성 변경 때 미리 생성
- 등장 fade 150 ms → 60 ms · 단계 전환 animation 은 그대로
- 측정: 앱이 마지막 prefix 의 「event timestamp → overlay 그리기 완료」 시간을 기록, `doctor` 에 `prefix → overlay: N ms` 출력
- 목표: N ≤ 50 ms (대기 상태, 첫 세션 포함)

### 16.3 ZP-32 즐겨찾기 화면분할 tab 순환

- 관찰 화면(prefix 직후)에서 tab → 즐겨찾기 1번 미리보기 · tab 반복 = 다음 · shift+tab = 이전 · 끝에서 처음으로 순환
  - §16.12 와일드카드가 켜져 있으면 (기본) 관찰 화면 tab = 와일드카드 · 즐겨찾기 순환 시작 키는 shift+tab · 순환 안에서는 tab = 다음 · shift+tab = 이전 그대로
- 미리보기: 대상 모니터의 구역 화면 + 해당 구역 lit + 미리보기 판 + 이름표 `★n 1.3.12`
- 확정: return, 또는 prefix modifier(기본 alt)를 놓을 때 (cmd+tab 방식) · esc = 모니터 번호 화면으로 (§16.10) · 숫자 키 = 순환을 버리고 기존 흐름
- 목록 = 설정 `[favorites] list = ["1.3.12", …]` (순서 유지) · 중복 제거 · 최대 9개
- 자동 목록(자주 쓴 주소 횟수 기록)은 2026-12-02 사용자 지시로 제외 — 나중에 다시 검토 · `[favorites] auto` · `auto_count` 키와 `usage.json` 없음
- 현재 모니터 수 · 프리셋으로 풀 수 없는 주소는 목록에서 제외 · 목록이 비면 tab 은 beep
- 확인: `zonepad list favorites`

### 16.4 ZP-33 focus 이동 system

- 기존 유지: 직접 chord `alt+h/j/k/l` 방향 focus · 번호 + return = 모니터 focus
- 세션 안 방향 focus: 관찰 화면에서 `h j k l` 과 화살표 = 그 방향 창으로 focus, 세션 유지 · 대상 창이 새 focus 창으로 바뀜 → 이어서 번호 · 프리셋 · 구역으로 그 창 배치 가능
- 창 hint: 관찰 화면에서 `f` → 보이는 창마다 중앙에 label — 키 집합 `[focus_control] labels` (기본 `12345qwertasdfgzxcvb`, 최대 20, front-to-back 순, §17.6) · label 키 = 그 창 focus 후 세션 종료 · 없는 label = beep · esc = 관찰 화면으로
- 다른 앱 창 focus 는 기존 `FocusEngine` · AX 경로 사용 (`kAXFrontmostAttribute` + raise)

### 16.5 ZP-34 tab 으로 창(판) 이동

- 구역 화면에서 tab = 미리보기 판을 다음 구역으로 이동 (구역 번호 순, 고정 구역 건너뜀, 순환) · shift+tab = 이전 · return = 그 구역에 배치
- 구역 숫자 키를 누르면 tab 위치를 버리고 기존 병합 누르기로
- 프리셋 화면의 tab 은 §16.9 (최근 분할) 로 재배정 — 2026-12-02 사용자 버그 보고 · 「다음 모니터」 동작 제거

### 16.6 ZP-35 배치 구역 고정 (켜고 끄기)

- 켜짐이면 zonepad 로 배치한 창이 그 자리에 있는 동안 그 영역을 고정 · 이후 구역 화면에서 고정 영역과 겹치는 구역은 번호 대신 잠금 표시 · 그 구역 키 = beep · tab 순환 · 즐겨찾기 순환에서 제외 · 고정 구역을 포함한 병합 = 거부
- 고정 해제 조건: 그 창이 닫힘 · 창 frame 이 배치 frame 과 4 px 넘게 달라짐 · 그 창을 다시 배치 (지금 옮기는 창 자신의 고정은 계산에서 뺌)
- 겹침 기준: 두 frame 교집합 면적 > 구역 면적의 10 %
- 켜고 끄기: 설정 `[pinning] enabled = true` (기본 켜짐) · menu bar 「배치 구역 고정」 toggle · CLI `zonepad pin on|off|status|clear` (`clear` = 기록 전부 삭제) · toggle 값은 설정 파일보다 우선하고 앱 재시작 시 설정값으로 복귀
- 기록 범위: 앱 실행 중 메모리만 (재시작 시 비움)

### 16.6a ZP-36 숫자 검은 테두리

- overlay 의 모든 숫자 · label (모니터 번호 · 프리셋 키 · 구역 번호 · 즐겨찾기 이름표 · 창 hint) 에 검은색 테두리
- 굵기: 설정 `[overlay] outline_width` = 글자 크기의 % (기본 0.5, 0–10, 0 = 없음, 최소값 없음) · 색: 순흑이 아닌 회색 0.18 · 불투명도 0.75 (2026-12-02 사용자 지시: 6 % 순흑 → 3.5 % → option 0.5 %)
- 글자: label 흰색에 투명도 — 설정 `[overlay] label_alpha` (기본 0.85, 0.3–1) · 테두리와 글자를 한 층으로 합쳐 투명 처리 (2026-12-02 사용자 지시: 「흰색이 aesthetic 하지 않음, macOS 와 어우러지게」, 1.0 · 0.85 · 0.75 · 0.65 렌더 비교 후 0.85)
- 밝은 배경(흰 창 위)에서도 숫자 윤곽이 보이는 것이 판정 기준 — 사용자 화면 확인

### 16.6b ZP-31 보강 — prefix 2회 구조 재발 방지 (2026-12-02 사용자 지적)

- 원인: prefix 1회 표시는 Task 1 구현 중이었는데 보고에서 현재형으로 씀 · 설치본 `c97b1dc` 에는 없었음
- 기본: prefix 1회에 숫자 표시 · 2회 구조는 option `[overlay] show_on_prefix = false` 로만
- 재발 방지: 빌드 때 `Info.plist` 에 `ZonepadBuildCommit` (commit 짧은 SHA, 미커밋 변경이 있으면 `-dirty`) 기록 · `doctor` 첫머리에 `build: <commit>` 출력 · 사용자 확인 요청 전 이 값이 기능 commit 이후인지 확인
- 시험: 기본 설정에서 prefix keyDown 1회 → `.showObservation` 단정 (회귀 시험)

### 16.8 ZP-37 push 시 dmg 자동 build

- GitHub Actions `.github/workflows/build-dmg.yml`: 모든 branch push · `v*` tag · 수동 실행 → `swift test` → `scripts/build-app.sh` → `scripts/check-bundle.sh` → `scripts/build-dmg.sh` → artifact `Zonepad-dmg-<sha>` 업로드 · `v*` tag 는 GitHub Release 에 dmg 첨부
- dmg: `dist/Zonepad-<version>-<commit>.dmg` · `Zonepad.app` + `/Applications` link · UDZO · `hdiutil verify` 통과
- CI 에는 `zonepad-dev` 인증서가 없어 ad-hoc 서명 → CI dmg 설치 시 손쉬운 사용 재승인 · 내려받은 dmg 는 quarantine (`xattr -dr com.apple.quarantine /Applications/Zonepad.app`)
- 원격 저장소 없음 (2026-12-02 기준) · push 는 사용자 요청 시에만

### 16.9 ZP-38 최근 분할 tab (2026-12-02 사용자 버그 보고 · 기능 추가)

- 원인: 설치본 `967ae49` 의 프리셋 화면 tab = 다음 모니터(ZP-34 초안) → 사용자가 기대한 「최근 분할」과 다름
- 동작: prefix → 모니터 번호 → 프리셋 화면에 그 모니터에서 가장 최근 사용한 프리셋 칸을 강조 + 칸 아래 `(tab)` 문구 → tab = 그 프리셋 선택 (구역 화면으로) → 이후 구역 키 · tab 커서 · return 그대로
- 최근 기준: 모니터별 마지막 배치(키보드 · CLI · 즐겨찾기 모두)의 프리셋 · 그 모니터 기록이 없으면 모니터 상관없이 마지막 프리셋 · 둘 다 없으면 강조 없음, tab = beep
  - §16.12 와일드카드가 켜져 있으면 (기본) 대체 순서가 방향 기준으로 바뀜: 그 모니터 기록 → 같은 방향(가로 · 세로) 모니터의 마지막 프리셋 → 방향 기본값
- `0` (현재 모니터) 선택이면 대상 창이 있는 모니터의 기록 사용
- 기록: 앱 실행 중 메모리만 · 횟수 집계 없음 · 재시작 시 비움 (파일 저장은 나중 결정)
- 강조 표현 (2026-12-02 사용자 지시 「(tab) 을 aesthetic 하게」로 변경): 칸 = 둥근 모서리(칸의 8 %) · 옅은 배경 · 1.5 pt 반투명 테두리 · 칸 아래 테두리에 걸친 키캡 캡슐 `⇥ tab` (칸의 0.46 × 0.17, 어두운 반투명 바탕 · 얇은 테두리 · `label_alpha` 적용)

### 16.10 ZP-39 프리셋 화면 esc · delete = 모니터 선택 화면 (2026-12-02 사용자 지시)

- 프리셋 화면(prefix + 모니터 번호 뒤 매핑 대기)에서 esc → 모니터 번호 화면으로 돌아감, 세션 유지 · 이어서 다른 번호 선택 가능
- 같은 화면의 delete 도 같은 동작 (`show_on_prefix` 값과 무관 — 아래 전체 workflow 규칙)
- 모니터 번호 화면에서 esc · delete = 세션 종료 (화면이 사라지면 세션도 끝 — 숨은 세션이 키를 삼키지 않음, Task 1 검토 지적)
- 전체 workflow 확대 (2026-12-02 사용자 지시 「esc 누르면 이전 스텝」): esc = 한 단계 뒤로, delete 도 같음
  - 구역 화면 → 프리셋 화면 (누르던 병합 · tab 커서 · 미리보기 판 버림)
  - 프리셋 화면 → 모니터 번호 화면
  - 즐겨찾기 순환 → 모니터 번호 화면 (배치 안 함)
  - 창 hint → 모니터 번호 화면
  - 모니터 번호 화면 → 세션 종료 (첫 단계라 뒤가 없음)
- `show_on_prefix = false` 이면 모니터 번호 화면 → 숨은 대기(armed) 가 아니라 세션 종료 (숨은 세션 금지), armed 에서 esc = 종료
- 바로 취소: 모니터 번호 화면까지 esc 반복, 또는 시간 초과 · v1 의 「esc = 어디서나 즉시 취소」 는 이 규칙으로 대체
- 즐겨찾기 순환 중 prefix modifier 를 누르고 있는 동안은 시간 초과 없음 (Task 1 검토 지적)

### 16.11 ZP-41 대각 병합 — 감싸는 직사각형 (2026-12-02 사용자 지시)

- 사용자 요구: 4분할 이상에서 전체 화면을 원할 때 1234 를 다 누르지 않고 1-4 만 누르면 전체 화면 · 6분할에서 1-4 · 2-6 으로 큰 분할 [사용자]
- 규칙: 선택(기준 키 + 지금 눌린 키) 구역들을 모두 감싸는 가장 작은 직사각형으로 병합 [사용자 사례에서 도출]
  - 그 직사각형에 일부만 걸친 구역은 통째로 포함하고, 커진 직사각형으로 다시 확인 (사용자 정의 격자에서 구역이 잘리지 않게) [제안]
  - 결과: 존재하는 구역 번호의 조합은 전부 허용 · 병합 거부 없음 · 없는 번호만 거부 (기존과 같음)
  - 이전에 허용되던 조합은 결과가 같음 (빈칸 없는 직사각형을 감싸는 직사각형 = 자기 자신)

| 프리셋 | 배열 | 누름 | 결과 |
|---|---|---|---|
| `3` 4분할 | `1 2 / 3 4` | 1+4 · 2+3 | 전체 |
| `3` 4분할 | `1 2 / 3 4` | 1+2 · 1+3 | 위 절반 · 왼쪽 절반 (기존과 같음) |
| `q` 6분할 | `1 2 5 / 3 4 6` | 1+4 | 왼쪽 큰 구역 1234 [사용자] |
| `q` 6분할 | `1 2 5 / 3 4 6` | 2+6 | 오른쪽 큰 구역 2546 [사용자] |
| `q` 6분할 | `1 2 5 / 3 4 6` | 1+6 · 3+5 | 전체 |
| `q` 6분할 | `1 2 5 / 3 4 6` | 1+5 | 위 줄 125 |
| `a` 세로 3등분 | `1 2 3` | 1+3 | 전체 |

- 적용 범위: 모든 프리셋 (사용자 예시는 4분할 · 6분할 · 같은 규칙이라 2 · 3분할도 같게 동작) [판정 — 틀리면 4칸 미만 프리셋만 예전 규칙으로 되돌림, 비용 작음]
- 미리보기: 누르는 동안 감싸는 직사각형 전체를 바로 밝게 표시 · 손가락으로 누르지 않았지만 포함된 구역도 같은 밝기 · 키를 떼면 다시 줄어듦 (§5.4 입력 규칙 유지)
- 배치 주소: 포함된 구역 전체로 기록 (예: 6분할 1+4 → `m.q.1234`) — 최근 분할 · 구역 고정 · CLI 출력이 같은 주소를 씀
- CLI · 즐겨찾기: 같은 엔진이라 `zonepad place 2.3.14` = 2번 모니터 전체 · `[favorites] list` 의 `1.q.26` 허용
- 예전 규칙(빈칸 없는 직사각형만)으로 되돌리는 option: 만들지 않음 [판정 — 요청 없음]

### 16.12 ZP-42 와일드카드 흐름 — 빈 모니터 자동 + 최근 분할 (2026-12-02 사용자 지시, 기본 켜짐)

- 사용자 요구: 모니터 화면 크기 (가로/세로) 를 감지해, 가능하면 prefix + tab (와일드카드: 창이 차지하지 않은 빈 모니터 자동, 또는 숫자로 모니터 고르기) + tab (가장 최근 분할) + 매핑 흐름 · 기본값 · option 으로 끄기 [사용자]
- 흐름 (켜짐):

```
alt+tab ─▶ 모니터 번호 ─tab─▶ 빈 모니터 자동 ─▶ 프리셋 화면 ─tab─▶ 최근 분할 ─▶ 구역 키 ─▶ 배치
                       └번호─▶ 그 모니터 ─────┘
```

  - 가장 짧은 경로: `alt+tab` `tab` `tab` `1` = 빈 모니터의 최근 분할 1번 구역 · alt 를 계속 누른 채여도, 뗀 뒤여도 tab 은 같게 동작 (commit-on-release 없음)
  - 숫자로 고르는 기존 경로는 그대로 · 프리셋 화면 이후는 §16.9 · §16.10 · §16.11 그대로

#### 빈 모니터 판정 [제안]

- 대상 = 지금 옮길 창 (세션 시작 때 잡은 창) 을 뺀 나머지 보이는 표준 창 · 최소화 · 숨긴 앱 · zonepad overlay 제외
- 모니터 사용 영역(visibleFrame)과 창이 겹친 넓이가 그 모니터 넓이의 10 % 를 넘으면 「차지됨」 (구역 고정 ZP-35 와 같은 기준) · 고정(pin)된 구역도 차지됨으로 봄
- 빈 모니터가 여럿: 대상 창이 지금 있는 모니터가 아닌 것 우선 → 번호 작은 순
- 빈 모니터 없음: 모니터 번호 화면에 남아 경고음 + 짧은 문구 「빈 모니터 없음 — 번호로 선택」 · 다른 모니터를 멋대로 고르지 않음 (항상 같은 자리 원칙)
- 대상 창이 혼자 있는 모니터만 비어 있으면 그 모니터 선택 (결과는 같은 모니터 안 재배치)
- 미리 보여 주기: 모니터 번호 화면에서 tab 이 고를 모니터의 번호 아래에 `⇥ tab` 키캡 (§16.9 와 같은 모양) · 빈 모니터가 없으면 키캡 없음

#### 화면 방향 · 크기 감지 [제안]

- 방향: 모니터 visibleFrame 의 가로 ≥ 세로 → 가로형 · 아니면 세로형 · 모니터 연결 · 회전 · 해상도 변경 때 다시 계산 (기존 화면 변경 알림 사용)
- 최근 분할 대체 순서 (켜짐): 그 모니터의 최근 프리셋 → 같은 방향 모니터에서 마지막으로 쓴 프리셋 → 방향 기본값 (가로형 `2` 좌·우 · 세로형 `s` 가로 2등분) · 기본값까지 있으므로 tab 은 항상 동작
- 이유: 가로형에서 쓴 세로 3등분이 세로 모니터에 그대로 넘어가는 것을 막음
- 크기 (해상도 · 넓이) 는 v1.1 에서 방향 판정에만 사용 · 크기별 프리셋 추천은 범위 밖

#### 설정 · 표시

```toml
[wildcard]
enabled = true     # false = 모니터 번호 화면 tab 은 즐겨찾기 순환 (§16.3) · 최근 분할 대체는 §16.9 원래 규칙
```

- 끄면: 모니터 번호 화면 tab = 즐겨찾기 순환 · 방향 기준 대체 없음 · `⇥ tab` 키캡은 프리셋 화면에만
- `zonepad list monitors` 에 방향 (`landscape` · `portrait`) 과 빈 여부 (`empty`) 열 추가 · `doctor` 에 `wildcard: on|off`
- CLI 주소의 와일드카드 (`*.3.1` 같은 형식) 는 이번 범위 아님 [판정 — 요청 없음]

#### 시험

- Core: 모니터 화면 tab → 빈 모니터 선택 · 빈 모니터 없음 → 경고 + 같은 화면 · 여럿이면 우선순위 · 꺼짐이면 즐겨찾기 순환 · shift+tab 으로 즐겨찾기 순환 시작
- Kit (fake 창 · 화면): 10 % 기준 경계값 (9 % 빈 · 11 % 차지) · 대상 창 제외 · pin 구역 차지 · 세로형 판정 · 대체 순서 3단계 · 화면 회전 뒤 재판정
- 실기: 3개 모니터에서 `alt+tab tab tab 1` 이 빈 모니터 최근 분할로 놓이는지 사용자 확인

### 16.7 완료 기준

- 자동: 각 ZP-30번대 항목의 Core · fake port 시험 통과 · 기존 시험 전부 통과
- 실기: `doctor` 의 `prefix → overlay` ≤ 50 ms · CLI `list favorites` · `pin` 동작
- 판정: 키 입력 · 화면 체감은 사용자가 직접 해 본 뒤에만 완료

## 17. focus-control — Mission Control 창 선택 (매핑 전 단계, ZP-40)

- 상태: 방식 확정 (2026-12-02 「추천으로 진행」) · v1.1 Task 4 뒤 Task 5 로 구현
- 위치: 0단계, prefix(관찰) 전 — 「어느 창을 옮길지」 를 마우스 없이 고르는 단계 (개발 목적: 키보드만으로 모든 tiling)
- §15 오버뷰와 차이: §15 는 Spaces bar(데스크탑) 선택, §17 은 Mission Control 안의 창 선택

### 17.1 사용자 요구 [사용자]

- prefix 같은 별도 키 → Mission Control 화면으로 전환
- 떠 있는 창마다 키 매핑: `1 2 3 4 5 q w e r t a s d f g z x c v b` (20개) · 한영 무관
- 키를 누르면 Mission Control 이 닫히고 그 창이 가장 위 layer 로 올라오며 focus
- 이어서 매핑(배치) 단계로 넘어가는 전 단계

### 17.2 확정 방식 (2026-12-02 사용자 「추천으로 진행」)

- Mission Control 을 쓰지 않음 — zonepad 가 직접 창 격자 화면(이하 「창 선택 화면」)을 그림 · macOS 내부 배치에 의존하지 않아 macOS 27 변경과 무관
- Mission Control 경로(§17.4 구판 표)는 폐기 · §15 오버뷰와도 독립

```
대기 ──alt+`──▶ 창 선택 화면 (모든 모니터, 각 모니터에 그 모니터의 창 카드 격자)
                       │ label 키 (12345qwertasdfgzxcvb, 한영 무관)
                       ▼
          창 선택 화면 닫힘 · 그 창 raise + focus (다른 앱이면 활성화)
                       ▼
          모니터 번호 화면 (§16.2) ──▶ 번호 → 프리셋 → 구역
```

### 17.3 창 선택 화면 규칙

- 단축키: 설정 `[focus_control] prefix` 기본 `alt+grave` (alt+`) · `labels` 기본 `"12345qwertasdfgzxcvb"` (중복 없는 1–20 키, 잘못된 값 = ConfigError)
- 대상 창: 현재 Space 에 보이는 일반 창 (layer 0, zonepad 자신 제외, 최소화 창 제외) · 모든 모니터
- label 순서: 모니터 번호 순 → 각 모니터 안에서 창의 현재 위치 위 → 아래, 왼쪽 → 오른쪽 · 키는 `labels` 순서 · 21번째 창부터 label 없음 (카드는 표시하되 흐리게)
- 카드 배치: 각 모니터 usable 영역에 그 모니터의 창 수에 맞는 격자 (열 = ceil(sqrt(n)), 행 = ceil(n / 열)) · 카드 간격 16 pt · 카드 비율은 창 비율 유지
- 카드 내용: 앱 아이콘 (64 pt) + 창 제목 (한 줄, 넘치면 말줄임) · 배경 = 반투명 어두운 판 · label badge 는 카드 중앙 위, §16.6a 규칙 (얇은 회색 테두리 · `label_alpha`)
- 창 미리보기: 화면 기록 권한이 이미 허용돼 있으면 (`CGPreflightScreenCaptureAccess()` true) 카드 배경에 창 미리보기 · 권한 요청 대화상자는 띄우지 않음 · 권한 없으면 아이콘 + 제목만
- 배경: 모든 모니터 dim (`overlay.dim`) · 등장 · 퇴장 fade 60 ms (§16.2) · 카드는 창의 실제 위치에서 격자 자리로 spring (animation `none` · 동작 줄이기면 즉시)
- 키: label 키 = 그 창 선택 · esc = 닫고 종료 (첫 단계) · 그 외 키 = beep · 무입력 `modal_timeout_ms` 뒤 종료
- 선택 뒤: 그 창을 대상으로 모니터 번호 화면 진입 (§16.2) — 대상 창은 선택한 창으로 고정 · 이후 §16.10 esc 규칙 (모니터 번호 화면 esc = 종료, 이때 focus 는 유지)

### 17.4 구현 메모

- 창 목록: `CGWindowListCopyWindowInfo` (onScreenOnly · excludeDesktopElements) + AX 로 같은 창 찾아 raise · focus (기존 `FocusEngine` · `SystemAccessibility` 경로)
- 아이콘: `NSRunningApplication(processIdentifier:).icon`
- 미리보기: `SCScreenshotManager` (ScreenCaptureKit, macOS 14+) — 권한이 있을 때만 호출
- Core: label 배정 · 격자 계산 · 키 흐름 (stage `.choosingWindow`) 은 Core 순수 함수 · 시험
- Kit: 창 목록 · 아이콘 · 미리보기 · overlay scene `.windowPicker`

### 17.5 착수 조건

- v1.1 Task 4 완료 뒤 Task 5 로 착수 · 별도 spike 불필요 (공개 API 만 사용)

### 17.6 §16.4 창 hint 와의 관계

- 확정: §16.4 창 hint label 도 `[focus_control] labels` (기본 `12345qwertasdfgzxcvb`) 사용 · 최대 20개 (Task 3 에서 반영)

### 17.7 완료 기준 (예약)

- 실행 경로: focus-control 키 → label 표시 → label 키 → 그 창이 최상단 · focus → 모니터 번호 → 프리셋 → 구역으로 배치까지 마우스 없이 한 번에
- 한글 입력 상태에서도 같은 결과
- 판정: 사용자가 직접 해 본 뒤에만 완료

## 18. 결제 · 라이선스 키 (ZP-50번대)

- 상태: 정책 기록 (2026-12-02 사용자 지시) · 구현 미착수 — §18.7 결정 뒤 착수
- 사용자 요구: 결제 시스템 · 키 발급 · 사용자가 테스트 키 몇 개를 배포하고 관리

### 18.1 요구사항

| ID | 내용 |
|---|---|
| ZP-50 | 앱에서 키 입력 · 활성화 · 해제 (menu bar 「라이선스…」 · CLI `zonepad license activate <키> \| status \| deactivate`) |
| ZP-51 | 키 검증 · 오프라인 유예 · 취소된 키 반영 |
| ZP-52 | 테스트 키 발급 · 목록 · 만료일 · 취소 (사용자 관리) |
| ZP-53 | 결제 → 키 자동 발급 (구매 링크 · 영수증 메일에 키) |
| ZP-54 | 키 없을 때 7일 무료 사용 (2026-12-02 사용자 결정, §18.8) |

### 18.2 방식 후보

| 방식 | 결제 · 세금 | 키 발급 · 관리 | 자체 서버 | 테스트 키 |
|---|---|---|---|---|
| ① 결제 대행(merchant of record) 업체의 라이선스 키 기능 | 업체가 결제 · 세금 처리 | 업체가 발급 · 대시보드에서 목록 · 비활성화 | 없음 | 업체 대시보드에서 무료(100 % 할인) 주문 또는 수동 발급 · 관리 script 로 발급 · 비활성화 |
| ② 자체 서명 키 (Ed25519) + 결제 webhook | 결제 업체 별도 | 자체 서명 · 자체 장부 | webhook 받을 함수 1개 | 관리 CLI 로 오프라인 발급 |
| ③ 혼합: 테스트 키 = ② 오프라인 서명 · 유료 키 = ① | ① 과 같음 | 두 종류 검증기 | 없음 | 관리 CLI |

- 추천: ① — 서버 · 서명 비밀키 관리가 없고, 테스트 키도 같은 대시보드에서 발급 · 취소 · 만료 관리
- 업체 후보: Lemon Squeezy · Paddle · Gumroad (라이선스 키 기능 · merchant of record 여부 · 한국 거주 판매자 지원 · 수수료는 [확인 필요] — 착수 전 각 업체 공식 문서로 확인)
- Stripe 단독은 세금 처리가 판매자 몫이라 후보에서 뒤로

### 18.3 앱 동작 (① 기준) [제안]

- 활성화: 키 + 이 Mac 의 무작위 instance ID (UUID, 하드웨어 일련번호 안 씀) 를 업체 API 로 활성화 · 성공 시 키와 instance ID 를 앱 전용 Keychain 항목에 저장
- 검증: 앱 시작 때와 24시간마다 업체 API 로 확인 · 실패(네트워크)면 마지막 성공 시각 기준 14일 유예 · 취소 · 만료 응답이면 즉시 「라이선스 없음」 상태
- 전송 정보: 키 · instance ID · 앱 판만 · 사용 기록 · 창 정보 전송 없음
- 표시: menu bar 상태 줄에 라이선스 상태 (유효 · 유예 N일 · 없음 · 만료) · `zonepad doctor` 에 같은 줄
- 기기 수: 키당 활성화 수 한도 (업체 설정, 기본 2대 제안) · 해제하면 자리 반환

### 18.4 테스트 키 배포 · 관리 (ZP-52) [제안]

- 발급: 업체 대시보드 또는 `scripts/license-admin.sh issue --label <이름> --days <일수>` (업체 API, API 키는 환경변수 `ZONEPAD_LICENSE_API_KEY` 로만 받음 · 파일 · 저장소에 저장 안 함)
- 목록: `scripts/license-admin.sh list` → 키 끝 4자리 · label · 발급일 · 만료일 · 활성화 수 · 상태
- 취소: `scripts/license-admin.sh disable <키 ID>` → 다음 검증 때 앱이 「라이선스 없음」
- label 은 사용자가 정한 별칭만 (이메일 · 이름 같은 개인정보 넣지 않기)
- 테스트 키는 만료일 필수 (기본 30일)

### 18.5 보안 · 비밀

- 업체 API 키 · 서명 비밀키는 저장소 · 채팅 · 로그에 넣지 않음 · CI 가 필요하면 GitHub Actions secret 만
- 앱 안에는 공개 정보만 (업체 store ID · 제품 ID · ② 라면 공개키)
- 키 문자열은 로그에 끝 4자리만

### 18.6 시험

- 업체 test mode 로 결제 · 발급 · 취소 전 과정
- 단위 시험: 검증기를 fake 업체 API 로 (유효 · 취소 · 만료 · 네트워크 실패 → 유예 · 유예 만료)
- 실결제 시험은 사용자 승인 뒤 1건

### 18.7 결정 필요 (착수 전)

1. 방식: ① · ② · ③ (추천 ①)
2. 업체: 업체 조건 확인 결과를 보고 선택
3. ~~키 없을 때~~ → 결정: 7일 무료 사용 (2026-12-02 사용자 지시, §18.8)
4. 가격 · 판매 형태: 1회 구매 · 연 구독
5. 기기 수 한도 (제안 2대)

### 18.8 7일 무료 사용 (ZP-54, 2026-12-02 사용자 결정)

- 시작: 처음 실행한 날부터 달력 기준 7일 · 그동안 모든 기능 [사용자 「7일 무료」 · 기능 범위는 제안]
- 표시: menu bar 상태 줄 「체험 N일 남음」 · `zonepad doctor` 에 같은 줄 · 남은 날 1일 · 0일에 한 번씩 알림 [제안]
- 끝난 뒤 [제안]: 키 가로채기 (prefix · focus 단축키) 와 CLI `place` · `focus` 멈춤 · menu 「라이선스 입력…」 · `zonepad license activate` · `doctor` · 설정 열기 · 종료는 동작 · 키를 넣으면 바로 다시 동작
- 기록: 첫 실행 시각과 마지막 실행 시각을 앱 전용 Keychain 항목에 저장 · 시계를 되돌려도 마지막 실행 시각 이전으로는 계산하지 않음 [제안]
- 재설치 · Keychain 삭제로 체험이 다시 시작되는 것은 막지 않음 — 정직한 사용자 기준의 가벼운 장치 · 서버 기록 없음 [제안 — 강하게 막으려면 업체 API 의 체험 키 방식 필요]
- 시험: 시각 주입 가능한 clock 으로 0 · 6 · 7 · 8일째 · 시계 되돌림 · 키 활성화 후 체험 표시 사라짐

## 19. 홈페이지 · 아이콘 · 판매 절차 (ZP-60번대)

- 상태: 정책 기록 (2026-12-02 사용자 지시) · 제작 미착수
- 사용자 요구: wooshy.app 같은 홈페이지 · 귀여운 아이콘 · 판매 절차

### 19.1 요구사항

| ID | 내용 |
|---|---|
| ZP-60 | 소개 홈페이지 (한 page · 다운로드 · 구매 · 문서 · 법적 문서 link) |
| ZP-61 | 귀여운 앱 아이콘 (Dock · Finder) + menu bar 아이콘 |
| ZP-62 | 일반 사용자가 경고 없이 설치하는 배포본 (Developer ID 서명 + notarization) |
| ZP-63 | 공개 다운로드 위치 · 구매 → 키 메일 → 활성화 흐름 |
| ZP-64 | 판매 운영: 환불 · 지원 · 업데이트 · 테스트 키 (§18.4) |

### 19.2 참고 사이트에서 가져올 것 · 가져오지 않을 것

- 확인한 구조 (wooshy.app, 2026-12-02 page 본문 기준 · 그림 · CSS 는 미확인): 짧은 제목 한 줄 + mascot · 움직이는 시연 · 버튼 3개 (영상 · 문서 · 다운로드) · 지원 macOS 판 · footer 에 개인정보 · 사용권 · 환불 정책 · 장난스럽고 짧은 문구
- 가져올 것: 짧은 page · mascot 중심 첫 화면 · 실제 동작 시연 · 버튼 적게 · footer 법적 문서 3종
- 가져오지 않을 것: 문구 · 그림 · mascot · 이름 · 색 구성 그대로 쓰기 — zonepad 고유 디자인으로 제작

### 19.3 홈페이지 구성 [제안]

1. 첫 화면: mascot + 한 줄 제목 (예: 「Keys in. Windows placed.」 수준의 짧은 문장 · 확정은 시안 비교) + 키캡으로 그린 실제 순서 `⌥⇥ 2 3 1`
2. 시연: 실제 앱 화면 녹화 (모니터 번호 → 프리셋 → 구역 → 배치) · 반복 재생 · 녹화는 사용자 화면이라 사용자 확인 뒤
3. 4단계 설명: 모니터 · 프리셋 · 구역 · 병합 (§16.11 대각 병합 포함) — 각 1줄 + 키캡
4. 가격: 7일 무료 · 가격 (§18.7 4번 결정 뒤) · 구매 버튼 = 결제 업체 checkout link
5. 다운로드: dmg · macOS 14 이상 · 손쉬운 사용 권한이 왜 필요한지 1줄
6. 자주 묻는 질문 5개 이내: 권한 · 개인정보 (라이선스 확인 외 전송 없음) · 기기 수 · 환불 · yabai 등과 병행
7. footer: 개인정보처리방침 · 사용권 계약 (EULA) · 환불 정책 · 연락처 · 문서 (`docs/MANUAL.md` 공개본)

- 사이트 자체도 키보드만으로 끝까지 조작 가능 (제품 목적과 일치 · tab 순서 · focus 표시)
- 기술: 정적 HTML · CSS · 외부 추적 script 없음 (방문 통계는 결정 필요) · 밝은 · 어두운 화면 모두
- 저장소: 별도 공개 저장소 `zonepad-site` (본 저장소는 비공개) · 배포 후보 GitHub Pages · Cloudflare Pages (결정 필요)
- 도메인: 후보 확인 뒤 사용자가 구매 · 이름 사용 가능 여부 (상표 · 같은 이름 macOS 앱) [확인 필요 — 판매 전 필수]

### 19.4 아이콘 [제안]

- 방향: 귀여운 mascot = 앱 아이콘 · 후보 개념 ① 2×2 격자 창이 얼굴인 작은 생물 ② 눈 달린 키캡 ③ 구역 칸을 들고 나르는 동물 — 모두 zonepad 고유 · 다른 앱 mascot 과 닮지 않게
- 제작 절차: Claude 가 SVG 시안 3종 작성 → 사용자 선택 → 다듬기 2회 이내 → 1024 px 원본 → `iconutil` 로 `.icns` · 필요하면 디자이너 의뢰로 대체 (결정 필요)
- 규격: macOS 둥근 사각형 틀 · 16 px 에서도 알아볼 것 · 밝은 · 어두운 Dock 확인
- menu bar 아이콘: 같은 모양을 단색 template 이미지로 (18 pt) · 상태 (정상 · 권한 없음 · 체험 종료) 는 모양 변화로
- 확인: 시안은 실제 Dock · Finder · menu bar 크기로 렌더해 화면에서 보고 판단 · 글꼴 · 그림 소재는 사용권 확인된 것만

### 19.5 판매 절차 — 순서와 담당

| 순서 | 단계 | 담당 | 완료 판정 |
|---|---|---|---|
| 0 | v1 인수: §8.1 실행 경로 3개를 사용자가 직접 통과 | 사용자 | 인수 기록 |
| 1 | 결정: 결제 업체 · 가격 · 판매 형태 · 기기 수 (§18.7) · 이름 · 도메인 | 사용자 | DIRECTIVES 기록 |
| 2 | 이름 · 상표 검색 · 도메인 구매 | 사용자 (조사는 Claude 보조) | 도메인 소유 |
| 3 | ~~Apple Developer Program 가입~~ → 가입 안 함 (2026-12-02 사용자 결정) · 고정 자체 서명 인증서 `zonepad-dev` 유지 (권한 유지용) | — | — |
| 4 | 설치 script (§19.8) + CI 에서 `zonepad-dev` 서명 (인증서 · 암호는 GitHub Actions secret 만) | Claude (secret 입력은 사용자) | 깨끗한 Mac 에서 script 설치 시 경고 없이 열림 · 업데이트 뒤 손쉬운 사용 유지 |
| 5 | 결제 업체 판매자 등록 (사업자 · 세금 · 정산 계좌는 사용자가 직접 입력) → 상품 · 라이선스 키 · test mode | 사용자 | test mode 상품 존재 |
| 6 | 앱: 7일 무료 + 라이선스 (§18 · §18.8) 구현 · test mode 로 구매 → 키 → 활성화 → 취소 전 과정 | Claude | 자동 시험 + test mode 실측 |
| 7 | 법적 문서 3종: 업체 template 기반 초안 → 사용자 확인 | Claude 초안 · 사용자 확정 | 게시 |
| 8 | 아이콘 (§19.4) · 홈페이지 (§19.3) 제작 · 배포 | Claude · 사용자 선택 | 공개 주소에서 확인 |
| 9 | 공개 다운로드: notarized dmg 를 공개 위치 (공개 release 저장소 또는 사이트 호스팅) 에 | Claude | 로그인 없이 다운로드 |
| 10 | 실결제 1건 + 환불 1건 시험 | 사용자 승인 뒤 | 키 메일 · 환불 확인 |
| 11 | 출시: tag `v1.0.0` · 사이트 공개 · 테스트 키 배포 (§18.4) | 사용자 승인 뒤 | — |
| 12 | 운영: 지원 메일 · 환불 · 업데이트 공지 | 사용자 · Claude 보조 | — |

- 외부 계정 생성 · 결제 · 도메인 구매 · 공개 배포는 매 단계 사용자 확인 뒤 (Claude 는 대신 가입 · 결제하지 않음)
- 업데이트: v1 은 사이트 · release 에서 새 dmg 다운로드 · 자동 업데이트 (Sparkle 등 의존성 추가) 는 결정 필요
- 판매 전 필수 조건: 단계 0 · 2 · 4 · 6 · 7 통과 — 하나라도 빠지면 공개 판매 안 함 (단계 4 = 설치 script 실측)

### 19.6 결정 필요

1. 결제 업체 (§18.7 2번) · 가격 · 1회 구매 vs 구독
2. 제품 이름 유지 (`zonepad`) 여부 · 도메인
3. 사이트 호스팅: GitHub Pages (공개 저장소) · Cloudflare Pages
4. 아이콘: Claude SVG 시안 · 디자이너 의뢰
5. 방문 통계: 없음 (추천) · 개인정보 없는 통계 도구
6. 자동 업데이트: v1 없음 (추천) · Sparkle

### 19.7 결정 (2026-12-02 사용자) · 조사 결과

| 항목 | 결정 | 상태 |
|---|---|---|
| 결제 업체 | 수수료 싼 곳 | 조사 결과 1순위 Dodo Payments · 2순위 Polar.sh — 가입 전 사용자 확인 |
| 가격 | 평생 라이선스 1회 $30 + 구독 $2.99/년 둘 다 | 확정 |
| 기기 수 | 2대 | 확정 |
| 이름 | subagent 조사 | 아래 「이름」 — 상표 DB 직접 검색 남음 |
| 사이트 | GitHub Pages · Cloudflare Pages 중 관리 쉽고 무료 | GitHub Pages 선택 — 이미 쓰는 GitHub 계정 · `gh` 로 관리 · 공개 저장소 무료 · 사용자 도메인 + HTTPS 무료 · 새 계정 불필요 |
| 아이콘 | Claude SVG 시안 | 시안 3종 `design/icon/drafts/` (`e4a73a3`) — 사용자 선택 대기 |
| 방문 통계 | 없음 | 확정 |
| 자동 업데이트 | v1 없음 | 확정 |
| Apple Developer Program | 가입 안 함 · 경고 없는 설치 방법 조사 | §19.8 |

#### 결제 업체 조사 (2026-12-02 각 업체 공식 page · 수수료 계산은 조사자 계산)

| 업체 | 기본 수수료 | $30 수수료 | $2.99 수수료 · 순수익 | MoR | 라이선스 키 (기기 한도 · API · 수동 발급 · 취소) | 한국 판매자 · 정산 |
|---|---|---|---|---|---|---|
| Dodo Payments | 4 % + $0.40 (해외 카드 +1.5 % · 구독 +0.5 %) | $1.60 (5.3 %) | $0.54 · $2.46 | 예 | 모두 문서화 | 한국 명시 |
| Creem | 3.9 % + $0.40 · 정산 수수료 별도 | $1.57 (5.2 %) | $0.52 · $2.47 | 예 | API 있음 · 수동 발급 · 기기 한도 [미확인] | 한국 명시 |
| Polar.sh | 5 % + $0.50 (해외 +1.5 %) | $2.00 (6.7 %) | $0.65 · $2.34 | 예 | API · 한도 · 취소 문서화 · 수동 발급 [미확인] | 한국 명시 |
| Paddle | 5 % + $0.50 · $10 미만 상품은 별도 협의 | $2.00 | — | 예 | 내장 키 없음 [미확인] | [미확인] |
| Gumroad | 10 % + $0.50 | $3.50 (11.7 %) | $0.80 · $2.19 | 예 | 일부 | 한국 명시 |
| Stripe + Keygen | 2.9 % + $0.30 + Tax 0.5 % | $1.32 | $0.40 · $2.59 | 아니오 (세금 신고 판매자 몫) | 별도 도구 | [미확인] |
| Lemon Squeezy | — | — | — | — | — | 신규 가입 중단 · 2027-03-31 종료 공지 → 제외 |

- 선정 [제안]: Dodo Payments — 요구 (MoR · 한국 정산 · 기기 2대 한도 · 활성화 API · 테스트 키 수동 발급 · 취소 · 1회 + 구독) 를 모두 문서로 확인한 유일한 곳 · Creem 은 수수료가 0.1 %p 낮으나 수동 키 · 기기 한도 미확인
- 가입 전 확인 [확인 필요]: 정산 수수료 (가격표 「무료」 와 FAQ 「$1,000 미만 $5」 가 서로 다름) · 최소 상품 가격 · 한국 신분증 KYC
- $2.99/년 참고: 순수익 약 $2.41–2.46 (80–82 %) · 환불 1건 $1 · 분쟁 1건 $30 (구독 약 12건분) · 정산은 드물게 묶어서 · 가격은 사용자 결정대로 유지
- 키 동작 연결 (§18.3): 구독 키는 구독이 끊기면 업체가 비활성화 → 앱 다음 확인 때 「라이선스 없음」 · 평생 키는 만료 없음 · 테스트 키 = 업체 대시보드 · API 수동 발급 (§18.4)

#### 이름 `zonepad` (subagent 조사, 2026-12-02)

- App Store (iOS · Mac) · 웹 · GitHub · Product Hunt: 같은 이름 앱 없음 · Google Play · Setapp · Homebrew 는 직접 확인 안 함
- 상표: USPTO · EUIPO · WIPO · KIPRIS 직접 검색 못 함 (미러 검색만) · ZONEPAD 출원 안 보임 · 비슷한 것 WONZEPAD (2019 출원, 상태 불명확) · ZONEPAN · ZPAD (소멸)
- 도메인: `zonepad.com` 은 2003 년 등록 · 「Zonepad – Development in progress」 page 운영 중 (소유자 미상, 이름 선점 가능성) · `getzonepad.com` 미등록으로 보임 · `zonepad.app` · `zonepad.dev` DNS 없음 (등록 여부 미확정)
- 판정: 충돌 위험 낮음–중간 · 상표 DB 직접 검색 (tmsearch.uspto.gov · WIPO Global Brand Database · kipris.or.kr) 이 깨끗하기 전에는 도메인 구매 · 공개 판매 안 함
- 대안 이름 (App Store 검색만 한 1차 확인): Gridpaw · Tilewise · Tilekit · Zonekey · Snapkey

### 19.8 Apple Developer Program 없이 설치 (2026-12-02 조사)

- 결론: 브라우저 · AirDrop · 메시지로 받은 파일은 `com.apple.quarantine` 표시가 붙어 notarization 없이는 macOS 15 · 26 에서 Gatekeeper 경고 (또는 차단) 가 반드시 뜸 · 경고 없는 길은 이 표시가 붙지 않는 설치 방법뿐
- 근거: Eclectic Light (2026-08-11, macOS 26.6.1 시험) — ad-hoc 서명 + quarantine 없음 = 경고 없이 실행 · ad-hoc + quarantine = 차단 · 서명 없음 = 항상 차단 · Apple 「Sequoia 에서 Control-클릭 열기 우회 제거」 공지 · Homebrew 5.0 (`--no-quarantine` 폐지 예정 · Gatekeeper 통과 못 하는 공식 cask 2026-09 비활성화)

| 순위 | 방법 | 사용자 단계 | 경고 | 비고 |
|---|---|---|---|---|
| 1 | 설치 script `curl -fsSL https://<사이트>/install.sh \| bash` | 한 줄 붙여넣기 → 손쉬운 사용 승인 | 없음 (quarantine 안 붙음) | 주 경로 · script 공개 · SHA-256 확인 · 판 고정 · 다시 실행 = 업데이트 |
| 2 | 소스에서 빌드 (`scripts/build-app.sh` · `install-local.sh`) | 개발 도구 필요 | 없음 | 신뢰 최소화 대안 · 소스 공개 여부는 별도 결정 |
| 3 | 브라우저로 dmg 받기 + 「그래도 열기」 | 실행 → 차단 → 시스템 설정 › 개인정보 보호 및 보안 › 「그래도 열기」 → 확인 → 인증 | 있음 (3단계) | 업데이트마다 반복 예상 · 매뉴얼에 절차 안내 |
| — | Homebrew 자체 tap | — | 있을 가능성 큼 | quarantine 우회 flag 폐지 중이라 v1 에서 제외 |

- 설치 script 규칙 [제안]:
  - curl 로 zip 받기 → SHA-256 확인 → `/Applications/Zonepad.app` 교체 → 실행 · 실패하면 아무것도 바꾸지 않음
  - `xattr -d com.apple.quarantine` · `spctl` · Gatekeeper 끄기 등 보안 기능 우회 명령은 쓰지 않음 (필요 없음 · 사용자 기기 보호) · 매뉴얼의 `xattr -dr` 안내도 설치 script 도입 때 제거
  - 서명: CI 가 고정 자체 서명 인증서 `zonepad-dev` 로 서명 (GitHub Actions secret) → designated requirement 가 인증서 기준이라 업데이트 뒤에도 손쉬운 사용 승인 유지 · 인증서 · 비밀키 분실 시 모든 사용자 재승인 → 백업은 사용자 보관
  - 사이트에 script 원문 · checksum 공개 · 「무엇을 하는지」 5줄 설명
- 시험: 깨끗한 macOS 15 · 26 사용자 계정에서 script 설치 → `xattr -l` 에 quarantine 없음 · 첫 실행 경고 없음 · 새 판 설치 뒤 손쉬운 사용 유지 · 브라우저 dmg 경로의 「그래도 열기」 절차 화면 확인
- 남은 위험: Apple 이 curl 다운로드에도 검사를 넓히면 경로 1 이 막힘 → 그때 Developer Program 재검토
