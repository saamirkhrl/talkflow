import ApplicationServices
import CoreGraphics
import Foundation

/// The hold-to-dictate shortcut: modifier keys that must all be held, each
/// group satisfied by any of its keys (left or right Option, say). Fn by
/// default. Only modifier keys, so the listen-only event tap never has to
/// hold back a keystroke from the app being typed into.
struct HotkeySpec: Hashable {
    /// A modifier key, by its virtual keycode.
    enum Key: Int, CaseIterable {
        case fn = 63
        case leftControl = 59, rightControl = 62
        case leftOption = 58, rightOption = 61
        case leftShift = 56, rightShift = 60
        case leftCommand = 55, rightCommand = 54

        /// macOS's own order for modifiers (Control, Option, Shift, Command), Fn first.
        var rank: Int {
            switch self {
            case .fn: return 0
            case .leftControl, .rightControl: return 1
            case .leftOption, .rightOption: return 2
            case .leftShift, .rightShift: return 3
            case .leftCommand, .rightCommand: return 4
            }
        }

        /// Both keys of this one's kind (just Fn for Fn).
        var family: [Key] {
            switch self {
            case .fn: return [.fn]
            case .leftControl, .rightControl: return [.leftControl, .rightControl]
            case .leftOption, .rightOption: return [.leftOption, .rightOption]
            case .leftShift, .rightShift: return [.leftShift, .rightShift]
            case .leftCommand, .rightCommand: return [.leftCommand, .rightCommand]
            }
        }

        var familyName: String {
            switch self {
            case .fn: return "Fn"
            case .leftControl, .rightControl: return "Control"
            case .leftOption, .rightOption: return "Option"
            case .leftShift, .rightShift: return "Shift"
            case .leftCommand, .rightCommand: return "Command"
            }
        }

        var name: String {
            switch self {
            case .fn: return "Fn"
            case .leftControl, .leftOption, .leftShift, .leftCommand: return "Left " + familyName
            case .rightControl, .rightOption, .rightShift, .rightCommand: return "Right " + familyName
            }
        }

        /// The device-dependent flag bit (NX_DEVICE*KEYMASK) that says which
        /// side is down; nil for Fn.
        var deviceMask: UInt64? {
            switch self {
            case .fn: return nil
            case .leftControl: return 0x0001
            case .leftShift: return 0x0002
            case .rightShift: return 0x0004
            case .leftCommand: return 0x0008
            case .rightCommand: return 0x0010
            case .leftOption: return 0x0020
            case .rightOption: return 0x0040
            case .rightControl: return 0x2000
            }
        }

        var familyMask: CGEventFlags {
            switch self {
            case .fn: return .maskSecondaryFn
            case .leftControl, .rightControl: return .maskControl
            case .leftOption, .rightOption: return .maskAlternate
            case .leftShift, .rightShift: return .maskShift
            case .leftCommand, .rightCommand: return .maskCommand
            }
        }

        static let allDeviceMasks: UInt64 = allCases.compactMap(\.deviceMask).reduce(0, |)

        /// Whether this key is down, from a flagsChanged event's flags. Events
        /// without the side bits (some synthetic ones) fall back to the
        /// left-or-right flag.
        func isDown(in flags: CGEventFlags) -> Bool {
            guard let deviceMask else { return flags.contains(.maskSecondaryFn) }
            if flags.rawValue & Self.allDeviceMasks == 0 { return flags.contains(familyMask) }
            return flags.rawValue & deviceMask != 0
        }
    }

    let groups: [[Key]]

    static let fn = HotkeySpec(groups: [[.fn]])

    static let presets: [HotkeySpec] = [
        .fn,
        HotkeySpec(groups: [[.rightOption]]),
        HotkeySpec(groups: [[.rightCommand]]),
        HotkeySpec(groups: [Key.leftControl.family, Key.leftOption.family]),
    ]

    var keys: Set<Key> { Set(groups.joined()) }

    var usesFn: Bool { keys.contains(.fn) }

