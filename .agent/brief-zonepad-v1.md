# 배정 brief — 작업 키 `zonepad-v1`

- 발신: 헤드 세션(2026-12-02) · 수신: fleet 그룹 `zonepad` 리드(Codex `exec`)
- 사용자 지시 원문: 「writing-plans부터 순서대로 진행해서 구현까지 완료」
- 표기: [확인] 헤드가 확인한 사실(확인 시각 2026-12-02 11:15) · [추정] 착수 전 리드가 검증할 것

## 먼저 읽을 것

1. `DIRECTIVES.md` — 제품 정의 · 지표 · 사용자 확정 결정 (4절은 사용자 지시라 바꾸지 않음)
2. `docs/superpowers/specs/2026-12-02-zonepad-design.md` — 설계 정본, 사용자 승인됨 [확인]
3. `docs/research/2026-12-02-facts.md` — 사실 조사(필요한 절만)
4. 계획 작성 절차: `/Users/bckang/.claude/plugins/cache/claude-plugins-official/superpowers/7.0.2/skills/writing-plans/SKILL.md` — Codex에는 이 skill이 설치돼 있지 않음 [확인] → 파일을 읽고 그 절차를 따름
5. 구현 절차: 같은 폴더의 `test-driven-development/SKILL.md` · `executing-plans/SKILL.md` · `verification-before-completion/SKILL.md`

## 목표 — 순서대로

1. 구현 계획 작성 → `docs/superpowers/plans/2026-12-02-zonepad-v1.md` 저장 · commit
   - 계획 검토는 생략하지 말고 skill 절차대로 자체 점검
2. 상태표 `docs/implementation-status.md` 생성 — ZP-01–18 행, 형식은 `~/agent-policy/docs/implementation-status-policy.md`
3. 계획대로 구현 — 순서는 설계 §8.1 · §6
   - 1단계 `ZonepadCore`(AppKit 없음, `swift test`) → 2단계 `ZonepadApp` + CLI(ZP-01–14) → 3단계 lock-on · animation(ZP-15–18)
   - 3단계 착수 조건(헤드 결정): 설계는 「3개 경로 통과 뒤」지만 사용자 인수는 이번 과제에서 불가 → Core 시험 + 빌드 + `.app` 묶음 + CLI 자체 점검이 통과하면 착수. animation `none`으로도 전체 흐름이 동작해야 함
   - 각 작업 단위마다 commit, 상태표 해당 행을 같은 commit에서 갱신
4. `.app` 묶음 생성 script와 설치 · 실행 안내(`README.md`), 자체 서명 인증서 생성 script 작성
5. 보고서 작성(아래 형식)

## 건드리지 않을 것

- yabai · skhd service · 설정 파일(`~/.config/yabai` · `~/.config/skhd` · `~/.skhdrc`), SIP, sudoers
- 사용자 keychain — 인증서 생성 script는 작성만, 실행은 사용자(설계 §7.5 개입 1)
- 손쉬운 사용 권한 부여 · TCC 초기화(`tccutil`) — 사용자 몫
- 이 저장소 밖의 파일 쓰기. 빌드 cache도 저장소 안(`.build/`)에 둠
- remote 생성 · push (remote 없음)
- 설계 문서의 사용자 결정(§13 「사용자가 정한 것」) — 바꿔야 하면 구현하지 말고 「결정 필요」에 적음
- 오버뷰(§15, ZP-20–24)는 v1 범위 밖 — 구현하지 않음

## 환경

- [확인] macOS 26.6.1 · Apple M1 Pro · Swift 6.3.2 · Xcode 설치 · 코드 서명 인증서 0개
- [확인] 저장소 `~/Developer/zonepad`, 기본 branch `main`, 설계 문서 commit 1개
- [추정] Codex sandbox 안에서 SwiftPM은 `--disable-sandbox`(manifest 중첩 sandbox 회피)와 저장소 안 cache 경로(`--cache-path` 등) 지정이 필요할 수 있음
- [추정] 외부 의존성 TOMLDecoder 0.4.5는 network로 받아야 함 — 세션에 network 허용을 켜 둠. 받지 못하면 설계 §10의 대안(Foundation JSON5)으로 가지 말고 「결정 필요」에 적음
- 손쉬운 사용 권한이 없어 실제 창 이동 · 키 가로채기는 이 세션에서 검증 불가 → 「미검증」에 적고 멈추지 않음

## 작업 규칙

- branch: `main`에서 `v1` branch를 만들어 작업, 병합하지 않음
- commit: `git commit -m … -- <경로>` 형식, `git add -A` 금지, 메시지 끝에 실행기 표기
- 확인 불가 항목은 멈춤 사유가 아님 — `(미확보 — <시도한 경로>)`로 적고 다음 항목 진행
- 「결정 필요」는 사용자 결정에만, 권한 · 도구 부족은 실행 실패로 적음
- 문체: 한국어 개조식, 한 항목 한 줄, 명사형 종결, 전문 용어는 영어 원어

## 완료 기준

- `swift build -c release` 성공, `swift test` 전부 통과(건수 보고)
- `ZonepadCore` 시험이 설계 §5.4 병합 표 · §5.2 키 흐름 · §5.8 격자 검증을 덮음
- `.app` 묶음 생성 script 실행 성공, `zonepad --help` 등 권한 없이 되는 CLI 동작 확인
- 상태표 18행이 코드 판정과 시험 근거로 채워짐 — 사람 인수 열은 전부 「미인수」
- 사용자 확인 순서(설계 §7.5 개입 1 · 2와 §8.1의 3개 경로)를 README에 기재

## 보고서

- 경로: `.agent/reports/2026-12-02-zonepad-v1.md`
- 5절: 결과 / 검증 / 미검증 / 사용자 직접 지시 / 결정 필요 — 해당 없으면 「없음」
- 검증 절에 재현 명령 · 시험 건수 · 마지막 commit hash · 미병합 branch 목록
- 결과 절에 ① 실행 파일 경로 ② 사용자가 해 볼 순서 ③ 사람 확인 여부(「사람 미확인」)
