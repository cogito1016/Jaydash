import SwiftUI
import AppKit
import Combine

// MARK: - Blocks (Heynote style)
//
// memo.md is human-readable plain text; blocks are separated by one-line delimiters:
//
//   ∞∞∞markdown
//   # Title
//   ∞∞∞python
//   print("hi")
//
// An old memo.md without delimiters is read as a single markdown block.

enum MemoLang: String, CaseIterable, Identifiable {
    case text, markdown, python, sql, javascript

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "Text"
        case .markdown: return "Markdown"
        case .python: return "Python"
        case .sql: return "SQL"
        case .javascript: return "JavaScript"
        }
    }

    init(token: String) {
        switch token.lowercased() {
        case "markdown", "md": self = .markdown
        case "python", "py": self = .python
        case "sql": self = .sql
        case "javascript", "js", "typescript", "ts": self = .javascript
        default: self = .text
        }
    }

    var header: String { "∞∞∞\(rawValue)" }
    var indentUnit: String { self == .python ? "    " : "  " }
}

struct MemoBlock {
    let index: Int
    let lang: MemoLang
    /// The delimiter line (including its trailing \n). Length 0 for the first block of the old delimiter-less format
    let header: NSRange
    let content: NSRange
    /// Range that can't be edited directly: the \n separating it from the previous block + the delimiter line
    let protected: NSRange
}

enum MemoDoc {
    static let headerRE = try? NSRegularExpression(pattern: #"^∞∞∞([A-Za-z0-9_+#-]*)[ \t]*$"#,
                                                   options: [.anchorsMatchLines])

    static func hasHeader(_ text: String) -> Bool { text.hasPrefix("∞∞∞") }

    static func parse(_ ns: NSString) -> [MemoBlock] {
        let full = NSRange(location: 0, length: ns.length)
        let matches = headerRE?.matches(in: ns as String, range: full) ?? []
        let heads: [(range: NSRange, lang: MemoLang)] = matches.map { m in
            var end = NSMaxRange(m.range)
            if end < ns.length && ns.character(at: end) == 10 { end += 1 }
            return (NSRange(location: m.range.location, length: end - m.range.location),
                    MemoLang(token: ns.substring(with: m.range(at: 1))))
        }

        var out: [MemoBlock] = []
        if heads.first.map({ $0.range.location > 0 }) ?? true {
            let end = heads.first.map { max(0, $0.range.location - 1) } ?? ns.length
            out.append(MemoBlock(index: 0, lang: .markdown, header: NSRange(location: 0, length: 0),
                                 content: NSRange(location: 0, length: end),
                                 protected: NSRange(location: 0, length: 0)))
        }
        for (i, h) in heads.enumerated() {
            let cs = NSMaxRange(h.range)
            let ce = i + 1 < heads.count ? max(cs, heads[i + 1].range.location - 1) : ns.length
            var ps = h.range.location
            if ps > 0 {
                let prevEnd = out.last.map { NSMaxRange($0.header) } ?? 0
                if ns.character(at: ps - 1) == 10 && ps - 1 >= prevEnd { ps -= 1 }
            }
            out.append(MemoBlock(index: out.count, lang: h.lang, header: h.range,
                                 content: NSRange(location: cs, length: ce - cs),
                                 protected: NSRange(location: ps, length: NSMaxRange(h.range) - ps)))
        }
        return out
    }

    /// The block containing a cursor position (the block below if on a delimiter line)
    static func block(at loc: Int, in blocks: [MemoBlock]) -> MemoBlock? {
        blocks.last { $0.header.location <= loc } ?? blocks.first
    }
}

// MARK: - Store (autosaves to file)

/// Memo contents are saved to ~/Library/Application Support/Jaydash/memo.md
final class MemoStore: ObservableObject {
    static let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("Jaydash", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("memo.md")
    }()

    /// Starter content for a new memo, in the current UI language
    static var welcome: String {
        """
        ∞∞∞markdown
        \(S.memoWelcome)
        ∞∞∞python
        def hello(name):
            \(S.memoWelcomePython)
        ∞∞∞sql
        SELECT id, name FROM users WHERE active = 1;

        """
    }

    @Published private(set) var charCount = 0
    @Published private(set) var blockCount = 1
    @Published var currentLang: MemoLang = .markdown
    private(set) var text: String
    private var dirty = false
    private var pending: DispatchWorkItem?
    weak var textView: BlockTextView?

    init() {
        if Demo.isOn {
            text = Demo.memo // in memory only, never saved
        } else if let saved = try? String(contentsOf: MemoStore.fileURL, encoding: .utf8) {
            // Old memo without block delimiters → becomes one markdown block (new format from the next save)
            text = MemoDoc.hasHeader(saved) ? saved : MemoLang.markdown.header + "\n" + saved
        } else {
            text = MemoStore.welcome
        }
        recount()
    }

