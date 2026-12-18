using Talkflow.Core.Text;

namespace Talkflow.Core;

// Bounded live updates for long holds (LongHold.swift at v0.4.1, a08d7b4 and 4a6eb89).
//
// A hold is split into a settled part, transcribed once as pieces, and an unsettled tail. Live
// updates and the release pass send only the tail, so a request never grows with the hold.

/// <summary>Pure audio analysis for choosing where to cut a long tail (HoldAudio in LongHold.swift).</summary>
public static class HoldAudio
{
    public const int SampleRate = 16000;
    /// <summary>20 ms analysis frame.</summary>
    public const int FrameSamples = 320;
    /// <summary>A settled piece is at least this long, in seconds (300 frames).</summary>
    public const double MinChunk = 6.0;
    /// <summary>The newest audio is never settled, in seconds (150 frames).</summary>
    public const double KeepTail = 3.0;
    /// <summary>0.30 s: a real pause (pass 1).</summary>
    public const int MinPauseFrames = 15;
    /// <summary>0.10 s: a short dip (pass 2, forced only).</summary>
    public const int MinDipFrames = 5;
    /// <summary>0.10 s window for pass 3 (forced only).</summary>
    public const int QuietWindowFrames = 5;
    /// <summary>Absolute floor of the pause threshold (Int16 RMS).</summary>
    public const float SilenceFloorRms = 100;
    /// <summary>Pause threshold = max(floor, 0.15 * the 90th percentile frame RMS of the search window).</summary>
    public const float SilenceRelative = 0.15f;
    /// <summary>A piece with no 20 ms frame at or above this is silent and is not sent.</summary>
    public const float SpeechGateRms = 300;

    /// <summary>RMS of each whole 20 ms frame (a trailing partial frame is dropped), in Int16 units.</summary>
    public static float[] FrameRms(ReadOnlySpan<short> samples)
    {
        int count = samples.Length / FrameSamples;
        var result = new float[count];
        for (int i = 0; i < count; i++) result[i] = Rms(samples.Slice(i * FrameSamples, FrameSamples));
        return result;
    }

    static float Rms(ReadOnlySpan<short> samples)
    {
        if (samples.IsEmpty) return 0;
        double sum = 0;
        foreach (short sample in samples)
        {
            double v = sample;
            sum += v * v;
        }
        return (float)Math.Sqrt(sum / samples.Length);
    }

    /// <summary>True when no frame reaches <see cref="SpeechGateRms"/>. Empty is silent; a piece shorter than a frame counts as one frame.</summary>
    public static bool IsSilent(ReadOnlySpan<short> samples)
    {
        if (samples.IsEmpty) return true;
        if (samples.Length < FrameSamples) return Rms(samples) < SpeechGateRms;
        foreach (var rms in FrameRms(samples))
            if (rms >= SpeechGateRms) return false;
        return true;
    }

    /// <summary>
    /// Where to cut the tail, as a sample offset into it (a multiple of <see cref="FrameSamples"/>), with how
    /// the cut was chosen; null for "not now". <paramref name="force"/> is true once the tail is long enough
    /// that a cut is made anyway.
    /// </summary>
    public static (int Offset, string Reason)? FindCut(ReadOnlySpan<short> tail, bool force)
    {
        var rms = FrameRms(tail);
        int n = rms.Length;
        int lo = (int)(MinChunk * SampleRate) / FrameSamples;
        int hi = n - (int)(KeepTail * SampleRate) / FrameSamples;
        if (hi <= lo) return null;

        var sorted = rms[lo..hi];
        Array.Sort(sorted);
        float p90 = sorted[(int)((sorted.Length - 1) * 0.9)];
        float threshold = Math.Max(SilenceFloorRms, SilenceRelative * p90);

        // Maximal runs of quiet frames, clipped to the window.
        var runs = new List<(int Start, int Length)>();
        int? runStart = null;
        for (int frame = lo; frame < hi; frame++)
        {
            if (rms[frame] < threshold)
            {
                runStart ??= frame;
            }
            else if (runStart is { } start)
            {
                runs.Add((start, frame - start));
                runStart = null;
            }
        }
        if (runStart is { } open) runs.Add((open, hi - open));

        for (int i = runs.Count - 1; i >= 0; i--)
            if (runs[i].Length >= MinPauseFrames) return ((runs[i].Start + runs[i].Length / 2) * FrameSamples, "cut at a pause");
        if (!force) return null;
        for (int i = runs.Count - 1; i >= 0; i--)
            if (runs[i].Length >= MinDipFrames) return ((runs[i].Start + runs[i].Length / 2) * FrameSamples, "cut at a short dip");
        if (hi - lo < QuietWindowFrames) return ((lo + (hi - lo) / 2) * FrameSamples, "cut at the quietest point");
        float best = float.MaxValue;
        int bestStart = lo;
        for (int k = lo; k <= hi - QuietWindowFrames; k++)
        {
            float sum = 0;
            for (int i = k; i < k + QuietWindowFrames; i++) sum += rms[i];
            float mean = sum / QuietWindowFrames;
            if (mean <= best)
            {
                best = mean;
                bestStart = k;
            }
        }
        return ((bestStart + 2) * FrameSamples, "cut at the quietest point");
    }
}

