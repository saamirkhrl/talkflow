using Xunit;

namespace Talkflow.Core.Tests;

/// <summary>
/// The shortcut's double tap, on a fake clock. The first block is the Mac's
/// own hotkey checks (the "doubletap:" lines in StreamSelfTest.swift at
/// v0.4.1, 32cf2bb and 075e461), step for step with the same timings; the
/// rest pins what the Windows hook adds (other keys, auto-repeat, the release
/// watchdog's resync).
/// </summary>
public class HandsFreeTests
{
    /// <summary>A one-key shortcut pressed and let go on a clock the test moves (fn(_:after:) in StreamSelfTest.swift).</summary>
    sealed class Tapper
    {
        TimeSpan _clock = TimeSpan.FromSeconds(1000);
        public readonly HandsFree Machine;
        public readonly List<string> Events = new();

        public Tapper(bool doubleTap = true)
        {
            Machine = new HandsFree(() => _clock) { DoubleTapEnabled = () => doubleTap };
        }

        public bool DoubleTap { set => Machine.DoubleTapEnabled = () => value; }

        void Record(IReadOnlyList<ShortcutSignal> signals)
        {
            foreach (var signal in signals)
                Events.Add(signal switch
                {
                    ShortcutSignal.Start => "start",
                    ShortcutSignal.Stop => "stop",
                    ShortcutSignal.Interrupt => "interrupt",
                    ShortcutSignal.HandsFreeOn => "handsfree",
                    _ => "handsfree-off",
                });
        }

        void Wait(double seconds) => _clock += TimeSpan.FromSeconds(seconds);

        /// <summary>The shortcut goes down (true) or up (false) after <paramref name="seconds"/>.</summary>
        public void Shortcut(bool down, double after)
        {
            Wait(after);
            Record(down ? Machine.KeyDown(satisfied: true, partOfShortcut: true, repeat: false, escape: false) : Machine.KeyUp(satisfied: false));
        }

        /// <summary>A key that is not part of the shortcut, pressed with nothing of the shortcut held.</summary>
        public void Type(bool escape = false, bool repeat = false, bool shortcutHeld = false) =>
            Record(Machine.KeyDown(satisfied: shortcutHeld, partOfShortcut: false, repeat: repeat, escape: escape));

        public void Resync(bool satisfied = false, double after = 0)
        {
            Wait(after);
            Record(Machine.Resync(satisfied));
        }

        public void Start() => Record(Machine.StartHandsFree());
        public void Finish() => Record(Machine.FinishHandsFree());
        public void Interrupt() => Record(Machine.Interrupt());

        /// <summary>Tap, tap, both quick: hands-free is on and the keys are up.</summary>
        public void DoubleTapNow()
        {
            Shortcut(true, after: 5); Shortcut(false, after: 0.1); Shortcut(true, after: 0.1); Shortcut(false, after: 0.1);
        }
    }

    static readonly string[] TwoTaps = { "start", "stop", "start", "handsfree" };

    // MARK: - The Mac's checks

