import AppKit
import Combine
import SwiftUI

/// The small bar at the bottom of the screen while a meeting records, so it is always clear that talkflow
/// is listening and how long for, whichever app is in front: a red dot, the time, both voices' levels, and
/// Stop. It can be dragged anywhere and remembers where. It never takes focus, and never steals clicks
/// meant for the app behind it outside its own small frame. On by default; Settings > Connections hides it.
final class MeetingWidgetController {
    private var panel: NSPanel?
    private let notes: NotesModel
    private var cancellable: AnyCancellable?
    private var moveObserver: NSObjectProtocol?
    /// Opens the talkflow window on the recording. Set by AppDelegate.
    var openWindow: (() -> Void)?

    static let originKey = "meetingWidgetOrigin"

    init(notes: NotesModel) {
        self.notes = notes
    }

    /// Shows or hides the widget to match the recording and the setting.
    func update(recording: Bool) {
        if recording && Preferences.meetingWidget { show() } else { hide() }
    }

    private func show() {
        guard panel == nil else { panel?.orderFrontRegardless(); return }
        let view = MeetingWidgetView(notes: notes,
                                     onStop: { [weak self] in self?.notes.stop() },
                                     onOpen: { [weak self] in self?.openWindow?() })
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: OverlayController.overlayStyle,
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        OverlayController.applyOverlayBehavior(panel)
        panel.contentView = host
        panel.setFrameOrigin(Self.origin(size: size))
        panel.orderFrontRegardless()
        self.panel = panel
        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { note in
            guard let frame = (note.object as? NSWindow)?.frame else { return }
            Preferences.defaults.set(NSStringFromPoint(frame.origin), forKey: Self.originKey)
        }
    }

    private func hide() {
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
        moveObserver = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    /// Where the user last left it, if that is still on a screen; otherwise bottom centre of the main
    /// screen, above the dictation pill's place so the two never overlap when the user dictates mid-meeting.
    static func origin(size: NSSize) -> NSPoint {
        if let saved = Preferences.defaults.string(forKey: originKey) {
            let point = NSPointFromString(saved)
            let frame = NSRect(origin: point, size: size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) { return point }
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return .zero }
        return defaultOrigin(size: size, screen: screen.frame, visible: screen.visibleFrame)
    }

    /// Pure, for the self-test: centred, clear of the Dock and of the pill (70 pt up, 40 pt tall).
    static func defaultOrigin(size: NSSize, screen: NSRect, visible: NSRect) -> NSPoint {
        let pillTop = screen.minY + 70 + 40
        let y = max(visible.minY + 12, pillTop + 12)
        return NSPoint(x: (screen.midX - size.width / 2).rounded(), y: y.rounded())
    }
}

struct MeetingWidgetView: View {
    @ObservedObject var notes: NotesModel
    let onStop: () -> Void
    let onOpen: () -> Void

    private var levels: CaptureLevels {
        if case .recording(let l)? = notes.session?.phase { return l }
        return CaptureLevels()
    }

    var body: some View {
        HStack(spacing: 12) {
            // A static dot: the time running beside it already shows the recording is live.
            Circle().fill(Color(nsColor: .systemRed)).frame(width: 8, height: 8).accessibilityHidden(true)
                .allowsHitTesting(false)
            Text(Self.clock(levels.elapsed))
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundColor(.white)
                .frame(minWidth: 44, alignment: .leading)
                .accessibilityLabel("Recording, \(Self.spoken(levels.elapsed))")
                .allowsHitTesting(false)
            HStack(spacing: 6) {
                level(levels.you, label: "You")
                level(levels.others, label: "Others")
            }
            // Drags on the meters reach the drag area behind them.
            .allowsHitTesting(false)
            Divider().frame(height: 16).overlay(Color.white.opacity(0.2))
            Button(action: onOpen) {
                Image(systemName: "rectangle.on.rectangle").font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(WidgetIconStyle())
            .help("Open talkflow")
            .accessibilityLabel("Open talkflow")
            Button(action: onStop) {
                Text("Stop").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(WidgetStopStyle())
            .help("Stop recording and write the notes")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: 40)
        .background(ZStack {
            Capsule().fill(Color.black.opacity(0.88))
            WindowDragArea()
        })
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .fixedSize()
    }

    /// One voice's level: a short bar that fills with the sound.
    private func level(_ value: Double, label: String) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.16))
            Capsule().fill(Color.white.opacity(0.9)).frame(width: max(3, 22 * min(1, max(0, value))))
        }
        .frame(width: 22, height: 4)
        .help(label)
        .accessibilityHidden(true)
    }

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func spoken(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return s >= 60 ? "\(s / 60) minutes \(s % 60) seconds" : "\(s) seconds"
    }
}

/// Lets a drag anywhere on the bar that is not a button move the panel.
/// `isMovableByWindowBackground` alone does nothing here: the hosting view
/// takes the mouse down and never hands it to the window.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct WidgetStopStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(Color(nsColor: .systemRed).opacity(configuration.isPressed ? 0.75 : 1)))
            .contentShape(Capsule())
    }
}

private struct WidgetIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white.opacity(configuration.isPressed ? 0.6 : 0.85))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }
}
