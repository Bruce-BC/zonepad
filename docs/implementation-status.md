# zonepad 구현 상태표

- 확인일: 2026-12-02
- 비교 기준: branch `v1`, commit `b4e6295` 이후 (Task 3 포함)
- 요구사항 정본: `docs/superpowers/specs/2026-12-02-zonepad-design.md` §8.2
- 인수: 모든 행 사람 `미인수`

| ID · 요구사항 링크 | 코드 판정 및 판본 | 시험/인수 근거 | 대상 환경·운영 상태 | 남은 조건 |
|---|---|---|---|---|
| [ZP-01](superpowers/specs/2026-12-02-zonepad-design.md) · prefix 인식과 설정 변경 (§5.8) | `부분` · v1 이 commit · `Sources/ZonepadCore/Keys.swift` · `Configuration.swift` (chord 파싱 · 설정 읽기만, 입력 감지 없음) | 합성·로컬 통과 · KeysTests · ConfigurationTests | 미실행 · 사람 미인수 | prefix 입력 감지 · 설정 자동 반영 · 오류 시 직전 설정 유지 · 알림 (Kit) |
| [ZP-02](superpowers/specs/2026-12-02-zonepad-design.md) · 관찰 overlay (§5.2 · 5.5) | `부분` · v1 이 commit · `Sources/ZonepadCore/InputMachine.swift` (prefix 2회 → 관찰 단계 전환 논리만, overlay 없음) | 합성·로컬 통과 · InputMachineTests `testDoublePrefixShowsObservationThenMonitor` · `testBackspaceFromObservationReturnsToArmed` · 이 commit | 미실행 · 사람 미인수 | 관찰 overlay 표시 (Kit/UI) |
| [ZP-03](superpowers/specs/2026-12-02-zonepad-design.md) · 물리 위치 순 모니터 번호 · `0` = 현재 모니터 · 연결 변경 시 재계산 (§5.1) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-04](superpowers/specs/2026-12-02-zonepad-design.md) · 프리셋 고르기 화면과 기본 9종 (§5.3) | `부분` · v1 `1700c51` · `Sources/ZonepadCore/PresetGrid.swift` (기본 9종 데이터 · 격자 검증만, 선택 화면 없음) | 합성·로컬 통과 · `swift test` ZonepadCoreTests/PresetGridTests | 미실행 · 사람 미인수 | 프리셋 선택 화면 (Kit/UI 작업) |
| [ZP-05](superpowers/specs/2026-12-02-zonepad-design.md) · 구역 표시와 단일 구역 배치 (§5.2 · 5.6) | `부분` · v1 이 commit · `Sources/ZonepadCore/InputMachine.swift` (모니터 → 프리셋 → 구역 단계 · 단일 구역 결정 논리만, overlay · AX 없음) | 합성·로컬 통과 · InputMachineTests `testFullFourStepFlowPlacesQuadZone1` · `testZeroMeansCurrentMonitor` · `testMonitorOutOfRangeRejectedAndStageKept` · `testZoneNotInPresetRejected` · `testUnavailablePresetRejected` · `testReturnOnPresetStageFocusesMonitor` · 이 commit | 미실행 · 사람 미인수 | 구역 overlay 표시 · AX 창 배치 (Kit) |
| [ZP-06](superpowers/specs/2026-12-02-zonepad-design.md) · 직사각형 규칙의 구역 병합 (§5.4) | `부분` · v1 `1700c51` · 이 commit · `Sources/ZonepadCore/PresetGrid.swift` (`rectangle(for:)` 규칙) · `InputMachine.swift` (기준 키 고정 · 미리보기 · 모두 뗄 때 결정 · 80 ms 보정 논리, overlay · AX 없음) | 합성·로컬 통과 · PresetGridTests 의 4분할 · 6분할 병합 규칙 · InputMachineTests `testAnchorPreviewMapsAndUnmaps` · `testNonRectangleKeepsLastValidPreview` · `testReleaseGraceKeepsNearlySimultaneousKeys` · `testReleaseGraceBoundaryIsInclusive` · `testReleaseOutsideGraceDropsKey` · `testAnchorReleasedFirstDecidesThenWaitsForRest` · `testKeysPressedAfterDecisionAreIgnored` · `testSixthsBigCell` · `testAutoRepeatDoesNotChangeAnchor` · 이 commit | 미실행 · 사람 미인수 | 미리보기 · 빨간 표시 overlay · 실제 창 배치 (Kit/UI) |
| [ZP-07](superpowers/specs/2026-12-02-zonepad-design.md) · 취소 · 뒤로 · 무입력 취소 · modal 중 키 삼킴 (§5.2) | `부분` · v1 이 commit · `Sources/ZonepadCore/InputMachine.swift` (esc · backspace · 시간 초과 · 키 삼킴 판정 논리만, event tap · timer 없음) | 합성·로컬 통과 · InputMachineTests `testEscapeWhileHoldingCancels` · `testBackspaceStepsBack` · `testBackspaceWhileHoldingZoneDropsGesture` · `testTimeoutFromStageEntryNotExtendedByRejects` · `testStageEntryRestartsTimeout` · `testNoTimeoutWhileZoneKeyHeld` · `testKeyUpAfterSessionEndIsSwallowed` · `testAutoRepeatOfPrefixDoesNotAdvance` · `testIdleFocusChordAndPassThrough` · `testUnexpectedKeysAreRejectedAndSwallowed` · 이 commit | 미실행 · 사람 미인수 | event tap 의 실제 키 삼킴 · 시간 초과 timer · 뒤로 시 overlay 정리 (Kit) |
| [ZP-08](superpowers/specs/2026-12-02-zonepad-design.md) · 배치 엔진: 간격 · 크기 제약 · 전체 화면 예외 (§5.6) | `부분` · v1 `1700c51` · `Sources/ZonepadCore/LayoutEngine.swift` (간격 계산만) | 합성·로컬 통과 · LayoutEngineTests | 미실행 · 사람 미인수 | 크기 제약 · 전체 화면 예외 · 실제 창 적용 |
| [ZP-09](superpowers/specs/2026-12-02-zonepad-design.md) · 방향 focus와 모니터 focus (§5.7) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-10](superpowers/specs/2026-12-02-zonepad-design.md) · TOML 설정 (§5.8) | `부분` · v1 이 commit · `Sources/ZonepadCore/Configuration.swift` (TOML 파싱 · 검증) | 합성·로컬 통과 · ConfigurationTests | 미실행 · 사람 미인수 | 자동 반영 · 직전 설정 유지 · 줄 번호 알림 · 실제 파일 시험 |
| [ZP-11](superpowers/specs/2026-12-02-zonepad-design.md) · CLI (§5.9) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-12](superpowers/specs/2026-12-02-zonepad-design.md) · 물리 키 기준 인식 (§5.2) | `부분` · v1 이 commit · `Sources/ZonepadCore/Keys.swift` (keycode 표만) | 합성·로컬 통과 · KeysTests | 미실행 · 사람 미인수 | event tap 에서 keycode 로 인식 (Kit) |
| [ZP-13](superpowers/specs/2026-12-02-zonepad-design.md) · menu bar 상태 표시와 로그인 시 자동 시작 (§7.1) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-14](superpowers/specs/2026-12-02-zonepad-design.md) · `doctor` (§5.8 · 5.9) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-15](superpowers/specs/2026-12-02-zonepad-design.md) · overlay lock-on 표현 (§5.5) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-16](superpowers/specs/2026-12-02-zonepad-design.md) · 창 이동 animation (§5.10) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-17](superpowers/specs/2026-12-02-zonepad-design.md) · overlay 전환 animation (§5.10) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
| [ZP-18](superpowers/specs/2026-12-02-zonepad-design.md) · animation 규칙 (§5.10) | `미구현` · v1 미착수 | `미검증` | 미실행 · 사람 미인수 | 전체 구현 |
