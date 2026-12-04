import Foundation

/// spec §24.5 ZP-89: the interface language — `[general] language = "en" | "ko"` (default English). Not taken from the
/// macOS language: only the value the user set.
public enum Language: String, CaseIterable, Codable, Sendable {
    case en, ko

    /// The language's own name (a language menu shows each name in its own language).
    public var name: String {
        switch self {
        case .en: return L10n.t("language.en")
        case .ko: return L10n.t("language.ko")
        }
    }
}

/// spec §24.5 ZP-89: every user-facing string in one table — key → English, Korean. Code never writes a user-facing
/// string itself; it asks the table. Out of scope (English only, for scripts and bug reports): CLI replies, `zonepad
/// doctor`, logs, error code summaries and config error messages, key glyphs.
///
/// `{0}`, `{1}` … in a text are filled from the arguments in order. Korean follows the house style: short, noun-form
/// endings, technical terms in English.
///
/// Tests: every key has both languages, no Hangul string literal in `Sources/` outside this file, every key is used.
public enum L10n {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: Language = .en

    /// The language in effect; the app sets it from the configuration (any thread may read it).
    public static var language: Language {
        get { lock.lock(); defer { lock.unlock() }; return current }
        set { lock.lock(); current = newValue; lock.unlock() }
    }

    /// The text of `key` in `language` (nil = the language in effect), `{n}` filled from `args`. An unknown key comes
    /// back as itself (a test makes sure none is).
    public static func t(_ key: String, _ args: CustomStringConvertible..., in language: Language? = nil) -> String {
        t(key, arguments: args, in: language)
    }

    /// Arguments as an array (`LocalizedText`).
    public static func t(_ key: String, arguments: [CustomStringConvertible], in language: Language? = nil) -> String {
        guard let pair = table[key] else { return key }
        var text = (language ?? self.language) == .ko ? pair.ko : pair.en
        for (i, a) in arguments.enumerated() { text = text.replacingOccurrences(of: "{\(i)}", with: a.description) }
        return text
    }

    /// Every key (tests).
    public static var keys: [String] { Array(table.keys) }
    public static func pair(_ key: String) -> (en: String, ko: String)? { table[key] }

    // swiftlint:disable line_length
    static let table: [String: (en: String, ko: String)] = {
        var t: [String: (en: String, ko: String)] = [:]
        for part in [general, menu, notices, overlay, license, settings, conflicts] {
            t.merge(part) { a, _ in a }
        }
        // the settings registry: English where the registry keeps it (MANUAL table), Korean below
        for e in SettingsRegistry.entries {
            guard let ko = settingKorean[e.id] else { continue }  // a test makes sure every entry has one
            t["setting.\(e.id).title"] = (e.englishTitle, ko.title)
            t["setting.\(e.id).help"] = (e.englishHelp, ko.help)
        }
        return t
    }()

    private static let general: [String: (en: String, ko: String)] = [
        "language.en": ("English", "English"),
        "language.ko": ("한국어", "한국어"),
        "common.ok": ("OK", "확인"),
        "common.close": ("Close", "닫기"),
        "common.cancel": ("Cancel", "취소"),
        "mode.normal": ("Normal", "일반"),
        "mode.magnet": ("Magnet", "마그넷"),
        "mode.locked": ("Locked", "고정"),
    ]

