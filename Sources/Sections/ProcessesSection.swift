import SwiftUI
import AppKit
import Combine

final class ProcessesSection: PanelSection {
    let id = "processes"
    var title: String { S.topProcesses }
    let symbol = "list.bullet.rectangle"
    let model = ProcessesModel()

    func makeView() -> AnyView { AnyView(ProcessesView(model: model)) }
    func makeAccessory() -> AnyView? { AnyView(ProcessesAccessory(model: model)) }
    // The title row shows only the sort toggle, so `ps` runs only while the list is on screen
    func setActivity(_ activity: SectionActivity) { model.setActive(activity == .open) }
}

// MARK: - Model

final class ProcessesModel: ObservableObject {
    struct Item: Identifiable {
        let id: String
        let name: String
        let detail: String
        let pids: [Int32]
        let cpu: Double        // ps %CPU (one core = 100%)
        let memBytes: UInt64
        let appPath: String?
        /// PID → executable path at display time (re-checked right before quitting to make sure it is the same process)
        var exePaths: [Int32: String] = [:]
        /// Core system process whose termination would log out or freeze the UI (quit button hidden)
        var isProtected = false
    }

    /// Processes that never get a quit button (by executable name)
    static let protectedNames: Set<String> = [
        "launchd", "kernel_task", "loginwindow", "WindowServer", "SystemUIServer", "ControlCenter",
        "Dock", "coreaudiod", "NotificationCenter",
    ]

    /// Current executable path of a PID (nil if gone or not accessible)
    static func exePath(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    enum SortKey: Hashable { case cpu, mem }

    static let maxItems = 6
    static let interpreters: Set<String> = ["node", "python", "python3", "ruby", "java", "bun", "deno",
                                            "php", "perl", "dotnet", "uvicorn", "gunicorn"]

    @Published private(set) var items: [Item] = []
    @Published var sort: SortKey = .cpu { didSet { publish() } }

    private var all: [Item] = []
    private var timer: Timer?
    private var busy = false
    private let queue = DispatchQueue(label: "hud.processes", qos: .utility)
    private static var iconCache: [String: NSImage] = [:]

    init() {
        refresh()
    }

    func setActive(_ active: Bool) {
        guard active != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard active else { return }
        refresh()
        let t = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        if Demo.isOn {
            all = Demo.processes
            publish()
            return
        }
        guard !busy else { return }
        busy = true
        queue.async { [weak self] in
            let parsed = Shell.run("/bin/ps", ["-Aww", "-o", "pid=,pcpu=,rss=,args="]).map { ProcessesModel.parse($0.out) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if let parsed {
                    self.all = parsed
                    self.publish()
                }
            }
        }
    }

    private func publish() {
        let sorted: [Item]
        switch sort {
        case .cpu: sorted = all.sorted { $0.cpu > $1.cpu }
        case .mem: sorted = all.sorted { $0.memBytes > $1.memBytes }
        }
        items = sorted.prefix(Self.maxItems).map { item in
            var item = item
            for pid in item.pids {
                if let path = Self.exePath(pid) { item.exePaths[pid] = path }
            }
            let names = Set(item.exePaths.values.map { ($0 as NSString).lastPathComponent } + [item.name])
            item.isProtected = !names.isDisjoint(with: Self.protectedNames)
            return item
        }
    }

    func terminate(_ item: Item) {
        guard !item.isProtected, !Demo.isOn else { return }
        if let path = item.appPath,
           let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == path }) {
            app.terminate()
        } else {
            // The PID may have been reused since the list was built, so only signal it if the executable path is unchanged
            for pid in item.pids {
                guard let expected = item.exePaths[pid], Self.exePath(pid) == expected else { continue }
                kill(pid, SIGTERM)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.refresh() }
    }

