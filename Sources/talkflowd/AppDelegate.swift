import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Computed, so the listener is made after `UserData.start()` has
    /// restored a reinstall's shortcut, not when this delegate is.
    private var hotkey: HotkeyMonitor { HotkeyMonitor.shared }
    private let overlay = OverlayController()
    /// Made on first use, after `UserData.start()` has restored a
    /// reinstall's settings, so the window reads the restored ones.
    /// The Notes section's state. Owned here, not by the window, so a meeting keeps recording when the window is
    /// closed and the menu bar can stop it. Made on first use, after UserData.start().
    private lazy var notes = NotesModel.live()
    private lazy var dashboard = DashboardController(notes: notes)
    private var statusBar: StatusBar!
    /// The recording bar at the bottom of the screen during a meeting.
    private lazy var meetingWidget = MeetingWidgetController(notes: notes)
    /// The "meeting starting" popup (opt-in, Settings > Connections).
    private let meetingPrompt = MeetingPromptController()
    private var dictation: Dictation!
    /// Made the first time setup is shown, and kept (with its engine
    /// download) after its window closes.
    private var onboardingController: OnboardingController?
    private var onboarding: OnboardingController {
        if let onboardingController { return onboardingController }
        let controller = OnboardingController(startHotkey: { [weak self] in self?.hotkey.start() ?? false })
        onboardingController = controller
        return controller
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First, so a reinstall has the user's settings before anything reads them.
        UserData.start()
        // A fresh install (not an update) starts with no saved API keys.
        InstallIdentity.checkAtLaunch()
        // Drops the retired meeting-notes switch before anything reads the notes settings.
        Preferences.retireNotesSwitch()
        installEditMenu()
        statusBar = StatusBar()
        statusBar.onDashboardClicked = { [weak self] in self?.dashboard.show() }
        statusBar.onSetupClicked = { [weak self] in self?.onboarding.show() }
        // Setup is done once. The menu only offers it again when something
        // is missing (most often a permission an update left behind) or the
        // shortcut cannot be heard, or while setup is still open.
        statusBar.setupNeeded = { [weak self] in
            Onboarding.needsSetup() || !(self?.hotkey.isRunning ?? true)
                || self?.onboardingController?.model.isActive == true
        }

        dictation = Dictation(overlay: overlay, statusBar: statusBar)
        // The window and the Dock icon never take focus mid-dictation (DockIcon).
        DockIcon.isDictating = { [weak self] in self?.statusBar.isBusy ?? false }
        statusBar.onStateChange = { state in if state == .idle { DockIcon.dictationEnded() } }
        statusBar.onSettingsClicked = { [weak self] in self?.dashboard.show(.settings) }
        // The menu bar shows a meeting being recorded and can stop it, window open or not.
        notes.onRecordingChange = { [weak self] on in
            self?.statusBar.setMeetingRecording(on)
            self?.meetingWidget.update(recording: on)
            DockIcon.setMeetingRecording(on)
        }
        statusBar.onStopMeeting = { [weak self] in self?.notes.stop() }
        // The window first, then the page: opening Notes while it is already
        // showing goes back to the list (AppWindowModel.go), which would undo it.
        meetingWidget.openWindow = { [weak self] in
            self?.dashboard.show(.notes)
            self?.notes.showSession()
        }
        NotificationCenter.default.addObserver(forName: .meetingWidgetChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.meetingWidget.update(recording: self.notes.isRecording)
        }
        statusBar.onStartMeeting = { [weak self] in self?.startMeeting(title: "") }
        statusBar.meetingBlockedReason = { [weak self] in self?.notes.startBlockedReason }
        statusBar.recentNotes = { [weak self] in
            (self?.notes.notes ?? []).map { ($0.id, $0.title.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled meeting" : $0.title) }
        }
        statusBar.onOpenNote = { [weak self] id in
            guard let self else { return }
            // Same order as the recording bar's: Notes first, then the note.
            self.dashboard.show(.notes)
            if let id { self.notes.open(id) } else { self.notes.backToList() }
        }
        statusBar.handsFree = { [weak self] in self?.hotkey.handsFree ?? false }
        statusBar.lastDictation = { [weak self] in self?.dictation?.lastDictation }
        statusBar.onDictationClicked = { [weak self] in
            guard let self else { return }
            if self.hotkey.handsFree { self.hotkey.finishHandsFree() }
            else if self.hotkey.isRunning { self.hotkey.startHandsFree() }
            else { self.onboarding.show() }
        }
        // Opt-in: watches the calendar only once the user has turned it on.
        meetingPrompt.startNotes = { [weak self] title in self?.startMeeting(title: title) }
        meetingPrompt.notesRecording = { [weak self] in self?.notes.isRecording ?? false }
        MeetingNotifier.shared.setUp()
        MeetingNotifier.shared.onJoin = { [weak self] title, url in
            guard let self else { return }
            if let url { NSWorkspace.shared.open(url) }
            if !self.notes.isRecording { self.startMeeting(title: title) }
            self.meetingPrompt.close()
        }
        MeetingNotifier.shared.onNotes = { [weak self] title in
            guard let self else { return }
            if !self.notes.isRecording { self.startMeeting(title: title) }
            self.meetingPrompt.close()
        }
        MeetingNotifier.shared.onOpen = { [weak self] in self?.dashboard.show(.home) }
        CalendarWatcher.shared.onDue = { [weak self] meeting in
            self?.meetingPrompt.show(meeting)
            MeetingNotifier.shared.post(meeting)
        }
        CalendarWatcher.shared.apply()
        // Opt-in encrypted sync of the notes through a folder the user picked.
        notes.onNoteDeleted = { SyncService.shared.noteDeleted($0) }
        notes.onNoteReady = { _ in SyncService.shared.syncNow() }
        SyncService.shared.onPulled = { [weak self] in self?.notes.refresh() }
        SyncService.shared.apply()
        // Finds recordings an earlier run left unfinished; the Notes page offers to finish or delete them.
        notes.refresh()
        dashboard.setupNeeded = statusBar.setupNeeded
        dashboard.openSetup = { [weak self] in self?.onboarding.show() }

        // Setup's Try it page shows when the shortcut is held (only if setup exists).
        hotkey.onStart = { [weak self] in
            self?.dictation.begin()
            self?.onboardingController?.model.fnChanged(down: true)
        }
        hotkey.onStop = { [weak self] in
            self?.dictation.finish()
            self?.onboardingController?.model.fnChanged(down: false)
        }
        hotkey.onHandsFreeChange = { [weak self] on in
            guard let self else { return }
            // The hint lasts exactly as long as hands-free does.
            guard on else { self.overlay.hideHint(); return }
            self.overlay.showHint("Hands-free. Press \(Preferences.hotkey.name) to finish, Esc to cancel.")
        }
        // Another key while the shortcut is held: an app shortcut, not a dictation.
        hotkey.onInterrupt = { [weak self] in
            self?.dictation.abandon()
            self?.onboardingController?.model.fnChanged(down: false)
        }

        // Which build each working permission belongs to, so after the next
        // update setup can tell a stale grant from a missing one.
        PermissionHistory.recordCurrent()

        // When setup is needed the hotkey is started by the setup window, once
        // it has explained why Accessibility is wanted (which also lets the
        // event tap see the shortcut). Creating the event tap first would make macOS
        // raise its own permission prompt with no context.
        // A first-run setup that macOS interrupted with a relaunch (after a
        // grant) opens again too, on the step it had reached.
        if Onboarding.opensOnLaunch(allGranted: Permissions.allGranted, engineInstalled: SpeechEngine.isInstalled,
                                    interrupted: Onboarding.wasInterrupted(), forced: CommandLine.arguments.contains("--onboarding")) {
            print("talkflowd: opening setup")
            onboarding.show()
        } else {
            hotkey.start()
        }
        LiveEngine.shared.installWakeObserver()

        DispatchQueue.global(qos: .utility).async {
            SpeechEngine.prepareOnLaunch()
            DispatchQueue.main.async { LiveModel.prepare() }
        }
        // A crash can leave the notes engine or the speaker helper running. Synchronous so a notes job started right
        // after launch is never hit by it, and cheap (one ps).
        NotesProcesses.stopLeftovers(reason: "launch")
        FinalPassEngine.prepare()
        startUpdateChecks()
        stopOnSIGTERM()
        print("talkflowd: ready. Hold \(Preferences.hotkey.name) to dictate.")
    }

    /// From the menu bar or the meeting popup. When it cannot start (no permission for the Mac's sound yet,
    /// notes still being written), the window opens on Notes, which says why and how to fix it.
    private func startMeeting(title: String) {
        notes.start(title: title)
        if !notes.isRecording { dashboard.show(.notes) }
    }

    /// A menu bar app has no menus of its own, and text fields only get
    /// Cmd+X/C/V/A and undo through a main menu's key equivalents. Never shown
    /// (the app is an accessory), so it only makes those shortcuts work in the
    /// dashboard's and setup's fields, such as pasting an API key.
    private func installEditMenu() {
        EditMenu.install()
    }

    /// Shortly after launch when online, then every few hours. A newer version
    /// shows as a menu bar item and one notification; both open the dashboard,
    /// where installing is still a click.
    @MainActor
    private func startUpdateChecks() {
        statusBar.onUpdateClicked = { [weak self] in self?.dashboard.show(.settings, anchor: .about) }
        UpdateNotice.shared.onOpen = { [weak self] in self?.dashboard.show(.settings, anchor: .about) }
        Updater.shared.onAvailabilityChange = { [weak self] version in self?.statusBar.setUpdate(version: version) }
        Updater.shared.startBackgroundChecks()
        // Release builds only: one empty POST, once per install (docs/telemetry.md).
        InstallCounter.startWhenOnline()
    }

    /// Clicking the Dock icon, which exists while setup is open (it makes
    /// the app regular so it can be found again behind System Settings).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let onboardingController, onboardingController.model.isActive { onboardingController.show() } else { dashboard.show() }
        return true
    }

    private var termination: DispatchSourceSignal?

    /// launchd and deploy.sh stop talkflow with SIGTERM, which ends the
    /// process without `applicationWillTerminate`, so the final-pass server
    /// it started would be left running. Caught here instead.
    private func stopOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.notes.appWillTerminate()
            NotesProcesses.stopLeftovers(reason: "sigterm")
            self?.dictation?.abandon()
            LiveEngine.shared.stopForQuit()
            FinalPassEngine.stop()
            exit(0)
        }
        source.resume()
        termination = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        notes.appWillTerminate()
        NotesProcesses.stopLeftovers(reason: "quit")
        dictation?.abandon()
        LiveEngine.shared.stopForQuit()
        FinalPassEngine.stop()
    }
}