    /// spec §25.5 ZP-94: the conflict check (doctor --conflicts in English; the settings window in either).
    private static let conflicts: [String: (en: String, ko: String)] = [
        "conflict.advice.changeChord": ("Change zonepad's chord in Settings → Keys, or turn it off in {0}.",
                                        "설정 창 Keys 에서 zonepad chord 변경 또는 {0} 에서 끄기"),
        "conflict.advice.checkRemap": ("{0} rewrites a key zonepad uses — check that rule.",
                                       "{0} 가 zonepad 키를 바꿈 — 그 규칙 확인"),
        "conflict.advice.oneWindowTool": ("{0} moves windows too — let one tool manage windows (quit or pause {0}).",
                                          "{0} 도 창을 옮김 — 창 관리 도구는 하나만 ({0} 종료 또는 일시 중지)"),
        "conflict.advice.watchKeys": ("{0} also intercepts keys — if a chord goes missing, check it first.",
                                      "{0} 도 키를 가로챔 — 키가 안 먹으면 먼저 확인"),
        "conflict.advice.secureInput": ("While {0} turns on Secure Input, zonepad receives no keys.",
                                        "{0} 가 Secure Input 을 켜는 동안 zonepad 키 받지 못함"),
        "conflict.advice.systemShortcut": ("Turn it off in System Settings → Keyboard → Keyboard Shortcuts, or change zonepad's chord.",
                                           "시스템 설정 → 키보드 → 키보드 단축키에서 끄기 또는 zonepad chord 변경"),
        "conflict.advice.edgeTiling": ("macOS edge tiling and the magnet mode both snap windows — turn one off (System Settings → Desktop & Dock).",
                                       "macOS 가장자리 타일 · 마그넷 모드가 함께 창을 붙임 — 하나 끄기 (시스템 설정 → 데스크탑 및 Dock)"),
        "conflict.advice.installedOnly": ("Installed, not running — nothing to do now.", "설치만 됨 · 실행 안 함 — 지금 할 일 없음"),
        "conflict.advice.notRunning": ("The tool that reads {0} is not running — this matters only when it runs.",
                                       "{0} 를 읽는 도구 실행 안 함 — 실행할 때만 해당"),
        "conflict.advice.modalOnly": ("{0} binds it only inside one of its modes — it clashes while that mode is on.",
                                      "{0} 의 한 mode 안에서만 쓰는 키 — 그 mode 가 켜진 동안만 겹침"),
        "conflict.advice.checkHotkeys": ("{0} has hotkeys of its own — check that none is a zonepad chord.",
                                         "{0} 자체 단축키 있음 — zonepad chord 와 겹치는지 확인"),
        "conflict.risk.high": ("High", "높음"),
        "conflict.risk.medium": ("Medium", "중간"),
        "conflict.risk.info": ("Info", "정보"),
        "conflict.none": ("No conflicts found.", "충돌 없음"),
        "conflict.summary": ("{0} found — high {1} · medium {2} · info {3}", "{0}건 — 높음 {1} · 중간 {2} · 정보 {3}"),
        "settings.button.checkConflicts.title": ("Conflict check", "충돌 검사"),
        "settings.button.checkConflicts.label": ("Check now", "지금 검사"),
        "settings.button.checkConflicts.help": ("Other key remappers and window managers on this Mac (read only, nothing sent).",
                                                "이 Mac 의 다른 키 매핑 · 창 관리 도구 확인 (읽기만 · 전송 없음)"),
        "settings.button.testPrefix.title": ("Prefix test", "prefix 시험"),
        "settings.button.testPrefix.label": ("Press the prefix…", "prefix 눌러 보기…"),
        "settings.button.testPrefix.help": ("Then press the prefix: shows whether zonepad receives it as it is.",
                                            "누른 뒤 prefix 입력: zonepad 가 그대로 받는지 표시"),
        "settings.probe.waiting": ("Press {0} now ({1} s)…", "지금 {0} 누르기 ({1}초)…"),
        "settings.probe.ok": ("Received {0} — the prefix reaches zonepad.", "{0} 받음 — prefix 가 zonepad 에 닿음"),
        "settings.probe.different": ("Received {0}, not {1}. If you pressed {1}, a key remapper may be changing it (K2); if not, try again.",
                                     "{1} 아닌 {0} 받음 — {1} 를 눌렀다면 키 매핑 도구가 바꾸는 중일 수 있음 (K2) · 아니면 다시 시험"),
        "settings.probe.nothing": ("Nothing reached zonepad in {0} s. If you pressed {1}, another app may be taking it first (K1 · K4); if not, try again.",
                                   "{0}초 동안 받은 키 없음 — {1} 를 눌렀다면 다른 앱이 먼저 가져가는 중일 수 있음 (K1 · K4) · 아니면 다시 시험"),
        "settings.probe.tapOff": ("The key test needs Accessibility permission and zonepad's key tap running — see zonepad doctor.",
                                  "키 시험은 손쉬운 사용 권한 · zonepad 키 tap 동작 중일 때만 — zonepad doctor 로 확인"),
        "settings.conflicts.checking": ("Checking…", "검사 중…"),
        "settings.probe.unavailable": ("The key test needs the running app.",
                                       "키 시험은 실행 중인 앱에서만 가능"),
        "settings.conflicts.unavailable": ("The conflict check needs the running app.",
                                           "충돌 검사는 실행 중인 앱에서만 가능"),
    ]

    private static let menu: [String: (en: String, ko: String)] = [
        "status.configError": ("config error", "config 오류"),
        "status.configErrorLine": ("config error (line {0})", "config 오류 ({0}행)"),
        "status.noPermission": ("No Accessibility permission", "손쉬운 사용 권한 없음"),
        "status.secureInput": ("Secure Input on — keys blocked", "Secure Input 켜짐 — 키 차단"),
        "status.running": ("zonepad: running", "zonepad: 실행 중"),
        "icon.noPermission": ("zonepad — No Accessibility permission", "zonepad — 손쉬운 사용 권한 없음"),
        "icon.secureInput": ("zonepad — Secure Input on, keys blocked", "zonepad — Secure Input 켜짐, 키 차단"),
        "icon.configError": ("zonepad — config error", "zonepad — config 오류"),
        "icon.mode": ("zonepad — {0} mode", "zonepad — {0} 모드"),
        "menu.modeLine": ("Mode: {0}", "모드: {0}"),
        "menu.settings": ("Settings…", "설정…"),
        "menu.splitEditor": ("Edit Splits…", "분할 편집…"),
        "menu.monitorOrder": ("Monitor Order…", "모니터 순서…"),
        "menu.license": ("License…", "라이선스…"),
        "menu.deactivate": ("Deactivate This Mac", "이 Mac 해제"),
        "menu.manageDevices": ("Manage Devices…", "기기 관리…"),
        "menu.support": ("Sponsor…", "후원…"),
        "menu.koFi": ("Buy Me a Coffee…", "커피 한 잔 사기…"),
        "menu.about": ("About zonepad", "zonepad 정보"),
        "menu.bugReport": ("Report a Bug…", "버그 보고…"),
        "menu.abnormalExit": ("Last Run Quit Unexpectedly — Make Report…", "지난번 비정상 종료 — 보고서 만들기…"),
        "menu.windowMode": ("Window Mode", "창 모드"),
        "menu.unlock": ("Unlock This Window", "이 창 고정 풀기"),
        "menu.pin": ("Pin Placed Zones", "배치 구역 고정"),
        "menu.openAccessibility": ("Open Accessibility Settings…", "손쉬운 사용 설정 열기…"),
        "menu.reloadConfig": ("Reload Config", "config 다시 읽기"),
        "menu.openConfig": ("Open Config", "config 열기"),
        "menu.startAtLogin": ("Start at Login", "로그인 시 실행"),
        "menu.quit": ("Quit zonepad", "zonepad 종료"),
        "alert.loginFailed": ("Start at Login could not be changed", "로그인 시 실행 변경 실패"),
    ]

