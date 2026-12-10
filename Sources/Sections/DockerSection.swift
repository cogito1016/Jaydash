import SwiftUI
import AppKit
import Combine

final class DockerSection: PanelSection {
    let id = "docker"
    let title = "Docker"
    let symbol = "shippingbox"
    let model = DockerModel()

    func makeView() -> AnyView { AnyView(DockerView(model: model)) }
    func makeAccessory() -> AnyView? { AnyView(DockerAccessory(model: model)) }
    func setActivity(_ activity: SectionActivity) { model.setActivity(activity) }
}

// MARK: - Model

final class DockerModel: ObservableObject {
    enum Status { case loading, notInstalled, daemonDown, ready }

    struct Container: Identifiable {
        let id: String
        let name: String
        let image: String
        let state: String
        let status: String
        let ports: [Int]
        let project: String?
        var cpu: String? = nil
        var mem: String? = nil

        var isRunning: Bool { state == "running" }
        var displayName: String {
            if let project, name.hasPrefix(project + "-") { return String(name.dropFirst(project.count + 1)) }
            return name
        }
    }

    @Published private(set) var status: Status = .loading
    @Published private(set) var containers: [Container] = []
    @Published private(set) var working: Set<String> = []
    @Published var showStopped = false

    private let docker: String?
    private var timer: Timer?
    private var busy = false
    private var activity: SectionActivity = .off
    private let queue = DispatchQueue(label: "hud.docker", qos: .utility)

    /// `docker stats` blocks for 1–2 s and wakes the daemon, so poll less often than the other sections,
    /// and only ask for per-container CPU/memory while the list is expanded
    static let openInterval: TimeInterval = 10
    static let collapsedInterval: TimeInterval = 30

    init() {
        docker = DockerModel.findDocker()
        refresh()
    }

    func setActivity(_ new: SectionActivity) {
        guard new != activity else { return }
        let wasOpen = activity == .open
        activity = new
        timer?.invalidate()
        timer = nil
        guard new != .off else { return }
        // Refresh right away when the list opens, so CPU/memory show up without waiting a full interval
        if new == .open && !wasOpen { refresh() }
        let interval = new == .open ? Self.openInterval : Self.collapsedInterval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    static func findDocker() -> String? {
        let home = NSHomeDirectory()
        let candidates = [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "\(home)/.docker/bin/docker",
            "\(home)/.orbstack/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker",
            "/Applications/OrbStack.app/Contents/MacOS/xbin/docker",
            "\(home)/.rd/bin/docker",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func refresh() {
        if Demo.isOn {
            status = .ready
            containers = Demo.containers
            return
        }
        guard let docker else { status = .notInstalled; return }
        guard !busy else { return }
        busy = true
        let wantStats = activity == .open
        queue.async { [weak self] in
            guard let ps = Shell.run(docker, ["ps", "-a", "--format", "{{json .}}"], timeout: 8), ps.status == 0 else {
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.status = .daemonDown
                    self?.containers = []
                }
                return
            }
            var list = DockerModel.parsePS(ps.out)
            if wantStats, list.contains(where: { $0.isRunning }),
               let st = Shell.run(docker, ["stats", "--no-stream", "--format", "{{json .}}"], timeout: 10),
               st.status == 0 {
                let stats = DockerModel.parseStats(st.out)
                for i in list.indices {
                    if let s = stats[list[i].name] {
                        list[i].cpu = s.cpu
                        list[i].mem = s.mem
                    }
                }
            }
            DispatchQueue.main.async {
                self?.busy = false
                self?.status = .ready
                self?.containers = list
            }
        }
    }

    func perform(_ verb: String, on c: Container) {
        guard let docker, !Demo.isOn else { return }
        working.insert(c.id)
        queue.async { [weak self] in
            _ = Shell.run(docker, [verb, c.id], timeout: 40)
            DispatchQueue.main.async {
                self?.working.remove(c.id)
                self?.refresh()
            }
        }
    }

    func openDockerApp() {
        for path in ["/Applications/Docker.app", "/Applications/OrbStack.app", "/Applications/Rancher Desktop.app"]
        where FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                               configuration: NSWorkspace.OpenConfiguration())
            return
        }
    }