    static func icon(for path: String) -> NSImage {
        if let cached = iconCache[path] { return cached }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 32, height: 32)
        iconCache[path] = img
        return img
    }

    /// ps output → list grouped by app. Helpers such as "Google Chrome Helper (Renderer)" are added to their parent .app.
    static func parse(_ out: String) -> [Item] {
        struct Acc {
            var name: String
            var appPath: String?
            var detail: String?
            var pids: [Int32] = []
            var cpu: Double = 0
            var mem: UInt64 = 0
        }
        var groups: [String: Acc] = [:]
        let myPid = getpid()

        for line in out.split(separator: "\n") {
            var rest = Substring(line)
            func field() -> Substring? {
                rest = rest.drop(while: { $0 == " " })
                guard !rest.isEmpty else { return nil }
                let f = rest.prefix(while: { $0 != " " })
                rest = rest.dropFirst(f.count)
                return f
            }
            guard let pidS = field(), let cpuS = field(), let rssS = field(),
                  let pid = Int32(pidS), let cpu = Double(cpuS), let rssKB = UInt64(rssS) else { continue }
            let args = String(rest.drop(while: { $0 == " " }))
            guard !args.isEmpty, pid != myPid, pid != 0 else { continue }

            let key: String
            var acc: Acc
            if let r = args.range(of: ".app/") {
                let appPath = String(args[..<r.lowerBound]) + ".app"
                let name = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
                key = "app:" + appPath
                acc = groups[key] ?? Acc(name: name, appPath: appPath)
            } else {
                let tokens = args.split(separator: " ")
                let exe = tokens.first.map(String.init) ?? args
                let base = (exe as NSString).lastPathComponent
                var detail: String? = nil
                if interpreters.contains(base) || base.hasPrefix("python") {
                    if let script = tokens.dropFirst().first(where: { !$0.hasPrefix("-") }) {
                        detail = (String(script) as NSString).lastPathComponent
                    }
                }
                key = "pid:\(pid)"
                acc = Acc(name: base, appPath: nil, detail: detail)
            }
            acc.pids.append(pid)
            acc.cpu += cpu
            acc.mem += rssKB * 1024
            groups[key] = acc
        }

        return groups.map { key, a in
            let detail: String
            if a.appPath != nil {
                detail = a.pids.count > 1 ? S.processCount(a.pids.count) : "PID \(a.pids[0])"
            } else if let d = a.detail {
                detail = "\(d) · PID \(a.pids[0])"
            } else {
                detail = "PID \(a.pids[0])"
            }
            return Item(id: key, name: a.name, detail: detail, pids: a.pids,
                        cpu: a.cpu, memBytes: a.mem, appPath: a.appPath)
        }
    }
}

// MARK: - Views

private struct ProcessesAccessory: View {
    @ObservedObject var model: ProcessesModel

    var body: some View {
        MiniSegment(options: [(ProcessesModel.SortKey.cpu, "CPU"), (ProcessesModel.SortKey.mem, S.memory)],
                    selection: $model.sort)
    }
}

struct ProcessesView: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var model: ProcessesModel

    var body: some View {
        let top: Double = {
            switch model.sort {
            case .cpu: return max(model.items.first?.cpu ?? 1, 1)
            case .mem: return Double(max(model.items.first?.memBytes ?? 1, 1))
            }
        }()

        VStack(spacing: 2 * k) {
            if model.items.isEmpty {
                Text(S.loading)
                    .font(.ui(11 * k))
                    .foregroundColor(Palette.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6 * k)
            }
            ForEach(model.items) { item in
                let value = model.sort == .cpu ? item.cpu : Double(item.memBytes)
                ProcessRow(item: item, sort: model.sort, fraction: value / top) {
                    model.terminate(item)
                }
            }
        }
        .card(padding: 5)
    }
}

private struct ProcessRow: View {
    @Environment(\.hudScale) private var k
    let item: ProcessesModel.Item
    let sort: ProcessesModel.SortKey
    let fraction: Double
    let onKill: () -> Void

    private var cpuText: String {
        item.cpu < 10 ? String(format: "%.1f%%", item.cpu) : String(format: "%.0f%%", item.cpu)
    }

    var body: some View {
        let barColor = sort == .cpu ? levelColor(min(item.cpu / 100, 1), base: Palette.cpu) : Palette.mem

        HStack(spacing: 8 * k) {
            icon
            VStack(alignment: .leading, spacing: 1 * k) {
                Text(item.name)
                    .font(.ui(12 * k, .medium))
                    .foregroundColor(Palette.text1)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.detail)
                    .font(.ui(9.5 * k))
                    .foregroundColor(Palette.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4 * k)
            VStack(alignment: .trailing, spacing: 1 * k) {
                Text(sort == .cpu ? cpuText : fmtMem(item.memBytes))
                    .font(.num(12 * k))
                    .foregroundColor(sort == .cpu ? barColor : Palette.text1)
                Text(sort == .cpu ? fmtMem(item.memBytes) : cpuText)
                    .font(.num(9.5 * k, .medium))
                    .foregroundColor(Palette.text3)
            }
            if item.isProtected {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9 * k))
                    .foregroundColor(Palette.text3)
                    .frame(width: 18 * k)
                    .help(S.protectedProcess)
            } else {
                ConfirmButton(symbol: "xmark", confirmLabel: S.confirmQuit, help: S.quitProcess(item.name)) { onKill() }
            }
        }
        .padding(.horizontal, 6 * k)
        .padding(.vertical, 5 * k)
        .background(alignment: .leading) {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 7 * k, style: .continuous)
                    .fill(barColor.opacity(0.10))
                    .frame(width: g.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let path = item.appPath {
            Image(nsImage: ProcessesModel.icon(for: path))
                .resizable()
                .interpolation(.high)
                .frame(width: 20 * k, height: 20 * k)
        } else {
            Image(systemName: "terminal")
                .font(.system(size: 9 * k, weight: .semibold))
                .foregroundColor(Palette.text2)
                .frame(width: 20 * k, height: 20 * k)
                .background(RoundedRectangle(cornerRadius: 5 * k).fill(Color.white.opacity(0.08)))
        }
    }
}