    private static let notices: [String: (en: String, ko: String)] = [
        "notice.reportFailed": ("Could not make the report", "보고서 생성 실패"),
        "notice.makeReport": ("Make Report", "보고서 만들기"),
        "notice.abnormalExit.title": ("zonepad quit unexpectedly last time ({0})", "지난번 zonepad 비정상 종료 ({0})"),
        "notice.abnormalExit.local": ("The report (zip) is made on this Mac only and is never sent by itself",
                                      "보고서 (zip) 는 이 Mac 에만 생성 · 자동 전송 없음"),
        "notice.abnormalExit.keyboard": ("Keyboard: {0} → {1} on the monitor numbers → return = make report · x = close · esc = back (also in the menu bar)",
                                         "키보드: {0} → 모니터 번호 화면에서 {1} → return = 보고서 만들기 · x = 닫기 · esc = 뒤로 (메뉴 막대에도 항목)"),
        "notice.abnormalExit.menuOnly": ("You can also answer from the menu bar: 「{0}」", "메뉴 막대 「{0}」 로도 답할 수 있음"),
    ]

    private static let overlay: [String: (en: String, ko: String)] = [
        "overlay.lockedHUD": ("Locked", "고정됨"),
        "overlay.swapFallback": ("{0} pinned windows — placed on top", "고정 창 {0}개 — 겹쳐 배치"),
        "overlay.overlapTaken": ("Spot taken — placed on top", "자리 겹침 — 겹쳐 배치"),
        "editor.slots": ("Split editor — slot keys (1 2 3 q w e a s d z x c) · esc back", "분할 편집 — 칸 키 (1 2 3 q w e a s d z x c) · esc 뒤로"),
        "editor.size": ("{0} size {1} × {2} — a d columns · w s rows · {3} next · x clear slot · esc cancel",
                        "{0} 크기 {1} × {2} — a d 열 · w s 행 · {3} 다음 · x 칸 비우기 · esc 취소"),
        "editor.zones": ("{0} zones — w a s d cursor · shift select · 1–9 zone · x erase · {1} next · esc back",
                         "{0} 구역 — w a s d 커서 · shift 선택 · 1–9 구역 · x 지우기 · {1} 다음 · esc 뒤로"),
        "editor.weights": ("{0} weights — q e columns · shift+q e rows · w a s d cursor · {1} save · esc back",
                           "{0} 비율 — q e 열 · shift+q e 행 · w a s d 커서 · {1} 저장 · esc 뒤로"),
        "editor.order": ("Today's number of the monitor that becomes no. {0} — z undo · c default order · space save · esc cancel",
                         "새 {0}번이 될 모니터의 지금 번호 — z 되돌리기 · c 기본 순서 · space 저장 · esc 취소"),
    ]