    [Fact]
    public void TwoQuickTapsStartHandsFreeAndTheNextPressFinishesIt()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.2);
        Assert.Equal(TwoTaps, t.Events); // doubletap: two quick taps start hands-free
        Assert.True(t.Machine.IsOn);

        t.Shortcut(false, after: 0.1);
        Assert.Equal(4, t.Events.Count); // doubletap: letting go keeps hands-free going
        Assert.True(t.Machine.IsOn);

        t.Type();
        Assert.Equal(4, t.Events.Count); // doubletap: typing does not end hands-free
        Assert.True(t.Machine.IsOn);

        t.Shortcut(true, after: 5);
        Assert.Equal(new[] { "handsfree-off", "stop" }, t.Events.TakeLast(2)); // doubletap: the next press finishes it
        Assert.False(t.Machine.IsOn);

        t.Shortcut(false, after: 0.1);
        Assert.Equal(6, t.Events.Count); // doubletap: the finishing press's release is quiet
    }

    [Fact]
    public void ALongSecondPressIsANormalHold()
    {
        // An accidental tap just before a normal hold: the hold ends on release
        // like any other, with hands-free on and off again in between (075e461).
        var t = new Tapper();
        t.Shortcut(true, after: 5); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.2); t.Shortcut(false, after: 1.0);
        Assert.False(t.Machine.IsOn);
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "stop" }, t.Events);

        t.Shortcut(true, after: 5); t.Shortcut(false, after: 1.0);
        Assert.Equal(new[] { "start", "stop" }, t.Events.TakeLast(2)); // doubletap: and leaves nothing behind
        Assert.False(t.Machine.IsOn);
        Assert.False(t.Machine.Engaged);
    }

    [Fact]
    public void AShortSecondPressStillLocks()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 5); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.2); t.Shortcut(false, after: 0.1);
        Assert.True(t.Machine.IsOn);
        Assert.Equal(TwoTaps, t.Events);

        t.Shortcut(true, after: 3);
        Assert.False(t.Machine.IsOn); // doubletap: and the next press ends it
        Assert.Equal(new[] { "handsfree-off", "stop" }, t.Events.TakeLast(2));

        t.Shortcut(false, after: 0.1);
        Assert.Equal(6, t.Events.Count); // doubletap: with a quiet release
    }

    [Fact]
    public void ASlowSecondTapIsANormalHold()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 5); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.6);
        Assert.Equal(new[] { "start", "stop", "start" }, t.Events);
        Assert.False(t.Machine.IsOn);

        t.Shortcut(false, after: 1);
        Assert.Equal(new[] { "start", "stop", "start", "stop" }, t.Events); // doubletap: and ends on release
    }

    [Fact]
    public void ALongHoldThenATapIsNotADoubleTap()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 5); t.Shortcut(false, after: 1.0); t.Shortcut(true, after: 0.1);
        Assert.Equal(new[] { "start", "stop", "start" }, t.Events);
        Assert.False(t.Machine.IsOn);
    }

    [Fact]
    public void EscapeCancelsHandsFree()
    {
        var t = new Tapper();
        t.DoubleTapNow();
        t.Type(escape: true);
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "interrupt" }, t.Events);
        Assert.False(t.Machine.IsOn);
    }

    [Fact]
    public void AResyncNeverEndsHandsFreeAndTheTrayCanFinishIt()
    {
        var t = new Tapper();
        t.DoubleTapNow();
        t.Resync();
        Assert.True(t.Machine.IsOn); // doubletap: a resync never ends hands-free
        Assert.Equal("handsfree", t.Events.Last());

        t.Finish();
        Assert.Equal(new[] { "handsfree-off", "stop" }, t.Events.TakeLast(2)); // doubletap: the menu can finish it
        Assert.False(t.Machine.IsOn);
    }

    [Fact]
    public void OffInSettingsMeansTwoPlainTaps()
    {
        var t = new Tapper(doubleTap: false);
        t.DoubleTapNow();
        Assert.Equal(new[] { "start", "stop", "start", "stop" }, t.Events);
        Assert.False(t.Machine.IsOn);
    }

    [Fact]
    public void TheTrayCanStartHandsFreeAndTheShortcutFinishesIt()
    {
        var t = new Tapper();
        t.Start();
        Assert.Equal(new[] { "start", "handsfree" }, t.Events);
        Assert.True(t.Machine.IsOn);

        t.Shortcut(true, after: 1); t.Shortcut(false, after: 0.1);
        Assert.Equal(new[] { "start", "handsfree", "handsfree-off", "stop" }, t.Events);
    }

    // MARK: - Windows

    [Fact]
    public void ThePlainHoldStillWorks()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 0);
        Assert.True(t.Machine.Active);
        Assert.True(t.Machine.OwnsKeys);
        t.Shortcut(false, after: 2);
        Assert.Equal(new[] { "start", "stop" }, t.Events);
        Assert.False(t.Machine.Engaged);
        Assert.False(t.Machine.OwnsKeys);
    }

    [Fact]
    public void AnotherKeyDuringAHoldInterruptsButRepeatsAndTheShortcutsOwnKeysDoNot()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 0);
        t.Type(repeat: true, shortcutHeld: true);
        Assert.Equal(new[] { "start" }, t.Events);
        t.Shortcut(true, after: 0.5); // a key of the shortcut again (the other Ctrl): still the same hold
        Assert.Equal(new[] { "start" }, t.Events);
        t.Type(shortcutHeld: true);
        Assert.Equal(new[] { "start", "interrupt" }, t.Events);
        Assert.False(t.Machine.Active);
        t.Shortcut(false, after: 0.1);
        Assert.Equal(2, t.Events.Count); // the interrupted hold's release does nothing
    }

    [Fact]
    public void AnInterruptedTapIsNotTheFirstOfADoubleTap()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 0); t.Type(shortcutHeld: true); t.Shortcut(false, after: 0.1);
        t.Shortcut(true, after: 0.1);
        Assert.Equal(new[] { "start", "interrupt", "start" }, t.Events);
        Assert.False(t.Machine.IsOn);
    }

    [Fact]
    public void AnotherKeyDuringTheLockingPressEndsHandsFree()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.1);
        t.Type(shortcutHeld: true);
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "interrupt" }, t.Events);
        Assert.False(t.Machine.Engaged);
    }

    [Fact]
    public void EscapeOnlyCancelsHandsFreeOnceAndNotOnRepeat()
    {
        var t = new Tapper();
        t.Type(escape: true);
        Assert.Empty(t.Events); // nothing running: Escape is just a key

        t.DoubleTapNow();
        t.Type(escape: true, repeat: true);
        Assert.True(t.Machine.IsOn);
        t.Type(escape: true);
        t.Type(escape: true);
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "interrupt" }, t.Events);
    }

    [Fact]
    public void TheFinishingPressOwnsItsKeysUntilLetGoAndItsRepeatsStartNothing()
    {
        var t = new Tapper();
        t.DoubleTapNow();
        t.Shortcut(true, after: 2);
        Assert.False(t.Machine.Active);
        Assert.True(t.Machine.OwnsKeys);
        t.Shortcut(true, after: 0.5); // auto-repeat while still held
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "stop" }, t.Events);
        t.Shortcut(false, after: 0.1);
        Assert.False(t.Machine.OwnsKeys);
        t.Shortcut(true, after: 0.1); // a fresh press after it: a new hold, never a double tap
        Assert.Equal(new[] { "start" }, t.Events.TakeLast(1));
        Assert.False(t.Machine.IsOn);
    }

    [Fact]
    public void TheWindowEdges()
    {
        // Let go after exactly 0.3 s: not a tap.
        var t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.3); t.Shortcut(true, after: 0.1);
        Assert.False(t.Machine.IsOn);

        // Second press exactly 0.4 s after the first went up: still a double tap.
        t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.29); t.Shortcut(true, after: 0.4);
        Assert.True(t.Machine.IsOn);

        // 0.41 s: too late.
        t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.41);
        Assert.False(t.Machine.IsOn);

        // A second press of exactly 0.3 s is a hold, one of 0.29 s a tap.
        t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.1); t.Shortcut(false, after: 0.3);
        Assert.False(t.Machine.IsOn);
        t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.1); t.Shortcut(false, after: 0.29);
        Assert.True(t.Machine.IsOn);
    }

    [Fact]
    public void TheSettingIsReadAtEachPress()
    {
        var t = new Tapper(doubleTap: false);
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1);
        t.DoubleTap = true; // turned on between the taps
        t.Shortcut(true, after: 0.1);
        Assert.True(t.Machine.IsOn);
    }

    [Fact]
    public void AResyncDecidesExactlyAsTheKeyUpWould()
    {
        // The watchdog sees a long locking press let go before the hook does: the hold ends.
        var t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.1);
        t.Resync(after: 2);
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "stop" }, t.Events);
        t.Shortcut(false, after: 0.01); // the hook's own key-up, a moment later
        Assert.Equal(6, t.Events.Count);
        Assert.False(t.Machine.Engaged);

        // A quick locking press seen let go by the watchdog keeps hands-free.
        t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.1);
        t.Resync(after: 0.1);
        Assert.True(t.Machine.IsOn);
        Assert.Equal(TwoTaps, t.Events);

        // A tap whose release the watchdog saw first still counts as the first tap.
        t = new Tapper();
        t.Shortcut(true, after: 0); t.Resync(after: 0.1); t.Shortcut(false, after: 0.01);
        t.Shortcut(true, after: 0.1);
        Assert.Equal(TwoTaps, t.Events);

        // A hold whose key-up never came (the lock screen) ends once; keys still held do nothing.
        t = new Tapper();
        t.Shortcut(true, after: 0);
        t.Resync(satisfied: true, after: 3);
        Assert.Equal(new[] { "start" }, t.Events);
        t.Resync(after: 1);
        t.Resync(after: 1);
        Assert.Equal(new[] { "start", "stop" }, t.Events);
    }

    [Fact]
    public void ChangingTheShortcutDropsWhateverWasUnderWay()
    {
        var t = new Tapper();
        t.Interrupt();
        Assert.Empty(t.Events);

        t.Shortcut(true, after: 0);
        t.Interrupt();
        Assert.Equal(new[] { "start", "interrupt" }, t.Events);

        t = new Tapper();
        t.DoubleTapNow();
        t.Interrupt();
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "interrupt" }, t.Events);
        Assert.False(t.Machine.Engaged);
    }

    [Fact]
    public void TheTrayCannotStartOneOverAHoldOrASecondOne()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 0);
        t.Start();
        Assert.Equal(new[] { "start" }, t.Events);
        t.Shortcut(false, after: 1);

        t.Start();
        t.Start();
        Assert.Equal(new[] { "start", "stop", "start", "handsfree" }, t.Events);
        t.Finish();
        t.Finish();
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "stop" }, t.Events);
    }

    [Fact]
    public void TheTrayFinishingDuringTheLockingPressLeavesItsReleaseQuiet()
    {
        var t = new Tapper();
        t.Shortcut(true, after: 0); t.Shortcut(false, after: 0.1); t.Shortcut(true, after: 0.1);
        t.Finish();
        t.Shortcut(false, after: 1);
        Assert.Equal(new[] { "start", "stop", "start", "handsfree", "handsfree-off", "stop" }, t.Events);
        Assert.False(t.Machine.Engaged);
    }
}
