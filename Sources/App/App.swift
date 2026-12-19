import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Entry point

@main
enum JaydashApp {
    @MainActor
    static func main() {
        LegacyMigration.run() // carry over data from the old app name before Prefs is read
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // no Dock icon
        withExtendedLifetime(delegate) { app.run() }
    }
}

// MARK: - Panel

final class HUDPanel: NSPanel {
    convenience init(contentRect: NSRect) {
        self.init(contentRect: contentRect,
                  styleMask: [.borderless, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        // No .fullScreenAuxiliary: the panel stays out of fullscreen spaces (videos, games)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Becomes key only when the terminal is clicked (other apps stay active)
        becomesKeyOnlyIfNeeded = true
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The app has no menu bar, so ⌘C/V/X/A/Z are handled here (by keyCode, so they also work with non-Latin input sources)
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .keyDown, flags.contains(.command), !flags.contains(.control), !flags.contains(.option) {
            var action: Selector?
            switch Int(event.keyCode) {
            case kVK_ANSI_C: action = #selector(NSText.copy(_:))
            case kVK_ANSI_V: action = #selector(NSText.paste(_:))
            case kVK_ANSI_X: action = #selector(NSText.cut(_:))
            case kVK_ANSI_A: action = #selector(NSText.selectAll(_:))
            case kVK_ANSI_Z: action = flags.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
            default: break
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class HUDHostingView: NSHostingView<SidebarView> {
    var contextMenu: NSMenu?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        if let contextMenu {
            NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
        } else {
            super.rightMouseDown(with: event)
        }
    }
}

/// Transparent layer on top of the panel.
/// - Header row: drag to move, double-click to fit screen height / restore
/// - Four edges and four corners: drag to resize
/// Clicks anywhere else pass through to the SwiftUI content below.
/// Opaque panel background. Layer colors are CGColors, which don't follow appearance changes on their own,
/// so they are resolved again whenever the effective appearance changes.
final class PanelBackground: NSView {
    var onAppearanceChange: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = NSPalette.panel.cgColor
        layer.borderColor = NSPalette.panelBorder.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        onAppearanceChange?()
    }
}

final class WindowChrome: NSView {
    struct Edges: OptionSet, Hashable {
        let rawValue: Int
        static let left = Edges(rawValue: 1)
        static let right = Edges(rawValue: 2)
        static let top = Edges(rawValue: 4)
        static let bottom = Edges(rawValue: 8)
    }

    enum Zone: Equatable {
        case none
        case drag
        case resize(Edges)
    }

    var scale: () -> CGFloat = { 1 }
    var contextMenu: NSMenu?
    var onToggleFullHeight: (() -> Void)?

    private let edge: CGFloat = 7
    private let corner: CGFloat = 16
    private var lastZone: Zone = .none

    override var isFlipped: Bool { true }

    func zone(at p: NSPoint) -> Zone {
        let k = scale()
        let b = bounds
        var e: Edges = []
        let nearLeft = p.x <= edge, nearRight = p.x >= b.width - edge
        let nearTop = p.y <= edge * 0.7, nearBottom = p.y >= b.height - edge
        let cLeft = p.x <= corner, cRight = p.x >= b.width - corner
        let cTop = p.y <= corner * 0.6, cBottom = p.y >= b.height - corner

        if nearLeft || (cLeft && (nearTop || nearBottom)) { e.insert(.left) }
        if nearRight || (cRight && (nearTop || nearBottom)) { e.insert(.right) }
        if nearTop || (cTop && (nearLeft || nearRight)) { e.insert(.top) }
        if nearBottom || (cBottom && (nearLeft || nearRight)) { e.insert(.bottom) }
        if !e.isEmpty { return .resize(e) }

        if p.y <= HUDLayout.headerHeight * k && p.x < b.width - 44 * k { return .drag }
        return .none
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        return zone(at: p) == .none ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        switch zone(at: convert(event.locationInWindow, from: nil)) {
        case .drag:
            if event.clickCount == 2 {
                onToggleFullHeight?()
            } else {
                NSCursor.closedHand.set()
                window?.performDrag(with: event)
                NSCursor.openHand.set()
            }
        case .resize(let edges):
            cursor(for: .resize(edges)).set()
            resize(edges)
            cursor(for: zone(at: convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil))).set()
        case .none:
            break
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let contextMenu { NSMenu.popUpContextMenu(contextMenu, with: event, for: self) }
    }

    private func resize(_ edges: Edges) {
        guard let window else { return }
        let start = window.frame
        let startMouse = NSEvent.mouseLocation
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? start
        let minW = HUDLayout.minSize.width * scale()
        let minH = HUDLayout.minSize.height

        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp],
                           timeout: NSEvent.foreverDuration, mode: .eventTracking) { ev, stop in
            guard let ev else { return }
            if ev.type == .leftMouseUp {
                stop.pointee = true
                return
            }
            let m = NSEvent.mouseLocation
            let dx = m.x - startMouse.x
            let dy = m.y - startMouse.y
            var minX = start.minX, maxX = start.maxX, minY = start.minY, maxY = start.maxY

            if edges.contains(.left) { minX = max(screen.minX, min(start.minX + dx, maxX - minW)) }
            if edges.contains(.right) { maxX = min(screen.maxX, max(start.maxX + dx, minX + minW)) }
            if edges.contains(.top) { maxY = min(screen.maxY, max(start.maxY + dy, minY + minH)) }
            if edges.contains(.bottom) { minY = max(screen.minY, min(start.minY + dy, maxY - minH)) }

            window.setFrame(NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), display: true)
            self.cursor(for: .resize(edges)).set()
        }
    }

    // Resize handle at the bottom center
    override func draw(_ dirtyRect: NSRect) {
        let k = scale()
        let w: CGFloat = 36 * k, h: CGFloat = 4
        let pill = NSRect(x: (bounds.width - w) / 2, y: bounds.height - h - 3, width: w, height: h)
        NSPalette.handle.setFill()
        NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2).fill()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    // The handle color depends on Light/Dark
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // Cursor shapes
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let z = zone(at: convert(event.locationInWindow, from: nil))
        // Views underneath (SwiftUI) may reset the pointer, so keep setting it while over an edge or the header
        guard z != lastZone || z != .none else { return }
        lastZone = z
        cursor(for: z).set()
    }

