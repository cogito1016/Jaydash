import SwiftUI

final class SystemSection: PanelSection {
    let id = "system"
    var title: String { S.system }
    let symbol = "gauge.with.dots.needle.50percent"
    let monitor: SystemMonitor
    let prefs: Prefs

    init(monitor: SystemMonitor, prefs: Prefs) {
        self.monitor = monitor
        self.prefs = prefs
    }

    func makeView() -> AnyView { AnyView(SystemSectionView(m: monitor, prefs: prefs)) }
    func makeAccessory() -> AnyView? { AnyView(SystemAccessory(m: monitor)) }

    // Keep sampling while collapsed: the title row shows the load average and the graphs keep their history
    func setActivity(_ activity: SectionActivity) {
        if activity == .off {
            monitor.stop()
        } else if !monitor.isRunning {
            monitor.start(interval: prefs.interval)
        }
    }
}

private struct SystemAccessory: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var m: SystemMonitor

    var body: some View {
        Text(S.load(m.snapshot.load))
            .font(.num(10 * k, .medium))
            .foregroundColor(Palette.text3)
            .help(S.loadHelp(cores: m.snapshot.cores.count))
    }
}

struct SystemSectionView: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var m: SystemMonitor
    @ObservedObject var prefs: Prefs

    static let detailsKey = "system.details"

    var body: some View {
        let s = m.snapshot
        let memFrac = s.memTotal > 0 ? Double(s.memUsed) / Double(s.memTotal) : 0
        let memColor = s.pressure >= 4 ? Palette.danger : (s.pressure >= 2 ? Palette.warn : Palette.mem)
        let diskUsed = s.diskTotal > 0 ? 1 - Double(s.diskFree) / Double(s.diskTotal) : 0

        VStack(spacing: 8 * k) {
            HStack(spacing: 8 * k) {
                StatTile(label: "CPU", value: pct(s.cpu), color: levelColor(s.cpu, base: Palette.cpu),
                         sub: S.cores(s.cores.count)) {
                    Sparkline(values: s.cpuHist, maxValue: 1, color: Palette.cpu)
                }
                StatTile(label: "GPU", value: s.gpu.map(pct) ?? "—",
                         color: levelColor(s.gpu ?? 0, base: Palette.gpu)) {
                    Sparkline(values: s.gpuHist, maxValue: 1, color: Palette.gpu)
                }
            }

            HStack(spacing: 8 * k) {
                StatTile(label: S.memory, value: "\(gib(s.memUsed)) GB", color: memColor,
                         sub: "\(pct(memFrac)) / \(gib(s.memTotal, digits: 0))G") {
                    Sparkline(values: s.memHist, maxValue: 1, color: memColor)
                }
                StatTile(label: S.disk, value: s.diskTotal > 0 ? String(format: "%.0f GB", Double(s.diskFree) / 1e9) : "—",
                         color: Palette.text1, sub: S.free) {
                    VStack(alignment: .leading, spacing: 5 * k) {
                        Spacer(minLength: 0)
                        MeterBar(fraction: diskUsed, color: levelColor(diskUsed, base: Palette.diskR))
                        Text(s.swapUsed > 0 ? S.swapUsed(gib(s.swapUsed)) : S.used(pct(diskUsed)))
                            .font(.ui(9.5 * k))
                            .foregroundColor(s.swapUsed > 2_000_000_000 ? Palette.warn : Palette.text3)
                            .lineLimit(1)
                    }
                }
            }

            detailsToggle(s)

            if prefs.expanded.contains(Self.detailsKey) {
                details(s)
            }
        }
    }

    /// Expand/collapse extra details (per-core · network · disk I/O). When collapsed, shows a one-line network summary.
    private func detailsToggle(_ s: Snapshot) -> some View {
        let open = prefs.expanded.contains(Self.detailsKey)
        return Button {
            withAnimation(.easeOut(duration: 0.18)) { prefs.toggleExpanded(Self.detailsKey) }
        } label: {
            HStack(spacing: 5 * k) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8 * k, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(open ? S.details : S.detailsSummary)
                    .font(.ui(10.5 * k, .medium))
                Spacer(minLength: 4 * k)
                if !open {
                    (Text("↓ ").foregroundColor(Palette.netIn) + Text(fmtRate(s.netIn))
                        + Text("  ↑ ").foregroundColor(Palette.netOut) + Text(fmtRate(s.netOut)))
                        .font(.num(10 * k, .medium))
                        .lineLimit(1)
                }
            }
            .foregroundColor(Palette.text3)
            .padding(.horizontal, 4 * k)
            .padding(.vertical, 2 * k)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func details(_ s: Snapshot) -> some View {
        VStack(spacing: 8 * k) {
            VStack(alignment: .leading, spacing: 6 * k) {
                Text(S.perCoreUsage)
                    .font(.ui(10.5 * k, .medium))
                    .foregroundColor(Palette.text2)
                CoreBars(values: s.cores).frame(height: 22 * k)
            }
            .card(padding: 10)

            DualRateCard(title: S.network,
                         aLabel: "↓", a: s.netIn, aColor: Palette.netIn, aHist: s.netInHist,
                         bLabel: "↑", b: s.netOut, bColor: Palette.netOut, bHist: s.netOutHist,
                         floor: 64_000)

            DualRateCard(title: S.diskIO,
                         aLabel: "R", a: s.diskRead, aColor: Palette.diskR, aHist: s.diskRHist,
                         bLabel: "W", b: s.diskWrite, bColor: Palette.diskW, bHist: s.diskWHist,
                         floor: 1_000_000)
        }
    }
}

