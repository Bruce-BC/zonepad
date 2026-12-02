# zonepad — 인계

- 갱신 2026-12-02 · 작업 키 `zonepad-design` · 이전 담당: 헤드 세션(brainstorming)

## 상태

- 설계 문서 작성 · 검토 반영 · 사실 조사 반영 완료, 사용자 승인 대기
- 제품 코드 없음, git 저장소 미생성, commit 없음

## 읽을 순서

1. `DIRECTIVES.md` — 제품 정의 · 지표 · 사용자 확정 결정
2. `docs/superpowers/specs/2026-12-02-zonepad-design.md` — 설계 정본(§13 결정 기록, §15 향후 update 오버뷰)
3. `docs/research/2026-12-02-facts.md` — 사실 조사(확인 67 · 보고 31 · 미확인 7)

## 검증

- 설계 검토(builder check) 1회: 질문 6건 전부 문서에 반영, 사용자 몫 질문 없음
- 사실 조사 1회: §3 · §4 · §5.8 · §7 · §9 · §10 · §12에 반영
- 미검증: 설계 문서 §12 목록, §15.4의 오버뷰 구현 경로 5개

## 다음 작업

1. 사용자 승인 또는 수정 지시 수령 — 특히 §13 「작성자가 고른 것」
2. 승인 후 `git init` · 첫 commit(사용자 요청 시), 구현 계획 작성(`superpowers:writing-plans`)
3. 구현은 fleet 실행 세션에 배정, 상태표 `docs/implementation-status.md`를 ZP-01–18로 생성(ZP-15–18 lock-on · animation은 3개 경로 통과 뒤 착수)
   - 추가 조사 7절(animation) · 8절(Mission Control) 도착, 설계 §5.10 · §12 · §15.4에 반영 완료 — 조사 파일 전체 확인 90 · 보고 64 · 미확인 14
4. 사용자 개입 지점 2회(§7.5): 권한 준비 · 인수 시험

## 주의

- 승인 전 제품 코드 · scaffold 작성 금지
- yabai · skhd service와 삭제 단계는 사용자 실행(§7.4 · §7.5)
- 오버뷰(§15)는 v1 범위 아님 — v1 인수 후 경로 시험부터
