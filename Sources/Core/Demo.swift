import SwiftUI

/// Demo mode: fixed sample data instead of the real calendar, processes, Docker, memo and shell.
/// Used for README screenshots so no personal data ever appears in them.
///
///   Jaydash --demo                                    run with sample data
///   JAYDASH_DEMO=1 Jaydash                            same, via environment
///   Jaydash --screenshot out.png [--lang en|ko] [--view month] [--theme dark|light]
///                                                     render the panel to a PNG and quit (implies --demo)
///
/// Demo mode never touches the real settings or memo: settings go to a separate, throw-away defaults suite
/// and the memo is kept in memory only.
enum Demo {
    static let args = CommandLine.arguments

    static let screenshotPath: String? = value(after: "--screenshot")
    static let screenshotLanguage: AppLanguage? = value(after: "--lang").flatMap(AppLanguage.init(rawValue:))
    static let screenshotView: String? = value(after: "--view")
    /// Screenshots are dark unless `--theme light` is given, so README images don't depend on the Mac's setting
    static let screenshotTheme: AppTheme? = screenshotPath == nil ? nil
        : (value(after: "--theme").flatMap(AppTheme.init(rawValue:)) ?? .dark)

    static let isOn: Bool = args.contains("--demo") || screenshotPath != nil
        || ProcessInfo.processInfo.environment["JAYDASH_DEMO"] == "1"

    private static func value(after flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    // MARK: Settings storage

    private static let demoSuite = "io.github.cogito1016.jaydash.demo"

    /// Defaults used by the app: the real ones normally, a fresh throw-away suite in demo mode
    static let defaults: UserDefaults = {
        guard isOn, let d = UserDefaults(suiteName: demoSuite) else { return .standard }
        d.removePersistentDomain(forName: demoSuite)
        return d
    }()

    /// Remove the throw-away demo settings on quit
    static func cleanUp() {
        guard isOn else { return }
        defaults.removePersistentDomain(forName: demoSuite)
    }

    // MARK: Calendar

    static func events(now: Date) -> [CalendarModel.Item] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let minute = cal.dateInterval(of: .minute, for: now)?.start ?? now
        func at(_ minutes: Int) -> Date { minute.addingTimeInterval(TimeInterval(minutes * 60)) }
        func tomorrow(_ hour: Int, _ min: Int = 0) -> Date {
            cal.date(byAdding: DateComponents(day: 1, hour: hour, minute: min), to: today) ?? now
        }
        let blue = Color(nsColor: .systemBlue), green = Color(nsColor: .systemGreen)
        let orange = Color(nsColor: .systemOrange), purple = Color(nsColor: .systemPurple)
        func item(_ id: String, _ title: String, _ start: Date, _ end: Date, _ color: Color,
                  allDay: Bool = false, place: String? = nil, url: String? = nil) -> CalendarModel.Item {
            CalendarModel.Item(id: "demo-\(id)", title: title, start: start, end: end, allDay: allDay,
                               color: color, location: place, joinURL: url.flatMap(URL.init(string:)))
        }
        return [
            item("focus", L10n.pick("집중 시간", "Focus time"), today,
                 cal.date(byAdding: .day, value: 1, to: today) ?? now, purple, allDay: true),
            item("standup", L10n.pick("팀 스탠드업", "Team standup"), at(-10), at(5), blue,
                 place: L10n.pick("회의실 3A", "Room 3A"), url: "https://meet.google.com/abc-defg-hij"),
            item("review", L10n.pick("디자인 리뷰", "Design review"), at(35), at(95), green,
                 place: L10n.pick("8층 대회의실", "8F Main room"), url: "https://zoom.us/j/1234567890"),
            item("oneonone", L10n.pick("1:1 미팅", "1:1 with Alex"), at(150), at(180), orange,
                 place: L10n.pick("포커스룸 2", "Focus room 2")),
            item("planning", L10n.pick("스프린트 계획", "Sprint planning"), tomorrow(10), tomorrow(11), blue,
                 place: L10n.pick("회의실 5B", "Room 5B"), url: "https://teams.microsoft.com/l/meetup-join/demo"),
            item("lunch", L10n.pick("팀 점심", "Team lunch"), tomorrow(12, 30), tomorrow(13, 30), orange,
                 place: L10n.pick("1층 라운지", "Lobby lounge")),
        ]
    }

    // MARK: System