    override func mouseExited(with event: NSEvent) {
        if lastZone != .none { NSCursor.arrow.set() }
        lastZone = .none
    }

    private func cursor(for z: Zone) -> NSCursor {
        switch z {
        case .none:
            return .arrow
        case .drag:
            return .openHand
        case .resize(let e):
            #if compiler(>=6.0) // macOS 15 SDK: proper edge and corner (diagonal) pointers
            if #available(macOS 15, *), let position = frameResizePosition(e) {
                return .frameResize(position: position, directions: .all)
            }
            #endif
            if (e.contains(.left) || e.contains(.right)) && !(e.contains(.top) || e.contains(.bottom)) {
                return .resizeLeftRight
            }
            return .resizeUpDown
        }
    }

    #if compiler(>=6.0)
    @available(macOS 15, *)
    private func frameResizePosition(_ e: Edges) -> NSCursor.FrameResizePosition? {
        switch (e.contains(.top), e.contains(.bottom), e.contains(.left), e.contains(.right)) {
        case (true, _, true, _): return .topLeft
        case (true, _, _, true): return .topRight
        case (_, true, true, _): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .top
        case (_, true, _, _): return .bottom
        case (_, _, true, _): return .left
        case (_, _, _, true): return .right
        default: return nil
        }
    }
    #endif
}

