import AppKit
import EventKit
import SwiftUI

/// A meeting from the user's calendars, as talkflow needs it.
struct UpcomingMeeting: Equatable, Identifiable {
    /// The event's identifier and start time together: a repeating meeting is one event with many starts.
    let id: String
    let title: String
    let start: Date
    let end: Date
    let link: MeetingLinks.Link?

    var displayTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled meeting" : title }
}

/// When to offer a meeting. Pure, so `--calendartest` checks it with a fake clock.
enum CalendarLogic {
    /// How long before the start the popup shows.
    static let lead: TimeInterval = 60
    /// A meeting already under way still gets its popup for this long, so a Mac woken at 10:03 offers the
    /// 10:00 call; after that it has started without the user wanting notes.
    static let grace: TimeInterval = 5 * 60

    /// The meetings to offer now: starting within `lead`, or started under `grace` ago, not offered before.
    /// Earliest first.
    static func due(_ meetings: [UpcomingMeeting], now: Date, offered: Set<String>) -> [UpcomingMeeting] {
        meetings
            .filter { !offered.contains($0.id) && $0.start.timeIntervalSince(now) <= lead && now.timeIntervalSince($0.start) <= grace && $0.end > now }
            .sorted { $0.start < $1.start }
    }

    /// The rest of today's meetings that have not ended, for Home. Earliest first.
    static func today(_ meetings: [UpcomingMeeting], now: Date, calendar: Calendar = .current) -> [UpcomingMeeting] {
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return meetings.filter { $0.end > now && $0.start < endOfDay }.sorted { $0.start < $1.start }
    }

    /// "Starts in 1 min", "Started 3 min ago", "Starting now".
    static func when(_ start: Date, now: Date) -> String {
        let seconds = start.timeIntervalSince(now)
        if abs(seconds) < 30 { return "Starting now" }
        let minutes = max(1, Int((abs(seconds) / 60).rounded()))
        return seconds > 0 ? "Starts in \(minutes) min" : "Started \(minutes) min ago"
    }
}

/// Reads the calendars already set up in macOS Calendar (Google, iCloud, Exchange, ...) through EventKit, so
/// a Google calendar works without signing in to Google here and nothing leaves the Mac. Opt-in (Settings >
/// Connections): until the user turns it on, talkflow never asks for calendar access.
final class CalendarWatcher: ObservableObject {
    static let shared = CalendarWatcher()

    enum Access: Equatable { case notAsked, granted, denied }

    @Published private(set) var access: Access = .notAsked
    /// The rest of today's meetings, for Home. Empty while off.
    @Published private(set) var today: [UpcomingMeeting] = []

    /// A meeting is about to start (CalendarLogic.due). Set by AppDelegate.
    var onDue: ((UpcomingMeeting) -> Void)?

    private let store = EKEventStore()
    private var timer: Timer?
    private var changeObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    /// Offered meetings, so one never pops up twice. Kept in memory: a relaunch mid-meeting may offer it
    /// once more, which is the better mistake.
    private var offered: Set<String> = []

    private init() {
        access = Self.currentAccess()
    }

    static func currentAccess() -> Access {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            switch status {
            case .fullAccess: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        }
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    /// Starts watching when the user has turned it on, asking macOS for access the first time. Safe to call
    /// repeatedly (launch, the Settings switch).
    func apply() {
        guard Preferences.calendarEnabled, !PreviewSandbox.active else { stop(); return }
        // Only now that reminders are on: a user who never turns them on is never asked about notifications.
        MeetingNotifier.shared.requestPermission()
        access = Self.currentAccess()
        switch access {
        case .granted: start()
        case .denied: stop()
        case .notAsked: requestAccess()
        }
    }

    private func requestAccess() {
        let done: (Bool, Error?) -> Void = { [weak self] granted, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.access = granted ? .granted : .denied
                print("talkflowd: calendar access \(granted ? "granted" : "not granted")")
                if granted { self.start() }
            }
        }
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents(completion: done)
        } else {
            store.requestAccess(to: .event, completion: done)
        }
    }

    private func start() {
        guard timer == nil else { refresh(); return }
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        // Every 20 s is enough to show the popup within the minute before the start, and reading the next
        // day of events is a local database query.
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh()
        print("talkflowd: watching the calendar for meetings")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        changeObserver = nil
        wakeObserver = nil
        today = []
    }

    /// Re-reads the calendars, updates Home and offers any meeting that is due.
    func refresh(now: Date = Date()) {
        guard Preferences.calendarEnabled, Self.currentAccess() == .granted else { return }
        let meetings = Self.read(store, from: now.addingTimeInterval(-CalendarLogic.grace), to: now.addingTimeInterval(36 * 3600))
        let todays = CalendarLogic.today(meetings, now: now)
        if todays != today { today = todays }
        for meeting in CalendarLogic.due(meetings, now: now, offered: offered) {
            offered.insert(meeting.id)
            onDue?(meeting)
        }
    }

    /// Timed events the user has not declined, from every calendar. Titles and links stay in memory.
    static func read(_ store: EKEventStore, from: Date, to: Date) -> [UpcomingMeeting] {
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            guard !event.isAllDay, event.status != .canceled else { return nil }
            if let me = event.attendees?.first(where: { $0.isCurrentUser }), me.participantStatus == .declined { return nil }
            let key = "\(event.calendarItemIdentifier)@\(Int(event.startDate.timeIntervalSince1970))"
            return UpcomingMeeting(id: key, title: event.title ?? "", start: event.startDate, end: event.endDate,
                                   link: MeetingLinks.find(url: event.url, location: event.location, notes: event.notes))
        }
    }

    /// `--dashboardshot` only: draws Home's Up next card from made-up meetings, never the user's calendar.
    func showForSnapshot(_ meetings: [UpcomingMeeting]) {
        access = meetings.isEmpty ? Self.currentAccess() : .granted
        today = meetings
    }

    /// System Settings > Privacy & Security > Calendars, for a denied request.
    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - The popup

