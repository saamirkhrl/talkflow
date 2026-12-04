import Foundation

/// The user's settings, from the Settings page. Read at the start of each hold
/// and fixed for its length, so flipping one mid-dictation never changes how a
/// half-finished hold is written.
enum Preferences {
    /// UserDefaults.standard. `--windowpreview` and `--dashboardshot` swap in
    /// a throwaway suite before anything reads a setting (`PreviewSandbox`),
    /// so a test build never changes the real ones.
    static var defaults = UserDefaults.standard

    /// Type into the field while the key is held (the original behaviour).
    /// Off by default: the words are shown in the overlay instead and inserted
    /// once, already corrected, at release - nothing on screen is ever deleted
    /// or retyped, which is what makes a dictation feel smooth.
    static var typeWhileSpeaking: Bool {
        get { defaults.bool(forKey: "typeWhileSpeaking") }
        set { defaults.set(newValue, forKey: "typeWhileSpeaking") }
    }

    /// Transcribe the final pass with the large model when it is installed.
    /// Off by default, an opt-in in Settings: it loads about 800 MB on top of
    /// the small model's 430 MB for every dictation (see `FinalPassEngine`),
    /// which took talkflow from about 460 MB to about 1.2 GB while dictating,
    /// and it is slower at release (1.1-1.3s against 0.3-0.6s). On the
    /// benchmark clips it made 2.6% word errors against small.en's 2.7%. The
    /// small model drives the live caption either way. Until 0.1.12 it was on
    /// by default on Macs with more than 8 GB. Nothing stores the old default
    /// (only the Settings toggle and `FinalPassSpeed` write this key, and the
    /// settings backup copies only stored keys), so a Mac that never touched
    /// it follows the new one.
    static var accurateFinalPass: Bool {
        get { defaults.object(forKey: "accurateFinalPass") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "accurateFinalPass") }
    }

    /// Set once talkflow has found the large model too slow on this Mac and
    /// turned the accurate final pass off (see `FinalPassSpeed`). Kept for good,
    /// and backed up with the settings, because the Mac will not get faster. A
    /// user who turns the pass back on after that is never overruled again.
    static var finalPassTooSlow: Bool {
        get { defaults.bool(forKey: "finalPassTooSlow") }
        set { defaults.set(newValue, forKey: "finalPassTooSlow") }
    }

    /// Let Apple's on-device model suggest punctuation, casing and line breaks
    /// (never words - see `Polish`). Off by default: measured on this M4 it adds
    /// 0.5-1.8s at release, which costs more smoothness than it buys.
    static var aiPolish: Bool {
        get { defaults.bool(forKey: "aiPolish") }
        set { defaults.set(newValue, forKey: "aiPolish") }
    }

    /// Let a model remove words the user took back when the rules leave a spoken
    /// correction in (see `CorrectionModel`). Only ever deletes words. Off by
    /// default (`CorrectionModel.enabledByDefault`): it did not pass its measurement.
    static var aiCorrections: Bool {
        get { defaults.object(forKey: "aiCorrections") as? Bool ?? CorrectionModel.enabledByDefault }
        set { defaults.set(newValue, forKey: "aiCorrections") }
    }

    /// Words whisper is biased towards, learned from the user's own fixes after
    /// a dictation (see `Vocabulary`). Newest first.
    static var learnedWords: [String] {
        get { defaults.stringArray(forKey: "learnedWords") ?? [] }
        set { defaults.set(newValue, forKey: "learnedWords") }
    }

    /// How dictated text is written: capitals and full stops, casual, or all
    /// lowercase. Settings and the menu bar menu both change it.
    static var writingStyle: WritingStyle {
        get { WritingStyle(rawValue: defaults.string(forKey: "writingStyle") ?? "") ?? .formal }
        set {
            defaults.set(newValue.rawValue, forKey: "writingStyle")
            NotificationCenter.default.post(name: .writingStyleChanged, object: nil)
        }
    }

    /// Let Claude Desktop and Claude Code read the user's notes through talkflow's own binary (`talkflowd --mcp`,
    /// see `MCPServer`). Off by default: sharing notes with another app is the user's choice to make, and every
    /// tool is read-only. Read fresh by the MCP process on each request, so changing it needs no restart there.
    static var mcpEnabled: Bool {
        get { defaults.bool(forKey: "mcpEnabled") }
        set { defaults.set(newValue, forKey: "mcpEnabled") }
    }

    /// The user clicked "Not now" on the Notes downloads offer. A link under the Notes list brings it back.
    static var notesDownloadsDeclined: Bool {
        get { defaults.bool(forKey: "notesDownloadsDeclined") }
        set { defaults.set(newValue, forKey: "notesDownloadsDeclined") }
    }

    /// The language dictated in. English by default, which is how talkflow
    /// behaved before there was a choice. Changing it may download the
    /// multilingual live model (`LiveModel`).
    static var language: DictationLanguage {
        get { DictationLanguage(rawValue: defaults.string(forKey: "dictationLanguage") ?? "") ?? .english }
        set { defaults.set(newValue.rawValue, forKey: "dictationLanguage") }
    }

    /// Transcribe the final text with OpenAI, using the user's own key. The
    /// live caption stays on the local model either way.
    static var useOpenAITranscription: Bool {
        get { defaults.bool(forKey: "useOpenAITranscription") }
        set { defaults.set(newValue, forKey: "useOpenAITranscription") }
    }

    /// Run the punctuation pass with Claude, using the user's own key, in
    /// place of Apple's on-device model.
    static var useClaudePunctuation: Bool {
        get { defaults.bool(forKey: "useClaudePunctuation") }
        set { defaults.set(newValue, forKey: "useClaudePunctuation") }
    }

    /// Which Claude model the punctuation pass uses.
    static var claudeModel: ClaudePolish.Model {
        get { ClaudePolish.Model(rawValue: defaults.string(forKey: "claudeModel") ?? "") ?? .opus }
        set { defaults.set(newValue.rawValue, forKey: "claudeModel") }
    }

    /// Retires the "Use my key for meeting notes" switch (0.1.13 and earlier). Meeting notes now use a saved
    /// Anthropic or OpenAI key with no switch, so the old value is removed at launch and never read. Where the
    /// user had turned the switch off, the one-time confirmation is cleared too, so talkflow asks again before
    /// it first sends a transcript instead of starting without asking. The keys themselves are never touched.
    static func retireNotesSwitch(_ d: UserDefaults = defaults) {
        guard let old = d.object(forKey: "notesUseKey") else { return }
        if (old as? Bool) == false { d.removeObject(forKey: "notesConfirmedProvider") }
        d.removeObject(forKey: "notesUseKey")
    }

    /// Sync meeting notes through a folder the user picks, end to end encrypted
    /// (see `EncryptedSync`). Off by default: sync is opt-in, because it is the
    /// one thing that takes a note off this Mac.
    static var syncEnabled: Bool {
        get { defaults.bool(forKey: "syncEnabled") }
        set { defaults.set(newValue, forKey: "syncEnabled") }
    }

    /// The folder the user picked for sync (an iCloud Drive, Dropbox or Google
    /// Drive folder, say), as a path. Nil until they pick one. Not part of the
    /// settings backup: a path is this Mac's own, and the other Mac picks its
    /// own folder (even for the same sync data).
    static var syncFolderPath: String? {
        get { defaults.string(forKey: "syncFolderPath") }
        set { defaults.set(newValue, forKey: "syncFolderPath") }
    }

    /// The model picked for meeting notes, one per provider, so switching key
    /// keeps each choice. Nil (or an unknown id) means the cheapest
    /// (NotesAIModel.defaultModel).
    static var notesAnthropicModel: String? {
        get { defaults.string(forKey: "notesAnthropicModel") }
        set { defaults.set(newValue, forKey: "notesAnthropicModel") }
    }

    static var notesOpenAIModel: String? {
        get { defaults.string(forKey: "notesOpenAIModel") }
        set { defaults.set(newValue, forKey: "notesOpenAIModel") }
    }

    /// The provider ("anthropic" or "openai") the user agreed to send
    /// transcripts to, in the one-time confirmation. Asked again if the
    /// provider in use changes (a key removed or added).
    static var notesConfirmedProvider: String? {
        get { defaults.string(forKey: "notesConfirmedProvider") }
        set { defaults.set(newValue, forKey: "notesConfirmedProvider") }
    }

    /// Two quick taps of the shortcut start a hands-free dictation that keeps
    /// going with the keys up, until the shortcut is pressed again (see
    /// `HotkeyMonitor.handsFree`). On by default.
    static var doubleTapHandsFree: Bool {
        get { defaults.object(forKey: "doubleTapHandsFree") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "doubleTapHandsFree") }
    }

    /// Microsoft Foundry (Azure AI Foundry), used in place of a raw Anthropic or OpenAI key when set up
    /// (see `AzureFoundry`). The endpoint as the user pasted it, the deployment's kind ("claude" or
    /// "openai") and its name. The key itself is in `APIKeys`, never here.
    static var azureEndpoint: String? {
        get { defaults.string(forKey: "azureEndpoint") }
        set { defaults.set(newValue, forKey: "azureEndpoint") }
    }

    static var azureFamily: String? {
        get { defaults.string(forKey: "azureFamily") }
        set { defaults.set(newValue, forKey: "azureFamily") }
    }

    static var azureDeployment: String? {
        get { defaults.string(forKey: "azureDeployment") }
        set { defaults.set(newValue, forKey: "azureDeployment") }
    }

    /// OpenRouter, used after Azure AI Foundry and before the direct keys when set up (see `OpenRouter`). The
    /// model id; the key itself is in `APIKeys`, never here.
    static var openRouterModel: String? {
        get { defaults.string(forKey: "openRouterModel") }
        set { defaults.set(newValue, forKey: "openRouterModel") }
    }

    /// Watch the calendars in macOS Calendar and offer to take notes (and join the call) when a meeting is
    /// about to start (see `CalendarWatcher`). Off by default: turning it on is what asks for calendar access.
    static var calendarEnabled: Bool {
        get { defaults.bool(forKey: "calendarEnabled") }
        set { defaults.set(newValue, forKey: "calendarEnabled") }
    }

    /// Show the small recording bar at the bottom of the screen while a meeting records
    /// (`MeetingWidgetController`). On by default.
    static var meetingWidget: Bool {
        get { defaults.object(forKey: "meetingWidget") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "meetingWidget") }
    }

    /// A click on the menu bar icon shows the menu (as most menu bar apps do). Off: a left click opens the
    /// window and the menu is on right click, talkflow's behaviour before. On by default.
    static var menuClickShowsMenu: Bool {
        get { defaults.object(forKey: "menuClickShowsMenu") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "menuClickShowsMenu") }
    }

    /// The app window's look, from the sidebar's Light mode / Dark mode button: "light" or "dark".
    /// Nil until the button is first used: the window follows the system appearance.
    static var windowLook: WindowLook? {
        get { defaults.string(forKey: "windowLook").flatMap(WindowLook.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: "windowLook") }
    }

    /// The keys held to dictate, from the Settings page. Fn by default.
    /// Stored as "macHotkey" because the keycodes are the Mac's own.
    static var hotkey: HotkeySpec {
        get { (defaults.array(forKey: "macHotkey") as? [[Int]]).flatMap(HotkeySpec.init(stored:)) ?? .fn }
        set {
            defaults.set(newValue.stored, forKey: "macHotkey")
            NotificationCenter.default.post(name: .hotkeyChanged, object: nil)
        }
    }
}

extension Notification.Name {
    /// Posted when the writing style changes, so the menu and the Settings
    /// page stay in step whichever one changed it.
    static let writingStyleChanged = Notification.Name("talkflowWritingStyleChanged")
    /// Posted when talkflow turns the accurate final pass off by itself (see
    /// `FinalPassSpeed`), so the Settings toggle follows.
    static let accurateFinalPassChanged = Notification.Name("talkflowAccurateFinalPassChanged")
    /// Posted while the multilingual live model downloads and when it is
    /// done, so the Settings page can show it (see `LiveModel`).
    static let liveModelChanged = Notification.Name("talkflowLiveModelChanged")
    /// Posted when the shortcut changes, so the key listener follows it.
    static let hotkeyChanged = Notification.Name("talkflowHotkeyChanged")
    /// Posted when the recording bar is turned on or off in Settings.
    static let meetingWidgetChanged = Notification.Name("talkflowMeetingWidgetChanged")
}

/// A look the app window can be pinned to, instead of following the system appearance.
enum WindowLook: String {
    case light, dark
}