    private static let license: [String: (en: String, ko: String)] = [
        "license.askKey.title": ("Enter License Key", "라이선스 키 입력"),
        "license.askKey.help": ("Paste the key from your purchase email, then return", "구매 메일의 키 붙여 넣기 → return"),
        "license.activate": ("Activate", "활성화"),
        "license.notice.ok": ("zonepad License", "zonepad 라이선스"),
        "license.notice.failed": ("License Action Failed", "라이선스 처리 실패"),
        "license.manageDevices": ("Manage Devices", "기기 관리"),
        "license.trialEnded.title": ("zonepad trial ended", "zonepad 체험 종료"),
        "license.trialEnded.message": ("The 7-day trial is over, so the shortcuts are off — enter a license key and they work again at once",
                                       "7일 체험 종료로 단축키 꺼짐 — 라이선스 키 입력 시 바로 다시 동작"),
        "license.line.trial": ("Trial: {0} days left", "체험 {0}일 남음"),
        "license.line.expired": ("Trial ended", "체험 종료"),
        "license.line.grace": ("Subscription grace: {0} days left", "구독 유예 {0}일 남음"),
        "license.line.lifetime": ("License: lifetime", "라이선스: 평생"),
        "license.line.subscription": ("Subscription", "구독"),
        "license.line.subscriptionUntil": ("Subscription (until {0})", "구독 (만료 {0})"),
        "license.line.test": ("Test key", "테스트 키"),
        "license.line.testUntil": ("Test key (until {0})", "테스트 키 (만료 {0})"),
        "license.msg.limit": ("This key is in use on 2 Macs — deactivate one you no longer use in Manage Devices",
                              "이 키는 2대에서 사용 중 — 「기기 관리」 에서 안 쓰는 Mac 해제"),
        "license.msg.notConfigured": ("No license server configured", "라이선스 서버 설정 없음"),
        "license.msg.storeUnreadable": ("Cannot read the license store", "라이선스 저장소 읽기 실패"),
        "license.msg.emptyKey": ("The key is empty", "키 비어 있음"),
        "license.msg.alreadyActive": ("Already active — {0}", "이미 활성화됨 — {0}"),
        "license.msg.saveFailed": ("Could not save the license file — try again", "라이선스 파일 저장 실패 — 다시 시도"),
        "license.msg.activated": ("Activated — {0}", "활성화됨 — {0}"),
        "license.msg.noLicense": ("No license is active on this Mac", "이 Mac 에 활성 라이선스 없음"),
        "license.msg.offlineDeactivate": ("Deactivation failed (offline) — this Mac keeps its license; try again when online",
                                          "해제 실패 (오프라인) — 이 Mac 라이선스 유지 · 네트워크 연결 뒤 다시 시도"),
        "license.msg.deactivated": ("This Mac is deactivated — its seat is free again", "이 Mac 해제됨 — 자리 반환"),
        "license.msg.invalidKey": ("The key could not be verified — check what you typed", "키 확인 불가 — 입력한 키 재확인"),
        "license.msg.network": ("Cannot reach the license server — check the network and try again",
                                "라이선스 서버 연결 불가 — 네트워크 확인 뒤 다시 시도"),
    ]
    /// Korean title and help of every settings registry entry, by id (§24.4: a new key lands with its line here).
    static let settingKorean: [String: (title: String, help: String)] = [
        "prefix": ("Prefix", "zonepad session 시작 chord (모니터 번호 표시)"),
        "overlay.show_on_prefix": ("첫 prefix 에 번호 표시", "끄면 첫 prefix 는 대기만 · 두 번째 prefix 에 번호 표시"),
        "wildcard.enabled": ("Wildcard", "모니터 번호 화면 첫 tab = 빈 모니터 · 프리셋 tab 은 기록 없으면 가로 · 세로 기본값"),
        "placement.target_fullscreen": ("대상 모니터의 전체 화면 앱", "exit: 전체 화면 앱을 빼고 배치 · refuse: 둘 다 그대로"),
        "gap": ("간격", "배치한 창 사이 · 화면 가장자리 간격 (pt)"),
        "cursor_follows_focus": ("커서가 focus 따라감", "zonepad 가 focus 한 창으로 마우스 포인터 이동"),
        "modal_timeout_ms": ("session 시간 제한 (ms)", "이 시간 동안 키 입력이 없으면 session 종료"),
        "look.native": ("실제 Mission Control 에 label", "끄면 창 선택 화면은 항상 zonepad 자체 복제 화면"),
        "multi.enabled": ("다중 매핑", "모니터 번호 화면의 다중 키로 여러 창을 골라 하나씩 배치"),
        "multi.allow_same_zone": ("다중: 같은 구역 두 번", "이번 묶음에서 채운 구역에 다른 창 배치 허용"),
        "multi.visible_cards": ("다중: 보이는 카드", "오른쪽 덱에 보이는 카드 수 · 나머지는 +N"),
        "hotswap.enabled": ("모니터 hotswap", "모니터 번호 화면에서 모니터 키 두 개를 함께 누르면 두 모니터의 창을 맞바꿈"),
        "hotswap.chord_ms": ("hotswap: 함께 누름 간격 (ms)", "첫 모니터 키 뒤 이 시간 안에 두 번째 모니터 키를 누르면 함께 누른 것"),
        "hotswap.release_ms": ("hotswap: 함께 뗌 간격 (ms)", "두 모니터 키를 이 시간 안에 떼면 맞바꿈 · 늦게 떼면 나중에 뗀 모니터의 분할 화면"),
        "hotswap.fullscreen_timeout_ms": ("hotswap: 전체 화면 해제 대기 (ms)", "창의 전체 화면 해제를 기다리는 상한 · 넘으면 경고음 · 이동 없음"),
        "hotswap.fullscreen_revealed": ("hotswap: 전체 화면 뒤에 있던 창", "keep: 해제로 드러난 창은 그대로 · swap: 함께 맞바꿈"),
        "hotswap.glow_strength": ("hotswap: 테두리 빛 세기", "두 모니터를 고르는 동안 황색 테두리 빛의 최대 불투명도"),
        "hotswap.glow_fall_ms": ("hotswap: 테두리 빛 꺼짐 (ms)", "테두리 빛이 꺼지는 시간"),
        "animation.plate_cover": ("판 덮개 불투명도", "hotswap 착지 동안 창을 가리는 판의 불투명도"),
        "animation.reveal_fade_ms": ("판 걷힘 (ms)", "hotswap 창이 모두 놓인 뒤 판이 사라지는 시간"),
        "general.language": ("언어", "메뉴 · overlay 안내 · 알림 · 이 창의 언어 (CLI · doctor · log 는 영어 고정)"),
        "focus_control.prefix": ("창 선택 화면", "창 선택 화면 (focus-control) 을 여는 chord"),
        "focus.west": ("왼쪽 focus", "전역 chord: 왼쪽 창으로 focus"),
        "focus.south": ("아래 focus", "전역 chord: 아래 창으로 focus"),
        "focus.north": ("위 focus", "전역 chord: 위 창으로 focus"),
        "focus.east": ("오른쪽 focus", "전역 chord: 오른쪽 창으로 focus"),
        "keys.mode_cycle": ("창 모드 순환", "전역 chord: 모든 모니터 일반 → 마그넷 → 고정"),
        "keys.confirm": ("확정", "session 안 확정 (return 과 같음)"),
        "keys.multi": ("다중 매핑 키", "모니터 번호 화면: 다중 선택 열기"),
        "keys.order": ("모니터 순서 키", "모니터 번호 화면: 모니터 순서 편집기 열기"),
        "keys.split_editor": ("분할 편집기 키", "프리셋 화면: 분할 편집기 열기"),
        "keys.session_focus": ("session focus 키", "모니터 번호 화면: 왼쪽 · 아래 · 위 · 오른쪽 focus (a s w d 도 동작 · 직접 정한 키와 겹치면 그 별칭만 꺼짐)"),
        "keys.notice": ("알림 답 키", "모니터 번호 화면: 떠 있는 알림 선택"),
        "keys.unlock": ("고정 풀기 키", "모니터 번호 화면: 창을 고정 모드에서 풀기"),
        "multi.skip_key": ("다중: 건너뛰기 키", "구역 화면: 덱 맨 위 창 빼기"),
        "multi.finish_key": ("다중: 끝내기 키", "구역 · 프리셋 화면: 지금까지 자리 정한 창을 한꺼번에 배치하고 끝내기"),
        "focus_control.labels": ("창 label", "창 선택 화면 · hint 의 label 키 · 앞 → 뒤 순서 (서로 다른 키 1–20개)"),
        "reserved": ("예약 chord", "doctor 가 zonepad chord 와 겹치는지 확인하는 chord"),
        "multi.key": ("다중 매핑 키 (옛 이름)", "옛 파일 호환용 · Keys 탭은 keys.multi 를 쓰고 이 줄 삭제"),
        "presets.*": ("분할", "12칸: 분할 편집 · 이름 변경 · 복사 · 비우기"),
        "favorites.list": ("즐겨찾기", "grave 키로 순환하는 구역 주소 (모니터.프리셋.구역, 예 1.3.12)"),
        "window_mode.default": ("창 모드", "모든 모니터: 일반 = 자유 이동 · 마그넷 = 구역에 붙음 · 고정 = 놓은 자리 유지"),
        "pinning.on_occupied": ("고정 구역에 배치", "swap: 자리 맞바꿈 · overlap: 위에 겹침 · block: 거부"),
        "monitors.order": ("모니터 번호", "직접 지정: 아래 순서 목록 · 왼쪽 → 오른쪽 · 위 → 아래: 고정 (목록 잠김)"),
        "animation.mode": ("Animation", "ghost: plate 이동 · live: 창 이동 · none: 즉시"),
        "animation.duration_ms": ("Animation 시간 (ms)", "이동 한 번에 걸리는 시간"),
        "overlay.dim": ("배경 어둡기", "화면 나머지가 어두워지는 정도"),
        "overlay.label_white": ("숫자 흰색", "숫자의 흰 정도"),
        "overlay.label_alpha": ("숫자 불투명도", "숫자 · label 의 불투명도"),
        "overlay.outline_width": ("숫자 테두리 (%)", "글자 크기 대비 테두리 두께 · 0 = 없음"),
        "overlay_delay_ms": ("Overlay 지연 (ms)", "번호 표시 전 대기 · 그 전에 끝난 session 은 표시 없음"),
        "pinning.enabled": ("배치 구역 고정", "배치한 창이 덮은 구역은 다음 배치에서 잠김"),
        "merge_release_grace_ms": ("병합 놓기 허용 (ms)", "이 시간 안에 뗀 키는 함께 뗀 것으로 처리"),
        "debug.placement_trace": ("배치 trace", "배치마다 frame 을 ~/Library/Logs/Zonepad/placement.log 에 기록 (창 제목 없음)"),
        "debug.log_level": ("Log 수준", "debug: app log 에 더 많은 줄"),
        "report.issues_repo": ("Issue 저장소", "버그 보고가 여는 GitHub 저장소 owner/name · 비움 = 가이드만"),
    ]

