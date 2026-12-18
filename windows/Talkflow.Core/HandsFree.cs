namespace Talkflow.Core;

/// <summary>What the shortcut asks of the dictation, in the order it asks.</summary>
public enum ShortcutSignal
{
    /// <summary>Start recording (a hold began, or a hands-free dictation).</summary>
    Start,
    /// <summary>Stop and type what was said.</summary>
    Stop,
    /// <summary>Drop the dictation: another key came with the shortcut, or Esc ended hands-free.</summary>
    Interrupt,
    /// <summary>Hands-free began: the dictation keeps going with the keys up.</summary>
    HandsFreeOn,
    /// <summary>Hands-free ended (finished, cancelled, or a long second press turned out to be a hold).</summary>
    HandsFreeOff,
}

/// <summary>
/// The press, release and double tap logic of the dictation shortcut
/// (HotkeyMonitor in Hotkey.swift at v0.4.1), apart from the keyboard hook so
/// it runs on a fake clock in the tests.
///
/// Two quick taps of the shortcut start a dictation that keeps going with the
/// keys up. The next press of the shortcut finishes it, and Escape cancels it.
/// A second press held past <see cref="TapMaximumSeconds"/> is a normal hold
/// after all, and ends on release. The first tap is an ordinary hold too short
/// to keep (HoldCheck drops anything under 0.3 s), so a double tap costs nothing.
///
/// The hook decides what a key means for the shortcut (whether every group is
/// held, whether the key belongs to it) and calls one method per key event;
/// each returns what the dictation must do. Not thread-safe: the caller holds
/// its own lock.
/// </summary>
public sealed class HandsFree
{
    /// <summary>A press shorter than this is a tap (Hotkey.swift:182, tapMaximum).</summary>
    public const double TapMaximumSeconds = 0.3;
    /// <summary>The second tap must go down within this long of the first one going up (Hotkey.swift:184, doubleTapWindow).</summary>
    public const double DoubleTapWindowSeconds = 0.4;

    static readonly IReadOnlyList<ShortcutSignal> Nothing = Array.Empty<ShortcutSignal>();

    readonly Func<TimeSpan> _now;
    TimeSpan? _pressedAt;
    TimeSpan? _lastTapUp;
    /// <summary>The press that started hands-free: its release must not end it (unless it was held like a hold).</summary>
    bool _lockingPress;
    /// <summary>The press that ended hands-free: its release must not start anything.</summary>
    bool _swallowRelease;

    /// <param name="now">A clock that only moves forward (a Stopwatch's elapsed time; a fake one in the tests).</param>
    public HandsFree(Func<TimeSpan> now)
    {
        _now = now;
    }

    /// <summary>Whether two taps start hands-free; read on every press, so Settings applies at once.</summary>
    public Func<bool> DoubleTapEnabled { get; set; } = () => true;

    /// <summary>The shortcut is down and counts as a press: a hold, or the second tap that started hands-free.</summary>
    public bool Active { get; private set; }

    /// <summary>A hands-free dictation is running.</summary>
    public bool IsOn { get; private set; }

    /// <summary>Whether the shortcut's own keys belong to talkflow right now: a press, or the press that finished hands-free.</summary>
    public bool OwnsKeys => Active || _swallowRelease;

    /// <summary>Whether a dictation started by the shortcut is still the shortcut's to end: a press, or hands-free.</summary>
    public bool Engaged => Active || IsOn;

    /// <summary>A key went down.</summary>
    /// <param name="satisfied">Every group of the shortcut is held now, this key included.</param>
    /// <param name="partOfShortcut">The key is one of the shortcut's.</param>
    /// <param name="repeat">Auto-repeat of a key already down.</param>
    /// <param name="escape">The key is Escape.</param>
    public IReadOnlyList<ShortcutSignal> KeyDown(bool satisfied, bool partOfShortcut, bool repeat, bool escape)
    {
        if (_swallowRelease)
        {
            // The press that ended hands-free; nothing happens until it is let go.
            if (!satisfied) _swallowRelease = false;
            return Nothing;
        }
        var signals = new List<ShortcutSignal>();
        if (Active)
        {
            if (!satisfied) return Release(signals);
            if (!repeat && !partOfShortcut)
            {
                // Another key with the shortcut: an app shortcut, not a dictation.
                Active = false;
                _pressedAt = null;
                _lastTapUp = null;
                if (_lockingPress)
                {
                    _lockingPress = false;
                    EndHandsFree(signals);
                }
                signals.Add(ShortcutSignal.Interrupt);
            }
            return signals;
        }
        if (satisfied)
        {
            if (IsOn)
            {
                // The shortcut again: finish the hands-free dictation.
                EndHandsFree(signals);
                _swallowRelease = true;
                _lastTapUp = null;
                signals.Add(ShortcutSignal.Stop);
                return signals;
            }
            var now = _now();
            bool secondTap = _lastTapUp is { } up && (now - up).TotalSeconds <= DoubleTapWindowSeconds;
            _lastTapUp = null;
            Active = true;
            _pressedAt = now;
            signals.Add(ShortcutSignal.Start);
            if (secondTap && DoubleTapEnabled())
            {
                IsOn = true;
                _lockingPress = true;
                signals.Add(ShortcutSignal.HandsFreeOn);
            }
            return signals;
        }
        if (IsOn && escape && !repeat)
        {
            // Typing elsewhere during hands-free is allowed; Escape cancels it.
            EndHandsFree(signals);
            _lastTapUp = null;
            signals.Add(ShortcutSignal.Interrupt);
        }
        return signals;
    }

