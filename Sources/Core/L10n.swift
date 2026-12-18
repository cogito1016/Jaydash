import Foundation

// MARK: - Language

/// UI language. `.system` follows the first preferred language in macOS settings.
enum AppLanguage: String, CaseIterable {
    case system, ko, en
}

enum L10n {
    /// Set from Prefs at launch and whenever the user changes the language.
    static var selected: AppLanguage = .system

    static var isKorean: Bool {
        switch selected {
        case .ko: return true
        case .en: return false
        case .system: return Locale.preferredLanguages.first?.hasPrefix("ko") ?? false
        }
    }

    /// Short code of the language currently in effect ("ko" or "en").
    static var code: String { isKorean ? "ko" : "en" }

    static var locale: Locale { Locale(identifier: isKorean ? "ko_KR" : "en_US") }

    /// Pick the Korean or English variant.
    static func pick(_ ko: String, _ en: String) -> String { isKorean ? ko : en }
}

private func t(_ ko: String, _ en: String) -> String { L10n.pick(ko, en) }

private func plural(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : many }

// MARK: - Strings

/// Every user-visible string in the app. Korean first, English second.
enum S {
    // Header / app menu
    static var settings: String { t("설정", "Settings") }
    static var hidePanel: String { t("패널 숨기기", "Hide Panel") }
    static var bringPanelToFront: String { t("패널 앞으로 가져오기", "Bring Panel to Front") }
    static var showPanel: String { t("패널 보이기", "Show Panel") }
    static var fitHeight: String { t("화면 높이에 맞추기 (헤더 더블클릭)", "Fit to Screen Height (double-click header)") }
    static var resetPosition: String { t("기본 위치로 (왼쪽, 전체 높이)", "Reset Position (left, full height)") }
    static var sections: String { t("섹션", "Sections") }
    static var visibleCalendars: String { t("표시할 캘린더", "Calendars to Show") }
    static var textSize: String { t("글자 크기", "Text Size") }
    static var opacity: String { t("불투명도", "Opacity") }
    static var refreshInterval: String { t("시스템 갱신 주기", "System Refresh Interval") }
    static func seconds(_ n: Int) -> String { t("\(n)초", "\(n)s") }
    static var keepOnTop: String { t("항상 위에 고정", "Keep on Top") }
    static var clickThrough: String { t("클릭 통과 (아래 창 클릭 가능)", "Click-Through (click windows underneath)") }
    static var launchAtLogin: String { t("로그인 시 자동 실행", "Launch at Login") }
    static var quit: String { t("종료", "Quit") }
    static var language: String { t("언어 / Language", "Language / 언어") }
    static let languageKorean = "한국어"
    static var languageSystem: String { t("시스템 설정 따르기", "System Default") }
    static var theme: String { t("테마", "Theme") }
    static var themeSystem: String { t("시스템 설정 따르기", "System Default") }
    static var themeDark: String { t("다크", "Dark") }
    static var themeLight: String { t("라이트", "Light") }
    static var loginItemFailed: String { t("로그인 항목 설정 실패", "Couldn't Change Login Item") }
    static var loginItemHint: String {
        t("앱을 /Applications 폴더로 옮긴 뒤 다시 시도해 보세요.", "Move the app to the /Applications folder and try again.")
    }
    /// Text-size presets, in the same order as the scale values.
    static var scaleNames: [String] {
        L10n.isKorean ? ["작게", "보통", "크게", "더 크게", "아주 크게"]
                      : ["Small", "Default", "Large", "Larger", "Largest"]
    }