    /// "Fn", "Right Option", "Control + Option".
    var name: String {
        groups.map { group in
            group.count == 1 ? group[0].name : group[0].familyName
        }.joined(separator: " + ")
    }

    /// For a sentence: "the Fn key", otherwise the name.
    var phrase: String { self == .fn ? "the Fn key" : name }

    /// Every group has a key down, and nothing else is: Command + Right Option
    /// is someone's app shortcut, not a dictation on Right Option.
    func isSatisfied(by held: Set<Key>) -> Bool {
        groups.allSatisfy { group in group.contains(where: held.contains) } && held.isSubset(of: keys)
    }

    /// The shortcut for keys that were held together while recording. A
    /// right-hand key on its own stays that side only (Right Option);
    /// otherwise either side counts (Control + Option).
    static func fromRecorded(_ recorded: Set<Key>) -> HotkeySpec? {
        guard !recorded.isEmpty else { return nil }
        if recorded.count == 1, let key = recorded.first, key.name.hasPrefix("Right") {
            return HotkeySpec(groups: [[key]])
        }
        var groups: [[Key]] = []
        for key in recorded.sorted(by: { $0.rank < $1.rank }) where !groups.contains(key.family) {
            groups.append(key.family)
        }
        return HotkeySpec(groups: groups)
    }

    /// Stored as keycodes: [[58, 61], [59, 62]].
    var stored: [[Int]] { groups.map { $0.map(\.rawValue) } }

    init(groups: [[Key]]) {
        self.groups = groups
    }

    init?(stored: [[Int]]) {
        let groups = stored.map { $0.compactMap(Key.init(rawValue:)) }
        guard !groups.isEmpty, groups.allSatisfy({ !$0.isEmpty }), groups.count == stored.count,
              zip(groups, stored).allSatisfy({ $0.count == $1.count }) else { return nil }
        self.groups = groups
    }
}

/// Listens for the shortcut going down/up via a listen-only CGEventTap on
/// flagsChanged events (modifier keys never generate keyDown/keyUp, only
/// flagsChanged with the changed key's keycode in the event payload). Key
/// downs are watched too, only to notice that another key was pressed while
/// the shortcut was held: that is an app shortcut (Command + C), not a
/// dictation. Which key it was is never looked at.
final class HotkeyMonitor {
    /// The one listener: dictation, setup's Try it page and Settings' Record share it.
    static let shared = HotkeyMonitor()
    static let escapeKeycode: Int64 = 53

    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    /// Another key went down while the shortcut was held.
    var onInterrupt: (() -> Void)?
    /// Hands-free began (true) or ended (false). See `handsFree`.
    var onHandsFreeChange: ((Bool) -> Void)?

    /// Two quick taps of the shortcut start a dictation that keeps going with
    /// the keys up. The next press of the shortcut finishes it, and Escape
    /// cancels it. A second press held past `tapMaximum` is a normal hold
    /// after all, and ends on release. The first tap is an ordinary hold too short to keep
    /// (Dictation discards anything under 0.3 s), so a double tap costs nothing.
    private(set) var handsFree = false
    /// A press shorter than this is a tap.
    static let tapMaximum: TimeInterval = 0.3
    /// The second tap must go down within this long of the first one going up.
    static let doubleTapWindow: TimeInterval = 0.4
    /// Whether two taps start hands-free; read on every press so Settings
    /// applies at once. Settable for the self-test.
    var doubleTapEnabled: () -> Bool = { Preferences.doubleTapHandsFree }
    /// The clock, swappable for the self-test.
    var now: () -> Date = Date.init
    private var pressedAt: Date?
    private var lastTapUp: Date?
    /// The press that started hands-free: its release must not end it.
    private var lockingPress = false
    /// The press that ended hands-free: its release must not start anything.
    private var swallowRelease = false

    var spec: HotkeySpec {
        didSet {
            guard spec != oldValue else { return }
            interruptIfActive()
        }
    }

