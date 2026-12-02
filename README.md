# zonepad

- macOS 전용, 키보드만으로 focus된 창을 「모니터 → 프리셋 → 구역」 순서로 항상 같은 자리에 놓는 경량 수동 tiling manager
- 설계 정본: `docs/superpowers/specs/2026-12-02-zonepad-design.md`
- 구현 상태: `docs/implementation-status.md` (사람 인수 전 항목은 모두 `미인수`)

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
- 로그인 시 자동 시작: menu bar의 「Start at login」을 사용자가 직접 켬 (자동 등록 없음)

## 6. menu bar 상태

- 정상: 키 가로채기 동작 중
- 권한 없음: 손쉬운 사용 미승인
- Secure Input: 암호 입력란 등으로 키 입력 차단 중
- `config error (line N)`: 설정 오류, 직전 설정으로 계속 동작
- menu 항목: 설정 다시 읽기 · 설정 열기 · Start at login · 종료

## 7. CLI

- socket: `$ZONEPAD_SOCKET`, 없으면 사용자별 임시 폴더(`getconf DARWIN_USER_TEMP_DIR`)의 `zonepad.sock` — `$TMPDIR` 와 무관해 shell 의 CLI 와 launchd 가 띄운 앱이 같은 경로 사용
- 앱이 이미 실행 중이면 두 번째 앱은 키 가로채기 · menu bar 항목 · 권한 점검을 시작하기 전에 종료
- 키 session 중 `zonepad place` 는 animation 방식(`ghost` · `live` · `none`)과 무관하게 즉시 이동 — 미리보기 판은 session 이 계속 사용
- `zonepad --help`
- `zonepad app` — menu bar 앱 모드 시작
- `zonepad place 1.3.12 [--app <이름>]` — 키 입력과 같은 엔진으로 배치 (모니터.프리셋.구역)
- `zonepad focus west|east|north|south` · `zonepad focus monitor <n>`
- `zonepad list monitors|presets|windows --json`
- `zonepad reload` · `zonepad doctor` · `zonepad quit`

## 8. 키 흐름

- prefix(기본 `alt+tab`) 2회 = 모니터 번호 표시
- prefix + 번호 = 모니터 결정
- 프리셋 키: `1 2 3 q w e a s d`
- 모니터 번호 `0` = 지금 창이 있는 모니터
- 프리셋 단계에서 `enter` = 그 모니터의 맨 앞 창으로 focus 이동 (배치 없음)
- 구역 키: `1`–`9`, 첫 번째로 누른 키가 기준, 손가락을 모두 떼면 배치
- 구역을 누르는 동안 창이 놓일 자리에 반투명 미리보기 판 표시
- 4분할 `12/34`: 1+2 · 1+3 허용, 1+4 거부 / 6분할 `125/346`: 1234 큰 구역
- `backspace` = 한 단계 뒤로 (구역 → 프리셋 고르기, 프리셋 · 관찰 → prefix 한 번 누른 대기, 대기에서 다시 누르면 취소)
- `esc` 또는 `modal_timeout_ms` 경과 시 취소
- `0`(현재 모니터)을 골랐는데 prefix 때 focus 된 창이 없으면 경고음 후 즉시 취소 — 이후 키는 그대로 앱에 전달
- 평소(session 밖) 방향 focus: `alt+h` 서 · `alt+j` 남 · `alt+k` 북 · `alt+l` 동 (`[focus]` 표로 변경)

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
dim = 0.25
label_white = 0.92

[animation]
mode = "ghost"               # ghost · live · none
duration_ms = 250

[presets.q]
name = "sixths"
grid = ["1 2 5",
        "3 4 6"]

[presets.w]
name = "main-left"
grid = ["1 1 2",
        "1 1 3"]
```

- `merge_release_grace_ms`: 손가락을 한꺼번에 뗄 때의 순서 차이 보정
- `reserved`: `doctor`가 prefix · `[focus]` 키와 대조
- 격자 검증: 각 번호의 칸이 직사각형, 번호 1–9, 위반 시 그 프리셋만 거부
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

## 11. yabai · skhd 병행 시험 (사용자 실행, 설계 §7.4)

- 1단계 중지만 수행: `yabai --stop-service` · `skhd --stop-service`
- 되돌리기: `yabai --start-service` · `skhd --start-service`
- 2단계: 아래 인수 시험 3개 경로 확인
- 3단계: skhdrc의 yabai 줄 정리 — `alt+c` · `alt+b` 앱 실행 2줄 유지 여부 결정
- 4단계: yabai 삭제 · sudoers의 `yabai --load-sa` 항목 제거 · SIP 원복
- 3 · 4단계는 삭제라서 사용자가 직접 실행, agent가 대신하지 않음
- 병행 중 skhd의 `alt+hjkl`과 겹치면 `[focus]` 표를 지운 설정으로 시험

## 12. 인수 시험 — 실행 경로 3개 (설계 §8.1)

- [ ] 1. 배치: prefix → 모니터 번호 → 프리셋 → 구역으로 focus된 창이 3개 모니터의 지정 구역에 놓임
  - [ ] 4분할 1+2 허용
  - [ ] 4분할 1+3 허용
  - [ ] 4분할 1+4 거부
  - [ ] 6분할 1+2+3+4 큰 구역
- [ ] 2. 관찰: prefix 2회로 3개 모니터에 번호 표시
  - [ ] 이어서 번호를 누르면 1번 경로로 연결
  - [ ] `esc`로 취소
  - [ ] 무입력(timeout)으로 취소
- [ ] 3. yabai 없는 운용: yabai · skhd 중지 상태에서 방향 focus와 배치만으로 창 전환 · 이동
  - [ ] 재로그인 후 자동 시작 (Start at login을 켠 경우)
- 판정: 자동 시험과 별도로 사용자가 직접 확인한 뒤에만 완료

### 12.1 추가 기기 확인 (사람)

- [ ] prefix `alt+tab` 2회 입력(alt 를 떼었다 다시 누르는 경우 포함)이 Claude desktop Quick Entry 단축키 「alt 두 번 tap」을 함께 띄우지 않는지 — 겹치면 `prefix` 변경
- [ ] 다른 앱 창으로 focus 이동(`alt+h/j/k/l` · 프리셋 단계 `enter`) 시 그 앱이 실제로 앞으로 오는지
- [ ] `~/.local/bin/zonepad` symlink 를 인자 없이 실행했을 때 help 출력인지 앱 모드인지 확인
- [ ] 미리보기 판이 구역 번호 · 경계선을 가리지 않는지, 판 → 창 이동이 이어져 보이는지 (`ghost` · `live`)

## 13. 알려진 한계

- Secure Input(암호 입력란 등) 동안 키 가로채기가 막힘 — menu bar에 표시
- 손쉬운 사용 권한을 끄기 전에 앱을 먼저 종료
- `alt+tab`은 AltTab · AeroSpace의 기본값 — 설치하면 `prefix` 변경 필요
- 키 timestamp 단위(mach tick 또는 nanosecond) 확인은 첫 실행 때 자동 보정
- 다른 앱 창으로의 focus 이동: AX `kAXFrontmostAttribute` 설정 + raise, `NSRunningApplication.activate()` 는 보조 — 그래도 앱이 올라오지 않으면 보고
- 로그인 시 자동 시작 · 실제 menu bar 표시 · 권한 상실 시 해제 동작은 앱 실행 전이라 미검증