    static func parsePS(_ out: String) -> [Container] {
        out.split(separator: "\n").compactMap { line in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
            let name = (obj["Names"] as? String) ?? ""
            let status = (obj["Status"] as? String) ?? ""
            let state = (obj["State"] as? String) ?? (status.hasPrefix("Up") ? "running" : "exited")
            let labels = (obj["Labels"] as? String) ?? ""
            let project = labels.split(separator: ",")
                .first { $0.hasPrefix("com.docker.compose.project=") }
                .map { String($0.dropFirst("com.docker.compose.project=".count)) }
            return Container(id: (obj["ID"] as? String) ?? name,
                             name: name,
                             image: (obj["Image"] as? String) ?? "",
                             state: state,
                             status: status,
                             ports: parsePorts((obj["Ports"] as? String) ?? ""),
                             project: project)
        }
    }

    /// "0.0.0.0:5432->5432/tcp, :::5432->5432/tcp" → [5432]
    static func parsePorts(_ s: String) -> [Int] {
        guard let re = try? NSRegularExpression(pattern: #":(\d+)->"#) else { return [] }
        let ns = s as NSString
        var seen: [Int] = []
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            if let p = Int(ns.substring(with: m.range(at: 1))), !seen.contains(p) { seen.append(p) }
        }
        return seen
    }

    static func parseStats(_ out: String) -> [String: (cpu: String, mem: String)] {
        var result: [String: (cpu: String, mem: String)] = [:]
        for line in out.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let name = obj["Name"] as? String else { continue }
            let cpu = (obj["CPUPerc"] as? String) ?? ""
            let memUsage = (obj["MemUsage"] as? String) ?? ""
            let mem = memUsage.components(separatedBy: " / ").first ?? memUsage
            result[name] = (cpu, mem.replacingOccurrences(of: "iB", with: "B"))
        }
        return result
    }
}

// MARK: - Views

private struct DockerAccessory: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var model: DockerModel

    var body: some View {
        if model.status == .ready {
            let running = model.containers.filter { $0.isRunning }.count
            Text(S.runningCount(running, of: model.containers.count))
                .font(.num(10 * k, .medium))
                .foregroundColor(running > 0 ? Palette.ok : Palette.text3)
        }
    }
}

struct DockerView: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var model: DockerModel

    var body: some View {
        switch model.status {
        case .loading:
            EmptyState(symbol: "hourglass", text: S.checking)
        case .notInstalled:
            EmptyState(symbol: "shippingbox", text: S.dockerNotFound)
        case .daemonDown:
            HStack(spacing: 8 * k) {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 12 * k, weight: .medium))
                    .foregroundColor(Palette.text3)
                Text(S.dockerOff)
                    .font(.ui(11.5 * k))
                    .foregroundColor(Palette.text2)
                Spacer(minLength: 0)
                Button { model.openDockerApp() } label: {
                    Text(S.openDocker)
                        .font(.ui(10.5 * k, .semibold))
                        .foregroundColor(Palette.accent)
                        .padding(.horizontal, 9 * k)
                        .frame(height: 22 * k)
                        .background(Capsule().fill(Palette.accent.opacity(0.15)))
                }
                .buttonStyle(.plain)
            }
            .card(padding: 10)
        case .ready:
            readyBody
        }
    }

    @ViewBuilder
    private var readyBody: some View {
        let running = model.containers.filter { $0.isRunning }
        let stopped = model.containers.filter { !$0.isRunning }

        VStack(alignment: .leading, spacing: 8 * k) {
            if running.isEmpty {
                EmptyState(symbol: "shippingbox", text: S.noRunningContainers)
            } else {
                ForEach(groups(running)) { group in
                    ContainerGroup(project: group.id, items: group.items, model: model)
                }
            }

            if !stopped.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { model.showStopped.toggle() }
                } label: {
                    HStack(spacing: 5 * k) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8 * k, weight: .bold))
                            .rotationEffect(.degrees(model.showStopped ? 90 : 0))
                        Text(S.stoppedContainers(stopped.count))
                            .font(.ui(10.5 * k, .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(Palette.text3)
                    .padding(.horizontal, 4 * k)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if model.showStopped {
                    ForEach(groups(stopped)) { group in
                        ContainerGroup(project: group.id, items: group.items, model: model)
                    }
                }
            }
        }
    }

    /// Group by compose project (containers without a project go last)
    private struct ProjectGroup: Identifiable {
        let id: String
        let items: [DockerModel.Container]
    }

    private func groups(_ list: [DockerModel.Container]) -> [ProjectGroup] {
        let dict = Dictionary(grouping: list) { $0.project ?? "" }
        let keys = dict.keys.sorted { a, b in
            if a.isEmpty != b.isEmpty { return !a.isEmpty }
            return a < b
        }
        return keys.map { key in
            ProjectGroup(id: key, items: (dict[key] ?? []).sorted { $0.name < $1.name })
        }
    }
}