    private static let settings: [String: (en: String, ko: String)] = [
        "settings.windowTitle": ("zonepad Settings", "zonepad 설정"),
        "settings.tab.general": ("General", "일반"),
        "settings.tab.keys": ("Keys", "키"),
        "settings.tab.layouts": ("Layouts", "분할"),
        "settings.tab.windowModes": ("Window modes", "창 모드"),
        "settings.tab.monitors": ("Monitors", "모니터"),
        "settings.tab.appearance": ("Appearance", "모양"),
        "settings.tab.advanced": ("Advanced", "고급"),
        "settings.tab.support": ("Support", "후원"),
        "settings.loginItem.title": ("Start at login", "로그인 시 실행"),
        "settings.loginItem.help": ("Open zonepad when you log in (macOS login items).", "로그인할 때 zonepad 실행 (macOS 로그인 항목)"),
        "settings.order.title": ("Order", "순서"),
        "settings.order.help": ("The numbers the monitors get. Saved to layouts.toml.", "모니터가 받는 번호 · layouts.toml 에 저장"),
        "settings.order.lockedHelp": ("Locked: Monitor numbers is set to a fixed rule. Choose custom to edit the order.",
                                      "잠김: 모니터 번호가 고정 규칙 · 순서를 고치려면 직접 지정 선택"),
        "settings.button.previewNumbers.title": ("Monitor numbers on screen", "화면에 모니터 번호"),
        "settings.button.makeReport.title": ("Bug report", "버그 보고"),
        "settings.button.revealConfig.title": ("Config file", "설정 파일"),
        "settings.button.sponsors.title": ("GitHub Sponsors", "GitHub Sponsors"),
        "settings.button.koFi.title": ("Ko-fi", "Ko-fi"),
        "settings.button.previewNumbers.label": ("Show", "표시"),
        "settings.button.makeReport.label": ("Make report…", "보고서 만들기…"),
        "settings.button.revealConfig.label": ("Show in Finder", "Finder 에서 보기"),
        "settings.button.sponsors.label": ("Sponsor…", "후원…"),
        "settings.button.koFi.label": ("Buy me a coffee…", "커피 한 잔 사기…"),
        "settings.button.previewNumbers.help": ("Every monitor shows its number for a moment.", "모든 모니터에 번호를 잠깐 표시"),
        "settings.button.makeReport.help": ("Logs, doctor and config in a zip you can attach to an issue. Nothing is sent.",
                                            "log · doctor · 설정을 issue 첨부용 zip 으로 · 전송 없음"),
        "settings.button.revealConfig.help": ("For advanced users: ~/.config/zonepad/config.toml (this window writes it for you).",
                                              "고급 사용자용: ~/.config/zonepad/config.toml (이 창이 대신 씀)"),
        "settings.button.sponsors.help": ("Opens GitHub Sponsors in your browser.", "브라우저에서 GitHub Sponsors 열기"),
        "settings.button.acknowledgements.title": ("Acknowledgements", "오픈소스 고지"),
        "settings.button.acknowledgements.label": ("Acknowledgements", "오픈소스 고지"),
        "settings.button.acknowledgements.help": ("Opens the notices of the open-source code zonepad uses, in your text editor.",
                                                  "zonepad 가 쓰는 오픈소스 고지 파일을 텍스트 편집기로 열기"),
        "settings.button.copyrightLink.title": ("Author", "만든 사람"),
        "settings.button.copyrightLink.label": ("Open GitHub…", "GitHub 열기…"),
        "settings.button.copyrightLink.help": ("Opens the author's GitHub page in your browser.", "브라우저에서 만든 사람의 GitHub 열기"),
        "settings.button.koFi.help": ("Opens Ko-fi in your browser, no account needed.", "브라우저에서 Ko-fi 열기 · 계정 불필요"),
        "settings.supportLine": ("Free. If it saves you a reach for the mouse, you can buy me a coffee.",
                                 "무료 · 마우스로 손을 뻗을 일을 덜어 줬다면 커피 한 잔"),
        "settings.supportNoLinks": ("Support links are not set in this build.", "이 빌드에는 후원 주소 없음"),
        "settings.versionLine": ("zonepad {0} · build {1}", "zonepad {0} · build {1}"),
        "settings.unknown": ("unknown", "알 수 없음"),
        "settings.off": ("Off", "꺼짐"),
        "settings.pressChord": ("Press a chord…", "chord 누르기…"),
        "settings.pressKey": ("Press a key…", "키 누르기…"),
        "settings.pressKeys": ("Press key {0} of {1}…", "{1}개 중 {0}번째 키 누르기…"),
        "settings.direction.west": ("west", "왼쪽"),
        "settings.direction.south": ("south", "아래"),
        "settings.direction.north": ("north", "위"),
        "settings.direction.east": ("east", "오른쪽"),
        "settings.addFavorite": ("Add favourite…", "즐겨찾기 추가…"),
        "settings.favoritePlaceholder": ("monitor.preset.zones, e.g. 1.3.12", "모니터.프리셋.구역, 예 1.3.12"),
        "settings.emptySlot": ("empty", "비어 있음"),
        "settings.setMarker": ("changed", "바뀜"),
        "settings.choice.custom": ("Custom", "직접 지정"),
        "settings.choice.leftToRight": ("Left to right", "왼쪽 → 오른쪽"),
        "settings.choice.topToBottom": ("Top to bottom", "위 → 아래"),
        "settings.choice.uuids": ("UUID list", "UUID 목록"),
        "settings.hint.browse": ("tab/⇧tab move · ⌘1–8 tabs · ⇧X/⌘⌫ reset · ⌘Z undo · esc close",
                                 "tab/⇧tab 이동 · ⌘1–8 탭 · ⇧X/⌘⌫ 기본값 · ⌘Z 되돌리기 · esc 닫기"),
        "settings.hint.browseList": ("tab/⇧tab move · ⌘1–8 tabs · ⌘⌫ reset all · ⌘Z undo · esc close",
                                     "tab/⇧tab 이동 · ⌘1–8 탭 · ⌘⌫ 전체 기본값 · ⌘Z 되돌리기 · esc 닫기"),
        "settings.listResetNeedsCommand": ("Not reset — on a list, ⌘⌫ resets the whole list (x removes one item)",
                                           "기본값 안 됨 — 목록은 ⌘⌫ 로 전체 기본값 (x = 한 항목 삭제)"),
        "settings.hint.bool": ("space toggle", "space 켜기/끄기"),
        "settings.hint.number": ("←→ change · return type", "←→ 변경 · return 입력"),
        "settings.hint.choice": ("←→ choose", "←→ 선택"),
        "settings.hint.record": ("space record · x/⌫ clear", "space 녹화 · x/⌫ 비우기"),
        "settings.hint.text": ("return edit · x/⌫ clear", "return 편집 · x/⌫ 비우기"),
        "settings.hint.addresses": ("↑↓ select · ⌥↑↓ move · x/⌫ remove · return edit/add", "↑↓ 선택 · ⌥↑↓ 이동 · x/⌫ 삭제 · return 편집/추가"),
        "settings.hint.presets": ("wasd select · return edit · r rename · v copy · x clear", "wasd 선택 · return 편집 · r 이름 · v 복사 · x 비우기"),
        "settings.hint.order": ("↑↓ select · ⌥↑↓ move · x/⌫ automatic", "↑↓ 선택 · ⌥↑↓ 이동 · x/⌫ 자동"),
        "settings.hint.button": ("space press", "space 누르기"),
        "settings.hint.editing": ("return save · esc cancel · tab save and next", "return 저장 · esc 취소 · tab 저장 후 다음"),
        "settings.hint.recording": ("esc cancel · delete clear", "esc 취소 · delete 비우기"),
        "settings.hint.split.size": ("a d columns · w s rows · space paint · x clear slot · esc close", "a d 열 · w s 행 · space 칠하기 · x 칸 비우기 · esc 닫기"),
        "settings.hint.split.paint": ("wasd move · ⇧ extend · 1–9 zone · x empty · space weights · esc back", "wasd 이동 · ⇧ 넓히기 · 1–9 구역 · x 비우기 · space 비율 · esc 뒤로"),
        "settings.hint.split.weights": ("wasd cell · q e narrower/wider (⇧ rows) · space save · esc back", "wasd 칸 · q e 좁게/넓게 (⇧ 행) · space 저장 · esc 뒤로"),
        "settings.split.size": ("Size", "크기"),
        "settings.split.paint": ("Zones", "구역"),
        "settings.split.weights": ("Weights", "비율"),
        "settings.split.editing": ("Editing slot {0} — {1}", "{0} 칸 편집 — {1}"),
        "settings.saved": ("Saved {0}", "{0} 저장됨"),
        "settings.undone": ("Undone", "되돌림"),
        "settings.nothingToUndo": ("Nothing to undo", "되돌릴 것 없음"),
        "settings.refused": ("Not saved — {0}: {1}", "저장 안 됨 — {0}: {1}"),
        "settings.writeFailed": ("Cannot write {0}: {1}", "실패 — {0} 쓰기: {1}"),
        "settings.fileError": ("config.toml has an error{0} ({1}): {2} — the app keeps the previous settings",
                               "config.toml 오류{0} ({1}): {2} — 앱은 이전 설정 유지"),
        "settings.fileErrorLine": (" on line {0}", " {0}행"),
        "settings.fileBroken": ("Not saved — config.toml itself has an error ({0}{1}): {2} — fix the file first (Advanced → Show config file)",
                                "저장 안 됨 — config.toml 자체 오류 ({0}{1}): {2} — 파일 먼저 고침 (고급 → 설정 파일)"),
        "settings.fileBrokenLine": (", line {0}", ", {0}행"),
        "settings.noChange": ("No change", "변경 없음"),
        "settings.failure.notSaved": ("Not saved", "저장 안 됨"),
        "settings.failure.cannot": ("Cannot", "실패"),
        "settings.thisSetting": ("this setting", "이 설정"),
        "settings.formNotEditable": ("Not saved — {0} is written as a sub-table, an inline table or a dotted key in config.toml; the window cannot change that form — edit config.toml directly",
                                     "저장 안 됨 — {0} 이 config.toml 에 하위 table · inline table · 점 key 형태 · 이 창은 그 형태를 못 고침 — config.toml 직접 편집"),
        "settings.readBackDiffers": ("Not saved as shown — {0} changed right after this write (another save?); that version was kept, nothing was put back, and this change is not on the undo list",
                                     "저장 안 됨 (표시와 다름) — 이 쓰기 직후 {0} 이 바뀜 (다른 저장?) · 그 판 유지 · 되돌린 것 없음 · 되돌리기 목록에 없음"),
        "settings.undoRefused": ("Cannot undo — {0}: {1}", "실패 — 되돌리기: {0}: {1}"),
        "settings.undoChangedOutside": ("Cannot undo — {0} changed outside the window since; edit it directly",
                                        "실패 — 되돌리기: 그사이 창 밖에서 {0} 이 바뀜 · 직접 편집"),
        "settings.pinsOverrideNote": ("Menu/CLI: {0} until zonepad restarts — changing it here drops that menu value",
                                      "메뉴/CLI: zonepad 재시작까지 {0} — 여기서 바꾸면 그 메뉴 값 버림"),
        "settings.on": ("on", "켜짐"),
        "settings.offLower": ("off", "꺼짐"),
        "settings.occupiedOverrideNote": ("CLI: {0} until zonepad restarts — changing it here drops that CLI value",
                                          "CLI: zonepad 재시작까지 {0} — 여기서 바꾸면 그 CLI 값 버림"),
        "settings.modeOverrideNote": ("Mode set from the menu / CLI (modes.json) — changing it here drops the menu mode",
                                      "메뉴 / CLI 로 정한 모드 (modes.json) — 여기서 바꾸면 그 메뉴 모드 버림"),
        "settings.systemChord": ("{0} belongs to macOS or every app — choose another chord", "{0} = macOS · 모든 앱의 chord — 다른 chord 선택"),
        "settings.needsModifier": ("Hold ctrl, alt or cmd with the key", "ctrl · alt · cmd 와 함께 누르기"),
        "settings.unknownKey": ("zonepad cannot use this key", "zonepad 가 쓸 수 없는 키"),
        "settings.slotLocked": ("Slot {0} is set in config.toml, which wins — x removes it from config.toml",
                                "{0} 칸은 config.toml 이 정함 (우선) — x = config.toml 에서 삭제"),
        "settings.slotSaved": ("Saved slot {0} to layouts.toml", "{0} 칸 layouts.toml 에 저장"),
        "settings.slotCleared": ("Cleared slot {0}", "{0} 칸 비움"),
        "settings.slotCopied": ("Copied {0} to {1}", "{0} → {1} 복사"),
        "settings.noFreeSlot": ("No free custom slot (z x c) — clear one first", "빈 사용자 칸 (z x c) 없음 — 하나 먼저 비우기"),
        "settings.orderLocked": ("The order is fixed by Monitor numbers — choose custom first", "모니터 번호 규칙이 순서 고정 — 직접 지정 먼저 선택"),
        "settings.orderSaved": ("Monitor order saved", "모니터 순서 저장"),
        "settings.orderReset": ("Monitor order back to automatic", "모니터 순서 자동으로 복귀"),
        "settings.oldQuarterAddress": ("'{0}': the 4-way split's zones are 1 2 q w since v1.1 — {1} (type {2})",
                                       "'{0}': v1.1 부터 4분할 구역 = 1 2 q w — {1} ({2} 입력)"),
        "settings.invalidAddress": ("'{0}' is not a zone address (monitor.preset.zones, e.g. 1.3.12)", "'{0}' 은 구역 주소 아님 (모니터.프리셋.구역, 예 1.3.12)"),
        "settings.loginFailed": ("Start at login could not be changed: {0}", "로그인 시 실행 변경 실패: {0}"),
        "settings.notWholeNumber": ("'{0}' is not a whole number", "'{0}' 은 정수 아님"),
        "settings.notNumber": ("'{0}' is not a number", "'{0}' 은 숫자 아님"),
        "settings.section.session": ("Session", "session"),
        "settings.section.placement": ("Placement", "배치"),
        "settings.section.windowPicker": ("Window picker", "창 선택 화면"),
        "settings.section.multi": ("Multi-mapping", "다중 매핑"),
        "settings.section.language": ("Language", "언어"),
        "settings.section.globalChords": ("Global chords", "전역 chord"),
        "settings.section.sessionKeys": ("Keys inside a session", "session 안 키"),
        "settings.section.windowLabels": ("Window labels", "창 label"),
        "settings.section.doctor": ("Doctor", "Doctor"),
        "settings.section.modes": ("Modes", "모드"),
        "settings.section.pinnedZones": ("Pinned zones", "고정 구역"),
        "settings.section.animation": ("Animation", "Animation"),
        "settings.section.overlay": ("Overlay", "Overlay"),
        "settings.section.behaviour": ("Behaviour", "동작"),
        "settings.section.diagnostics": ("Diagnostics", "진단"),
    ]
    // swiftlint:enable line_length
}

/// A table text kept by key, for a value shown in both a language-fixed place (CLI, doctor: English) and the
/// interface (menu, notice: the language in effect).
public struct LocalizedText: Equatable, Sendable {
    public let key: String
    public let args: [String]
    public init(_ key: String, _ args: String...) { self.key = key; self.args = args }
    public func text(in language: Language? = nil) -> String {
        L10n.t(key, arguments: args, in: language)
    }
}