    /// Plausible, gently moving system metrics. Fills the history on the first call so sparklines look alive.
    static func snapshot(previous: Snapshot, tick: Int) -> Snapshot {
        var s = previous
        func wave(_ base: Double, _ amp: Double, _ speed: Double, _ phase: Double, _ t: Int) -> Double {
            max(0, base + amp * sin(Double(t) * speed + phase) + amp * 0.4 * sin(Double(t) * speed * 3.1 + phase))
        }
        func fill(_ t: Int) {
            let cpu = min(wave(0.24, 0.10, 0.21, 0, t), 1)
            let gpu = min(wave(0.12, 0.07, 0.17, 1, t), 1)
            s.cpu = cpu
            s.gpu = gpu
            s.cores = (0..<10).map { i in min(wave(cpu * (i < 4 ? 1.6 : 0.6), 0.08, 0.3, Double(i), t), 1) }
            s.memTotal = 16 * 1_073_741_824
            s.memUsed = UInt64(Double(s.memTotal) * wave(0.62, 0.015, 0.05, 2, t))
            s.swapUsed = 0
            s.pressure = 1
            s.netIn = wave(420_000, 260_000, 0.33, 0, t)
            s.netOut = wave(85_000, 50_000, 0.27, 1, t)
            s.diskRead = wave(1_200_000, 900_000, 0.41, 2, t)
            s.diskWrite = wave(650_000, 420_000, 0.37, 3, t)
            s.diskTotal = 494_000_000_000
            s.diskFree = 213_000_000_000
            s.battery = 82
            s.charging = false
            s.onAC = false
            s.load = wave(2.4, 0.4, 0.1, 0, t)
            Snapshot.push(&s.cpuHist, s.cpu)
            Snapshot.push(&s.gpuHist, gpu)
            Snapshot.push(&s.memHist, Double(s.memUsed) / Double(s.memTotal))
            Snapshot.push(&s.netInHist, s.netIn)
            Snapshot.push(&s.netOutHist, s.netOut)
            Snapshot.push(&s.diskRHist, s.diskRead)
            Snapshot.push(&s.diskWHist, s.diskWrite)
        }
        if s.cpuHist.isEmpty {
            for t in 0..<SystemMonitor.historyLength { fill(t) }
        } else {
            fill(SystemMonitor.historyLength + tick)
        }
        return s
    }

    // MARK: Processes

    static var processes: [ProcessesModel.Item] {
        func app(_ name: String, _ path: String, pids: Int, cpu: Double, memMB: Double) -> ProcessesModel.Item {
            ProcessesModel.Item(id: "demo-" + name, name: name,
                                detail: pids > 1 ? S.processCount(pids) : "PID \(1000 + pids)",
                                pids: [], cpu: cpu, memBytes: UInt64(memMB * 1_048_576), appPath: path)
        }
        return [
            app("Safari", "/Applications/Safari.app", pids: 9, cpu: 38.2, memMB: 1840),
            app("Music", "/System/Applications/Music.app", pids: 2, cpu: 12.6, memMB: 412),
            app("Mail", "/System/Applications/Mail.app", pids: 3, cpu: 6.1, memMB: 356),
            ProcessesModel.Item(id: "demo-node", name: "node", detail: "server.js · PID 4821", pids: [],
                                cpu: 9.4, memBytes: 268 * 1_048_576, appPath: nil),
            app("Photos", "/System/Applications/Photos.app", pids: 2, cpu: 3.2, memMB: 690),
            app("Finder", "/System/Library/CoreServices/Finder.app", pids: 1, cpu: 1.1, memMB: 148),
            app("Notes", "/System/Applications/Notes.app", pids: 1, cpu: 0.6, memMB: 121),
        ]
    }

    // MARK: Docker

    static var containers: [DockerModel.Container] {
        typealias C = DockerModel.Container
        return [
            C(id: "demo1", name: "shop-web-1", image: "node:20-alpine", state: "running", status: "Up 2 hours",
              ports: [3000], project: "shop", cpu: "1.24%", mem: "142MB"),
            C(id: "demo2", name: "shop-db-1", image: "postgres:16", state: "running", status: "Up 2 hours",
              ports: [5432], project: "shop", cpu: "0.31%", mem: "58MB"),
            C(id: "demo3", name: "shop-cache-1", image: "redis:7", state: "running", status: "Up 2 hours",
              ports: [6379], project: "shop", cpu: "0.12%", mem: "9MB"),
            C(id: "demo4", name: "shop-worker-1", image: "node:20-alpine", state: "exited", status: "Exited (0) 1 hour ago",
              ports: [], project: "shop"),
        ]
    }

    // MARK: Memo

    static var memo: String {
        let notes = L10n.isKorean
            ? "# 오늘 할 일\n- [x] 릴리스 노트 정리\n- [ ] 디자인 리뷰 피드백 반영\n- [ ] **금요일**까지 배포"
            : "# Today\n- [x] Write release notes\n- [ ] Address design review feedback\n- [ ] Ship by **Friday**"
        return """
        ∞∞∞markdown
        \(notes)
        ∞∞∞python
        def greet(name):
            return f"Hello, {name}!"
        """
    }

    // MARK: Terminal

    /// Static text shown instead of a real shell (no usernames, hostnames or paths)
    static var terminalText: String { terminalLines.joined(separator: "\r\n") }

    static let terminalLines: [String] = [
            "$ git status",
            "On branch main",
            "nothing to commit, working tree clean",
            "$ docker compose ps",
            "shop-web-1      Up 2 hours",
            "shop-db-1       Up 2 hours",
            "shop-cache-1    Up 2 hours",
            "$ ",
        ]
}