    /// <summary>A key came up; <paramref name="satisfied"/> is whether every group is still held.</summary>
    public IReadOnlyList<ShortcutSignal> KeyUp(bool satisfied)
    {
        if (_swallowRelease)
        {
            if (!satisfied) _swallowRelease = false;
            return Nothing;
        }
        if (!Active || satisfied) return Nothing;
        return Release(new List<ShortcutSignal>());
    }

    /// <summary>
    /// The keys were found up without a key-up event (the lock screen, a UAC
    /// prompt, or the release watchdog polling the keys). Only lets go, so it
    /// can end a hold but never start one.
    ///
    /// Windows departs from the Mac's resync here on purpose: the Mac resyncs
    /// only when its event tap was switched off, so it keeps a locking press's
    /// hands-free going whatever its length. Windows also polls the keys every
    /// 250 ms during a dictation, and a poll can see a release a moment before
    /// the hook does; it must then decide exactly as the key-up would, or a long
    /// second press would leave the microphone running.
    /// </summary>
    public IReadOnlyList<ShortcutSignal> Resync(bool satisfied) => KeyUp(satisfied);

    /// <summary>Starts a hands-free dictation without the shortcut (the tray's Start dictation).</summary>
    public IReadOnlyList<ShortcutSignal> StartHandsFree()
    {
        if (IsOn || Active) return Nothing;
        IsOn = true;
        return new[] { ShortcutSignal.Start, ShortcutSignal.HandsFreeOn };
    }

    /// <summary>Ends hands-free from outside (the tray): finished as if the shortcut had been pressed.</summary>
    public IReadOnlyList<ShortcutSignal> FinishHandsFree()
    {
        if (!IsOn) return Nothing;
        _lockingPress = false;
        Active = false;
        _pressedAt = null;
        var signals = new List<ShortcutSignal>();
        EndHandsFree(signals);
        signals.Add(ShortcutSignal.Stop);
        return signals;
    }

    /// <summary>
    /// The shortcut changed, or a new one is being recorded: whatever was
    /// under way is dropped (interruptIfActive in Hotkey.swift).
    /// </summary>
    public IReadOnlyList<ShortcutSignal> Interrupt()
    {
        var signals = new List<ShortcutSignal>();
        bool wasOn = IsOn;
        _lockingPress = false;
        EndHandsFree(signals);
        if (!Active && !wasOn) return signals;
        Active = false;
        _pressedAt = null;
        signals.Add(ShortcutSignal.Interrupt);
        return signals;
    }

    /// <summary>The shortcut is no longer held while a press was active.</summary>
    List<ShortcutSignal> Release(List<ShortcutSignal> signals)
    {
        var now = _now();
        Active = false;
        var started = _pressedAt;
        _pressedAt = null;
        double? heldSeconds = started is { } at ? (now - at).TotalSeconds : null;
        bool tap = heldSeconds < TapMaximumSeconds;
        if (_lockingPress)
        {
            _lockingPress = false;
            // A second press held as long as a normal hold was one: an
            // accidental tap just before it must not leave the microphone
            // running after the user lets go. It ends like any hold.
            if (heldSeconds >= TapMaximumSeconds)
            {
                _lastTapUp = null;
                EndHandsFree(signals);
                signals.Add(ShortcutSignal.Stop);
            }
            // Let go after a quick second tap: hands-free carries on.
            return signals;
        }
        _lastTapUp = tap ? now : null;
        signals.Add(ShortcutSignal.Stop);
        return signals;
    }

    void EndHandsFree(List<ShortcutSignal> signals)
    {
        if (!IsOn) return;
        IsOn = false;
        signals.Add(ShortcutSignal.HandsFreeOff);
    }
}