    private var held: Set<HotkeySpec.Key> = []
    private var active = false
    /// While recording a new shortcut in Settings: the keys pressed so far,
    /// and who to tell when they are all let go.
    private var recorded: Set<HotkeySpec.Key> = []
    private var onRecorded: ((HotkeySpec?) -> Void)?
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var specObserver: NSObjectProtocol?

    init(spec: HotkeySpec = Preferences.hotkey, followsPreferences: Bool = true) {
        self.spec = spec
        guard followsPreferences else { return }
        specObserver = NotificationCenter.default.addObserver(forName: .hotkeyChanged, object: nil, queue: .main) { [weak self] _ in
            self?.spec = Preferences.hotkey
        }
    }

    /// Safe to call repeatedly: it does nothing once the tap exists, and returns
    /// false (rather than giving up for good) while Input Monitoring is still
    /// missing, so setup can retry after the user grants it.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        print("talkflowd: AXIsProcessTrusted at tap setup = \(AXIsProcessTrusted())")

        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.tapDisabledByTimeout.rawValue)
            | (1 << CGEventType.tapDisabledByUserInput.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: hotkeyEventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            print("talkflowd: CGEvent.tapCreate returned nil - neither Accessibility nor Input Monitoring applies to this copy")
            return false
        }

        print("talkflowd: event tap created successfully")
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        print("talkflowd: event tap enabled = \(CGEvent.tapIsEnabled(tap: tap))")
        return true
    }

    var isRunning: Bool { tap != nil }

    /// Captures the next modifier keys pressed together, instead of
    /// dictating. `done` gets the new shortcut, or nil when Escape cancels.
    func record(_ done: @escaping (HotkeySpec?) -> Void) {
        interruptIfActive()
        onRecorded?(nil)
        recorded = []
        onRecorded = done
    }

    func cancelRecording() {
        let done = onRecorded
        onRecorded = nil
        recorded = []
        done?(nil)
    }

    var isRecording: Bool { onRecorded != nil }

    fileprivate func handleEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            print("talkflowd: tap was disabled (\(type)), re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // Events that arrived while the tap was off are gone, the
            // shortcut's key-up among them, so read where the keys are now.
            resync(flags: CGEventSource.flagsState(.combinedSessionState))
            return
        }
        switch type {
        case .flagsChanged:
            flagsChanged(keycode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags)
        case .keyDown:
            // Keystrokes talkflow typed itself (live typing) are not the user's.
            guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }
            keyDown(keycode: event.getIntegerValueField(.keyboardEventKeycode),
                    isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        default:
            break
        }
    }

    /// A modifier went down or up. Internal, not private, for the self-test.
    func flagsChanged(keycode: Int64, flags: CGEventFlags) {
        guard let key = HotkeySpec.Key(rawValue: Int(keycode)) else { return }
        let pressed = key.isDown(in: flags)
        if pressed { held.insert(key) } else { held.remove(key) }
        // A key-up the tap never saw (the lock screen, a secure input field)
        // must not leave a key held forever. Fn is only ever judged by its own
        // events, as it always has been.
        held = held.filter { $0 == .fn || $0 == key || flags.contains($0.familyMask) }

        if onRecorded != nil {
            if pressed { recorded.insert(key) }
            finishRecordingIfReleased()
            return
        }

        let satisfied = spec.groups.allSatisfy({ $0.contains(where: held.contains) })
        if swallowRelease {
            // The press that ended hands-free; nothing happens until it is let go.
            if !satisfied { swallowRelease = false }
            return
        }
        if active {
            if !satisfied {
                active = false
                let started = pressedAt
                pressedAt = nil
                if lockingPress {
                    lockingPress = false
                    // A second press held as long as a normal hold was one: an
                    // accidental tap just before it must not leave the mic
                    // running after the user lets go. It ends like any hold.
                    if let started, now().timeIntervalSince(started) >= Self.tapMaximum {
                        lastTapUp = nil
                        endHandsFree()
                        onStop?()
                    }
                    // Let go after a quick second tap: hands-free carries on.
                    return
                }
                if let started, now().timeIntervalSince(started) < Self.tapMaximum {
                    lastTapUp = now()
                } else {
                    lastTapUp = nil
                }
                onStop?()
            } else if pressed && !spec.keys.contains(key) {
                active = false
                pressedAt = nil
                lastTapUp = nil
                if lockingPress {
                    lockingPress = false
                    endHandsFree()
                }
                onInterrupt?()
            }
        } else if pressed && spec.isSatisfied(by: held) {
            if handsFree {
                // The shortcut again: finish the hands-free dictation.
                endHandsFree()
                swallowRelease = true
                lastTapUp = nil
                onStop?()
                return
            }
            let isSecondTap = lastTapUp.map { now().timeIntervalSince($0) <= Self.doubleTapWindow } ?? false
            lastTapUp = nil
            active = true
            pressedAt = now()
            if isSecondTap && doubleTapEnabled() {
                handsFree = true
                lockingPress = true
                onStart?()
                onHandsFreeChange?(true)
            } else {
                onStart?()
            }
        }
    }

    private func endHandsFree() {
        guard handsFree else { return }
        handsFree = false
        onHandsFreeChange?(false)
    }

    /// Ends hands-free from outside (the menu bar's Stop item): the dictation
    /// is finished as if the shortcut had been pressed.
    func finishHandsFree() {
        guard handsFree else { return }
        lockingPress = false
        active = false
        pressedAt = nil
        endHandsFree()
        onStop?()
    }

    /// Starts a hands-free dictation without the shortcut (the menu bar item).
    func startHandsFree() {
        guard !handsFree, !active, onRecorded == nil else { return }
        handsFree = true
        onStart?()
        onHandsFreeChange?(true)
    }

    /// The keys' real state, for when events were missed (the tap was
    /// disabled). Only lets go of keys, so it can end a hold but never start
    /// one. Internal, not private, for the self-test.
    func resync(flags: CGEventFlags) {
        held = held.filter { $0.isDown(in: flags) }
        if onRecorded != nil {
            finishRecordingIfReleased()
            return
        }
        if swallowRelease, !spec.groups.allSatisfy({ $0.contains(where: held.contains) }) { swallowRelease = false }
        if active, !spec.groups.allSatisfy({ $0.contains(where: held.contains) }) {
            active = false
            pressedAt = nil
            if lockingPress {
                // Hands-free keeps going: only the second tap's key-up was missed.
                lockingPress = false
                return
            }
            print("talkflowd: the shortcut was released while the tap was off, ending the hold")
            onStop?()
        }
    }

    /// Recording a shortcut ends once every key it pressed is up.
    private func finishRecordingIfReleased() {
        guard held.isEmpty, !recorded.isEmpty else { return }
        let done = onRecorded
        let spec = HotkeySpec.fromRecorded(recorded)
        onRecorded = nil
        recorded = []
        done?(spec)
    }

    /// Any other key went down. Internal, not private, for the self-test.
    func keyDown(keycode: Int64, isRepeat: Bool) {
        if onRecorded != nil {
            if keycode == Self.escapeKeycode { cancelRecording() }
            return
        }
        if handsFree && !active {
            // Typing elsewhere during hands-free is allowed; Escape cancels it.
            guard keycode == Self.escapeKeycode, !isRepeat else { return }
            endHandsFree()
            lastTapUp = nil
            onInterrupt?()
            return
        }
        guard active, !isRepeat else { return }
        active = false
        pressedAt = nil
        lastTapUp = nil
        if lockingPress {
            lockingPress = false
            endHandsFree()
        }
        onInterrupt?()
    }

    private func interruptIfActive() {
        let wasHandsFree = handsFree
        lockingPress = false
        endHandsFree()
        guard active || wasHandsFree else { return }
        active = false
        pressedAt = nil
        onInterrupt?()
    }
}

private func hotkeyEventCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
        monitor.handleEvent(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}
