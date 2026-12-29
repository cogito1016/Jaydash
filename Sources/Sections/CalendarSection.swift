import SwiftUI
import AppKit
import EventKit
import Combine

final class CalendarSection: PanelSection {
    let id = "calendar"
    var title: String { S.schedule }
    let symbol = "calendar"
    let model = CalendarModel()

    func makeView() -> AnyView { AnyView(CalendarView(model: model)) }
    func makeAccessory() -> AnyView? { AnyView(CalendarAccessory(model: model)) }
}

// MARK: - Model

final class CalendarModel: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    struct Item: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let color: Color
        let location: String?
        let joinURL: URL?
    }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var items: [Item] = []
    @Published private(set) var now = Date()
    /// Calendars the user turned off (newly added calendars are shown by default)
    @Published private(set) var hiddenCalendarIDs: Set<String>

    // Month view (nil = default view)
    @Published private(set) var displayedMonth: Date?
    @Published var selectedDay: Date = Calendar.current.startOfDay(for: Date())
    /// Events per day shown in the month grid (6 weeks). Key = midnight of that day
    @Published private(set) var monthItems: [Date: [Item]] = [:]

    /// False until the first fetch finishes, so the panel doesn't claim there are no events while still reading them
    @Published private(set) var loaded = false

    private let store = EKEventStore()
    /// EventKit fetches are synchronous and can be slow, so they never run on the main thread
    private let queue = DispatchQueue(label: "hud.calendar", qos: .userInitiated)
    private var fetching = false
    private var fetchAgain = false
    private var timer: Timer?
    private var lastRemoteRefresh = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private static let hiddenKey = "hiddenCalendarIDs"

    private var needsDefaultSelection: Bool

    override init() {
        let saved = Demo.defaults.stringArray(forKey: CalendarModel.hiddenKey)
        hiddenCalendarIDs = Set(saved ?? [])
        needsDefaultSelection = (saved == nil)
        super.init()
        let nc = NotificationCenter.default
        // Refresh immediately when calendar data changes (edits in other apps, account sync, etc.)
        observers.append(nc.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.reload()
        })
        // Recompute the today/tomorrow range after midnight or a clock/time zone change
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.restartTicker()
            })
        }
        // After wake from sleep the timer is late, so refresh now and realign it
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.restartTicker(refreshRemote: true)
        })
        checkAccess()
        restartTicker()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        timer?.invalidate()
    }

    /// Refresh at second 0 of every minute so countdowns and the "now/next meeting" switch flip exactly on the minute
    private func restartTicker(refreshRemote: Bool = false) {
        timer?.invalidate()
        if refreshRemote { lastRemoteRefresh = .distantPast }
        tick()
        let nextMinute = (floor(Date().timeIntervalSinceReferenceDate / 60) + 1) * 60 + 0.2
        let t = Timer(fire: Date(timeIntervalSinceReferenceDate: nextMinute), interval: 60, repeats: true) { [weak self] _ in
            self?.tick()
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        // Google/Exchange accounts sync on the OS's own schedule, so request a refresh every 5 minutes
        // (incoming changes trigger a reload via EKEventStoreChanged)
        if access == .granted, Date().timeIntervalSince(lastRemoteRefresh) > 300 {
            lastRemoteRefresh = Date()
            queue.async { [store] in store.refreshSourcesIfNecessary() }
        }
        reload()
    }

    func checkAccess() {
        if Demo.isOn {
            access = .granted
            reload()
            return
        }
        let st = EKEventStore.authorizationStatus(for: .event)
        if Self.isGranted(st) {
            access = .granted
            reload()
        } else if st == .notDetermined {
            request()
        } else {
            access = .denied
        }
    }

    private static func isGranted(_ st: EKAuthorizationStatus) -> Bool {
        if #available(macOS 14.0, *) {
            return st == .fullAccess || st == .authorized
        }
        return st == .authorized
    }

    private func request() {
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents { [weak self] granted, _ in
                DispatchQueue.main.async { self?.handleGrant(granted) }
            }
        } else {
            store.requestAccess(to: .event) { [weak self] granted, _ in
                DispatchQueue.main.async { self?.handleGrant(granted) }
            }
        }
    }

    private func handleGrant(_ granted: Bool) {
        access = granted ? .granted : .denied
        if granted { reload() }
    }

    func reload() {
        now = Date()
        guard access == .granted else { return }
        if Demo.isOn {
            let current = now
            items = Demo.events(now: current).filter { $0.allDay || $0.end > current }
            loaded = true
            if displayedMonth != nil { reloadMonth() }
            return
        }
        fetchEvents()
    }

    // MARK: Fetching (off the main thread)

    private struct Request {
        let now = Date()
        let hiddenIDs: Set<String>
        /// First run only: hide the Birthdays calendar by default
        let hideBirthdays: Bool
        /// Days of the month grid; nil while the month view is closed
        let gridDays: [Date]?
    }

    private struct Response {
        var items: [Item] = []
        var monthItems: [Date: [Item]]?
        var birthdayIDs: Set<String> = []
    }

    /// One fetch at a time; requests made while one is running are merged into a single follow-up fetch
    private func fetchEvents() {
        guard !fetching else { fetchAgain = true; return }
        fetching = true
        let request = Request(hiddenIDs: hiddenCalendarIDs, hideBirthdays: needsDefaultSelection,
                              gridDays: displayedMonth.map { gridDays(for: $0) })
        queue.async { [weak self, store] in
            let response = Self.load(request, from: store)
            DispatchQueue.main.async { self?.apply(response) }
        }
    }

    private func apply(_ response: Response) {
        fetching = false
        if needsDefaultSelection {
            needsDefaultSelection = false
            hiddenCalendarIDs.formUnion(response.birthdayIDs)
            Demo.defaults.set(Array(hiddenCalendarIDs), forKey: CalendarModel.hiddenKey)
        }
        items = response.items
        if displayedMonth != nil, let month = response.monthItems { monthItems = month }
        loaded = true
        if fetchAgain {
            fetchAgain = false
            fetchEvents()
        }
    }

    private static func load(_ request: Request, from store: EKEventStore) -> Response {
        var response = Response()
        var hidden = request.hiddenIDs
        if request.hideBirthdays {
            let birthdays = store.calendars(for: .event).filter { $0.type == .birthday }
            response.birthdayIDs = Set(birthdays.map { $0.calendarIdentifier })
            hidden.formUnion(response.birthdayIDs)
        }
        let cal = Calendar.current
        let current = request.now
        let startOfToday = cal.startOfDay(for: current)
        if let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday),
           let end = cal.date(byAdding: .day, value: 2, to: startOfToday) {
            response.items = fetch(from: startOfToday, to: end, in: store, hiding: hidden)
                .filter { e in
                    if e.isAllDay { return e.startDate < startOfTomorrow && e.endDate > startOfToday }
                    return e.endDate > current
                }
                .map(item)
        }
        if let days = request.gridDays { response.monthItems = month(days, in: store, hiding: hidden) }
        return response
    }

    /// Events from visible calendars, excluding canceled/declined ones (sorted by start time)
    private static func fetch(from start: Date, to end: Date, in store: EKEventStore,
                              hiding hidden: Set<String>) -> [EKEvent] {
        let visibleCalendars = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !visibleCalendars.isEmpty else { return [] }
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: visibleCalendars)
        return store.events(matching: pred)
            .filter { e in
                if e.status == .canceled { return false }
                if let me = e.attendees?.first(where: { $0.isCurrentUser }), me.participantStatus == .declined {
                    return false
                }
                return true
            }
            .sorted { $0.startDate < $1.startDate }
    }

    private static func item(_ e: EKEvent) -> Item {
        Item(id: (e.eventIdentifier ?? UUID().uuidString) + "@\(e.startDate.timeIntervalSince1970)",
             title: e.title ?? S.untitled,
             start: e.startDate,
             end: e.endDate,
             allDay: e.isAllDay,
             color: Color(nsColor: e.calendar?.color ?? .systemBlue),
             location: place(e),
             joinURL: meetingURL(e))
    }

    /// Where the meeting happens, for display: the location text without video-call links,
    /// or the booked room resources when the location is empty
    static func place(_ e: EKEvent) -> String? {
        if let loc = cleanLocation(e.location) { return loc }
        let rooms = (e.attendees ?? [])
            .filter { $0.participantType == .room }
            .compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return rooms.isEmpty ? nil : rooms.joined(separator: ", ")
    }

    /// "Room 3A; https://zoom.us/j/123" → "Room 3A". Returns nil when only links (or nothing) remain.
    static func cleanLocation(_ raw: String?) -> String? {
        guard var s = raw, !s.isEmpty else { return nil }
        let link = #"(?i)\b(?:https?://|www\.)\S+|\S*(?:meet\.google\.com|zoom\.us|teams\.microsoft\.com)\S*"#
        s = s.replacingOccurrences(of: link, with: "", options: .regularExpression)
        let parts = s.components(separatedBy: CharacterSet(charactersIn: ";\n"))
            .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",·|-–"))) }
            .filter { !$0.isEmpty && !videoPlaceholders.contains($0.lowercased()) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Location text that only says "this is a video call" (Outlook/Teams fill these in automatically)
    private static let videoPlaceholders: Set<String> = [
        "microsoft teams meeting", "microsoft teams 모임", "microsoft teams 회의",
        "zoom", "zoom meeting", "google meet", "teams",
    ]

    // MARK: Month view

    /// The 42 days of the month grid (6 weeks containing the month; first weekday follows system settings)
    func gridDays(for month: Date) -> [Date] {
        let cal = Calendar.current
        guard let first = cal.dateInterval(of: .month, for: month)?.start else { return [] }
        let offset = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        guard let gridStart = cal.date(byAdding: .day, value: -offset, to: first) else { return [] }
        return (0..<42).compactMap { cal.date(byAdding: .day, value: $0, to: gridStart) }
    }

    func openMonth() {
        let cal = Calendar.current
        selectedDay = cal.startOfDay(for: Date())
        displayedMonth = cal.dateInterval(of: .month, for: selectedDay)?.start
        reloadMonth()
    }

    func closeMonth() {
        displayedMonth = nil
        monthItems = [:]
    }

    func shiftMonth(_ delta: Int) {
        let cal = Calendar.current
        guard let m = displayedMonth, let next = cal.date(byAdding: .month, value: delta, to: m) else { return }
        displayedMonth = next
        // Move the selected date to the same day in the new month (or its last day)
        let day = cal.component(.day, from: selectedDay)
        let range = cal.range(of: .day, in: .month, for: next) ?? 1..<29
        selectedDay = cal.date(byAdding: .day, value: min(day, range.count) - 1, to: next) ?? next
        reloadMonth()
    }

    func select(_ day: Date) {
        let cal = Calendar.current
        selectedDay = cal.startOfDay(for: day)
        if let m = displayedMonth, !cal.isDate(day, equalTo: m, toGranularity: .month) {
            displayedMonth = cal.dateInterval(of: .month, for: day)?.start
            reloadMonth()
        }
    }

    private func reloadMonth() {
        guard access == .granted, displayedMonth != nil else { return }
        if Demo.isOn {
            let cal = Calendar.current
            monthItems = Dictionary(grouping: Demo.events(now: Date())) { cal.startOfDay(for: $0.start) }
            return
        }
        fetchEvents()
    }

    /// Events of the month grid, grouped by day
    private static func month(_ days: [Date], in store: EKEventStore, hiding hidden: Set<String>) -> [Date: [Item]] {
        let cal = Calendar.current
        guard let gridStart = days.first, let last = days.last,
              let gridEnd = cal.date(byAdding: .day, value: 1, to: last) else { return [:] }
        var out: [Date: [Item]] = [:]
        for e in fetch(from: gridStart, to: gridEnd, in: store, hiding: hidden) {
            let it = item(e)
            // Multi-day events appear on every day they span (a day is excluded if the event ends exactly at its midnight)
            let start: Date = e.startDate, end: Date = e.endDate
            var day = max(cal.startOfDay(for: start), gridStart)
            let lastInstant = end > start ? end.addingTimeInterval(-1) : start
            let lastDay = min(cal.startOfDay(for: lastInstant), last)
            while day <= lastDay {
                out[day, default: []].append(it)
                guard let n = cal.date(byAdding: .day, value: 1, to: day) else { break }
                day = n
            }
        }
        // All-day events first, then by start time
        for (k, v) in out {
            out[k] = v.sorted { a, b in a.allDay != b.allDay ? a.allDay : a.start < b.start }
        }
        return out
    }

    /// Find a video meeting link (Google Meet / Zoom / Teams, etc.)
    private static func meetingURL(_ e: EKEvent) -> URL? {
        let haystack = [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }.joined(separator: " \n ")
        // Only use https links whose host is exactly one of the meeting services below or a subdomain of one
        // (links to other sites that merely contain text like meet.google.com are ignored)
        guard let re = try? NSRegularExpression(pattern: #"https://[^\s<>"']+"#, options: [.caseInsensitive])
        else { return nil }
        let ns = haystack as NSString
        for m in re.matches(in: haystack, range: NSRange(location: 0, length: ns.length)) {
            guard let url = URL(string: ns.substring(with: m.range)),
                  url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased(),
                  isMeetingHost(host) else { continue }
            if host.hasSuffix("teams.microsoft.com"), !url.path.lowercased().hasPrefix("/l/meetup-join") { continue }
            return url
        }
        return nil
    }

    private static let meetingDomains = [
        "meet.google.com", "zoom.us", "zoomgov.com", "teams.microsoft.com", "teams.live.com",
        "webex.com", "whereby.com", "meet.jit.si",
    ]

    private static func isMeetingHost(_ host: String) -> Bool {
        meetingDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: Choosing calendars to show

    /// Calendar picker menu grouped by account (shared by the panel's filter button and the settings menu)
    func makeCalendarMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard access == .granted else {
            let item = NSMenuItem(title: S.calendarAccessNeededMenu, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return menu
        }

        let calendars = store.calendars(for: .event)
        let bySource = Dictionary(grouping: calendars) { $0.source?.title ?? S.otherSource }
        for (index, source) in bySource.keys.sorted().enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            let header = NSMenuItem(title: source, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for cal in (bySource[source] ?? []).sorted(by: { $0.title < $1.title }) {
                let item = NSMenuItem(title: cal.title, action: #selector(toggleCalendar(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = cal.calendarIdentifier
                item.state = hiddenCalendarIDs.contains(cal.calendarIdentifier) ? .off : .on
                item.image = CalendarModel.dot(cal.color ?? .systemBlue)
                item.indentationLevel = 1
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let all = NSMenuItem(title: S.showAll, action: #selector(showAllCalendars), keyEquivalent: "")
        all.target = self
        menu.addItem(all)
        return menu
    }

    func showCalendarMenu() {
        makeCalendarMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func toggleCalendar(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if hiddenCalendarIDs.contains(id) { hiddenCalendarIDs.remove(id) } else { hiddenCalendarIDs.insert(id) }
        saveHidden()
    }

    @objc private func showAllCalendars() {
        hiddenCalendarIDs = []
        saveHidden()
    }

    private func saveHidden() {
        Demo.defaults.set(Array(hiddenCalendarIDs), forKey: CalendarModel.hiddenKey)
        reload()
    }

    private static func dot(_ color: NSColor) -> NSImage {
        let img = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        return img
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Views

private struct CalendarAccessory: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var model: CalendarModel

    var body: some View {
        if model.access == .granted {
            let cal = Calendar.current
            let left = model.items.filter { !$0.allDay && cal.isDate($0.start, inSameDayAs: model.now) }.count
            HStack(spacing: 6 * k) {
                Text(S.todayLeft(left))
                    .font(.num(10 * k, .medium))
                    .foregroundColor(Palette.text3)
                IconButton(symbol: "calendar",
                           tint: model.displayedMonth == nil ? Palette.text2 : Palette.accent,
                           help: model.displayedMonth == nil ? S.openMonth : S.closeMonth) {
                    if model.displayedMonth == nil { model.openMonth() } else { model.closeMonth() }
                }
                IconButton(symbol: "line.3.horizontal.decrease",
                           tint: model.hiddenCalendarIDs.isEmpty ? Palette.text2 : Palette.accent,
                           help: S.chooseCalendars) {
                    model.showCalendarMenu()
                }
            }
        }
    }
}

struct CalendarView: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var model: CalendarModel

    var body: some View {
        switch model.access {
        case .unknown:
            EmptyState(symbol: "hourglass", text: S.checkingCalendarAccess)
        case .denied:
            deniedView
        case .granted:
            if model.displayedMonth != nil {
                MonthCalendarView(model: model)
            } else if !model.loaded {
                EmptyState(symbol: "hourglass", text: S.checking)
            } else {
                grantedView
                    // Clicking empty space in the section opens the month view (join buttons etc. still work)
                    .contentShape(Rectangle())
                    .onTapGesture { model.openMonth() }
                    .help(S.tapForMonth)
            }
        }
    }

    private var deniedView: some View {
        VStack(alignment: .leading, spacing: 8 * k) {
            Label {
                Text(S.calendarAccessNeeded)
                    .font(.ui(11.5 * k, .medium))
                    .foregroundColor(Palette.text1)
            } icon: {
                Image(systemName: "lock")
                    .foregroundColor(Palette.warn)
            }
            Text(S.calendarAccessHint)
                .font(.ui(10.5 * k))
                .foregroundColor(Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6 * k) {
                PillButton(title: S.openSettings, tint: Palette.accent) { model.openPrivacySettings() }
                PillButton(title: S.checkAgain, tint: Palette.text2) { model.checkAccess() }
            }
        }
        .card(padding: 12)
    }

    @ViewBuilder
    private var grantedView: some View {
        let now = model.now
        let timed = model.items.filter { !$0.allDay }
        let allDay = model.items.filter { $0.allDay }
        let featured = timed.first { $0.start <= now && $0.end > now } ?? timed.first { $0.start > now }
        let rest = Array(timed.filter { $0.id != featured?.id }.prefix(6))

        VStack(alignment: .leading, spacing: 8 * k) {
            if !allDay.isEmpty {
                VStack(alignment: .leading, spacing: 4 * k) {
                    ForEach(allDay) { e in
                        HStack(spacing: 6 * k) {
                            Text(S.allDay)
                                .font(.ui(9 * k, .bold))
                                .foregroundColor(e.color)
                                .padding(.horizontal, 5 * k)
                                .frame(height: 15 * k)
                                .background(Capsule().fill(e.color.opacity(0.18)))
                            Text(e.title)
                                .font(.ui(11 * k))
                                .foregroundColor(Palette.text2)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 4 * k)
            }

            if let f = featured {
                FeaturedEventCard(item: f, now: now)
            } else {
                EmptyState(symbol: "checkmark.circle", text: S.noMoreEvents)
            }

            if !rest.isEmpty {
                VStack(spacing: 0) {
                    ForEach(rows(rest, now: now)) { row in
                        switch row.kind {
                        case .header(let text):
                            Text(text)
                                .font(.ui(9.5 * k, .bold))
                                .foregroundColor(Palette.text3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 6 * k)
                                .padding(.top, 6 * k)
                                .padding(.bottom, 2 * k)
                        case .event(let e):
                            EventRow(item: e)
                        }
                    }
                }
                .card(padding: 5)
            }
        }
    }

    private struct Row: Identifiable {
        enum Kind {
            case header(String)
            case event(CalendarModel.Item)
        }
        let id: String
        let kind: Kind
    }

    /// Insert a "Tomorrow" divider before tomorrow's events
    private func rows(_ list: [CalendarModel.Item], now: Date) -> [Row] {
        let cal = Calendar.current
        var out: [Row] = []
        var tomorrowHeaderAdded = false
        for e in list {
            if !cal.isDate(e.start, inSameDayAs: now) && !tomorrowHeaderAdded {
                out.append(Row(id: "header-tomorrow", kind: .header(S.tomorrow)))
                tomorrowHeaderAdded = true
            }
            out.append(Row(id: e.id, kind: .event(e)))
        }
        return out
    }
}

private struct FeaturedEventCard: View {
    @Environment(\.hudScale) private var k
    let item: CalendarModel.Item
    let now: Date

    var body: some View {
        let status = statusLine
        VStack(alignment: .leading, spacing: 8 * k) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 5 * k) {
                    Circle().fill(status.color).frame(width: 6 * k, height: 6 * k)
                    Text(status.text)
                        .font(.ui(11 * k, .semibold))
                        .foregroundColor(status.color)
                }
                Spacer(minLength: 4 * k)
                Text("\(Fmt.time.string(from: item.start)) – \(Fmt.time.string(from: item.end))")
                    .font(.num(10.5 * k, .medium))
                    .foregroundColor(Palette.text3)
            }

            HStack(alignment: .top, spacing: 9 * k) {
                RoundedRectangle(cornerRadius: 1.5 * k).fill(item.color).frame(width: 3 * k)
                VStack(alignment: .leading, spacing: 3 * k) {
                    Text(item.title)
                        .font(.ui(14 * k, .semibold))
                        .foregroundColor(Palette.text1)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let loc = item.location {
                        HStack(spacing: 4 * k) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 10 * k, weight: .semibold))
                                .foregroundColor(item.color)
                            Text(loc)
                                .font(.ui(11 * k, .medium))
                                .foregroundColor(Palette.text2)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .help(loc)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if let url = item.joinURL {
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 6 * k) {
                        Image(systemName: "video.fill").font(.system(size: 10 * k, weight: .semibold))
                        Text(joinLabel(url)).font(.ui(11.5 * k, .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 28 * k)
                    .background(RoundedRectangle(cornerRadius: 7 * k, style: .continuous).fill(Palette.accent))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .card(padding: 12)
        .overlay(
            RoundedRectangle(cornerRadius: 10 * k, style: .continuous)
                .strokeBorder(status.color.opacity(status.urgent ? 0.6 : 0), lineWidth: 1)
        )
    }

    private var statusLine: (text: String, color: Color, urgent: Bool) {
        let cal = Calendar.current
        if item.start <= now {
            let left = Int(ceil(item.end.timeIntervalSince(now) / 60))
            return (S.inProgress(Fmt.duration(minutes: left)), Palette.ok, false)
        }
        let mins = Int(ceil(item.start.timeIntervalSince(now) / 60))
        if !cal.isDate(item.start, inSameDayAs: now) {
            return (S.tomorrowAt(Fmt.time.string(from: item.start)), Palette.text2, false)
        }
        if mins <= 10 { return (S.startsIn(Fmt.duration(minutes: mins)), Palette.warn, true) }
        return (S.inDuration(Fmt.duration(minutes: mins)), Palette.accent, false)
    }

    private func joinLabel(_ url: URL) -> String {
        let host = url.host ?? ""
        if host.contains("meet.google") { return S.join("Google Meet") }
        if host.contains("zoom") { return S.join("Zoom") }
        if host.contains("teams") { return S.join("Teams") }
        return S.joinMeeting
    }
}

/// Compact room/location shown at the end of a list row
private struct PlaceTag: View {
    @Environment(\.hudScale) private var k
    let text: String

    var body: some View {
        Text(text)
            .font(.ui(10 * k))
            .foregroundColor(Palette.text3)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: 96 * k, alignment: .trailing)
            .help(text)
    }
}

private struct EventRow: View {
    @Environment(\.hudScale) private var k
    let item: CalendarModel.Item

    var body: some View {
        HStack(spacing: 8 * k) {
            Text(Fmt.time.string(from: item.start))
                .font(.num(11 * k, .medium))
                .foregroundColor(Palette.text2)
                .frame(width: 38 * k, alignment: .leading)
            RoundedRectangle(cornerRadius: 1.5 * k)
                .fill(item.color)
                .frame(width: 3 * k, height: 14 * k)
            Text(item.title)
                .font(.ui(11.5 * k))
                .foregroundColor(Palette.text1)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4 * k)
            if let loc = item.location {
                PlaceTag(text: loc)
            }
            if let url = item.joinURL {
                IconButton(symbol: "video.fill", tint: Palette.accent, help: S.joinMeeting) {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(.horizontal, 6 * k)
        .padding(.vertical, 5 * k)
    }
}

// MARK: - Month view

private struct MonthCalendarView: View {
    @Environment(\.hudScale) private var k
    @ObservedObject var model: CalendarModel

    var body: some View {
        let cal = Calendar.current
        let month = model.displayedMonth ?? Date()
        let days = model.gridDays(for: month)
        VStack(alignment: .leading, spacing: 8 * k) {
            VStack(spacing: 6 * k) {
                header(month)
                weekdayRow
                VStack(spacing: 2 * k) {
                    ForEach(0..<6, id: \.self) { w in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { d in
                                let i = w * 7 + d
                                if i < days.count {
                                    dayCell(days[i], inMonth: cal.isDate(days[i], equalTo: month, toGranularity: .month))
                                }
                            }
                        }
                    }
                }
            }
            .card(padding: 8)

            dayList
        }
    }

    private func header(_ month: Date) -> some View {
        HStack(spacing: 4 * k) {
            IconButton(symbol: "chevron.left", help: S.previousMonth) { model.shiftMonth(-1) }
            Text(Fmt.monthTitle.string(from: month))
                .font(.ui(12.5 * k, .semibold))
                .foregroundColor(Palette.text1)
                .frame(maxWidth: .infinity)
            IconButton(symbol: "chevron.right", help: S.nextMonth) { model.shiftMonth(1) }
            PillButton(title: S.today, tint: Palette.accent) { model.select(Date()) }
            IconButton(symbol: "xmark", help: S.close) { model.closeMonth() }
        }
    }

    private var weekdayRow: some View {
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = L10n.locale
        let symbols = f.veryShortWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                let wd = (cal.firstWeekday - 1 + i) % 7   // 0 = Sunday
                Text(symbols[wd])
                    .font(.ui(9.5 * k, .semibold))
                    .foregroundColor(wd == 0 ? Palette.danger.opacity(0.8) : Palette.text3)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func dayCell(_ day: Date, inMonth: Bool) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDateInToday(day)
        let isSelected = cal.isDate(day, inSameDayAs: model.selectedDay)
        let events = model.monthItems[day] ?? []
        let isSunday = cal.component(.weekday, from: day) == 1
        let numColor: Color = isToday ? .white
            : !inMonth ? Palette.text3.opacity(0.6)
            : isSunday ? Palette.danger.opacity(0.85) : Palette.text1
        return Button { model.select(day) } label: {
            VStack(spacing: 2 * k) {
                Text("\(cal.component(.day, from: day))")
                    .font(.num(11 * k, isToday || isSelected ? .bold : .medium))
                    .foregroundColor(numColor)
                    .frame(width: 22 * k, height: 22 * k)
                    .background(Circle().fill(isToday ? Palette.accent : Color.clear))
                HStack(spacing: 2 * k) {
                    ForEach(Array(events.prefix(3).enumerated()), id: \.offset) { _, e in
                        Circle().fill(e.color.opacity(inMonth ? 1 : 0.5)).frame(width: 4 * k, height: 4 * k)
                    }
                }
                .frame(height: 4 * k)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2 * k)
            .background(
                RoundedRectangle(cornerRadius: 6 * k, style: .continuous)
                    .fill(isSelected ? Palette.selection : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(events.isEmpty ? "" : S.eventCount(events.count))
    }

    @ViewBuilder
    private var dayList: some View {
        let day = model.selectedDay
        let events = model.monthItems[day] ?? []
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Fmt.shortDate.string(from: day))
                    .font(.ui(10.5 * k, .bold))
                    .foregroundColor(Palette.text2)
                Spacer()
                Text(events.isEmpty ? S.noEvents : S.countOnly(events.count))
                    .font(.num(10 * k, .medium))
                    .foregroundColor(Palette.text3)
            }
            .padding(.horizontal, 6 * k)
            .padding(.top, 4 * k)
            .padding(.bottom, 3 * k)

            ForEach(events) { e in
                DayEventRow(item: e, day: day)
            }
        }
        .card(padding: 5)
    }
}

private struct DayEventRow: View {
    @Environment(\.hudScale) private var k
    let item: CalendarModel.Item
    let day: Date

    var body: some View {
        let past = !item.allDay && item.end <= Date()
        HStack(spacing: 8 * k) {
            Group {
                if item.allDay {
                    Text(S.allDay)
                        .font(.ui(9 * k, .bold))
                        .foregroundColor(item.color)
                } else {
                    Text(timeText)
                        .font(.num(10.5 * k, .medium))
                        .foregroundColor(Palette.text2)
                }
            }
            .frame(width: 38 * k, alignment: .leading)
            RoundedRectangle(cornerRadius: 1.5 * k)
                .fill(item.color)
                .frame(width: 3 * k, height: 14 * k)
            Text(item.title)
                .font(.ui(11.5 * k))
                .foregroundColor(Palette.text1)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4 * k)
            if let loc = item.location {
                PlaceTag(text: loc)
            }
            if let url = item.joinURL, !past {
                IconButton(symbol: "video.fill", tint: Palette.accent, help: S.joinMeeting) {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .opacity(past ? 0.45 : 1)
        .padding(.horizontal, 6 * k)
        .padding(.vertical, 5 * k)
        .help(helpText)
    }

    /// Events continuing from the previous day show only the end time, like "~HH:mm"
    private var timeText: String {
        Calendar.current.isDate(item.start, inSameDayAs: day)
            ? Fmt.time.string(from: item.start)
            : "~" + Fmt.time.string(from: item.end)
    }

    private var helpText: String {
        var parts = [item.title]
        if !item.allDay { parts.append("\(Fmt.time.string(from: item.start)) – \(Fmt.time.string(from: item.end))") }
        if let loc = item.location { parts.append(loc) }
        return parts.joined(separator: "\n")
    }
}

struct PillButton: View {
    @Environment(\.hudScale) private var k
    let title: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.ui(10.5 * k, .semibold))
                .foregroundColor(tint)
                .padding(.horizontal, 10 * k)
                .frame(height: 24 * k)
                .background(Capsule().fill(tint.opacity(0.15)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
