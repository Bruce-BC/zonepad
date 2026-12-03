# zonepad QC 행렬 — 틀 (spec §25.4 ZP-93 · §25.5 ZP-94)

> 판마다 `docs/qc/<version>/matrix.md` · `docs/qc/<version>/conflicts.md` 로 복사해 채움 · 이 파일은 틀만 (결과 쓰지 않음)

## 0. 실행 정보

| 항목 | 값 |
|---|---|
| zonepad build | `zonepad doctor` 첫 줄 `build:` |
| macOS | 판 · 기종 (Apple silicon / Intel) · VM 여부 |
| 모니터 | 수 · 크기 · 배율 (`zonepad list monitors`) |
| 설정 | 기본값 / 바꾼 키 (config.toml 변경 줄만) |
| 확인한 사람 · 날짜 | |

## 1. 기본 동작 — `zonepad debug qc-windows` (앱 설치 없이)

- 실행: `zonepad debug qc-windows` (전체) 또는 `--kinds free,fixed,min,cells,async`
- 결과 줄 그대로 붙임 (`pass|FAIL <kind> <address> target … actual … <note>` · 끝 줄 `qc-windows: N/M passed`)
- 이 결과는 실제 앱 행렬을 대신하지 않음
- `FAIL … not exercised` = 시험 창의 흉내 동작을 그 배치가 거치지 않음 (판정 없음) — 그대로 적고 원인 조사 대상

| kind | 흉내 내는 앱 | 0.3.1 | 0.3.w | 0.2.2 | 0.3.1w | 비고 |
|---|---|---|---|---|---|---|
| free | AppKit 기본 | | | | | |
| fixed | 계산기 · 시스템 설정 | | | | | |
| min | Office (최소 = 화면 0.6 배) | | | | | |
| cells | 터미널 (칸 9×18) | | | | | |
| async | Electron (0.3 초 뒤 적용) | | | | | |

## 2. 실제 앱 행렬 (ZP-93)

- 판정: frame 오차 2 px (터미널 = 칸 1개) · 다른 창이 움직이지 않음 · 실패하면 오류 코드가 `zonepad.log` 에 남음
- 증거: `[debug] placement_trace = true` 의 `placement.log` 줄 번호 · `zonepad.log` 오류 코드 (창 제목 적지 않음)
- 칸 값: `pass` · `FAIL (ZE…)` · `n/a` · 빈칸 = 안 해 봄

| 종류 | 앱 · 판 | 등급 | 4분할 각 구역 | 다른 모니터로 | 대각 병합 | 6분할 `123/qwe` | 전체 화면 해제 후 배치 | focus 이동 | 창 선택 | 다중 매핑 | 마그넷 | 고정 | 구역 고정 | 증거 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| AppKit 기본 | Finder | 필수 | | | | | | | | | | | | |
| AppKit 기본 | Safari | 필수 | | | | | | | | | | | | |
| AppKit 기본 | Notes · Mail · TextEdit | 필수 | | | | | | | | | | | | |
| Chromium | Chrome · Brave · Edge · Arc · ego lite | 필수 | | | | | | | | | | | | |
| Electron | VS Code · Slack · Discord · Notion · Obsidian | 필수 | | | | | | | | | | | | |
| Firefox | Firefox | 필수 | | | | | | | | | | | | |
| 터미널 | Terminal · iTerm2 · Ghostty · WezTerm · Alacritty · kitty | 필수 | | | | | | | | | | | | |
| JetBrains · Java | IntelliJ IDEA · Android Studio | 필수 | | | | | | | | | | | | |
| Xcode | Xcode | 필수 | | | | | | | | | | | | |
| Office | Word · Excel · PowerPoint | 참고 | | | | | | | | | | | | |
| 고정 크기 | 계산기 · 시스템 설정 | 필수 | | | | | | | | | | | | |
| 회의 · 영상 | YouTube 전체 화면 (§16.19) | 필수 | | | | | | | | | | | | |
| 회의 · 영상 | Zoom · Teams · QuickTime | 참고 | | | | | | | | | | | | |
| Catalyst · iPad 앱 | Messages · iPad 앱 | 참고 | | | | | | | | | | | | |
| 게임 · 전체 화면 전용 | — | 참고 (배치 안 함이 정답) | | | | | | | | | | | | |

## 3. 다른 도구와의 충돌 (ZP-94)

- 도구를 하나씩 기본 설정으로 설치 · 실행 → `zonepad doctor --conflicts` → 해결법대로 바꾼 뒤 zonepad 동작 확인
- 기록하는 것: 도구 이름 · 판 · 충돌 종류 · 위험도 · 겹치는 chord · 해결법 적용 후 결과 (다른 앱 설정 파일 내용은 적지 않음)
- 검사기가 못 알아본 도구 (경고 없음) = `KnownConflicts.swift` 에 bundle id 추가 대상

| 종류 | 도구 · 판 | 검사기 경고 (종류 · 위험도 · chord) | 해결법 적용 | 적용 후 prefix | 적용 후 배치 | 비고 |
|---|---|---|---|---|---|---|
| K1 | AltTab | | | | | |
| K1 · K3 | AeroSpace | | | | | |
| K1 · K3 | Raycast | | | | | |
| K1 | Alfred | | | | | |
| K1 | Keyboard Maestro | | | | | |
| K1 · K3 | BetterTouchTool | | | | | |
| K2 | Karabiner-Elements | | | | | |
| K2 | Hyperkey · Superkey | | | | | |
| K3 | yabai | | | | | |
| K3 | Amethyst | | | | | |
| K3 | Rectangle · Rectangle Pro | | | | | |
| K3 | Magnet · Moom · Loop · BetterSnapTool | | | | | |
| K3 | macOS 창 타일 (15+, 마그넷 모드) | | | | | |
| K4 | Hammerspoon · skhd | | | | | |
| K4 | Homerow · Shortcat | | | | | |
| K5 | 1Password · Terminal 「Secure Keyboard Entry」 | | | | | |
| K6 | macOS 단축키 (Spotlight · 입력 소스 · Mission Control) | | | | | |

## 4. 실제 키 시험 — 설정 창 Advanced 「Prefix test / prefix 시험」

| 조건 | 결과 (`Received …` · `instead of` · `Nothing reached`) |
|---|---|
| 다른 도구 없음 | |
| 위 3절에서 경고가 난 도구마다 | |

## 5. 창 싸움 — ZE306

- 배치 뒤 다른 도구가 창을 다시 움직이면 `zonepad.log` 에 `WARN ZE306 … tools=<실행 중 K3 도구>` 1줄 (착지 1번에 최대 1줄)

| 도구 | 재현 방법 | ZE306 줄 (`tools=` 값) |
|---|---|---|
| | | |
