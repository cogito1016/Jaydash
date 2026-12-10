import SwiftUI

/// One section of the panel.
/// To add a section: create a class conforming to this protocol in a new file and add one line to SectionRegistry below.
protocol PanelSection: AnyObject {
    /// Unique key used to store collapsed/hidden state
    var id: String { get }
    var title: String { get }
    /// SF Symbol name
    var symbol: String { get }
    func makeView() -> AnyView
    /// Extra UI shown to the right of the section title (summary numbers, sort toggle, etc.)
    func makeAccessory() -> AnyView?
    /// Called when the section becomes visible, collapsed or not shown, so it can pause background polling
    func setActivity(_ activity: SectionActivity)
}

/// How much of a section the user can currently see
enum SectionActivity {
    /// Panel hidden or section turned off: nothing on screen, stop polling
    case off
    /// Only the title row (and its accessory) is visible
    case collapsed
    /// Fully expanded
    case open
}

extension PanelSection {
    func makeAccessory() -> AnyView? { nil }
    func setActivity(_ activity: SectionActivity) {}
}

enum SectionRegistry {
    static func makeAll(system: SystemMonitor, prefs: Prefs) -> [PanelSection] {
        [
            CalendarSection(),
            SystemSection(monitor: system, prefs: prefs),
            ProcessesSection(),
            DockerSection(),
        ]
    }
}

/// Section title (collapse toggle) + body
struct SectionContainer: View {
    @Environment(\.hudScale) private var k
    let section: PanelSection
    @ObservedObject var prefs: Prefs

    var body: some View {
        let collapsed = prefs.collapsed.contains(section.id)
        VStack(alignment: .leading, spacing: 8 * k) {
            HStack(spacing: 6 * k) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { prefs.toggleCollapsed(section.id) }
                } label: {
                    HStack(spacing: 6 * k) {
                        Image(systemName: section.symbol)
                            .font(.system(size: 10.5 * k, weight: .semibold))
                            .foregroundColor(Palette.text2)
                            .frame(width: 14 * k)
                        Text(section.title)
                            .font(.ui(12 * k, .semibold))
                            .foregroundColor(Palette.text1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8 * k, weight: .bold))
                            .foregroundColor(Palette.text3)
                            .rotationEffect(.degrees(collapsed ? -90 : 0))
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let accessory = section.makeAccessory() {
                    accessory
                }
            }
            .padding(.horizontal, 4 * k)

            if !collapsed {
                section.makeView()
            }
        }
    }
}