/// The "meeting starting" popup: a small panel at the top right of the screen, under the menu bar, like a
/// notification. Join opens the call and starts notes titled after the event; Take notes only starts notes.
/// It never takes focus from the app in front and goes away by itself once the meeting is well under way.
final class MeetingPromptController {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    /// Starts meeting notes with this title. Set by AppDelegate.
    var startNotes: ((String) -> Void)?
    /// Whether notes are already recording, so the popup offers only to join.
    var notesRecording: () -> Bool = { false }

    func show(_ meeting: UpcomingMeeting) {
        close()
        let view = MeetingPromptView(
            meeting: meeting,
            recording: notesRecording(),
            onJoin: { [weak self] in
                if let url = meeting.link?.url { NSWorkspace.shared.open(url) }
                if !(self?.notesRecording() ?? true) { self?.startNotes?(meeting.displayTitle) }
                self?.close()
                MeetingNotifier.shared.remove(meeting.id)
            },
            onNotes: { [weak self] in
                self?.startNotes?(meeting.displayTitle)
                self?.close()
                MeetingNotifier.shared.remove(meeting.id)
            },
            onDismiss: { [weak self] in
                self?.close()
                MeetingNotifier.shared.remove(meeting.id)
            })
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: OverlayController.overlayStyle,
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        OverlayController.applyOverlayBehavior(panel)
        panel.contentView = host
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: frame.maxX - size.width - 16, y: frame.maxY - size.height - 12))
        panel.orderFrontRegardless()
        self.panel = panel
        print("talkflowd: offered a meeting that is about to start")

        // Until a few minutes into the meeting, then it is no longer news.
        let until = max(60, meeting.start.addingTimeInterval(CalendarLogic.grace).timeIntervalSinceNow)
        let work = DispatchWorkItem { [weak self] in self?.close() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + until, execute: work)
    }

    func close() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}

struct MeetingPromptView: View {
    let meeting: UpcomingMeeting
    let recording: Bool
    let onJoin: () -> Void
    let onNotes: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Palette.brand)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.displayTitle)
                        .font(AppFont.bodyMedium)
                        .foregroundColor(Palette.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        Text(subtitle(now: context.date))
                            .font(AppFont.caption)
                            .foregroundColor(Palette.muted)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(AppIconButtonStyle())
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            HStack(spacing: 8) {
                if meeting.link != nil {
                    Button(recording ? "Join" : "Join and take notes", action: onJoin)
                        .buttonStyle(AppPrimaryButtonStyle())
                    if !recording {
                        Button("Notes only", action: onNotes).buttonStyle(AppSecondaryButtonStyle())
                    }
                } else if !recording {
                    Button("Take notes", action: onNotes).buttonStyle(AppPrimaryButtonStyle())
                }
            }
            if recording {
                Text("Notes are already recording.").font(AppFont.small).foregroundColor(Palette.muted)
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AppMetrics.cardRadius).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.cardRadius).strokeBorder(Palette.edge, lineWidth: 1))
    }

    private func subtitle(now: Date) -> String {
        let when = CalendarLogic.when(meeting.start, now: now)
        return meeting.link.map { "\(when) · \($0.service)" } ?? when
    }
}