private struct ContainerGroup: View {
    @Environment(\.hudScale) private var k
    let project: String
    let items: [DockerModel.Container]
    @ObservedObject var model: DockerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !project.isEmpty {
                HStack(spacing: 5 * k) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 9 * k, weight: .semibold))
                    Text(project)
                        .font(.ui(10.5 * k, .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundColor(Palette.text2)
                .padding(.horizontal, 6 * k)
                .padding(.top, 4 * k)
                .padding(.bottom, 2 * k)
            }
            ForEach(items) { c in
                if c.id != items.first?.id {
                    Rectangle().fill(Palette.hairline).frame(height: 0.5).padding(.leading, 21 * k)
                }
                ContainerRow(c: c, working: model.working.contains(c.id)) { verb in
                    model.perform(verb, on: c)
                }
            }
        }
        .card(padding: 5)
    }
}

private struct ContainerRow: View {
    @Environment(\.hudScale) private var k
    let c: DockerModel.Container
    let working: Bool
    let action: (String) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8 * k) {
            Circle()
                .fill(dotColor)
                .frame(width: 7 * k, height: 7 * k)

            VStack(alignment: .leading, spacing: 3 * k) {
                HStack(spacing: 6 * k) {
                    Text(c.displayName)
                        .font(.ui(12 * k, .medium))
                        .foregroundColor(c.isRunning ? Palette.text1 : Palette.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2 * k)
                    if c.isRunning, let cpu = c.cpu {
                        Text(cpu)
                            .font(.num(10 * k, .medium))
                            .foregroundColor(Palette.text2)
                    }
                    if c.isRunning, let mem = c.mem {
                        Text(mem)
                            .font(.num(10 * k, .medium))
                            .foregroundColor(Palette.text3)
                    }
                }
                HStack(spacing: 4 * k) {
                    if c.isRunning && !c.ports.isEmpty {
                        ForEach(c.ports.prefix(3), id: \.self) { p in PortChip(port: p) }
                        if c.ports.count > 3 {
                            Text("+\(c.ports.count - 3)").font(.num(9.5 * k)).foregroundColor(Palette.text3)
                        }
                    } else {
                        Text(c.isRunning ? shortImage : c.status)
                            .font(.ui(9.5 * k))
                            .foregroundColor(Palette.text3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
            }

            if working {
                ProgressView().controlSize(.small).scaleEffect(0.6 * k).frame(width: 22 * k, height: 22 * k)
            } else if c.isRunning {
                IconButton(symbol: "arrow.clockwise", help: S.restart) { action("restart") }
                IconButton(symbol: "stop.fill", help: S.stop) { action("stop") }
            } else {
                IconButton(symbol: "play.fill", tint: Palette.ok, help: S.start) { action("start") }
            }
        }
        .padding(.horizontal, 6 * k)
        .padding(.vertical, 6 * k)
    }

    private var dotColor: Color {
        switch c.state {
        case "running": return Palette.ok
        case "restarting", "paused": return Palette.warn
        case "dead": return Palette.danger
        default: return Color.white.opacity(0.25)
        }
    }

    private var shortImage: String {
        let last = c.image.split(separator: "/").last.map(String.init) ?? c.image
        return last.count > 34 ? String(last.prefix(12)) : last
    }
}

private struct PortChip: View {
    @Environment(\.hudScale) private var k
    let port: Int

    var body: some View {
        Button {
            if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: 2 * k) {
                Text(verbatim: ":\(port)").font(.num(9.5 * k, .semibold))
                Image(systemName: "arrow.up.right").font(.system(size: 7 * k, weight: .bold))
            }
            .foregroundColor(Palette.accent)
            .padding(.horizontal, 6 * k)
            .frame(height: 17 * k)
            .background(Capsule().fill(Palette.accent.opacity(0.15)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(S.openLocalhost(port))
    }
}
