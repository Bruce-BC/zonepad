# 공개 저장소 — 후원 링크 · FUNDING.yml 옮기기 (spec §26.6 · §21.6)

- 상태: 공개 저장소 아직 없음 (§21.6 사용자 결정 대기) · 소스 저장소 (`zonepad`) 는 비공개 그대로
- 주소 정본: 소스 저장소 루트 `support.json` 1곳 (`github_sponsors` · `ko_fi`) — 지금 값 `81b71cb` (GitHub Sponsors `Bruce-BC` · Ko-fi `sentim2`)
- 생성물: `scripts/gen-support.sh` (`scripts/build-app.sh` 안에서 `--lenient` 로 실행) 가 아래 둘을 씀
  - `README.md` 맨 위 badge 블록 (표식 `<!-- support:begin … -->` · `<!-- support:end -->` 1쌍 사이)
  - `docs/public-repo/.github/FUNDING.yml` — 공개 저장소용 template (`github:` · `ko_fi:`)

## 공개 저장소를 만들 때 (처음 1회)

1. 소스 저장소에서 `scripts/gen-support.sh --check` → `support links: up to date` 확인 (stale 이면 `scripts/gen-support.sh` 실행 후 commit)
2. 공개 저장소 작업본 루트에 `.github/` 폴더 생성
3. 복사: 소스 `docs/public-repo/.github/FUNDING.yml` → 공개 저장소 `.github/FUNDING.yml` (파일 이름 · 위치 그대로 — GitHub 은 기본 branch 의 `.github/FUNDING.yml` 만 읽음)
4. 공개 저장소에 commit · push → 저장소 page 위 「Sponsor」 버튼 표시 확인 (빈 값만 있으면 버튼 없음이 정상)
5. 공개 저장소 README 에 badge 를 둘 때: 소스 `README.md` 의 badge 블록 (표식 2줄 포함) 을 복사

## 주소가 바뀔 때

1. 소스 `support.json` 만 수정 (값 형식 `https://github.com/sponsors/<이름>` · `https://ko-fi.com/<이름>`)
2. `scripts/build-app.sh` (또는 `scripts/gen-support.sh`) → README badge · `docs/public-repo/.github/FUNDING.yml` 갱신 · 앱 묶음 복사
3. 소스 저장소 commit (`support.json` · `README.md` · `docs/public-repo/.github/FUNDING.yml`)
4. 공개 저장소가 있으면 위 「처음 1회」 3–4단계 반복 (FUNDING.yml 복사 · commit · push)
5. 사이트 lane: 같은 `support.json` 의 key `github_sponsors` · `ko_fi` 를 읽음 (빈 값 = 그 버튼 숨김) — 사이트 저장소로 옮기는 방법은 사이트 lane 결정

## 지켜지는 것

- 생성기 문제 (형식이 틀린 값 · 표식 누락 · JSON 오류) 는 `build-app.sh` · CI build-dmg 를 멈추지 않음 — 경고 1줄 · 틀린 값은 숨김 · README 는 그대로
- 엄격 검사는 수동 `scripts/gen-support.sh` · `--check` · `swift test` (`SupportLinksTests`) 에서만 — CI 에는 넣지 않음