struct StatTile<Graph: View>: View {
    @Environment(\.hudScale) private var k
    let label: String
    let value: String
    let color: Color
    var sub: String? = nil
    @ViewBuilder var graph: () -> Graph

    var body: some View {
        VStack(alignment: .leading, spacing: 3 * k) {
            HStack(alignment: .firstTextBaseline, spacing: 4 * k) {
                Text(label)
                    .font(.ui(10.5 * k, .medium))
                    .foregroundColor(Palette.text2)
                Spacer(minLength: 2 * k)
                if let sub {
                    Text(sub)
                        .font(.num(9.5 * k, .medium))
                        .foregroundColor(Palette.text3)
                        .lineLimit(1)
                }
            }
            Text(value)
                .font(.num(19 * k))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            graph()
                .frame(height: 26 * k)
        }
        .card(padding: 9)
    }
}

struct CoreBars: View {
    @Environment(\.hudScale) private var k
    let values: [Double]

    var body: some View {
        HStack(spacing: 2.5 * k) {
            ForEach(values.indices, id: \.self) { i in
                GeometryReader { g in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2 * k).fill(Palette.track)
                        RoundedRectangle(cornerRadius: 2 * k)
                            .fill(levelColor(values[i], base: Palette.cpu))
                            .frame(height: max(1.5 * k, g.size.height * CGFloat(values[i])))
                    }
                }
            }
        }
    }
}

struct DualRateCard: View {
    @Environment(\.hudScale) private var k
    let title: String
    let aLabel: String
    let a: Double
    let aColor: Color
    let aHist: [Double]
    let bLabel: String
    let b: Double
    let bColor: Color
    let bHist: [Double]
    let floor: Double

    var body: some View {
        let mx = max((aHist + bHist).max() ?? 0, floor)
        VStack(alignment: .leading, spacing: 7 * k) {
            HStack(alignment: .firstTextBaseline, spacing: 10 * k) {
                Text(title)
                    .font(.ui(10.5 * k, .medium))
                    .foregroundColor(Palette.text2)
                Spacer(minLength: 0)
                (Text(aLabel + " ").foregroundColor(aColor) + Text(fmtRate(a)).foregroundColor(Palette.text1))
                    .font(.num(11.5 * k))
                    .lineLimit(1)
                (Text(bLabel + " ").foregroundColor(bColor) + Text(fmtRate(b)).foregroundColor(Palette.text1))
                    .font(.num(11.5 * k))
                    .lineLimit(1)
            }
            ZStack {
                Sparkline(values: aHist, maxValue: mx, color: aColor)
                Sparkline(values: bHist, maxValue: mx, color: bColor, fill: false)
            }
            .frame(height: 30 * k)
        }
        .card(padding: 10)
    }
}
