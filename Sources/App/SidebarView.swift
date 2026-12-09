import SwiftUI

enum HUDLayout {
    static let baseWidth: CGFloat = 304
    static let margin: CGFloat = 8
    /// Height of the one-line header at the top (drag it to move the panel)
    static let headerHeight: CGFloat = 34
    static let minSize = NSSize(width: 250, height: 280)
}

struct SidebarView: View {
    @ObservedObject var prefs: Prefs
    let system: SystemMonitor
    let terminal: TerminalSession
    let memo: MemoStore
    let sections: [PanelSection]
    let onMenu: () -> Void

    var body: some View {
        let k = CGFloat(prefs.scale)
        let visible = sections.filter { !prefs.hidden.contains($0.id) }

        VStack(spacing: 0) {
            HeaderBar(onMenu: onMenu)
                .id(prefs.language) // rebuild when the UI language changes
                .padding(.horizontal, 14 * k)
                .frame(height: HUDLayout.headerHeight * k)

            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20 * k) {
                    ForEach(visible.map { $0.id }, id: \.self) { id in
                        if let section = visible.first(where: { $0.id == id }) {
                            SectionContainer(section: section, prefs: prefs)
                        }
                    }
                }
                .padding(.horizontal, 12 * k)
                .padding(.top, 14 * k)
                .padding(.bottom, 16 * k)
                .id(prefs.language) // rebuild section views when the UI language changes
            }

            if !prefs.hidden.contains("memo") {
                Rectangle()
                    .fill(Palette.hairline)
                    .frame(height: 0.5)
                MemoPanel(store: memo, prefs: prefs)
                    .padding(.horizontal, 12 * k)
                    .padding(.top, 10 * k)
                    .padding(.bottom, 2 * k)
            }

            if !prefs.hidden.contains("terminal") {
                Rectangle()
                    .fill(Palette.hairline)
                    .frame(height: 0.5)
                TerminalPanel(session: terminal, prefs: prefs)
                    .padding(.horizontal, 12 * k)
                    .padding(.top, 10 * k)
                    .padding(.bottom, 12 * k)
            }
        }
        .environment(\.hudScale, k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Top row: time · date + menu button
private struct HeaderBar: View {
    @Environment(\.hudScale) private var k
    let onMenu: () -> Void

    var body: some View {
        HStack(spacing: 8 * k) {
            TimelineView(.everyMinute) { ctx in
                HStack(alignment: .firstTextBaseline, spacing: 7 * k) {
                    Text(Fmt.time.string(from: ctx.date))
                        .font(.num(12 * k, .semibold))
                        .foregroundColor(Palette.text1)
                    Text(Fmt.shortDate.string(from: ctx.date))
                        .font(.ui(11.5 * k, .medium))
                        .foregroundColor(Palette.text2)
                }
            }
            Spacer(minLength: 0)
            IconButton(symbol: "ellipsis", help: S.settings, action: onMenu)
        }
    }
}