/// <summary>The settled part of a hold: the raw small.en text of each settled piece, never changed again (HoldTranscript).</summary>
public sealed class HoldTranscript
{
    readonly List<string> _chunks = new();

    public int SettledSamples { get; private set; }

    /// <summary>Raw text of each settled piece ("" when silent).</summary>
    public IReadOnlyList<string> Chunks => _chunks;

    public string FrozenRaw => Joined(_chunks);
    public bool HasFrozen => FrozenRaw.Length > 0;

    public HoldTranscript Copy()
    {
        var copy = new HoldTranscript { SettledSamples = SettledSamples };
        copy._chunks.AddRange(_chunks);
        return copy;
    }

    /// <summary>Appends the piece that ends at <paramref name="end"/>. A placeholder (whisper narrating silence) is stored as "".</summary>
    public void Settle(int end, string text)
    {
        if (end <= SettledSamples) throw new ArgumentOutOfRangeException(nameof(end), "a settle must move forward");
        var trimmed = text.Trim();
        _chunks.Add(Transcript.IsPlaceholder(trimmed) ? "" : trimmed);
        SettledSamples = end;
    }

    /// <summary>The hypothesis for the whole hold: settled text plus the tail's text.</summary>
    public string Joined(string tail) => Join(FrozenRaw, tail);

    /// <summary>The base prompt plus the last words of the settled text; unchanged when nothing has settled.</summary>
    public string Prompt(string basePrompt) => Prompt(basePrompt, FrozenRaw);

    public static string Joined(IEnumerable<string> texts) =>
        Transcript.JoinSegments(string.Join("\n", texts.Where(t => t.Length > 0)));

    public static string Join(string frozen, string tail)
    {
        if (Transcript.IsPlaceholder(tail)) tail = "";
        if (frozen.Length == 0) return tail;
        if (tail.Length == 0) return frozen;
        return Transcript.JoinSegments(frozen + "\n" + tail);
    }

    /// <summary>The last <see cref="HoldSession.CarryWords"/> words of the settled text, trimmed from the front to <see cref="HoldSession.CarryMaxChars"/>, after the base prompt.</summary>
    public static string Prompt(string basePrompt, string frozen)
    {
        if (frozen.Length == 0) return basePrompt;
        var all = frozen.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var words = new List<string>(all.Skip(Math.Max(0, all.Length - HoldSession.CarryWords)));
        var carry = string.Join(" ", words);
        while (Chars.Count(carry) > HoldSession.CarryMaxChars && words.Count > 0)
        {
            words.RemoveAt(0);
            carry = string.Join(" ", words);
        }
        return basePrompt + " " + carry;
    }
}

/// <summary>Where a hold session reads its audio: the recorder in the app, an array in the tests.</summary>
public interface IHoldAudio
{
    int SampleCount { get; }
    /// <summary>A copy of samples start..end, both clamped to what has been captured.</summary>
    short[] Samples(int start, int end);
}

/// <summary>
/// One hold's transcription (HoldSession in LongHold.swift): live updates over the unsettled tail, settle
/// requests for finished pieces, and the small.en release pass. Call it from one thread (the UI thread), one
/// call at a time; it never runs two requests at once.
///
/// Windows keeps its own request rules where they differ from the Mac: one live request at a time with a
/// long timeout and no cooldown (an abandoned request would only queue the next one in whisper-server), no
/// live request until the audio holds speech, and the cold start's silence cut from a first-piece request.
/// The large model is not run per piece during the hold: the accurate final pass stays a single pass over
/// the whole recording within its budget, and falls back to this session's release pass.
/// </summary>
public sealed class HoldSession
{
    const int Rate = HoldAudio.SampleRate;
    /// <summary>Start looking for a cut once the tail is this long, in seconds.</summary>
    public const double SettleSearchAfter = 15.0;
    /// <summary>From here a cut is made even without a real pause.</summary>
    public const double ForceCutAfter = 22.0;
    /// <summary>Last words of the settled text appended to the prompt.</summary>
    public const int CarryWords = 20;
    /// <summary>The carry is trimmed from the front, whole words, until it is at most this long.</summary>
    public const int CarryMaxChars = 160;
    /// <summary>No live update until this much audio (0.5 s, as before on both platforms).</summary>
    public const int MinLiveSamples = Rate / 2;
    /// <summary>A live or settle request's timeout: only catches a hung server (Dictation.cs, before this port).</summary>
    public const double LiveTimeoutSeconds = 120;

