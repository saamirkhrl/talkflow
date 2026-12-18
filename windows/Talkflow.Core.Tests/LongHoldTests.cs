using System.Runtime.CompilerServices;
using Xunit;

namespace Talkflow.Core.Tests;

/// <summary>
/// Bounded live updates for long holds. LH1-LH15, LH22 and LH23-LH24 are the Mac's LongHoldChecks.swift
/// (v0.4.1) with the same audio and expected values (LH16-LH21, the commit point's rebase, are in
/// StreamCommitRebaseTests); the rest pin the Windows session on synthetic audio with a fake engine.
/// </summary>
public class LongHoldTests
{
    static int Count(double seconds) => (int)Math.Round(seconds * 16000, MidpointRounding.AwayFromZero);
    static short[] Tone(double seconds, short amp) => Enumerable.Range(0, Count(seconds)).Select(i => i % 2 == 0 ? amp : (short)-amp).ToArray();
    static short[] Speech(double seconds) => Tone(seconds, 3000);
    static short[] Silence(double seconds) => new short[Count(seconds)];
    static short[] Join(params short[][] parts) => parts.SelectMany(p => p).ToArray();

    // MARK: - LH1-LH8: where to cut

    [Fact]
    public void LH1_CutAtTheLaterPause()
    {
        var c = HoldAudio.FindCut(Join(Speech(7), Silence(0.5), Speech(3.5), Silence(0.4), Speech(4.6)), force: false);
        Assert.Equal((179200, "cut at a pause"), c);
    }

    [Fact]
    public void LH2_LH3_NoPauseInTheWindow()
    {
        var lh2 = Join(Speech(14), Silence(0.5), Speech(1.5));
        Assert.Null(HoldAudio.FindCut(lh2, force: false));
        Assert.Equal((207040, "cut at the quietest point"), HoldAudio.FindCut(lh2, force: true));
    }

    [Fact]
    public void LH4_LH5_ForcedCutAtTheLatestShortDip()
    {
        var lh4 = Join(Speech(7), Silence(0.12), Speech(2.88), Silence(0.12), Speech(10.88), Silence(0.3), Speech(1.7));
        Assert.Equal((160960, "cut at a short dip"), HoldAudio.FindCut(lh4, force: true));
        Assert.Null(HoldAudio.FindCut(lh4, force: false));
    }

    [Fact]
    public void LH6_AQuietishToneIsFoundByTheQuietestWindow()
    {
        Assert.Equal(192640, HoldAudio.FindCut(Join(Speech(12), Tone(0.1, 1000), Speech(10.9)), force: true)?.Offset);
    }

    [Fact]
    public void LH7_AllSilenceCutsInTheMiddleOfTheWindow()
    {
        Assert.Equal(208000, HoldAudio.FindCut(Silence(23), force: false)?.Offset);
    }

    [Fact]
    public void LH8_TheSearchWindowIsEmptyEvenWhenForced()
    {
        Assert.Null(HoldAudio.FindCut(Speech(9), force: true));
    }

    // MARK: - LH9-LH10: frame analysis

    [Fact]
    public void LH9_IsSilent()
    {
        Assert.True(HoldAudio.IsSilent(Silence(2)));
        Assert.False(HoldAudio.IsSilent(Join(Silence(1), Speech(0.02), Silence(1))));
        Assert.True(HoldAudio.IsSilent(Tone(2, 200)));
        Assert.True(HoldAudio.IsSilent(Array.Empty<short>()));
    }

    [Fact]
    public void LH10_FrameRmsOf800SamplesIsTwoFramesOf3000()
    {
        var rms = HoldAudio.FrameRms(Speech(0.05));
        Assert.Equal(2, rms.Length);
        Assert.All(rms, r => Assert.True(Math.Abs(r - 3000) < 0.5));
    }

    // MARK: - LH11-LH15: the settled text

    [Fact]
    public void LH11_AnEmptyTranscriptPassesTheTailAndPromptThrough()
    {
        var t = new HoldTranscript();
        Assert.Equal("Hello world.", t.Joined("Hello world."));
        Assert.Equal("P.", t.Prompt("P."));
        Assert.False(t.HasFrozen);
    }

