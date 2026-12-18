import SwiftUI
import AppKit
import Combine
import SwiftTerm

// MARK: - Session

/// A real shell session (SwiftTerm) that lives as long as the panel.
/// The shell keeps running when the terminal area is collapsed and expanded.
final class TerminalSession: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
    let view: LocalProcessTerminalView
    @Published private(set) var title = ""

    private var fontSize: CGFloat = 11

    override init() {
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 300, height: 180))
        super.init()
        view.processDelegate = self
        applyAppearance(NSAppearance(named: .darkAqua)!)
        view.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        start()
    }

    func start() {
        if Demo.isOn {
            // Static sample output instead of a real shell (no usernames, hostnames or paths)
            view.feed(text: Demo.terminalText)
            return
        }
        // Start new shells in the home folder (a GUI app's working directory is "/")
        FileManager.default.changeCurrentDirectoryPath(NSHomeDirectory())

        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Jaydash"
        if env["LANG"] == nil { env["LANG"] = "ko_KR.UTF-8" }
        let envList = env.map { "\($0.key)=\($0.value)" }

        // Use the user's login shell ($SHELL); fall back to /bin/zsh if unset or not executable
        var shell = env["SHELL"] ?? ""
        if shell.isEmpty || !FileManager.default.isExecutableFile(atPath: shell) { shell = "/bin/zsh" }
        // argv[0] = "-<shell name>" makes it a login shell (for zsh, loads both ~/.zprofile and ~/.zshrc)
        let shellName = (shell as NSString).lastPathComponent
        view.startProcess(executable: shell, args: [], environment: envList, execName: "-" + shellName)
    }

    private var isDark: Bool?

    /// SwiftTerm keeps resolved colors, so the panel calls this whenever its appearance changes
    func applyAppearance(_ appearance: NSAppearance) {
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        guard dark != isDark else { return }
        isDark = dark
        appearance.performAsCurrentDrawingAppearance {
            view.nativeBackgroundColor = NSPalette.terminalBG
            view.nativeForegroundColor = NSPalette.terminalFG
        }
        view.installColors(dark ? SwiftTerm.Color.terminalAppColors : Self.lightANSIColors)
    }

    /// ANSI colors darkened for a light background; "white" maps to grays so it stays readable
    private static let lightANSIColors: [SwiftTerm.Color] = ([
        (0, 0, 0), (180, 36, 25), (28, 128, 36), (150, 108, 0),
        (38, 76, 200), (156, 40, 160), (16, 124, 148), (118, 118, 118),
        (96, 96, 96), (214, 52, 40), (40, 152, 52), (176, 132, 0),
        (64, 100, 228), (184, 62, 186), (28, 150, 172), (70, 70, 70),
    ] as [(UInt16, UInt16, UInt16)]).map { SwiftTerm.Color(red8: $0.0, green8: $0.1, blue8: $0.2) }

    func setFontSize(_ size: CGFloat) {
        guard abs(size - fontSize) > 0.1 else { return }
        fontSize = size
        view.font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func focus() {
        guard let window = view.window else { return }
        window.makeKey()
        window.makeFirstResponder(view)
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        DispatchQueue.main.async { self.title = title }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        // When the shell exits, start a new one
        DispatchQueue.main.async {
            self.view.feed(text: "\r\n\(S.shellRestarted)\r\n")
            self.start()
        }
    }
}

// MARK: - Panel view

struct TerminalPanel: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var session: TerminalSession
    @ObservedObject var prefs: Prefs
    @State private var dragStartHeight: Double?

    var body: some View {
        let collapsed = prefs.collapsed.contains("terminal")

        VStack(alignment: .leading, spacing: 7 * k) {
            HStack(spacing: 6 * k) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { prefs.toggleCollapsed("terminal") }
                } label: {
                    HStack(spacing: 6 * k) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10.5 * k, weight: .semibold))
                            .foregroundColor(Palette.text2)
                            .frame(width: 14 * k)
                        Text(S.terminal)
                            .font(.ui(12 * k, .semibold))
                            .foregroundColor(Palette.text1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8 * k, weight: .bold))
                            .foregroundColor(Palette.text3)
                            .rotationEffect(.degrees(collapsed ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !session.title.isEmpty {
                    Text(session.title)
                        .font(.system(size: 10 * k, design: .monospaced))
                        .foregroundColor(Palette.text3)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4 * k)

            if !collapsed {
                Group {
                    if Demo.isOn {
                        // Static SwiftUI rendering of the sample output, so screenshots capture it reliably
                        Text(Demo.terminalLines.joined(separator: "\n"))
                            .font(.system(size: 11 * k, design: .monospaced))
                            .foregroundColor(Palette.terminalFG)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        TerminalHost(session: session, fontSize: 11 * k)
                    }
                }
                    .frame(height: CGFloat(prefs.terminalHeight) * k)
                    .padding(6 * k)
                    .background(RoundedRectangle(cornerRadius: 8 * k, style: .continuous)
                        .fill(Palette.terminalBG))
                    .overlay(RoundedRectangle(cornerRadius: 8 * k, style: .continuous)
                        .strokeBorder(Palette.cardStroke, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 8 * k, style: .continuous))

                // Terminal height handle
                Capsule()
                    .fill(Palette.handle)
                    .frame(width: 30 * k, height: 3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 8 * k)
                    .contentShape(Rectangle())
                    .help(S.dragTerminalHeight)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { v in
                                let start = dragStartHeight ?? prefs.terminalHeight
                                if dragStartHeight == nil { dragStartHeight = start }
                                prefs.terminalHeight = min(800, max(80, start + Double(v.translation.height / k)))
                            }
                            .onEnded { _ in dragStartHeight = nil }
                    )
            }
        }
    }
}

/// Container that hosts the session's terminal view in SwiftUI (reuses the view instead of creating a new one)
struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    let fontSize: CGFloat

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if session.view.superview !== container { attach(to: container) }
        session.setFontSize(fontSize)
    }

    private func attach(to container: NSView) {
        let tv = session.view
        tv.removeFromSuperview()
        tv.frame = container.bounds
        tv.autoresizingMask = [.width, .height]
        container.addSubview(tv)
    }
}
