import AppKit
import SwiftUI

/// Home's "Up next" card: the rest of today's meetings from the calendars, with Join and Take notes. Shown
/// only while Meeting reminders is on (Settings > Connections). While it is off, a one-line offer to turn it
/// on, which the user can dismiss for good.
struct HomeUpcoming: View {
    @ObservedObject var window: AppWindowModel
    @ObservedObject private var calendar = CalendarWatcher.shared
    @AppStorage("homeCalendarHintDismissed", store: Preferences.defaults) private var hintDismissed = false

    var body: some View {
        if Preferences.calendarEnabled {
            if calendar.access == .granted && !calendar.today.isEmpty { upNext }
        } else if !hintDismissed {
            hint
        }
    }

    private var upNext: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Up next")
                .font(AppFont.bodyMedium)
                .foregroundColor(Palette.ink)
                .padding(.horizontal, AppMetrics.rowH)
                .padding(.top, 16)
                .padding(.bottom, 6)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 0) {
                    ForEach(Array(calendar.today.prefix(3).enumerated()), id: \.element.id) { index, meeting in
                        if index > 0 { RowDivider() }
                        row(meeting, now: context.date)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AppMetrics.cardRadius).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.cardRadius).stroke(Palette.cardStroke, lineWidth: 1))
    }

    private func row(_ meeting: UpcomingMeeting, now: Date) -> some View {
        let started = meeting.start <= now
        let recording = window.notes.isRecording
        return HStack(spacing: 14) {
            Text(meeting.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundColor(started ? Palette.brand : Palette.muted)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.displayTitle)
                    .font(AppFont.body)
                    .foregroundColor(Palette.ink)
                    .lineLimit(1)
                Text(subtitle(meeting, now: now))
                    .font(AppFont.caption)
                    .foregroundColor(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if let link = meeting.link {
                Button(recording ? "Join" : "Join and take notes") {
                    NSWorkspace.shared.open(link.url)
                    if !recording { takeNotes(meeting) }
                }
                .buttonStyle(AppSecondaryButtonStyle())
                .help("Opens the \(link.service) call\(recording ? "" : " and starts notes")")
            } else if !recording {
                Button("Take notes") { takeNotes(meeting) }
                    .buttonStyle(AppSecondaryButtonStyle())
            }
        }
        .padding(.horizontal, AppMetrics.rowH)
        .padding(.vertical, 12)
    }

    private func subtitle(_ meeting: UpcomingMeeting, now: Date) -> String {
        let soon = meeting.start.timeIntervalSince(now) < 60 * 60 && meeting.end > now
        let when = soon ? CalendarLogic.when(meeting.start, now: now) : "Until \(meeting.end.formatted(date: .omitted, time: .shortened))"
        return meeting.link.map { "\(when) · \($0.service)" } ?? when
    }

    private func takeNotes(_ meeting: UpcomingMeeting) {
        window.notes.start(title: meeting.displayTitle)
        window.go(to: .notes)
    }

    private var hint: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.muted)
                .accessibilityHidden(true)
            Text("Get a nudge to take notes a minute before each meeting. Your calendar stays on this Mac.")
                .font(AppFont.caption)
                .foregroundColor(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button("Turn on") { window.go(to: .settings, anchor: .connections) }
                .buttonStyle(AppSecondaryButtonStyle())
            Button {
                hintDismissed = true
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(AppIconButtonStyle())
            .help("Don't show this again")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, AppMetrics.rowH)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: AppMetrics.cardRadius).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.cardRadius).stroke(Palette.cardStroke, lineWidth: 1))
    }
}