    [Fact]
    public void LH12_LH13_TheSeamAndASilentPiece()
    {
        var t = new HoldTranscript();
        t.Settle(224000, "We shipped the build.");
        Assert.Equal("We shipped the build and it works.", t.Joined("and it works."));
        Assert.Equal("We shipped the build. It works.", t.Joined("It works."));
        Assert.Equal("We shipped the build.", t.Joined(""));
        Assert.Equal("We shipped the build.", t.Joined("[BLANK_AUDIO]"));
        Assert.Equal(224000, t.SettledSamples);

        t.Settle(300000, "");
        Assert.Equal("We shipped the build.", t.FrozenRaw);
        Assert.Equal(2, t.Chunks.Count);
        Assert.Equal(300000, t.SettledSamples);
    }

    [Fact]
    public void LH14_ThePromptCarriesTheLast20Words()
    {
        var t = new HoldTranscript();
        t.Settle(1, string.Join(" ", Enumerable.Range(1, 30).Select(i => $"w{i}")));
        Assert.Equal("B. " + string.Join(" ", Enumerable.Range(11, 20).Select(i => $"w{i}")), t.Prompt("B."));
    }

    [Fact]
    public void LH15_TheCarryIsTrimmedTo160CharactersByWholeWords()
    {
        var t = new HoldTranscript();
        t.Settle(1, string.Join(" ", Enumerable.Repeat("abcdefghij", 20)));
        Assert.Equal("B. " + string.Join(" ", Enumerable.Repeat("abcdefghij", 14)), t.Prompt("B."));
    }

    [Fact]
    public void ASettleMustMoveForwardAndAPlaceholderIsStoredEmpty()
    {
        var t = new HoldTranscript();
        t.Settle(100, " [BLANK_AUDIO] ");
        Assert.Equal(new[] { "" }, t.Chunks);
        Assert.Throws<ArgumentOutOfRangeException>(() => t.Settle(100, "x"));
    }

    // MARK: - LH22: thresholds

    [Fact]
    public void LH22_ATailUnder15SecondsNeverSearchesForACut()
    {
        Assert.Equal(15, HoldSession.SettleSearchAfter);
        Assert.Equal(22, HoldSession.ForceCutAfter);
        Assert.True((int)(14.99 * 16000) < (int)(HoldSession.SettleSearchAfter * 16000));
    }

    // MARK: - The session, on a fake recorder and engine

    sealed class Audio : IHoldAudio
    {
        public short[] All = Array.Empty<short>();
        public int SampleCount => All.Length;
        public short[] Samples(int start, int end)
        {
            int lo = Math.Clamp(start, 0, All.Length), hi = Math.Clamp(end, lo, All.Length);
            return All[lo..hi];
        }
    }

    sealed record Call(HoldSession.RequestKind Kind, double Seconds, string Prompt, int WavBytes);

    sealed class Engine
    {
        public readonly List<Call> Calls = new();
        public Func<Call, string?> Answer = c => $"{c.Kind.ToString().ToLowerInvariant()} {c.Seconds:F1}";
        public TaskCompletionSource? Gate;

        public async Task<HoldSession.Answer?> Transcribe(byte[] wav, string prompt, HoldSession.RequestKind kind, double seconds)
        {
            var call = new Call(kind, seconds, prompt, wav.Length);
            Calls.Add(call);
            if (Gate is { } gate) await gate.Task;
            return Answer(call) is { } text ? new HoldSession.Answer(text, 0.1) : null;
        }
    }

    static (HoldSession Session, Audio Audio, Engine Engine) NewSession()
    {
        var audio = new Audio();
        var engine = new Engine();
        return (new HoldSession(audio, () => "Base.", engine.Transcribe), audio, engine);
    }

    [Fact]
    public async Task AShortHoldIsTodaysPath()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Join(Silence(0.4), Speech(1));
        var update = await session.Tick();
        // The cold start's silence is not sent (SpeechGate.TrimLeading keeps a short lead-in).
        Assert.InRange(engine.Calls[0].Seconds, 1.0, 1.3);
        Assert.Equal($"tick {engine.Calls[0].Seconds:F1}", update.Hypothesis);
        Assert.False(update.AfterSettle);
        Assert.Equal(HoldSession.RequestKind.Tick, update.Kind);

