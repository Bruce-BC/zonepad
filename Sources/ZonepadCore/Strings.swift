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
        for part in [general, menu, notices, overlay, license] {
            t.merge(part) { a, _ in a }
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