    public enum RequestKind { Tick, Settle, Final }

    public sealed record Answer(string Text, double Elapsed, int Segments = 1);

    /// <summary>One request to small.en; null when it failed.</summary>
    public delegate Task<Answer?> Transcribe(byte[] wav, string prompt, RequestKind kind, double audioSeconds);

    /// <summary>
    /// What a tick did. <see cref="Kind"/> is the request it sent (null: none); <see cref="Elapsed"/> its time
    /// when it answered. <see cref="Hypothesis"/> is the raw text of the whole hold so far (null: nothing new
    /// to show); <see cref="AfterSettle"/> marks the first one after a settle, which the caller re-anchors.
    /// </summary>
    public readonly record struct Update(string? Hypothesis, bool AfterSettle, RequestKind? Kind, double? Elapsed);

    /// <summary>
    /// The timeout for a request: live and settle requests only catch a hung server; the release pass gets
    /// 20 s plus 2 s per second of audio, as Dictation.cs gave the whole recording before this port.
    /// </summary>
    public static TimeSpan Timeout(RequestKind kind, double audioSeconds) =>
        kind == RequestKind.Final ? TimeSpan.FromSeconds(20 + 2 * audioSeconds) : TimeSpan.FromSeconds(LiveTimeoutSeconds);

    readonly IHoldAudio _source;
    readonly Func<string> _basePrompt;
    readonly Transcribe _transcribe;
    readonly HoldTranscript _transcript = new();
    bool _inFlight;
    bool _pendingAfterSettle;
    bool _stopped;
    int _generation;

    public HoldSession(IHoldAudio source, Func<string> basePrompt, Transcribe transcribe)
    {
        _source = source;
        _basePrompt = basePrompt;
        _transcribe = transcribe;
    }

    /// <summary>A piece was settled: its length, the tail it was cut from (seconds) and how the cut was chosen. For the log.</summary>
    public event Action<double, double, string>? Settled;

    /// <summary>A live or settle request is out.</summary>
    public bool InFlight => _inFlight;

    public int SettledSamples => _transcript.SettledSamples;
    public IReadOnlyList<string> Chunks => _transcript.Chunks;

    // MARK: - Live updates

    public async Task<Update> Tick()
    {
        if (_stopped || _inFlight) return default;
        int total = _source.SampleCount;
        if (total < MinLiveSamples) return default;
        int start = _transcript.SettledSamples;
        int tailLength = total - start;

        if (tailLength >= SettleSearchAfter * Rate)
        {
            var tail = _source.Samples(start, total);
            if (HoldAudio.FindCut(tail, force: tailLength >= ForceCutAfter * Rate) is { Offset: > 0 } cut)
            {
                var piece = tail[..cut.Offset];
                int end = start + cut.Offset;
                double tailSeconds = (double)tailLength / Rate;
                if (HoldAudio.IsSilent(piece))
                {
                    _transcript.Settle(end, "");
                    Settled?.Invoke((double)piece.Length / Rate, tailSeconds, "silence");
                    // No words moved, so nothing to re-anchor: this tick's update goes on.
                }
                else
                {
                    return await SendSettle(piece, end, tailSeconds, cut.Reason);
                }
            }
        }
        return await SendTick(total);
    }

    async Task<Update> SendSettle(short[] piece, int end, double tailSeconds, string reason)
    {
        int generation = _generation;
        double seconds = (double)piece.Length / Rate;
        var prompt = _transcript.Prompt(_basePrompt());
        Answer? answer;
        _inFlight = true;
        try
        {
            answer = await _transcribe(Wav.FromSamples(piece, Rate), prompt, RequestKind.Settle, seconds);
        }
        finally
        {
            _inFlight = false;
        }
        if (generation != _generation || answer is null) return new Update(null, false, RequestKind.Settle, answer?.Elapsed);
        _transcript.Settle(end, answer.Text);
        _pendingAfterSettle = true;
        Settled?.Invoke(seconds, tailSeconds, reason);
        return new Update(null, false, RequestKind.Settle, answer.Elapsed);
    }

