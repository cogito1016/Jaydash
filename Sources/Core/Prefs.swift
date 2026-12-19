import Foundation
import Combine

final class Prefs: ObservableObject {
    private let d = Demo.defaults

    @Published var scale: Double { didSet { d.set(scale, forKey: "panelScale") } }
    @Published var collapsed: Set<String> { didSet { d.set(Array(collapsed), forKey: "collapsedSections") } }
    @Published var hidden: Set<String> { didSet { d.set(Array(hidden), forKey: "hiddenSections") } }
    /// Optional areas (collapsed by default) that the user has expanded
    @Published var expanded: Set<String> { didSet { d.set(Array(expanded), forKey: "expandedAreas") } }
    @Published var memoHeight: Double { didSet { d.set(memoHeight, forKey: "memoHeight") } }
    @Published var terminalHeight: Double { didSet { d.set(terminalHeight, forKey: "terminalHeight") } }
    /// Language used for new memo blocks created with ⌘↩ (MemoLang.rawValue)
    @Published var memoDefaultLang: String { didSet { d.set(memoDefaultLang, forKey: "memoDefaultLang") } }
    /// UI language (AppLanguage.rawValue: system / ko / en)
    @Published var language: String {
        didSet {
            d.set(language, forKey: "appLanguage")
            L10n.selected = AppLanguage(rawValue: language) ?? .system
        }
    }

    /// Color theme (AppTheme.rawValue: system / dark / light)
    @Published var theme: String { didSet { d.set(theme, forKey: "theme") } }

    var opacity: Double { didSet { d.set(opacity, forKey: "panelOpacity") } }
    var clickThrough: Bool { didSet { d.set(clickThrough, forKey: "clickThrough") } }
    /// Keep the panel above other windows (off = a normal window that others can cover)
    var pinned: Bool { didSet { d.set(pinned, forKey: "pinned") } }
    var interval: Double { didSet { d.set(interval, forKey: "interval") } }

    init() {
        // New installs follow the system; existing users keep the dark look they had.
        // Checked before register(defaults:) so object(forKey:) sees only stored values.
        let existingKeys = ["panelScale", "panelOpacity", "clickThrough", "interval", "collapsedSections",
                            "hiddenSections", "expandedAreas", "memoHeight", "terminalHeight", "memoDefaultLang",
                            "appLanguage", "frameW"]
        let d = self.d
        if !Demo.isOn, d.object(forKey: "theme") == nil, existingKeys.contains(where: { d.object(forKey: $0) != nil }) {
            d.set(AppTheme.dark.rawValue, forKey: "theme")
        }
        d.register(defaults: [
            "panelScale": 1.0,
            "panelOpacity": 1.0,
            "clickThrough": false,
            "pinned": true,
            "interval": 1.0,
            "memoHeight": 160.0,
            "terminalHeight": 200.0,
            "memoDefaultLang": "markdown",
            "appLanguage": AppLanguage.system.rawValue,
            "theme": AppTheme.system.rawValue,
        ])
        scale = d.double(forKey: "panelScale")
        opacity = d.double(forKey: "panelOpacity")
        clickThrough = d.bool(forKey: "clickThrough")
        pinned = d.bool(forKey: "pinned")
        interval = d.double(forKey: "interval")
        collapsed = Set(d.stringArray(forKey: "collapsedSections") ?? [])
        hidden = Set(d.stringArray(forKey: "hiddenSections") ?? [])
        expanded = Set(d.stringArray(forKey: "expandedAreas") ?? [])
        memoHeight = d.double(forKey: "memoHeight")
        terminalHeight = d.double(forKey: "terminalHeight")
        memoDefaultLang = d.string(forKey: "memoDefaultLang") ?? "markdown"
        language = Demo.screenshotLanguage?.rawValue ?? d.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue
        theme = Demo.screenshotTheme?.rawValue ?? d.string(forKey: "theme") ?? AppTheme.system.rawValue
        L10n.selected = AppLanguage(rawValue: language) ?? .system
    }

    /// Panel frame after the user moved or resized it (nil = default position)
    var frame: NSRect? {
        get {
            guard d.object(forKey: "frameW") != nil else { return nil }
            return NSRect(x: d.double(forKey: "frameX"), y: d.double(forKey: "frameY"),
                          width: d.double(forKey: "frameW"), height: d.double(forKey: "frameH"))
        }
        set {
            if let f = newValue {
                d.set(f.origin.x, forKey: "frameX"); d.set(f.origin.y, forKey: "frameY")
                d.set(f.width, forKey: "frameW"); d.set(f.height, forKey: "frameH")
            } else {
                for key in ["frameX", "frameY", "frameW", "frameH"] { d.removeObject(forKey: key) }
            }
        }
    }

    func toggleCollapsed(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    func toggleExpanded(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    func toggleHidden(_ id: String) {
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
    }
}