    // Memo / terminal
    static var memo: String { t("메모", "Memo") }
    static var terminal: String { t("터미널", "Terminal") }
    static var shellRestarted: String { t("[셸이 종료되어 새로 시작합니다]", "[Shell exited — starting a new one]") }
    static var dragTerminalHeight: String { t("끌어서 터미널 높이 조절", "Drag to resize the terminal") }
    static var dragMemoHeight: String { t("끌어서 메모 높이 조절", "Drag to resize the memo") }
    static var changeBlockLanguage: String { t("커서가 있는 블록의 언어 바꾸기", "Change the language of the current block") }
    static func defaultLanguage(_ name: String) -> String { t("기본 \(name)", "New: \(name)") }
    static var defaultLanguageHelp: String {
        t("⌘↩ 로 나눌 때 먼저 골라져 있는 언어", "Language preselected when splitting with ⌘↩")
    }
    static func showMemoFile(blocks: Int, chars: Int) -> String {
        t("Finder 에서 memo.md 보기 · \(blocks)블록 \(chars)자",
          "Show memo.md in Finder · \(blocks) \(plural(blocks, "block", "blocks")), \(chars) chars")
    }
    static var blockLanguage: String { t("블록 언어", "Block Language") }
    static var memoWelcome: String {
        t("""
        # 메모
        블록마다 언어를 따로 정할 수 있어요. 자동 저장돼요.

        - ⌘↩ : 커서 위치에서 새 블록으로 나누기
        - ⌘⇧↩ : 체크박스 토글, [ ] 를 클릭해도 돼요
        - [ ] 블록 맨 앞에서 ⌫ 를 누르면 위 블록과 합쳐져요
        """, """
        # Memo
        Each block can have its own language. Notes are saved automatically.

        - ⌘↩ : split into a new block at the cursor
        - ⌘⇧↩ : toggle a checkbox (or click [ ])
        - [ ] press ⌫ at the start of a block to merge it into the block above
        """)
    }
    static var memoWelcomePython: String {
        t(#"return f"안녕, {name}"  # 블록 언어는 위쪽 메뉴에서 바꿔요"#,
          #"return f"Hello, {name}"  # change the block language from the menu above"#)
    }

    // System section
    static var system: String { t("시스템", "System") }
    static func load(_ v: Double) -> String { t(String(format: "부하 %.2f", v), String(format: "Load %.2f", v)) }
    static func loadHelp(cores: Int) -> String {
        t("1분 평균 부하 (코어 \(cores)개)", "1-minute load average (\(cores) cores)")
    }
    static func cores(_ n: Int) -> String { t("\(n)코어", "\(n) cores") }
    static var memory: String { t("메모리", "Memory") }
    static var disk: String { t("디스크", "Disk") }
    static var free: String { t("남음", "free") }
    static func swapUsed(_ gb: String) -> String { t("스왑 \(gb) GB 사용 중", "Swap \(gb) GB in use") }
    static func used(_ pct: String) -> String { t("\(pct) 사용", "\(pct) used") }
    static var details: String { t("자세히", "Details") }
    static var detailsSummary: String { t("코어 · 네트워크 · 디스크 I/O", "Cores · Network · Disk I/O") }
    static var perCoreUsage: String { t("코어별 사용률", "Per-Core Usage") }
    static var network: String { t("네트워크", "Network") }
    static var diskIO: String { t("디스크 I/O", "Disk I/O") }

    // Processes section
    static var topProcesses: String { t("상위 프로세스", "Top Processes") }
    static func processCount(_ n: Int) -> String { t("프로세스 \(n)개", "\(n) processes") }
    static var loading: String { t("불러오는 중…", "Loading…") }
    static var protectedProcess: String {
        t("시스템 핵심 프로세스라 여기서 종료할 수 없어요", "Core system process — can't be quit from here")
    }
    static func quitProcess(_ name: String) -> String { t("\(name) 종료", "Quit \(name)") }

    // Confirm button
    static var confirmQuit: String { t("종료", "Quit") }

    // Docker section
    static func runningCount(_ running: Int, of total: Int) -> String {
        t("\(running)/\(total) 실행 중", "\(running)/\(total) running")
    }
    static var checking: String { t("확인 중…", "Checking…") }
    static var dockerNotFound: String { t("Docker CLI를 찾지 못했어요", "Docker CLI not found") }
    static var dockerOff: String { t("Docker가 꺼져 있어요", "Docker isn't running") }
    static var openDocker: String { t("Docker 열기", "Open Docker") }
    static var noRunningContainers: String { t("실행 중인 컨테이너가 없어요", "No running containers") }
    static func stoppedContainers(_ n: Int) -> String {
        t("중지된 컨테이너 \(n)개", "\(n) stopped \(plural(n, "container", "containers"))")
    }
    static var restart: String { t("재시작", "Restart") }
    static var stop: String { t("중지", "Stop") }
    static var start: String { t("시작", "Start") }
    static func openLocalhost(_ port: Int) -> String { t("localhost:\(port) 열기", "Open localhost:\(port)") }

    // Calendar section
    static var schedule: String { t("일정", "Schedule") }
    static var untitled: String { t("(제목 없음)", "(No title)") }
    static var calendarAccessNeededMenu: String { t("캘린더 권한이 필요해요", "Calendar access required") }
    static var otherSource: String { t("기타", "Other") }
    static var showAll: String { t("모두 보기", "Show All") }
    static func todayLeft(_ n: Int) -> String {
        n == 0 ? t("오늘 끝", "Done for today") : t("오늘 \(n)개 남음", "\(n) left today")
    }
    static var openMonth: String { t("월간 달력 보기", "Show month view") }
    static var closeMonth: String { t("월간 달력 닫기", "Close month view") }
    static var chooseCalendars: String { t("표시할 캘린더 선택", "Choose calendars to show") }
    static var checkingCalendarAccess: String { t("캘린더 권한 확인 중…", "Checking calendar access…") }
    static var tapForMonth: String { t("눌러서 월간 달력 보기", "Click to show the month view") }
    static var calendarAccessNeeded: String { t("캘린더 접근 권한이 필요해요", "Calendar access is required") }
    static var calendarAccessHint: String {
        t("시스템 설정 → 개인정보 보호 및 보안 → 캘린더에서 Jaydash를 '전체 접근'으로 켜주세요.",
          "Turn on Full Access for Jaydash in System Settings → Privacy & Security → Calendars.")
    }
    static var openSettings: String { t("설정 열기", "Open Settings") }
    static var checkAgain: String { t("다시 확인", "Check Again") }
    static var allDay: String { t("종일", "All day") }
    static var noMoreEvents: String { t("남은 일정이 없어요", "No more events") }
    static var tomorrow: String { t("내일", "Tomorrow") }
    static func inProgress(_ left: String) -> String { t("진행 중 · \(left) 남음", "Now · \(left) left") }
    static func tomorrowAt(_ time: String) -> String { t("내일 \(time)", "Tomorrow \(time)") }
    static func startsIn(_ d: String) -> String { t("\(d) 후 시작", "Starts in \(d)") }
    static func inDuration(_ d: String) -> String { t("\(d) 후", "in \(d)") }
    static func join(_ service: String) -> String { t("\(service) 참가", "Join \(service)") }
    static var joinMeeting: String { t("회의 참가", "Join Meeting") }
    static var previousMonth: String { t("이전 달", "Previous month") }
    static var nextMonth: String { t("다음 달", "Next month") }
    static var today: String { t("오늘", "Today") }
    static var close: String { t("닫기", "Close") }
    static func eventCount(_ n: Int) -> String { t("일정 \(n)개", "\(n) \(plural(n, "event", "events"))") }
    static var noEvents: String { t("일정 없음", "No events") }
    static func countOnly(_ n: Int) -> String { t("\(n)개", "\(n)") }

    // Durations
    static func duration(minutes m: Int) -> String {
        if m < 60 { return t("\(max(m, 1))분", "\(max(m, 1)) min") }
        let h = m / 60, r = m % 60
        if r == 0 { return t("\(h)시간", "\(h) hr") }
        return t("\(h)시간 \(r)분", "\(h) hr \(r) min")
    }

    // Date formats (DateFormatter patterns)
    static var longDateFormat: String { t("M월 d일 EEEE", "EEEE, MMM d") }
    static var shortDateFormat: String { t("M월 d일 (E)", "EEE, MMM d") }
    static var monthTitleFormat: String { t("yyyy년 M월", "MMMM yyyy") }
}