    async Task<Update> SendTick(int total)
    {
        var tail = _source.Samples(_transcript.SettledSamples, total);
        if (_transcript.HasFrozen)
        {
            if (HoldAudio.IsSilent(tail)) return Emit(_transcript.Joined(""), null, null);
        }
        else
        {
            // Nothing loud enough to be speech yet: a request for silence would only queue ahead of the real ones.
            var sound = SpeechGate.Analyze(tail);
            if (!sound.HasSpeech) return default;
            tail = SpeechGate.TrimLeading(tail, sound).ToArray();
        }
        var wav = Wav.FromSamples(tail, Rate);
        int generation = _generation;
        var prompt = _transcript.Prompt(_basePrompt());
        Answer? answer;
        _inFlight = true;
        try
        {
            answer = await _transcribe(wav, prompt, RequestKind.Tick, (double)tail.Length / Rate);
        }
        finally
        {
            _inFlight = false;
        }
        if (generation != _generation || answer is null) return new Update(null, false, RequestKind.Tick, answer?.Elapsed);
        var text = Transcript.IsPlaceholder(answer.Text) ? "" : answer.Text;
        // A no-speech update leaves the committer alone.
        if (text.Length == 0 && !_transcript.HasFrozen) return new Update(null, false, RequestKind.Tick, answer.Elapsed);
        return Emit(_transcript.Joined(text), RequestKind.Tick, answer.Elapsed);
    }

    Update Emit(string raw, RequestKind? kind, double? elapsed)
    {
        bool after = _pendingAfterSettle;
        _pendingAfterSettle = false;
        return new Update(raw, after, kind, elapsed);
    }

    // MARK: - Release

    /// <summary>
    /// Ends live work the moment the hold ends: a request still out is ignored when it answers, and no new
    /// one is sent. Idempotent.
    /// </summary>
    public void Stop()
    {
        if (_stopped) return;
        _stopped = true;
        _generation++;
    }

    /// <summary>
    /// The release pass over the hold's whole capture (<paramref name="all"/>, the recorder's samples from the
    /// press to the end of its tail): only the unsettled tail is sent, with the settled text as the prompt's
    /// carry, and the answer is the settled text joined to the tail's. With nothing settled it is the request
    /// made before this port, byte for byte (the whole capture, the cold start cut). If the tail's request
    /// fails, the settled text is the answer. <paramref name="transcribe"/> replaces the session's own for
    /// this one call (so the caller can see why it failed). <see cref="Final.How"/> says what was sent, for the log.
    /// </summary>
    public async Task<Final> Finish(short[] all, Transcribe? transcribe = null)
    {
        Stop();
        transcribe ??= _transcribe;
        // Everything the release needs is copied before the first await: the session object is not needed
        // afterwards, so nothing the caller drops can stop the pass from answering (#93 on the Mac).
        var frozen = _transcript.Copy();
        var prompt = frozen.Prompt(_basePrompt());
        int settled = Math.Min(frozen.SettledSamples, all.Length);
        int segmentsBefore = frozen.Chunks.Count(c => c.Length > 0);

        if (settled == 0)
        {
            var sound = SpeechGate.Analyze(all);
            var whole = SpeechGate.TrimLeading(all, sound).ToArray();
            var answer = await transcribe(Wav.FromSamples(whole, Rate), prompt, RequestKind.Final, (double)whole.Length / Rate);
            return new Final(answer, "the whole recording");
        }

        var tail = all[settled..];
        double tailSeconds = (double)tail.Length / Rate;
        string pieces = $"{frozen.Chunks.Count} settled piece(s) ({(double)settled / Rate:F1}s)";
        if (frozen.HasFrozen && HoldAudio.IsSilent(tail))
            return new Final(new Answer(frozen.FrozenRaw, 0, segmentsBefore), $"{pieces}, the {tailSeconds:F1}s tail is silent");

        var result = await transcribe(Wav.FromSamples(tail, Rate), prompt, RequestKind.Final, tailSeconds);
        if (result is null)
            return frozen.HasFrozen
                ? new Final(new Answer(frozen.FrozenRaw, 0, segmentsBefore), $"{pieces}; the {tailSeconds:F1}s tail could not be transcribed, kept the settled text")
                : new Final(null, $"{pieces} and a {tailSeconds:F1}s tail");
        return new Final(new Answer(HoldTranscript.Join(frozen.FrozenRaw, result.Text), result.Elapsed, segmentsBefore + result.Segments),
            $"{pieces} and a {tailSeconds:F1}s tail");
    }

    /// <summary>The release pass's answer (null: it failed and nothing was settled) and what was sent.</summary>
    public sealed record Final(Answer? Result, string How);
}
