# 이름 `zonepad` · 상표 · 도메인 점검표

- 근거: spec §19.5 단계 2 · §19.7 「이름 `zonepad`」 · 「도메인」
- 담당: 검색 · 구매 = 사용자 · 점검표 작성 = 행정 lane (2026-12-02)
- 규칙: 상표 DB 3곳이 모두 「깨끗」 판정 전에는 도메인 구매 · 공개 판매 안 함 (§19.7 판정)
- 이 문서는 외부 행동 없음 — 검색 · 구매 · 출원은 사용자가 직접

---

## 0. 기록 방법

- 결과는 이 문서 「6. 결과 기록」 표에 한 줄씩 · 날짜 · 검색어 · 건수 · 판정 · 화면 캡처 파일 이름
- 화면 캡처 보관 위치: `docs/ops/evidence/name-check/` (이 저장소 비공개 · 개인정보 없는 화면만) · 파일 이름 `<YYYY-MM-DD>-<db>-<검색어>.png`
- 판정 기준 (세 DB 공통)

| 판정 | 뜻 | 다음 행동 |
|---|---|---|
| 깨끗 | 9 · 42류에 같은 · 비슷한 이름의 **살아 있는** 상표 없음 | 다음 DB |
| 주의 | 비슷한 이름이 있으나 다른 분류 · 소멸 · 거절 | 상표 번호 · 상태 기록 후 다음 DB · 헤드 보고 |
| 충돌 | 9 · 42류에 같은 이름 또는 발음 · 철자가 아주 가까운 살아 있는 상표 | 도메인 구매 중지 · 대안 이름 (§19.7 Gridpaw · Tilewise · Tilekit · Zonekey · Snapkey) 검토 |

## 1. 검색할 분류 (Nice 분류)

| 분류 | 범위 | 근거 |
|---|---|---|
| 9류 | 내려받는 소프트웨어 (「computer software applications, downloadable」) | WIPO NCLPUB Nice 13-2026 (`version=20260101`) class 9 — https://nclpub.wipo.int/enfr/?basic_numbers=show&class_number=9&explanatory_notes=show&lang=en&menulang=en&mode=flat&notion=&pagination=no&version=20260101 |
| 42류 | SaaS · 내려받지 않는 온라인 소프트웨어 제공 | 같은 판 class 42 — https://nclpub.wipo.int/enfr/?basic_numbers=show&class_number=42&explanatory_notes=show&lang=en&menulang=en&mode=flat&notion=&pagination=no&version=20260101 |

- zonepad 는 내려받는 앱 → **9류가 핵심** · 42류는 보조 확인
- 한국 유사군코드 (9류 컴퓨터 소프트웨어): (미확보 — eng.kipris.or.kr 2회 시간 초과 · kipo.go.kr 첫 화면에 표 없음) → KIPRIS 검색 화면의 「유사군코드」 도움말에서 확인해 아래 3절에 기록

## 2. 검색어 목록

| 구분 | 검색어 | 이유 |
|---|---|---|
| 정확 | `ZONEPAD` | 제품 이름 |
| 띄어쓰기 | `ZONE PAD` | 두 단어 등록 형태 |
| 앞뒤 일부 | `ZONEPAD*` · `*ZONEPAD` | 「ZONEPAD PRO」 등 |
| 비슷한 철자 (§19.7 에서 발견) | `WONZEPAD` · `ZONEPAN` · `ZPAD` | 이전 조사에서 본 후보 · 상태 직접 확인 |
| 발음 | `ZONPAD` · `ZONEPADD` · `XONEPAD` | 발음 비슷한 표기 |
| 한글 (KIPRIS 만) | `존패드` | 한국 출원은 한글 표기 가능 |

## 3. 검색 절차

> 세 사이트 모두 JavaScript 화면이라 이 lane 에서 화면 구조를 읽지 못함 (2026-12-02 fetch 시도: tmsearch.uspto.gov · branddb.wipo.int · kipris.or.kr · tmdn.org/tmview 모두 본문 없음). 아래 메뉴 이름 · 필터 이름은 **(미확보)** — 실제 화면 이름을 사용자가 결과 표에 함께 적어 둘 것.

### 3.1 USPTO (미국)

1. https://tmsearch.uspto.gov/ 접속 (현재 검색 도구 이름 = 「Trademark search」, 그 밖의 메뉴 구조 미확보)
2. 검색어 `zonepad` 입력 → 결과에서 상태 (live · dead) 와 분류 (IC 009 · IC 042) 확인
3. 2절의 나머지 검색어로 반복 · 와일드카드 · 비슷한 발음 검색 방법은 (미확보 — 검색 화면 도움말 미독해) · 참고 자료: USPTO 「Federal Trademark Searching — Getting Started」 handout https://www.uspto.gov/sites/default/files/documents/TM-FederalTrademarkSearching-GettingStarted-handout.pdf (이 lane 은 읽지 못함)
4. 살아 있는 결과가 있으면 serial number · 상태 · 분류 · 상품 설명 첫 줄을 결과 표에 기록
5. 깨끗한 결과의 모습: 9 · 42류에서 `ZONEPAD` · `ZONE PAD` 의 live 결과 0건

