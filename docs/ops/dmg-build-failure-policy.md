# GitHub DMG 빌드 실패 조사 정책

GitHub push 뒤 `.github/workflows/build-dmg.yml` 이 실패했을 때 적용한다. 목적은 동일한 commit과 실패 단계를 기준으로 원인을 좁히고, 수정 후 같은 경로를 다시 검증하는 것이다. CI를 재실행하거나 issue·release에 쓰는 작업은 이 절차의 로컬 조사에 포함하지 않는다.

## 1. 실패를 특정한다

- 기록할 항목: workflow 이름, run URL 또는 ID, branch/tag, commit SHA, 실패 job, 실패 step, runner macOS/Xcode/Swift 버전.
- `dmg` job 실패와 `report-failure` 또는 `close-failure-issue` job 실패를 구분한다. issue 보고 job의 실패를 앱 빌드 실패로 기록하지 않는다.
- 실패한 step의 로그를 확인하고, 최초 오류와 그 직전의 명령 출력을 보존한다. 뒤따르는 정리·후속 단계 오류를 최초 원인으로 취급하지 않는다.
- 로그·issue 본문에는 토큰, 서명 비밀번호, 인증서, 개인 경로 또는 비공개 데이터가 없는지 확인한다. 민감 정보가 있으면 공유하지 말고 안전한 요약만 남긴다.

## 2. 해당 경로를 로컬에서 재현한다

- CI와 같은 commit을 별도 worktree 또는 깨끗한 checkout에서 확인한다. 현재 사용자의 변경사항을 버리거나 섞지 않는다.
- 실패 단계 이전의 필요한 단계부터 실행해 실패 명령까지 순서대로 재현한다. workflow의 Xcode 선택, `swift test`, 무료 빌드, bundle 검사, zip 생성, installer test, 유료 variant 검사, DMG 생성 순서를 기준으로 한다.
- DMG 단계 실패라면 `scripts/build-app.sh`, `scripts/check-bundle.sh dist/Zonepad.app`, `scripts/build-dmg.sh`를 개별 실행해 앱 생성, Info.plist의 버전, git commit 문자열, staging 복사, `hdiutil create`, `hdiutil verify` 중 어느 경계에서 실패하는지 확인한다.
- 동일한 macOS/Xcode 환경을 사용할 수 없으면 그 차이를 기록하고 CI 고유 문제 여부를 미확정으로 둔다. 성공한 다른 runner 결과만으로 해당 실패를 해결된 것으로 판정하지 않는다.

## 3. 원인을 고치고 검증한다

- 최초 실패를 직접 설명하는 원인과 수정 지점을 먼저 기록한다. 증거 없이 runner, 서명, 권한, git checkout 중 하나를 원인으로 가정해 workflow를 바꾸지 않는다.
- 수정은 원인이 있는 경계에 한정한다. CI 단계 순서·권한·trigger를 바꿀 때는 사용자 동작이나 release 업로드 범위가 달라지는지 함께 확인한다.
- 로컬에서 실패 명령과 영향받는 검사를 통과시킨다. 이어서 workflow YAML 파싱, shell 문법 검사 및 전체 로컬 검사를 수행한다.
- 수정 commit의 동일한 push 경로에서 `dmg` job이 성공하고 산출물에 기대한 DMG가 포함되기 전까지 CI 복구 완료로 표시하지 않는다. tag release 첨부는 tag 경로를 별도로 확인한다.

## 4. 결과를 남긴다

- 조사 기록에는 실패 식별 정보, 재현 환경, 실패 단계, 확인된 원인, 변경 파일, 통과·미통과 검증, 남은 차이를 적는다.
- 실제 CI 재실행, GitHub issue 작성·댓글, release 생성·업로드는 로컬 검증과 구분한다. 외부 쓰기 권한이나 명시된 실행 범위가 없으면 수행하지 않고 차단 상태로 기록한다.
- 재현되지 않았거나 CI 실행을 확인하지 못한 경우 상태를 `미확정`으로 남기고 성공으로 보고하지 않는다.