        audio.All = Join(audio.All, Speech(10));
        await session.Tick();
        Assert.InRange(engine.Calls[1].Seconds, 11.0, 11.3);
        Assert.Equal(0, session.SettledSamples);

        var final = await session.Finish(audio.All);
        Assert.Equal($"final {engine.Calls[2].Seconds:F1}", final.Result?.Text);
        Assert.Equal("the whole recording", final.How);
        // Byte for byte the request made before this port: the whole capture, cold start cut, as Recorder.MakeCapture builds it.
        var sound = SpeechGate.Analyze(audio.All);
        Assert.Equal(Wav.FromSamples(SpeechGate.TrimLeading(audio.All, sound), 16000).Length, engine.Calls[^1].WavBytes);
        Assert.Equal("Base.", engine.Calls[^1].Prompt);
    }

    [Fact]
    public async Task NoRequestBeforeHalfASecondOrBeforeSpeech()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Speech(0.4);
        Assert.Null((await session.Tick()).Kind);
        audio.All = Silence(3);
        Assert.Null((await session.Tick()).Kind);
        Assert.Empty(engine.Calls);
    }

    [Fact]
    public async Task ALongHoldSettlesAtAPauseAndThenSendsOnlyTheTail()
    {
        var (session, audio, engine) = NewSession();
        var settled = new List<string>();
        session.Settled += (piece, tail, reason) => settled.Add($"{piece:F1} {tail:F1} {reason}");
        audio.All = Join(Speech(10), Silence(0.5), Speech(5));

        // The tail is 15.5 s: a piece is cut at the pause and transcribed once, and nothing is shown yet.
        var first = await session.Tick();
        Assert.Equal(HoldSession.RequestKind.Settle, first.Kind);
        Assert.Null(first.Hypothesis);
        Assert.Equal(10.24, engine.Calls[^1].Seconds, 6); // the middle of the pause, on a 20 ms frame
        Assert.Equal(163840, session.SettledSamples);
        Assert.Equal(new[] { "10.2 15.5 cut at a pause" }, settled);

        // The next update covers only the tail, says it follows a settle, and carries the settled words in the prompt.
        audio.All = Join(audio.All, Speech(1));
        var second = await session.Tick();
        Assert.Equal(HoldSession.RequestKind.Tick, second.Kind);
        Assert.Equal(6.26, engine.Calls[^1].Seconds, 6);
        Assert.Equal("Base. settle 10.2", engine.Calls[^1].Prompt);
        Assert.True(second.AfterSettle);
        Assert.Equal("settle 10.2 tick 6.3", second.Hypothesis);
        Assert.False((await session.Tick()).AfterSettle);

        // The release sends the tail only and joins it to the settled text.
        audio.All = Join(audio.All, Speech(2));
        var final = await session.Finish(audio.All);
        Assert.Equal(8.26, engine.Calls[^1].Seconds, 6);
        Assert.Equal(HoldSession.RequestKind.Final, engine.Calls[^1].Kind);
        Assert.Equal("settle 10.2 final 8.3", final.Result?.Text);
        Assert.Equal(2, final.Result?.Segments);
    }

    [Fact]
    public async Task ASilentPieceIsSettledWithoutARequest()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Join(Silence(14), Speech(2));
        var update = await session.Tick();
        Assert.Equal(HoldSession.RequestKind.Tick, update.Kind); // the same tick goes on to the tail
        Assert.Single(engine.Calls);
        Assert.Equal(new[] { "" }, session.Chunks);
        Assert.True(session.SettledSamples > 0);
    }

    [Fact]
    public async Task AFailedSettleIsTriedAgainAndATimeoutDropsNothing()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Join(Speech(10), Silence(0.5), Speech(5));
        engine.Answer = _ => null;
        var failed = await session.Tick();
        Assert.Equal(HoldSession.RequestKind.Settle, failed.Kind);
        Assert.Null(failed.Elapsed);
        Assert.Equal(0, session.SettledSamples);

        engine.Answer = c => "piece";
        await session.Tick();
        Assert.Equal(new[] { "piece" }, session.Chunks);
    }

    [Fact]
    public async Task OneRequestAtATimeAndNoneAfterTheHoldEnds()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Speech(3);
        engine.Gate = new TaskCompletionSource();
        var pending = session.Tick();
        Assert.True(session.InFlight);
        Assert.Null((await session.Tick()).Kind); // a tick while one is out does nothing
        session.Stop();
        engine.Gate.SetResult();
        var late = await pending;
        Assert.Null(late.Hypothesis); // answered after the release: ignored
        Assert.False(session.InFlight);
        Assert.Null((await session.Tick()).Kind);
        Assert.Single(engine.Calls);
    }

    [Fact]
    public async Task ASettleThatAnswersAfterTheReleaseIsLeftToTheReleasePass()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Join(Speech(10), Silence(0.5), Speech(5));
        engine.Gate = new TaskCompletionSource();
        var settle = session.Tick();
        session.Stop();
        engine.Gate.SetResult();
        await settle;
        Assert.Equal(0, session.SettledSamples);
        var final = await session.Finish(audio.All);
        Assert.Equal("the whole recording", final.How);
    }

    [Fact]
    public async Task TheReleaseKeepsTheSettledTextWhenTheTailIsSilentOrFails()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Join(Speech(10), Silence(0.5), Speech(5));
        await session.Tick();
        int calls = engine.Calls.Count;

        var silentTail = await session.Finish(Join(audio.All[..session.SettledSamples], Silence(4)));
        Assert.Equal("settle 10.2", silentTail.Result?.Text);
        Assert.Equal(calls, engine.Calls.Count); // nothing sent

        engine.Answer = _ => null;
        var failed = await session.Finish(audio.All);
        Assert.Equal("settle 10.2", failed.Result?.Text);
        Assert.Contains("kept the settled text", failed.How);
    }

    [Fact]
    public async Task TheCallersTranscribeIsUsedForTheRelease()
    {
        var (session, audio, engine) = NewSession();
        audio.All = Speech(2);
        string? sawKind = null;
        var final = await session.Finish(audio.All, (wav, prompt, kind, seconds) =>
        {
            sawKind = kind.ToString();
            return Task.FromResult<HoldSession.Answer?>(null);
        });
        Assert.Equal("Final", sawKind);
        Assert.Null(final.Result);
        Assert.Empty(engine.Calls);
    }

    [Fact]
    public void Timeouts()
    {
        Assert.Equal(TimeSpan.FromSeconds(120), HoldSession.Timeout(HoldSession.RequestKind.Tick, 20));
        Assert.Equal(TimeSpan.FromSeconds(120), HoldSession.Timeout(HoldSession.RequestKind.Settle, 20));
        Assert.Equal(TimeSpan.FromSeconds(30), HoldSession.Timeout(HoldSession.RequestKind.Final, 5));
    }

    // MARK: - LH23-LH24: the release answers after the caller lets go

    [Fact]
    public async Task LH23_LH24_TheReleaseAnswersAfterTheCallerLetsGoAndTheSessionIsFreed()
    {
        var gate = new TaskCompletionSource();
        var (pending, released) = StartReleaseAndLetGo(gate);
        GC.Collect();
        GC.WaitForPendingFinalizers();
        gate.SetResult();
        var final = await pending;
        Assert.Contains("hello there", final.Result?.Text);
        GC.Collect();
        GC.WaitForPendingFinalizers();
        Assert.False(released.IsAlive);
    }

    /// <summary>Starts a release with a slow engine and returns without keeping the session, as Dictation drops it at key-up.</summary>
    [MethodImpl(MethodImplOptions.NoInlining)]
    static (Task<HoldSession.Final>, WeakReference) StartReleaseAndLetGo(TaskCompletionSource gate)
    {
        var session = new HoldSession(new Audio { All = Speech(3) }, () => "", async (_, _, _, _) =>
        {
            await gate.Task;
            return new HoldSession.Answer("hello there", 0.01);
        });
        return (session.Finish(Speech(3)), new WeakReference(session));
    }
}