    func update(_ newText: String) {
        text = newText
        recount()
        dirty = true
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func recount() {
        let blocks = MemoDoc.parse(text as NSString)
        charCount = blocks.reduce(0) { $0 + $1.content.length }
        blockCount = blocks.count
    }

    func flush() {
        guard dirty, !Demo.isOn else { return }
        dirty = false
        try? text.write(to: MemoStore.fileURL, atomically: true, encoding: .utf8)
    }

    func setCurrentLanguage(_ lang: MemoLang) {
        textView?.setCurrentBlockLanguage(lang)
    }

    func revealInFinder() {
        guard !Demo.isOn else { return }
        flush()
        if !FileManager.default.fileExists(atPath: MemoStore.fileURL.path) {
            try? text.write(to: MemoStore.fileURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([MemoStore.fileURL])
    }
}

// MARK: - Panel view

struct MemoPanel: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var store: MemoStore
    @ObservedObject var prefs: Prefs
    @State private var dragStartHeight: Double?

    var body: some View {
        let collapsed = prefs.collapsed.contains("memo")

        VStack(alignment: .leading, spacing: 7 * k) {
            HStack(spacing: 6 * k) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { prefs.toggleCollapsed("memo") }
                } label: {
                    HStack(spacing: 6 * k) {
                        Image(systemName: "note.text")
                            .font(.system(size: 10.5 * k, weight: .semibold))
                            .foregroundColor(Palette.text2)
                            .frame(width: 14 * k)
                        Text(S.memo)
                            .font(.ui(12 * k, .semibold))
                            .foregroundColor(Palette.text1)
                            .lineLimit(1)
                            .fixedSize()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8 * k, weight: .bold))
                            .foregroundColor(Palette.text3)
                            .rotationEffect(.degrees(collapsed ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Language of the block under the cursor
                langMenu(title: store.currentLang.title, selected: store.currentLang,
                         help: S.changeBlockLanguage) { store.setCurrentLanguage($0) }

                Spacer(minLength: 0)

                // Default language for new blocks created with ⌘↩
                let def = MemoLang(token: prefs.memoDefaultLang)
                langMenu(title: S.defaultLanguage(def.title), selected: def,
                         help: S.defaultLanguageHelp) { prefs.memoDefaultLang = $0.rawValue }

                IconButton(symbol: "folder", help: S.showMemoFile(blocks: store.blockCount, chars: store.charCount)) {
                    store.revealInFinder()
                }
            }
            .padding(.horizontal, 4 * k)

            if !collapsed {
                MemoEditor(store: store, prefs: prefs, fontSize: 11.5 * k)
                    .frame(height: CGFloat(prefs.memoHeight) * k)
                    .background(RoundedRectangle(cornerRadius: 8 * k, style: .continuous).fill(Palette.editorBG))
                    .overlay(RoundedRectangle(cornerRadius: 8 * k, style: .continuous)
                        .strokeBorder(Palette.cardStroke, lineWidth: 0.5))
                    .clipShape(RoundedRectangle(cornerRadius: 8 * k, style: .continuous))

                // Memo height handle
                Capsule()
                    .fill(Palette.handle)
                    .frame(width: 30 * k, height: 3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 8 * k)
                    .contentShape(Rectangle())
                    .help(S.dragMemoHeight)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { v in
                                let start = dragStartHeight ?? prefs.memoHeight
                                if dragStartHeight == nil { dragStartHeight = start }
                                prefs.memoHeight = min(700, max(60, start + Double(v.translation.height / k)))
                            }
                            .onEnded { _ in dragStartHeight = nil }
                    )
            }
        }
    }

    @ViewBuilder
    private func langMenu(title: String, selected: MemoLang, help: String,
                          pick: @escaping (MemoLang) -> Void) -> some View {
        if Demo.isOn {
            // Plain label in demo mode: AppKit-backed menus don't render correctly in offscreen screenshots
            langLabel(title).fixedSize()
        } else {
            Menu {
            ForEach(MemoLang.allCases) { lang in
                Button {
                    pick(lang)
                } label: {
                    if lang == selected { Label(lang.title, systemImage: "checkmark") } else { Text(lang.title) }
                }
            }
        } label: {
            langLabel(title)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
        }
    }

    private func langLabel(_ title: String) -> some View {
        HStack(spacing: 3 * k) {
            Text(title)
                .font(.ui(9 * k, .bold))
            Image(systemName: "chevron.down")
                .font(.system(size: 6.5 * k, weight: .bold))
        }
        .foregroundColor(Palette.text3)
        .padding(.horizontal, 6 * k)
        .frame(height: 15 * k)
        .background(Capsule().fill(Palette.fill))
        .contentShape(Capsule())
    }
}

// MARK: - Editor (NSTextView)

struct MemoEditor: NSViewRepresentable {
    let store: MemoStore
    let prefs: Prefs
    let fontSize: CGFloat

    final class Coordinator: NSObject, NSTextViewDelegate {
        let store: MemoStore
        let highlighter = BlockHighlighter()
        var storage: NSTextStorage?

        init(store: MemoStore) { self.store = store }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? BlockTextView else { return }
            store.update(tv.string)
            // Don't restyle while an input method is composing (markedText, e.g. Korean); highlight after composition ends
            if !tv.hasMarkedText(), let storage = tv.textStorage {
                highlighter.highlight(storage)
                tv.typingAttributes = highlighter.baseAttributes
            }
            syncLang(tv)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? BlockTextView else { return }
            syncLang(tv)
        }

        private func syncLang(_ tv: BlockTextView) {
            let lang = tv.currentBlock?.lang ?? .markdown
            if store.currentLang != lang { store.currentLang = lang }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1 setup (highlighting is applied directly to NSTextStorage)
        let storage = NSTextStorage(string: store.text)
        let layout = BlockLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = BlockTextView(frame: .zero, textContainer: container)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.insertionPointColor = .themed(dark: NSColor(white: 0.95, alpha: 1), light: NSColor(white: 0.1, alpha: 1))
        tv.selectedTextAttributes = [.backgroundColor: NSColor.themed(dark: .rgb(0.42, 0.66, 1, 0.35),
                                                                      light: .rgb(0.13, 0.42, 0.90, 0.22))]
        let prefs = self.prefs
        tv.defaultLang = { MemoLang(token: prefs.memoDefaultLang) }
        tv.delegate = context.coordinator
        store.textView = tv

        context.coordinator.storage = storage
        context.coordinator.highlighter.fontSize = fontSize
        context.coordinator.highlighter.highlight(storage)
        tv.typingAttributes = context.coordinator.highlighter.baseAttributes
        // Move the cursor to the start of the first block's content (never onto a delimiter line)
        if let first = MemoDoc.parse(storage.string as NSString).first {
            tv.setSelectedRange(NSRange(location: first.content.location, length: 0))
        }

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let h = context.coordinator.highlighter
        if h.fontSize != fontSize, let storage = context.coordinator.storage {
            h.fontSize = fontSize
            h.highlight(storage)
            (scroll.documentView as? NSTextView)?.typingAttributes = h.baseAttributes
        }
    }
}

/// Delimiter protection, ⌘↩ block split, ⌘⇧↩ checkbox toggle, list continuation and indentation
final class BlockTextView: NSTextView {
    private static let listRegex = try? NSRegularExpression(pattern: #"^([ \t]*)([-*+] \[[ xX]\] |[-*+] |\d+\. )"#)
    private static let checkboxRegex = try? NSRegularExpression(pattern: #"^[ \t]*[-*+] (\[[ xX]\])"#)

    var defaultLang: () -> MemoLang = { .markdown }
    /// Edits made by this code itself skip the protection rules
    private var bypass = false

    var blocks: [MemoBlock] { MemoDoc.parse(string as NSString) }
    var currentBlock: MemoBlock? { MemoDoc.block(at: selectedRange().location, in: blocks) }

    // MARK: Programmatic edits (with undo registration)

    private func perform(_ range: NSRange, _ replacement: String, caret: Int? = nil) {
        bypass = true
        defer { bypass = false }
        guard super.shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: caret ?? range.location + (replacement as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    // MARK: Delimiter protection

    /// If the cursor lands inside a delimiter line, push it into the block above/below
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var ranges = ranges
        if !bypass, !hasMarkedText(), ranges.count == 1, let r = ranges.first?.rangeValue, r.length == 0 {
            let old = selectedRange().location
            if let b = blocks.first(where: { $0.header.length > 0 && r.location >= $0.header.location
                && r.location < NSMaxRange($0.header) }) {
                let movingUp = r.location < old && b.protected.location < b.header.location
                let target = movingUp ? b.protected.location : NSMaxRange(b.header)
                ranges = [NSValue(range: NSRange(location: target, length: 0))]
            }
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    }

    /// Adjust the range and reapply so a delimiter can't be partially deleted or typed into
    override func shouldChangeText(in affected: NSRange, replacementString s: String?) -> Bool {
        guard !bypass, let s, !hasMarkedText() else {
            return super.shouldChangeText(in: affected, replacementString: s)
        }
        let ns = string as NSString
        let blocks = self.blocks
        var range = affected
        var replacement = s

        for b in blocks where b.protected.length > 0 {
            let p = b.protected
            if range.length == 0 {
                // Typing inside a delimiter line → move it to the start of the block content
                if range.location > p.location && range.location < NSMaxRange(p) {
                    range = NSRange(location: NSMaxRange(p), length: 0)
                }
                continue
            }
            guard NSIntersectionRange(range, p).length > 0 else { continue }
            let insideOnly = range.location >= p.location && NSMaxRange(range) <= NSMaxRange(p)
            if insideOnly && s.isEmpty {
                // ⌫ at block start / ⌦ at block end → merge with the block above (the first block has nothing to merge into)
                if p.location == 0 { NSSound.beep(); return false }
                let keepNewline = ns.character(at: p.location) == 10
                perform(p, keepNewline ? "\n" : "", caret: p.location)
                return false
            }
            range = NSUnionRange(range, p)
        }

        // If the leading delimiter gets deleted (e.g. ⌘A then typing/pasting), restore it with the same language
        if range.location == 0, range.length > 0, let first = blocks.first, first.header.length > 0,
           !MemoDoc.hasHeader(replacement) {
            replacement = first.lang.header + "\n" + replacement
        }

        if range == affected && replacement == s {
            return super.shouldChangeText(in: affected, replacementString: s)
        }
        perform(range, replacement)
        return false
    }

    // MARK: Key input

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn && flags.contains(.command) && !hasMarkedText() {
            if flags.contains(.shift) {
                toggleCheckbox()      // ⌘⇧↩ : toggle checkbox
            } else {
                splitBlock()          // ⌘↩ : new block
            }
            return
        }
        super.keyDown(with: event)
    }

    /// Split the block at the cursor. Content after the cursor moves to a new block (default language)
    func splitBlock() {
        let ns = string as NSString
        let at = NSMaxRange(selectedRange())
        let insert = "\n" + defaultLang().header + "\n"
        // Splitting at a line end/start lets the delimiter replace that newline → no blank line, and merging restores the original
        if let b = currentBlock, at < NSMaxRange(b.content), ns.character(at: at) == 10 {
            perform(NSRange(location: at, length: 1), insert)
        } else if let b = currentBlock, at > b.content.location, ns.character(at: at - 1) == 10 {
            perform(NSRange(location: at - 1, length: 1), insert)
        } else {
            perform(NSRange(location: at, length: 0), insert)
        }
        // Right after splitting, show a menu to pick the new block's language (Esc keeps the default)
        if let b = currentBlock { showLanguageMenu(for: b) }
    }

    // MARK: Language menu

    private var menuTarget: Int?

    /// Show the language menu below a block delimiter. Keys 1–5 or the first letter also select
    func showLanguageMenu(for block: MemoBlock) {
        guard block.header.length > 0, let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = NSMenuItem(title: S.blockLanguage, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        var current: NSMenuItem?
        for (i, lang) in MemoLang.allCases.enumerated() {
            let item = NSMenuItem(title: lang.title, action: #selector(pickLanguage(_:)), keyEquivalent: "\(i + 1)")
            item.keyEquivalentModifierMask = []
            item.target = self
            item.representedObject = lang.rawValue
            item.state = lang == block.lang ? .on : .off
            if lang == block.lang { current = item }
            menu.addItem(item)
        }
        menuTarget = block.header.location
        let glyphs = lm.glyphRange(forCharacterRange: block.header, actualCharacterRange: nil)
        let rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
        let origin = NSPoint(x: rect.minX + textContainerOrigin.x, y: rect.maxY + textContainerOrigin.y + 2)
        menu.popUp(positioning: current, at: origin, in: self)
        menuTarget = nil
    }

    @objc private func pickLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let lang = MemoLang(rawValue: raw),
              let loc = menuTarget, let b = blocks.first(where: { $0.header.location == loc }) else { return }
        setLanguage(of: b, to: lang)
    }

    func setCurrentBlockLanguage(_ lang: MemoLang) {
        guard let b = currentBlock else { return }
        setLanguage(of: b, to: lang)
        window?.makeFirstResponder(self)
    }

    /// Replace only the delimiter line and keep the cursor where it is
    func setLanguage(of b: MemoBlock, to lang: MemoLang) {
        guard b.lang != lang || b.header.length == 0 else { return }
        let caret = selectedRange()
        if b.header.length == 0 {
            // First block of the old delimiter-less format
            perform(NSRange(location: 0, length: 0), lang.header + "\n")
            setSelectedRange(NSRange(location: caret.location + (lang.header as NSString).length + 1, length: caret.length))
            return
        }
        var lineEnd = NSMaxRange(b.header)
        if lineEnd > b.header.location, (string as NSString).character(at: lineEnd - 1) == 10 { lineEnd -= 1 }
        let lineRange = NSRange(location: b.header.location, length: lineEnd - b.header.location)
        let delta = (lang.header as NSString).length - lineRange.length
        perform(lineRange, lang.header)
        let loc = caret.location > b.header.location ? caret.location + delta : caret.location
        setSelectedRange(NSRange(location: max(0, loc), length: caret.length))
    }

    override func insertNewline(_ sender: Any?) {
        guard let block = currentBlock else { super.insertNewline(sender); return }
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let lineStart = max(lineRange.location, block.content.location)
        let before = ns.substring(with: NSRange(location: lineStart, length: sel.location - lineStart))

        switch block.lang {
        case .markdown:
            continueList(sender)
        case .text:
            super.insertNewline(sender)
        case .python, .sql, .javascript:
            // Keep indentation; one more level after ':' in python and after '{' '(' '[' in js
            let indent = String(before.prefix { $0 == " " || $0 == "\t" })
            let trimmed = before.trimmingCharacters(in: .whitespaces)
            var extra = ""
            if block.lang == .python && trimmed.hasSuffix(":") { extra = block.lang.indentUnit }
            if block.lang == .javascript, let last = trimmed.last, "{([".contains(last) { extra = block.lang.indentUnit }
            insertText("\n" + indent + extra, replacementRange: sel)
        }
    }

    private func continueList(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        var line = ns.substring(with: lineRange)
        if line.hasSuffix("\n") { line.removeLast() }
        let lineNS = line as NSString

        guard let re = Self.listRegex,
              let m = re.firstMatch(in: line, range: NSRange(location: 0, length: lineNS.length)) else {
            super.insertNewline(sender)
            return
        }

        let indent = lineNS.substring(with: m.range(at: 1))
        let marker = lineNS.substring(with: m.range(at: 2))
        let content = lineNS.substring(from: m.range.location + m.range.length)

        // Enter on an empty list item → end the list
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            let markerRange = NSRange(location: lineRange.location, length: m.range.length)
            if shouldChangeText(in: markerRange, replacementString: "") {
                replaceCharacters(in: markerRange, with: "")
                didChangeText()
            }
            return
        }

        var next = marker
        if marker.contains("[") {
            next = marker.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]")
        } else if marker.hasSuffix(". "), let n = Int(marker.dropLast(2)) {
            next = "\(n + 1). "
        }
        insertText("\n" + indent + next, replacementRange: sel)
    }

    override func insertTab(_ sender: Any?) {
        insertText(currentBlock?.lang.indentUnit ?? "  ", replacementRange: selectedRange())
    }

    // MARK: Checkboxes

    /// Without this, AppKit drops the first click while the panel isn't key, and mouseDown never runs
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Clicking [ ] / [x] in a markdown block toggles it
    override func mouseDown(with event: NSEvent) {
        // Same as the terminal: take key input on every click, while the other app stays active
        window?.makeKey()
        window?.makeFirstResponder(self)
        if let lm = layoutManager, let tc = textContainer, event.clickCount == 1,
           !event.modifierFlags.contains(.shift) {
            var p = convert(event.locationInWindow, from: nil)
            p.x -= textContainerOrigin.x
            p.y -= textContainerOrigin.y
            let glyph = lm.glyphIndex(for: p, in: tc)
            // Clicking anywhere on a delimiter line → that block's language menu
            let lineRect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let lineChar = lm.characterIndexForGlyph(at: glyph)
            if lineRect.contains(p), lineChar < (string as NSString).length,
               textStorage?.attribute(.memoHeader, at: lineChar, effectiveRange: nil) != nil,
               let b = blocks.first(where: { NSLocationInRange(lineChar, $0.header) }) {
                showLanguageMenu(for: b)
                return
            }
            let rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
            if rect.contains(p) {
                let idx = lm.characterIndexForGlyph(at: glyph)
                if let box = checkboxRange(containing: idx) {
                    toggleBox(box)
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }

    private func checkboxRange(containing idx: Int) -> NSRange? {
        let ns = string as NSString
        guard idx < ns.length, MemoDoc.block(at: idx, in: blocks)?.lang == .markdown else { return nil }
        let lineRange = ns.lineRange(for: NSRange(location: idx, length: 0))
        let line = ns.substring(with: lineRange)
        guard let m = Self.checkboxRegex?.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
        else { return nil }
        let box = NSRange(location: lineRange.location + m.range(at: 1).location, length: 3)
        return NSLocationInRange(idx, box) ? box : nil
    }

    private func toggleBox(_ box: NSRange) {
        let cur = (string as NSString).substring(with: box)
        let caret = selectedRange()
        perform(box, cur == "[ ]" ? "[x]" : "[ ]")
        setSelectedRange(caret)
    }

    private func toggleCheckbox() {
        guard let block = currentBlock, block.lang == .markdown || block.lang == .text else {
            NSSound.beep()
            return
        }
        let ns = string as NSString
        let caret = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: caret.location, length: 0))
        let line = ns.substring(with: lineRange) as NSString
        let open = line.range(of: "[ ]")
        let done = line.range(of: "[x]", options: .caseInsensitive)

        if open.location != NSNotFound && (done.location == NSNotFound || open.location < done.location) {
            perform(NSRange(location: lineRange.location + open.location, length: 3), "[x]")
            setSelectedRange(caret)
        } else if done.location != NSNotFound {
            perform(NSRange(location: lineRange.location + done.location, length: 3), "[ ]")
            setSelectedRange(caret)
        } else {
            let indentLength = line.range(of: #"^[ \t]*"#, options: .regularExpression).length
            let listPrefix = line.range(of: #"^[ \t]*[-*+] "#, options: .regularExpression)
            let insertAt: Int
            let insert: String
            if listPrefix.location != NSNotFound {
                insertAt = lineRange.location + listPrefix.length
                insert = "[ ] "
            } else {
                insertAt = lineRange.location + indentLength
                insert = "- [ ] "
            }
            perform(NSRange(location: insertAt, length: 0), insert,
                    caret: caret.location >= insertAt ? caret.location + (insert as NSString).length : caret.location)
        }
    }
}

// MARK: - Drawing block delimiters and backgrounds

extension NSAttributedString.Key {
    static let memoHeader = NSAttributedString.Key("memoHeader")
    static let memoBlockIndex = NSAttributedString.Key("memoBlockIndex")
}

final class BlockLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        if let ts = textStorage, ts.length > 0 {
            enumerateLineFragments(forGlyphRange: glyphsToShow) { rect, used, _, glyphRange, _ in
                let ci = self.characterIndexForGlyph(at: glyphRange.location)
                guard ci < ts.length else { return }
                if ts.attribute(.memoHeader, at: ci, effectiveRange: nil) != nil {
                    // Delimiter: a thin line after the language name
                    let y = (origin.y + rect.midY).rounded() + 0.5
                    let path = NSBezierPath()
                    path.move(to: NSPoint(x: origin.x + used.maxX + 6, y: y))
                    path.line(to: NSPoint(x: origin.x + rect.maxX - 2, y: y))
                    path.lineWidth = 1
                    NSColor.themed(dark: NSColor(white: 1, alpha: 0.13), light: NSColor(white: 0, alpha: 0.12)).setStroke()
                    path.stroke()
                } else if let idx = ts.attribute(.memoBlockIndex, at: ci, effectiveRange: nil) as? Int, idx % 2 == 1 {
                    // Odd-numbered blocks get a slightly lighter background so block boundaries are visible
                    NSColor.themed(dark: NSColor(white: 1, alpha: 0.035), light: NSColor(white: 0, alpha: 0.03)).setFill()
                    NSRect(x: origin.x + rect.minX, y: origin.y + rect.minY,
                           width: rect.width, height: rect.height).fill()
                }
            }
        }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }
}

// MARK: - Highlighting

final class BlockHighlighter: NSObject {
    var fontSize: CGFloat = 12

    fileprivate static func re(_ pattern: String, _ extra: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: NSRegularExpression.Options.anchorsMatchLines.union(extra))
    }

    // markdown
    private static let heading = re(#"^(#{1,6})[ \t]+.*$"#)
    private static let bold = re(#"\*\*[^*\n]+\*\*|__[^_\n]+__"#)
    private static let italic = re(#"(?<![*\w])\*[^*\n]+\*(?![*\w])|(?<![_\w])_[^_\n]+_(?![_\w])"#)
    private static let strike = re(#"~~[^~\n]+~~"#)
    private static let code = re(#"`[^`\n]+`"#)
    private static let fence = re(#"^```[^\n]*\n(?:.*\n)*?```[ \t]*$"#)
    private static let listMarker = re(#"^[ \t]*(?:[-*+]|\d+\.)(?=[ \t])"#)
    private static let todoBox = re(#"^[ \t]*[-*+] (\[ \])"#)
    private static let doneLine = re(#"^[ \t]*[-*+] (\[[xX]\]) (.*)$"#)
    private static let quote = re(#"^>.*$"#)
    private static let link = re(#"\[[^\]\n]+\]\([^)\n]+\)|https?://[^\s)>]+"#)
    private static let rule = re(#"^(?:-{3,}|\*{3,}|_{3,})[ \t]*$"#)

    // Each color has a dark and a light variant and resolves when the text is drawn
    private let textColor = NSColor.themed(dark: NSColor(white: 0.87, alpha: 1), light: NSColor(white: 0.13, alpha: 1))
    private let strongColor = NSColor.themed(dark: .white, light: .black)
    private let dimColor = NSColor.themed(dark: NSColor(white: 1, alpha: 0.35), light: NSColor(white: 0, alpha: 0.38))
    private let faintColor = NSColor.themed(dark: NSColor(white: 1, alpha: 0.18), light: NSColor(white: 0, alpha: 0.20))
    private let quoteColor = NSColor.themed(dark: NSColor(white: 1, alpha: 0.6), light: NSColor(white: 0, alpha: 0.55))
    private let accent = NSPalette.accent
    private let accentDim = NSColor.themed(dark: .rgb(0.42, 0.66, 1.0, 0.72), light: .rgb(0.13, 0.42, 0.90, 0.72))
    private let codeColor = NSColor.themed(dark: .rgb(1.0, 0.74, 0.48), light: .rgb(0.72, 0.36, 0.04))
    private let codeBG = NSColor.themed(dark: NSColor(white: 1, alpha: 0.07), light: NSColor(white: 0, alpha: 0.05))
    private let okColor = NSPalette.ok
    private let warnColor = NSPalette.warn
    // code
    private let keywordColor = NSColor.themed(dark: .rgb(0.80, 0.58, 1.0), light: .rgb(0.55, 0.25, 0.80))
    private let stringColor = NSColor.themed(dark: .rgb(0.62, 0.86, 0.50), light: .rgb(0.20, 0.50, 0.12))
    private let commentColor = NSColor.themed(dark: NSColor(white: 1, alpha: 0.38), light: NSColor(white: 0, alpha: 0.42))
    private let builtinColor = NSColor.themed(dark: .rgb(0.40, 0.85, 0.85), light: .rgb(0.00, 0.47, 0.52))

    var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular), .foregroundColor: textColor]
    }

    /// Called after each edit (when not composing), on first load, and when the font size changes
    func highlight(_ ts: NSTextStorage) {
        ts.beginEditing()
        let text = ts.string
        let full = NSRange(location: 0, length: (text as NSString).length)
        ts.setAttributes(baseAttributes, range: full)
        for b in MemoDoc.parse(text as NSString) {
            styleHeader(ts, b)
            let bgRange = NSRange(location: b.content.location,
                                  length: min(full.length, NSMaxRange(b.content) + 1) - b.content.location)
            if bgRange.length > 0 { ts.addAttribute(.memoBlockIndex, value: b.index, range: bgRange) }
            guard b.content.length > 0 else { continue }
            switch b.lang {
            case .text: break
            case .markdown: markdown(ts, text, b.content)
            case .python, .sql, .javascript: codeHighlight(ts, text, b.content, CodeGrammar.for(b.lang))
            }
        }
        ts.endEditing()
    }

    private func styleHeader(_ ts: NSTextStorage, _ b: MemoBlock) {
        guard b.header.length > 0 else { return }
        let para = NSMutableParagraphStyle()
        para.paragraphSpacingBefore = 3
        para.paragraphSpacing = 2
        ts.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: fontSize * 0.78, weight: .semibold),
                          .foregroundColor: accentDim,
                          .paragraphStyle: para,
                          .memoHeader: b.lang.rawValue], range: b.header)
        ts.addAttribute(.foregroundColor, value: faintColor,
                        range: NSRange(location: b.header.location, length: min(3, b.header.length)))
    }

    private func codeHighlight(_ ts: NSTextStorage, _ text: String, _ range: NSRange, _ g: CodeGrammar) {
        func each(_ re: NSRegularExpression?, _ body: (NSTextCheckingResult) -> Void) {
            re?.enumerateMatches(in: text, range: range) { m, _, _ in if let m { body(m) } }
        }
        let boldFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
        each(g.number) { ts.addAttribute(.foregroundColor, value: codeColor, range: $0.range) }
        each(g.function) { ts.addAttribute(.foregroundColor, value: accent, range: $0.range(at: 1)) }
        each(g.builtin) { ts.addAttribute(.foregroundColor, value: builtinColor, range: $0.range) }
        each(g.keyword) { ts.addAttributes([.foregroundColor: keywordColor, .font: boldFont], range: $0.range) }
        each(g.decorator) { ts.addAttribute(.foregroundColor, value: warnColor, range: $0.range) }
        // Strings and comments are scanned in one pass from the start, so e.g. a "#" inside a string is handled correctly
        let base = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let italic = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
        each(g.stringsAndComments) { m in
            if m.range(at: 1).location != NSNotFound {
                ts.addAttributes([.foregroundColor: commentColor, .font: italic], range: m.range)
            } else {
                ts.addAttributes([.foregroundColor: stringColor, .font: base], range: m.range)
            }
        }
    }

    private func markdown(_ ts: NSTextStorage, _ text: String, _ range: NSRange) {
        let base = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        let italicFont = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)

        func matches(_ re: NSRegularExpression?) -> [NSTextCheckingResult] {
            re?.matches(in: text, range: range) ?? []
        }

        for m in matches(Self.heading) {
            let level = m.range(at: 1).length
            let size = fontSize + CGFloat(max(0, 4 - level)) * 1.5
            ts.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: size, weight: .bold),
                              .foregroundColor: strongColor], range: m.range)
            ts.addAttribute(.foregroundColor, value: accentDim, range: m.range(at: 1))
        }
        for m in matches(Self.bold) {
            ts.addAttributes([.font: boldFont, .foregroundColor: strongColor], range: m.range)
        }
        for m in matches(Self.italic) {
            ts.addAttribute(.font, value: italicFont, range: m.range)
        }
        for m in matches(Self.strike) {
            ts.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: dimColor],
                             range: m.range)
        }
        for m in matches(Self.listMarker) {
            ts.addAttribute(.foregroundColor, value: accent, range: m.range)
        }
        for m in matches(Self.todoBox) {
            ts.addAttribute(.foregroundColor, value: warnColor, range: m.range(at: 1))
        }
        for m in matches(Self.doneLine) {
            ts.addAttribute(.foregroundColor, value: okColor, range: m.range(at: 1))
            ts.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: dimColor],
                             range: m.range(at: 2))
        }
        for m in matches(Self.quote) {
            ts.addAttributes([.foregroundColor: quoteColor, .font: italicFont], range: m.range)
        }
        for m in matches(Self.link) {
            ts.addAttributes([.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue],
                             range: m.range)
        }
        for m in matches(Self.rule) {
            ts.addAttribute(.foregroundColor, value: dimColor, range: m.range)
        }
        for m in matches(Self.code) {
            ts.addAttributes([.font: base, .foregroundColor: codeColor, .backgroundColor: codeBG], range: m.range)
        }
        for m in matches(Self.fence) {
            ts.addAttributes([.font: base, .foregroundColor: codeColor, .backgroundColor: codeBG], range: m.range)
        }
    }
}

/// Per-language regexes (simple token-level highlighting)
struct CodeGrammar {
    let keyword: NSRegularExpression?
    let builtin: NSRegularExpression?
    let number: NSRegularExpression?
    let function: NSRegularExpression?
    let decorator: NSRegularExpression?
    /// Group 1 = comment, otherwise = string
    let stringsAndComments: NSRegularExpression?

    private static func words(_ list: String, caseInsensitive: Bool = false) -> NSRegularExpression? {
        let alts = list.split(separator: " ").joined(separator: "|")
        return BlockHighlighter.re(#"\b(?:"# + alts + #")\b"#, caseInsensitive ? [.caseInsensitive] : [])
    }

    private static let number = BlockHighlighter.re(#"\b(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\b"#)
    private static let function = BlockHighlighter.re(#"\b([A-Za-z_][A-Za-z0-9_]*)(?=\s*\()"#)

    static let python = CodeGrammar(
        keyword: words("False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case"),
        builtin: words("print len range enumerate zip map filter sorted list dict set tuple str int float bool open isinstance type super self cls sum min max any all abs round"),
        number: number, function: function,
        decorator: BlockHighlighter.re(#"^[ \t]*@[A-Za-z_][\w.]*"#),
        stringsAndComments: BlockHighlighter.re(
            #"(#[^\n]*)|[rbfuRBFU]{0,2}(?:"""[\s\S]*?"""|'''[\s\S]*?'''|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')"#))

    static let sql = CodeGrammar(
        keyword: words("select from where and or not in is null like ilike between exists join inner left right full outer cross on using as group by order having limit offset union all distinct insert into values update set delete create alter drop table index view database schema primary key foreign references unique default check constraint if case when then else end asc desc with recursive returning begin commit rollback transaction grant revoke truncate explain analyze over partition window cascade auto_increment", caseInsensitive: true),
        builtin: words("count sum avg min max coalesce nullif cast concat substring lower upper trim length now current_date current_timestamp date_format ifnull round row_number rank dense_rank int integer bigint smallint varchar char text boolean bool date datetime timestamp decimal numeric float double json jsonb true false", caseInsensitive: true),
        number: number, function: nil, decorator: nil,
        stringsAndComments: BlockHighlighter.re(#"(--[^\n]*|/\*[\s\S]*?\*/|#[^\n]*)|'(?:''|\\.|[^'\\])*'|"(?:""|[^"])*"|`[^`\n]*`"#))

    static let javascript = CodeGrammar(
        keyword: words("async await break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while yield true false null undefined interface type enum implements readonly"),
        builtin: words("console window document JSON Math Object Array String Number Boolean Promise Map Set Date RegExp Error fetch require module process"),
        number: number, function: function, decorator: BlockHighlighter.re(#"@[A-Za-z_][\w.]*"#),
        stringsAndComments: BlockHighlighter.re(#"(//[^\n]*|/\*[\s\S]*?\*/)|`(?:\\[\s\S]|[^`\\])*`|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'"#))

    static func `for`(_ lang: MemoLang) -> CodeGrammar {
        switch lang {
        case .sql: return sql
        case .javascript: return javascript
        default: return python
        }
    }
}