### 3.2 WIPO Global Brand Database (국제 · 여러 나라)

1. https://branddb.wipo.int/ 접속 (보안 확인 화면이 먼저 뜰 수 있음)
2. 상표 이름 (brand name) 으로 `zonepad` 검색 · 분류 9 · 42 로 좁히기 · 상태 「active」 로 좁히기 — 필터 이름 (미확보)
3. 비슷한 이름 · 발음 검색 option 이 있으면 켜고 한 번 더 (option 이름 미확보)
4. 어느 나라 기록까지 들어 있는지 (한국 KIPO · EUIPO 포함 여부) 는 (미확보) → 결과 화면의 「office」 열로 확인해 기록
5. 깨끗한 결과의 모습: 9 · 42류 active 결과 0건, 또는 다른 분류 · 소멸만

### 3.3 KIPRIS (한국)

1. https://www.kipris.or.kr/ → 상표 검색 (메뉴 이름 미확보) · 영어 화면 https://eng.kipris.or.kr/ 은 2026-12-02 시간 초과로 미확인
2. 상표명 `zonepad` · `존패드` 검색 · 상품분류 9 · 42 · 유사군코드 (1절 미확보 값) 로 좁히기
3. 행정 상태 「등록」 · 「출원」 · 「공고」 = 살아 있음 · 「소멸」 · 「거절」 · 「취하」 = 참고만
4. 깨끗한 결과의 모습: 9 · 42류에 살아 있는 `ZONEPAD` · `존패드` 0건

### 3.4 (선택) EU · 영국

- TMview https://www.tmdn.org/tmview/ (EUIPO 운영 · 다수 관청 통합 검색 — 포함 관청 목록 미확보) · EU 판매가 많을 것 같으면 추가 확인

## 4. 같은 이름 앱 · 서비스 확인

| 어디 | 방법 | §19.7 이전 결과 |
|---|---|---|
| Mac App Store · App Store | 「zonepad」 검색 | 같은 이름 없음 |
| Google Play | 「zonepad」 검색 | 직접 확인 안 함 → 이번에 확인 |
| Setapp | 「zonepad」 검색 | 직접 확인 안 함 → 이번에 확인 |
| Homebrew | `brew search zonepad` (터미널) | 직접 확인 안 함 → 이번에 확인 |
| GitHub · Product Hunt · 웹 검색 | 「zonepad」 · 「zone pad app」 | 같은 이름 없음 |

## 5. 도메인 후보와 확인 방법

| 후보 | §19.7 이전 상태 | 이번 확인 |
|---|---|---|
| `zonepad.com` | 2003 년 등록 · 「Zonepad – Development in progress」 page (소유자 미상) | 구매 불가 전제 · WHOIS 만 기록 (만료일 · 등록 업체) |
| `getzonepad.com` | 미등록으로 보임 | 등록 가능 여부 |
| `zonepad.app` | DNS 없음 · 등록 여부 미확정 | 등록 가능 여부 · `.app` 은 HTTPS 필수 (GitHub Pages 사용자 도메인 HTTPS 와 맞음) |
| `zonepad.dev` | DNS 없음 · 등록 여부 미확정 | 등록 가능 여부 |

- 확인 방법 (외부 계정 없이):
  1. 터미널 `whois zonepad.app` — 「No match」 · 「NOT FOUND」 류 응답 = 미등록 가능성 · 등록돼 있으면 등록일 · 만료일이 나옴
  2. 등록 업체 검색 화면 (Cloudflare Registrar · Porkbun 등 사용자가 쓰는 곳) 에서 가격 · 갱신 가격 확인 — 첫해 할인 말고 **갱신 가격**을 기록
- 구매 판단 기준 [제안]: 상표 3곳 「깨끗」 뒤 · `.app` 또는 `getzonepad.com` 중 하나 · 갱신 가격 연 $20 이하 · GitHub Pages 사용자 도메인 연결 가능
- 구매 · DNS 설정은 사용자가 직접 · 연결 절차는 사이트 lane `README.md` (GitHub Pages)

## 6. 결과 기록

| 날짜 | 대상 | 검색어 · 범위 | 결과 건수 (살아 있는 9 · 42류) | 판정 | 상표 번호 · 메모 | 캡처 |
|---|---|---|---|---|---|---|
| | USPTO | `ZONEPAD` | | | | |
| | USPTO | 비슷한 이름 (2절) | | | | |
| | WIPO GBD | `ZONEPAD` | | | | |
| | WIPO GBD | 비슷한 이름 | | | | |
| | KIPRIS | `ZONEPAD` · `존패드` | | | | |
| | 같은 이름 앱 (4절) | | | | | |
| | 도메인 (5절) | | | | | |

- 최종 판정: (미기록) → 「깨끗」 이면 §19.5 단계 2 완료 표시 · `docs/ops/launch-checklist.md` 단계 2 갱신
- 상표 출원은 이 점검표 범위 밖 · 필요하면 별도 결정 (비용 · 대리인)