// MARK: - App delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let prefs = Prefs()
    let system = SystemMonitor()
    private(set) var terminal: TerminalSession!
    let memo = MemoStore()

    private var sections: [PanelSection] = []
    private var panel: HUDPanel!
    private var background: PanelBackground!
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var hotKey: HotKey?
    private var placed = false
    /// Hidden by the user (menu or hotkey)
    private var userHidden = false
    /// Hidden for now because another app fills the screen
    private var autoHidden = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        BackgroundCursor.enable()
        sections = SectionRegistry.makeAll(system: system, prefs: prefs)
        terminal = TerminalSession()
        menu.delegate = self
        menu.autoenablesItems = false

        buildPanel()
        buildStatusItem()

        // Clicking the terminal makes the panel take key input (other apps stay active)
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            // Unpinned, the panel is a normal window: a click brings it back to the front
            if !self.prefs.pinned { self.panel.orderFrontRegardless() }
            guard let tv = self.terminal?.view, tv.window === self.panel else { return event }
            let p = tv.convert(event.locationInWindow, from: nil)
            if tv.bounds.contains(p) { self.terminal.focus() }
            return event
        }
        updateActivity()

        // ⌥⌘\ shows/hides the panel (or brings it to the front when unpinned and covered)
        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_Backslash), modifiers: UInt32(cmdKey | optionKey)) { [weak self] in
            self?.hotKeyPressed()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        // @Published fires before the value changes, so read the new state on the next run loop turn
        prefs.$collapsed.combineLatest(prefs.$hidden)
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateActivity() } }
            .store(in: &cancellables)
        prefs.$theme
            .dropFirst()
            .sink { [weak self] value in self?.panel.appearance = (AppTheme(rawValue: value) ?? .system).appearance }
            .store(in: &cancellables)
        prefs.$scale
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.applyScale() } }
            .store(in: &cancellables)

        // Step aside while another app fills the screen without a fullscreen space (borderless games, players)
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            ws.addObserver(self, selector: #selector(frontAppChanged), name: name, object: nil)
        }

        if let path = Demo.screenshotPath { takeScreenshot(to: path) }
    }

    // MARK: Fullscreen apps

    @objc private func frontAppChanged() {
        updateForFullscreenApp()
        // Games often resize their window right after launching or activating
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.updateForFullscreenApp() }
    }

    private func updateForFullscreenApp() {
        guard panel != nil, !userHidden, Demo.screenshotPath == nil else { return }
        if frontAppFillsScreen() {
            if panel.isVisible { panel.orderOut(nil); autoHidden = true; updateActivity() }
        } else if autoHidden {
            autoHidden = false
            panel.orderFrontRegardless()
            updateActivity()
        }
    }

    /// True when the frontmost app has a normal window covering the whole screen the panel is on.
    /// Window bounds need no Screen Recording permission.
    private func frontAppFillsScreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let screen = panel.screen ?? NSScreen.main,
              let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        // Finder's desktop is a full-screen window too
        if front.bundleIdentifier == "com.apple.finder" { return false }
        // CG window bounds use a top-left origin on the primary screen
        let sf = screen.frame
        let target = CGRect(x: sf.minX, y: primary.frame.maxY - sf.maxY, width: sf.width, height: sf.height)
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier,
                  // Normal windows only: overlays (screenshot tools, dimmers) live on higher layers
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { continue }
            if bounds.insetBy(dx: -1, dy: -1).contains(target) { return true }
        }
        return false
    }

    // MARK: Screenshot (demo mode)

    /// Renders the panel's own content to a PNG and quits. Only the app's own views are drawn,
    /// so no Screen Recording permission is needed.
    private func takeScreenshot(to path: String) {
        // Compact memo/terminal so every section fits; the panel may extend past the screen, it's only rendered offscreen
        prefs.memoHeight = 120
        prefs.terminalHeight = 130
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: HUDLayout.baseWidth * CGFloat(prefs.scale), height: Demo.screenshotView == "month" ? 1720 : 1520)
        panel.setFrame(NSRect(x: screen.minX + HUDLayout.margin, y: screen.maxY - size.height - HUDLayout.margin,
                              width: size.width, height: size.height), display: true)
        if Demo.screenshotView == "month",
           let calendar = sections.compactMap({ $0 as? CalendarSection }).first {
            calendar.model.openMonth()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, let view = self.panel.contentView else { NSApp.terminate(nil); return }
            view.layoutSubtreeIfNeeded()
            let bounds = view.bounds
            let scale: CGFloat = 2
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                             pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
                fputs("screenshot: could not create bitmap\n", stderr)
                NSApp.terminate(nil)
                return
            }
            rep.size = bounds.size
            view.cacheDisplay(in: bounds, to: rep)
            let url = URL(fileURLWithPath: path)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url)
                print("screenshot: wrote \(url.path)")
            } catch {
                fputs("screenshot: \(error.localizedDescription)\n", stderr)
            }
            NSApp.terminate(nil)
        }
    }

    private func buildPanel() {
        panel = HUDPanel(contentRect: NSRect(x: 0, y: 0, width: HUDLayout.baseWidth, height: 600))
        panel.appearance = (AppTheme(rawValue: prefs.theme) ?? .system).appearance
        panel.alphaValue = prefs.opacity
        panel.ignoresMouseEvents = prefs.clickThrough
        applyPinned()

        // Opaque solid background (nothing shows through)
        background = PanelBackground()
        background.autoresizingMask = [.width, .height]
        if let layer = background.layer {
            layer.borderWidth = 0.5
            layer.cornerCurve = .continuous
            layer.cornerRadius = 14 * CGFloat(prefs.scale)
            layer.masksToBounds = true
        }
        panel.contentView = background
        background.onAppearanceChange = { [weak self] in self?.appearanceChanged() }
        appearanceChanged()

        let root = SidebarView(prefs: prefs, system: system, terminal: terminal, memo: memo,
                               sections: sections) { [weak self] in
            self?.popMenu()
        }
        let host = HUDHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = background.bounds
        host.autoresizingMask = [.width, .height]
        host.contextMenu = menu
        background.addSubview(host)

        let chrome = WindowChrome(frame: background.bounds)
        chrome.autoresizingMask = [.width, .height]
        chrome.contextMenu = menu
        chrome.scale = { [weak self] in CGFloat(self?.prefs.scale ?? 1) }
        chrome.onToggleFullHeight = { [weak self] in self?.toggleFullHeight() }
        background.addSubview(chrome)

        if let saved = prefs.frame, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
            panel.setFrame(saved, display: true)
        } else {
            placeDefault()
        }
        placed = true
        panel.delegate = self
        panel.orderFrontRegardless()
    }

    /// Pinned: above other windows. Unpinned: a normal window that other windows can cover.
    private func applyPinned() {
        panel.level = prefs.pinned ? .floating : .normal
    }

    /// Light/Dark changed (theme menu or, with the system theme, macOS settings)
    private func appearanceChanged() {
        terminal.applyAppearance(panel.effectiveAppearance)
    }

    /// Default position: left side of the main screen, full height
    private func placeDefault() {
        guard let screen = NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let m = HUDLayout.margin
        let width = (HUDLayout.baseWidth * CGFloat(prefs.scale)).rounded()
        panel.setFrame(NSRect(x: vf.minX + m, y: vf.minY + m, width: width, height: vf.height - m * 2), display: true)
    }

    /// When the scale changes, adjust the width and keep the top-left corner fixed
    private func applyScale() {
        let k = CGFloat(prefs.scale)
        background.layer?.cornerRadius = 14 * k
        var f = panel.frame
        let top = f.maxY
        f.size.width = (HUDLayout.baseWidth * k).rounded()
        f.origin.y = top - f.height
        panel.setFrame(f, display: true)
    }

    private var frameBeforeFullHeight: NSRect?

    /// Header double-click: fit to screen height ↔ previous size
    @objc private func toggleFullHeight() {
        guard let vf = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let m = HUDLayout.margin
        let full = NSRect(x: panel.frame.minX, y: vf.minY + m, width: panel.frame.width, height: vf.height - m * 2)
        if abs(panel.frame.height - full.height) < 2, let prev = frameBeforeFullHeight {
            panel.setFrame(prev, display: true, animate: true)
            frameBeforeFullHeight = nil
        } else {
            frameBeforeFullHeight = panel.frame
            panel.setFrame(full, display: true, animate: true)
        }
    }

    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateActivity() }
    func windowDidResize(_ notification: Notification) { saveFrame() }

    private func saveFrame() {
        guard placed else { return }
        prefs.frame = panel.frame
        panel.invalidateShadow()
    }

    @objc private func screensChanged() {
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
            placeDefault()
        }
        // Games often switch the display resolution when they go fullscreen
        updateForFullscreenApp()
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Jaydash")
                ?? NSImage(systemSymbolName: "cpu", accessibilityDescription: "Jaydash")
            if let img {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "HUD"
            }
        }
        statusItem.menu = menu
    }

    private func popMenu() {
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Same action as ⌥⌘\ : an unpinned panel that is covered comes to the front instead of hiding
        let covered = panel.isVisible && !prefs.pinned && panelIsCovered()
        let toggle = addItem(to: menu, covered ? S.bringPanelToFront : (panel.isVisible ? S.hidePanel : S.showPanel),
                             #selector(hotKeyPressed))
        toggle.keyEquivalent = "\\"
        toggle.keyEquivalentModifierMask = [.command, .option]
        addItem(to: menu, S.fitHeight, #selector(toggleFullHeight))
        addItem(to: menu, S.resetPosition, #selector(resetPosition))
        menu.addItem(.separator())

        let sectionMenu = NSMenu()
        for s in sections {
            let item = addItem(to: sectionMenu, s.title, #selector(toggleSection(_:)), on: !prefs.hidden.contains(s.id))
            item.representedObject = s.id
        }
        sectionMenu.addItem(.separator())
        let memoItem = addItem(to: sectionMenu, S.memo, #selector(toggleSection(_:)),
                               on: !prefs.hidden.contains("memo"))
        memoItem.representedObject = "memo"
        let termItem = addItem(to: sectionMenu, S.terminal, #selector(toggleSection(_:)),
                               on: !prefs.hidden.contains("terminal"))
        termItem.representedObject = "terminal"
        addSubmenu(to: menu, S.sections, sectionMenu)
        if let calendar = sections.compactMap({ $0 as? CalendarSection }).first {
            addSubmenu(to: menu, S.visibleCalendars, calendar.model.makeCalendarMenu())
        }

        let scaleMenu = NSMenu()
        for (v, name) in zip([0.85, 1.0, 1.15, 1.3, 1.5], S.scaleNames) {
            addItem(to: scaleMenu, "\(name) (\(Int((v * 100).rounded()))%)", #selector(setScale(_:)),
                    on: abs(prefs.scale - v) < 0.01, value: v)
        }
        addSubmenu(to: menu, S.textSize, scaleMenu)

        let opacityMenu = NSMenu()
        for v in [1.0, 0.95, 0.85, 0.7] {
            addItem(to: opacityMenu, "\(Int(v * 100))%", #selector(setOpacity(_:)),
                    on: abs(prefs.opacity - v) < 0.01, value: v)
        }
        addSubmenu(to: menu, S.opacity, opacityMenu)

        let intervalMenu = NSMenu()
        for v in [0.5, 1.0, 2.0, 5.0] {
            addItem(to: intervalMenu, v < 1 ? "\(Int(v * 1000))ms" : S.seconds(Int(v)), #selector(setInterval(_:)),
                    on: abs(prefs.interval - v) < 0.01, value: v)
        }
        addSubmenu(to: menu, S.refreshInterval, intervalMenu)

        addItem(to: menu, S.keepOnTop, #selector(togglePinned), on: prefs.pinned)
        addItem(to: menu, S.clickThrough, #selector(toggleClickThrough), on: prefs.clickThrough)

        let languageMenu = NSMenu()
        for lang in AppLanguage.allCases {
            let title: String
            switch lang {
            case .system: title = S.languageSystem
            case .ko: title = S.languageKorean
            case .en: title = "English"
            }
            let item = addItem(to: languageMenu, title, #selector(setLanguage(_:)), on: prefs.language == lang.rawValue)
            item.representedObject = lang.rawValue
        }
        addSubmenu(to: menu, S.language, languageMenu)

        let themeMenu = NSMenu()
        for theme in AppTheme.allCases {
            let title: String
            switch theme {
            case .system: title = S.themeSystem
            case .dark: title = S.themeDark
            case .light: title = S.themeLight
            }
            let item = addItem(to: themeMenu, title, #selector(setTheme(_:)), on: prefs.theme == theme.rawValue)
            item.representedObject = theme.rawValue
        }
        addSubmenu(to: menu, S.theme, themeMenu)

        menu.addItem(.separator())
        addItem(to: menu, S.launchAtLogin, #selector(toggleLoginItem),
                on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        addItem(to: menu, S.quit, #selector(quit), key: "q")
    }

    @discardableResult
    private func addItem(to m: NSMenu, _ title: String, _ action: Selector,
                         on: Bool? = nil, value: Double? = nil, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let on { item.state = on ? .on : .off }
        if let value { item.representedObject = value }
        m.addItem(item)
        return item
    }

    private func addSubmenu(to m: NSMenu, _ title: String, _ sub: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = sub
        m.addItem(item)
    }

    @objc private func toggleVisible() {
        if panel.isVisible {
            panel.orderOut(nil)
            userHidden = true
        } else {
            panel.orderFrontRegardless()
            userHidden = false
        }
        autoHidden = false
        updateActivity()
    }

    @objc private func hotKeyPressed() {
        if panel.isVisible, !prefs.pinned, panelIsCovered() {
            panel.orderFrontRegardless()
            updateActivity()
        } else {
            toggleVisible()
        }
    }

    /// True when another app's normal window lies over part of the panel.
    /// Window bounds need no Screen Recording permission.
    private func panelIsCovered() -> Bool {
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements],
                                                    CGWindowID(panel.windowNumber)) as? [[String: Any]] else { return false }
        // CG window bounds use a top-left origin on the primary screen
        let f = panel.frame
        let target = CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
        let me = ProcessInfo.processInfo.processIdentifier
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int32) != me,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { continue }
            if bounds.intersects(target) { return true }
        }
        return false
    }

    /// Pause polling for whatever is not on screen: everything while the panel is hidden,
    /// and per section while it is turned off or collapsed
    private func updateActivity() {
        // Not visible also when the user is in a fullscreen space the panel stays out of
        let shown = (panel?.isVisible ?? false) && (panel?.occlusionState.contains(.visible) ?? false)
        for section in sections {
            let activity: SectionActivity
            if !shown || prefs.hidden.contains(section.id) {
                activity = .off
            } else if prefs.collapsed.contains(section.id) {
                activity = .collapsed
            } else {
                activity = .open
            }
            section.setActivity(activity)
        }
    }

    @objc private func resetPosition() {
        prefs.frame = nil
        placeDefault()
    }

    @objc private func toggleSection(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        prefs.toggleHidden(id)
    }

    @objc private func setScale(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        prefs.scale = v
    }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        prefs.opacity = v
        panel.animator().alphaValue = v
    }

    @objc private func setInterval(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        prefs.interval = v
        if system.isRunning { system.start(interval: v) }
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        prefs.language = code
    }

    @objc private func setTheme(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        prefs.theme = value
    }

    @objc private func togglePinned() {
        prefs.pinned.toggle()
        applyPinned()
        if prefs.pinned, panel.isVisible { panel.orderFrontRegardless() }
    }

    @objc private func toggleClickThrough() {
        prefs.clickThrough.toggle()
        panel.ignoresMouseEvents = prefs.clickThrough
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = S.loginItemFailed
            alert.informativeText = "\(error.localizedDescription)\n\(S.loginItemHint)"
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        memo.flush()
        Demo.cleanUp()
    }
}
