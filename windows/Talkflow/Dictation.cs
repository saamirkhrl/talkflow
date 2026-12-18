using System;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;
using Talkflow.Core;
using Talkflow.Core.Text;

namespace Talkflow;

/// <summary>
/// The whole dictation pipeline (Dictation.swift). Runs on the UI thread.
///
/// While the shortcut is held, audio is captured and every 0.7 s it is
/// transcribed and shown in the overlay caption. On release the final
/// transcript is rendered once, fully corrected, and typed into the focused
/// field in one go, so nothing is ever typed and then deleted.
///
/// A long hold is cut at a pause into settled pieces, each transcribed once
/// (Talkflow.Core.HoldSession, from LongHold.swift): live updates and the
/// release pass send only the unsettled tail, so no request grows with the
/// hold, and the first update after a settle re-anchors StreamCommit by
/// content (Rebase) before anything more is committed.
///
/// With "type while speaking" on, the words that two transcripts agree on are
/// typed as you speak (StreamCommit), and the field is brought in line with
/// the final transcript at release, within a keystroke budget.
///
/// Nothing here may block the UI thread: the microphone opens and closes on
/// its own thread (Recorder), the screen is read in the background
/// (ScreenContext), and every request to the speech engine is awaited. Each
/// phase logs its steps with timings (StepLog), and every failure is said on
/// the pill instead of the dictation silently vanishing.
///
/// Hands-free (a double tap of the shortcut, or <see cref="StartHandsFree"/>)
/// is the same dictation with the keys up: the shortcut's listener decides
/// when it starts and ends (Talkflow.Core.HandsFree); here it only means a
/// hint above the pill, and a watchdog that leaves it alone.
///
/// A release pass can answer after the next dictation began (a double tap's
/// first tap always does). It then leaves the pill and the tray to the new
/// one: every "take the pill down" below is skipped while a hold records.
/// </summary>
sealed class Dictation
{
    readonly App _app;
    readonly Recorder _recorder = new();
    readonly StreamCommit _stream = new();
    readonly FieldSync _field = new();
    readonly DispatcherTimer _preview;
    readonly DispatcherTimer _watchdog;
    readonly DispatcherTimer _starting;

    /// <summary>A microphone that has delivered nothing this long after the press gets the "starting" pill; a warm one delivers in under 50 ms.</summary>
    const int StartingPillMs = 150;
    /// <summary>How long the microphone keeps listening after release, for the last word still on its way.</summary>
    const int TailMs = 250;
    /// <summary>A preview slower than this pauses the live caption for the rest of the hold (a slow PC).</summary>
    const double PreviewBudgetSeconds = 2.5;
    /// <summary>
    /// Longer than the slowest release path. If a release pass has not answered by then, the pill is taken
    /// down anyway instead of staying on screen; the text still goes in when it answers (Dictation.swift
    /// releaseWatchdog, 60 s).
    /// </summary>
    const double ReleaseWatchdogSeconds = 60;

    bool _recording;
    /// <summary>Finishes under way: a hold's transcription can still run when the next hold has begun.</summary>
    int _finishing;
    bool _heard;
    /// <summary>The recorder's number for the hold in progress, so a late first-audio signal from the last one is ignored.</summary>
    int _recorderHold;
    bool _startingShown;
    DateTime? _startedAt;
    FocusTarget? _target;
    string _lastStreamed = "";
    bool _focusLeft;
    string _leadingSpace = "";
    bool _liveTyping;
    WritingStyle _style = WritingStyle.Formal;
    ScreenContext.Snapshot? _context;
    int _holdNumber;
    /// <summary>The hold in progress's transcription (settled pieces and the live tail); null between holds.</summary>
    HoldSession? _session;
    /// <summary>A settle replaced the front of the text: the next updates re-anchor the commit point first.</summary>
    bool _pendingRebase;
    int _rebaseAttempts;
    bool _previewsPaused;
    int _previews;
    double _slowestPreview;
    (string Text, string? Process)? _lastInsert;
    /// <summary>
    /// The text of the last finished dictation, whether or not it landed, for the tray's "Copy last dictation":
    /// a write into an app with no readable text field cannot be checked, so this is the way back to it.
    /// </summary>
    public string? LastDictation { get; private set; }
    /// <summary>A hands-free dictation is running: the hint is up and the keys are not expected to be held.</summary>
    bool _handsFree;
    /// <summary>This dictation was hands-free and that ended; an Interrupted now is Esc (or a key with the shortcut) cancelling it.</summary>
    bool _handsFreeEnded;
    /// <summary>Bumped when a release pass starts and when it answers; the release watchdog only acts on its own.</summary>
    int _releaseToken;

    public bool IsRecording => _recording;

    /// <summary>A hands-free dictation is running (for the tray: Start dictation becomes Finish dictation).</summary>
    public bool HandsFree => _app.Hotkey.IsHandsFree;

    /// <summary>
    /// The tray's "Start dictation": dictates hands-free until the shortcut is pressed again, Esc cancels,
    /// or <see cref="FinishHandsFree"/>. Does nothing while a hold or a hands-free dictation is running.
    /// The text goes to the app that has the keyboard when it starts, so call it once the tray's menu
    /// has given the foreground back.
    /// </summary>
    public void StartHandsFree() => _app.Hotkey.StartHandsFree();

    /// <summary>The tray's "Finish dictation": types a hands-free dictation, as pressing the shortcut does.</summary>
    public void FinishHandsFree() => _app.Hotkey.FinishHandsFree();

    /// <summary>A hold is being recorded or its text is still being worked out: not a moment to time or start a model.</summary>
    public bool InFlight => _recording || _finishing > 0;

    /// <summary>Counts every hold's start and end, so a speed test can tell whether a dictation overlapped it.</summary>
    public int Activity { get; private set; }

    public Dictation(App app)
    {
        _app = app;
        _recorder.Level += level => _app.Dispatcher.BeginInvoke(() => _app.Overlay.PushLevel(level));
        _recorder.FirstAudio += hold => _app.Dispatcher.BeginInvoke(() => OnFirstAudio(hold));
        _recorder.Failed += message => _app.Dispatcher.BeginInvoke(() =>
        {
            if (!_recording) return;
            Abandon("the microphone could not be opened");
            _app.Overlay.ShowError("Could not use the microphone: " + message);
        });
        _preview = new DispatcherTimer(TimeSpan.FromSeconds(0.7), DispatcherPriority.Normal, (_, _) => TickPreview(), app.Dispatcher) { IsEnabled = false };
        _starting = new DispatcherTimer(TimeSpan.FromMilliseconds(StartingPillMs), DispatcherPriority.Normal, (_, _) => ShowStarting(), app.Dispatcher) { IsEnabled = false };
        // A key-up Windows never delivered (the lock screen) must not leave a hold running. The listener
        // ends it as the key-up would have (a hands-free dictation runs on with the keys up); one the
        // listener no longer knows about is finished here.
        _watchdog = new DispatcherTimer(TimeSpan.FromMilliseconds(250), DispatcherPriority.Normal, (_, _) =>
        {
            if (_recording && !_app.Hotkey.Resync()) Finish();
        }, app.Dispatcher) { IsEnabled = false };
        _app.Hotkey.HandsFreeChanged += OnHandsFreeChanged;
        _app.Hotkey.DoubleTapEnabled = _app.Settings.DoubleTapHandsFree;
        _app.Settings.Changed += () => _app.Hotkey.DoubleTapEnabled = _app.Settings.DoubleTapHandsFree;
    }

    /// <summary>
    /// Hands-free began or ended; always after the Pressed that began it. The hint lasts exactly as long
    /// as hands-free does (AppDelegate.swift, onHandsFreeChange).
    /// </summary>
    void OnHandsFreeChanged(bool on)
    {
        if (on)
        {
            if (!_recording)
            {
                // Begin said why it could not record (no microphone, the engine starting); a hands-free
                // dictation with nothing recording would only swallow the next press of the shortcut.
                Log.Write("hands-free: not started, nothing is recording");
                _app.Hotkey.CancelHandsFree();
                return;
            }
            _handsFree = true;
            Log.Write("hands-free: on");
            _app.Overlay.ShowHint($"Hands-free. Press {_app.Hotkey.Spec.Describe()} to finish, Esc to cancel.");
            return;
        }
        if (!_handsFree) return;
        _handsFree = false;
        _handsFreeEnded = true;
        Log.Write("hands-free: off");
        _app.Overlay.HideHint();
    }

    public void Begin()
    {
        if (_recording) return;
        var steps = new StepLog("begin");
        steps.Next("microphone check");
        var microphone = Microphone.Check();
        if (microphone != Microphone.State.Allowed)
        {
            _app.Overlay.ShowError(Microphone.Describe(microphone));
            _app.ShowOnboarding();
            steps.End($"not recording: microphone {microphone}");
            return;
        }
        if (!SpeechEngine.Small.ModelIsComplete || !SpeechEngine.EngineInstalled)
        {
            _app.Overlay.ShowError("The speech engine isn't set up yet");
            _app.ShowOnboarding();
            steps.End("not recording: setup incomplete");
            return;
        }
        if (!_app.EngineReady)
        {
            // Recording now would end in a transcription that cannot happen.
            if (_app.EngineStarting)
            {
                _app.Overlay.ShowNotice("The speech engine is still starting. Try again in a moment.");
                steps.End("not recording: the engine is starting");
            }
            else
            {
                _app.Overlay.ShowError($"The speech engine is not running. {_app.EngineError} Starting it again...");
                _ = _app.StartEngine();
                steps.End($"not recording: the engine is not running ({_app.EngineError})");
            }
            return;
        }

        _recording = true;
        Activity++;
        _handsFreeEnded = false;
        _heard = false;
        _startingShown = false;
        _startedAt = DateTime.UtcNow;
        _field.Reset();
        _stream.Reset();
        _lastStreamed = "";
        _focusLeft = false;
        _leadingSpace = "";
        _liveTyping = _app.Settings.TypeWhileSpeaking;
        _style = _app.Settings.WritingStyle;
        _previewsPaused = !_app.LivePreviews;
        _previews = 0;
        _slowestPreview = 0;
        _pendingRebase = false;
        _rebaseAttempts = 0;
        steps.Next("focus");
        _target = FocusTarget.Current();

        steps.Next("start recorder");
        _recorderHold = _recorder.Start(); // returns at once; the device opens on the microphone thread
        _session = NewSession();
        _starting.Start();
        steps.Next("tray");
        _app.Tray.SetState(TrayState.Recording);
        steps.Next("pill");
        _app.Overlay.Show();
        _preview.Start();
        _watchdog.Start();
        steps.Next("screen context");
        ReadContext();
        steps.End($"recording into {_target.ProcessName ?? "unknown"}" + (_liveTyping ? ", typing while speaking" : ""));
    }

    /// <summary>StartingPillMs after the press and still nothing from the microphone: tell the user to wait.</summary>
    void ShowStarting()
    {
        _starting.Stop();
        if (!_recording || _heard) return;
        _startingShown = true;
        _app.Overlay.ShowStarting();
        Log.Write("pill: Starting microphone...");
    }

    /// <summary>The device delivered its first buffer: if the pill said it was starting, it now says speak.</summary>
    void OnFirstAudio(int hold)
    {
        if (!_recording || hold != _recorderHold) return;
        _heard = true;
        _starting.Stop();
        if (!_startingShown) return;
        _startingShown = false;
        _app.Overlay.MicrophoneReady();
        Log.Write($"microphone ready {(_startedAt is { } at ? (DateTime.UtcNow - at).TotalMilliseconds : 0):F0} ms after the press");
    }

    /// <summary>Ends a hold without inserting anything (another shortcut was pressed, or the microphone failed).</summary>
    public void Abandon() => Abandon(_handsFreeEnded ? "hands-free was cancelled (Esc, or another key with the shortcut)" : "another key was pressed with the shortcut");

    void Abandon(string why)
    {
        if (!_recording) return;
        _recording = false;
        StopTimers();
        _session?.Stop();
        _session = null;
        _ = _recorder.Stop();
        Dismiss();
        Log.Write($"hold abandoned: {why}");
    }

    public async void Finish()
    {
        if (!_recording) return;
        _finishing++;
        // The safety net for a release pass that never answers (4a6eb89 on the Mac): the pill comes down
        // anyway after ReleaseWatchdogSeconds. Only the latest release's net acts.
        int token = ++_releaseToken;
        DispatcherTimer? net = null;
        net = new DispatcherTimer(TimeSpan.FromSeconds(ReleaseWatchdogSeconds), DispatcherPriority.Normal, (_, _) =>
        {
            net!.Stop();
            if (_releaseToken != token) return;
            _releaseToken++;
            Log.Write($"release pass never answered in {ReleaseWatchdogSeconds:F0}s; pill taken down");
            Dismiss();
        }, _app.Dispatcher);
        net.Start();
        try
        {
            await FinishHold();
        }
        catch (Exception e)
        {
            // Whatever went wrong, the pill and tray must not stay in "writing".
            Log.Write($"finish failed: {e}");
            UiWatchdog.Step = "idle";
            Dismiss();
            _app.Overlay.ShowError("Something went wrong finishing this dictation: " + e.Message);
        }
        finally
        {
            net.Stop();
            if (_releaseToken == token) _releaseToken++;
            _finishing--;
            Activity++;
        }
    }

    async Task FinishHold()
    {
        var steps = new StepLog("finish");
        _recording = false;
        StopTimers();
        // Live work ends with the hold; the release pass below keeps its own reference to the session, so a
        // new hold taking _session cannot stop this one from answering.
        var session = _session;
        _session = null;
        session?.Stop();
        double duration = _startedAt is { } start ? (DateTime.UtcNow - start).TotalSeconds : 0;
        _startedAt = null;
        // The pill stays up until the text is in; a spinning ring shows it is working. Not for a tap, which
        // is dropped in a moment (the first tap of a double tap among them).
        if (duration >= HoldCheck.MinHoldSeconds) _app.Overlay.ShowFinishing();
        steps.Next("stop recorder");
        var capture = await _recorder.Stop(TailMs);
        var wav = capture.Wav;
        // Decided before anything reaches the engine: it answers HTTP 400 to an
        // empty recording, and takes 3 to 5 s on a slow PC to find nothing in a
        // silent one. What is said depends on why there is nothing to send.
        var sound = capture.Sound;
        var hold = HoldCheck.Classify(new HoldCheck.Facts(duration, capture.Buffers, capture.Seconds, sound));
        if (hold != HoldOutcome.Speech)
        {
            Dismiss();
            if (HoldCheck.Message(hold, capture.Device) is { } message)
            {
                if (HoldCheck.IsError(hold)) _app.Overlay.ShowError(message);
                else _app.Overlay.ShowNotice(message);
            }
            string device = capture.Device ?? "not opened yet";
            steps.End(hold switch
            {
                HoldOutcome.TooShort => $"hold was {duration:F2}s, discarded as an accidental tap",
                HoldOutcome.StillStarting => $"the hold ended after {duration:F1}s, before the microphone was delivering ({device}); nothing sent to the engine",
                HoldOutcome.NoAudio => $"no audio from the microphone ({device}) in {duration:F1}s, nothing sent to the engine",
                HoldOutcome.Muted => $"only digital silence from the microphone ({device}) in {duration:F1}s, nothing sent to the engine",
                _ => $"too quiet to be speech: {sound.VoicedMs} ms of sound above {SpeechGate.VoicedRms:F4} RMS (loudest frame {sound.LoudestRms:F4}) in {capture.Seconds:F1}s of audio, nothing sent to the engine",
            });
            return;
        }

        steps.Next("tray");
        if (!_recording) _app.Tray.SetState(TrayState.Processing);
        steps.Next("transcribe");
        var (result, failure) = await TranscribeFinal(wav, duration, session, capture.Samples);
        if (failure?.EngineDown == true) _app.EngineLost();
        if (result is null)
        {
            Dismiss();
            _app.Overlay.ShowError("Could not transcribe: " + (failure?.Message ?? "no answer"));
            steps.End($"failed after {duration:F1}s of audio ({_previews} previews, slowest {_slowestPreview:F1}s): {failure?.Message}");
            return;
        }
        if (Transcript.IsPlaceholder(result.Text))
        {
            Dismiss();
            steps.End($"no speech in {duration:F1}s of audio");
            return;
        }

        steps.Next("render");
        var leading = _liveTyping ? _leadingSpace : LeadingSpaceFromContext();
        var final = Render.Text(result.Text, leading, structure: true, style: _style);
        var verbatim = Render.Text(result.Text, leading, structure: true, corrections: false, style: _style);
        Log.Write($"transcribed {Render.Shape(result.Text, result.Segments)} in {result.Elapsed:F2}s" + (Log.Transcripts ? ": " + result.Text : ""));

        var context = _context;
        if (!_liveTyping && ScreenText.ContinuesSentence(context?.TextBeforeCaret))
            final = ScreenText.LowercasingStart(final, Array.Empty<string>());
        if (ScreenText.IsChat(context?.ProcessName ?? _target?.ProcessName))
        {
            final = ScreenText.ChatStyled(final);
            verbatim = ScreenText.ChatStyled(verbatim);
        }

        if (!_liveTyping && _app.Settings.UseClaudePunctuation && ApiKeys.Has(ApiKeys.Provider.Anthropic))
        {
            steps.Next("Claude punctuation");
            var (polished, error) = await ClaudePolish.Run(final, _app.Settings.ClaudeModel, Array.Empty<string>());
            if (error is not null) _app.Overlay.ShowError(error);
            final = _style.Apply(polished);
        }
        steps.Next("deliver");
        var outcome = await Deliver(final, verbatim, duration);
        steps.End($"{duration:F1}s of audio, {_previews} previews (slowest {_slowestPreview:F1}s), {outcome}");
    }

    /// <summary>Types or copies the text; returns what happened, for the log.</summary>
    async Task<string> Deliver(string final, string verbatim, double duration)
    {
        var kept = final.Trim();
        if (kept.Length > 0) LastDictation = kept;
        string outcome;
        if (_liveTyping)
        {
            Reconcile(final, verbatim);
            outcome = _focusLeft ? "focus left the app, stopped typing" : "typed while speaking";
        }
        else if (Chars.Trim(final).Length > 0)
        {
            // Typing while the shortcut's keys are still down would send
            // Ctrl+letters. Wait (briefly) for the user to let go.
            var waited = System.Diagnostics.Stopwatch.StartNew();
            for (int i = 0; i < 100 && _app.Hotkey.AnyKeyHeld(); i++) await Task.Delay(50);
            if (waited.ElapsedMilliseconds > 100) Log.Write($"waited {waited.ElapsedMilliseconds} ms for the shortcut's keys to come up");
            var now = FocusTarget.Current();
            if (_app.Hotkey.AnyKeyHeld())
                outcome = ToClipboard(final, "a key of the shortcut was still held");
            else if (_target is null || !now.SameAppAs(_target) || now.IsTalkflow && !_app.IsTryItFocused)
                outcome = ToClipboard(final, "focus moved to another app");
            else if (now.IsElevatedAboveUs())
                outcome = ToClipboard(final, "that app runs as administrator, which blocks typing from other apps");
            else
            {
                SyncField(final);
                outcome = $"typed {Chars.Count(final)} characters into {now.ProcessName ?? "unknown"}";
            }
        }
        else
        {
            outcome = "nothing to type";
        }

        if (_field.TypedText.Length > 0)
        {
            long sessions = _app.Stats.RecordSession(_field.TypedText, duration);
            if (sessions > 0) _app.MaybeAskForStar(sessions);
            _lastInsert = (_field.TypedText, _target?.ProcessName);
            ScheduleVocabularyCheck();
        }
        if (_recording && !_liveTyping) _field.Reset();
        // A new hold that began while this one finished owns the pill now: hiding it here left that hold's
        // caption floating on its own, still updating, with no pill.
        if (!_recording) _app.Overlay.Hide();
        KeyboardWriter.WhenDrained(() => _app.Dispatcher.BeginInvoke(() => { if (!_recording) _app.Tray.SetState(TrayState.Idle); }));
        return outcome;
    }

    string ToClipboard(string text, string why)
    {
        var trimmed = text.Trim(' ');
        for (int attempt = 0; attempt < 5; attempt++)
        {
            try
            {
                Clipboard.SetText(trimmed);
                _app.Overlay.ShowNotice("Copied to the clipboard: press Ctrl+V to paste");
                return $"copied to the clipboard ({why})";
            }
            catch (System.Runtime.InteropServices.COMException)
            {
                System.Threading.Thread.Sleep(40);
            }
        }
        _app.Overlay.ShowError("Could not type or copy the dictation");
        return $"could not type ({why}) or copy it";
    }

    /// <summary>A space goes first when the caret sits right after a word.</summary>
    string LeadingSpaceFromContext()
    {
        var before = _context?.TextBeforeCaret;
        if (string.IsNullOrEmpty(before)) return "";
        char last = before[^1];
        return char.IsWhiteSpace(last) || "([{\"'“‘/-".Contains(last) ? "" : " ";
    }

    // MARK: - Transcription

    string Prompt => ScreenText.Prompt(Transcriber.VocabularyPrompt, Array.Empty<string>(), _app.Settings.LearnedWords);

    /// <summary>small.en for one of a session's requests, with its timeout (HoldSession.Timeout).</summary>
    static async Task<HoldSession.Answer?> SmallTranscribe(byte[] wav, string prompt, HoldSession.RequestKind kind, double seconds)
    {
        var (result, _) = await Transcriber.Transcribe(wav, SpeechEngine.Small.InferenceUrl, HoldSession.Timeout(kind, seconds), prompt);
        return result is null ? null : new HoldSession.Answer(result.Text, result.Elapsed, result.Segments);
    }

    HoldSession NewSession()
    {
        var session = new HoldSession(_recorder, () => Prompt, SmallTranscribe);
        session.Settled += (piece, tail, reason) => Log.Write($"settled {piece:F1}s of a {tail:F1}s tail ({reason})");
        return session;
    }

    /// <summary>
    /// The final text. OpenAI and the accurate final pass get the whole recording, as before; small.en (the
    /// default, and the fallback for both) gets the session's release pass: only the unsettled tail, joined
    /// to the text of the pieces settled during the hold. A failure can come with a result: the settled text,
    /// when the tail's request failed.
    /// </summary>
    async Task<(Transcriber.Result? Result, Transcriber.Failure? Failure)> TranscribeFinal(byte[] wav, double duration, HoldSession? session, short[] samples)
    {
        var prompt = Prompt;
        if (_app.Settings.UseOpenAITranscription && ApiKeys.Has(ApiKeys.Provider.OpenAI))
        {
            var (result, error) = await CloudTranscriber.Transcribe(wav, prompt);
            if (result is not null)
            {
                Log.Write($"final pass via OpenAI {CloudTranscriber.Model} in {result.Elapsed:F2}s");
                return (result, null);
            }
            _app.Overlay.ShowError(error + ", used this PC instead");
        }
        if (_app.Settings.AccurateFinalPass && _app.FinalPassUsable)
        {
            // A budget, not a hang: past it, small.en answers instead.
            var budget = TimeSpan.FromSeconds(3 + 0.5 * duration);
            var (large, _) = await Transcriber.Transcribe(wav, SpeechEngine.Large.InferenceUrl, budget, prompt);
            if (large is not null)
            {
                Log.Write("final pass via large-v3-turbo");
                return (large, null);
            }
            Log.Write($"final-pass model did not answer within {budget.TotalSeconds:F1}s, falling back to small.en");
        }
        // Longer recordings take longer, most of all on a slow PC.
        if (session is null) return await Transcriber.Transcribe(wav, SpeechEngine.Small.InferenceUrl, TimeSpan.FromSeconds(20 + 2 * duration), prompt);
        Transcriber.Failure? failure = null;
        var final = await session.Finish(samples, async (tail, tailPrompt, kind, seconds) =>
        {
            var (result, why) = await Transcriber.Transcribe(tail, SpeechEngine.Small.InferenceUrl, HoldSession.Timeout(kind, seconds), tailPrompt);
            failure = why;
            return result is null ? null : new HoldSession.Answer(result.Text, result.Elapsed, result.Segments);
        });
        if (session.SettledSamples > 0) Log.Write($"release pass: {final.How}");
        return (final.Result is { } answer ? new Transcriber.Result(answer.Text, answer.Elapsed, answer.Segments) : null, failure);
    }

    async void TickPreview()
    {
        if (!_recording || _previewsPaused || _session is not { } session || session.InFlight) return;
        int hold = _holdNumber;
        // No short timeout: whisper-server finishes a request even after the
        // client gives up, so an abandoned preview would only queue the next
        // one, and the final text, behind it. One request at a time (the
        // session's), always waited for. A tick either settles a piece of a
        // long hold or updates the caption from the unsettled tail.
        var update = await session.Tick();
        if (hold != _holdNumber || session != _session) return;
        if (update.Kind == HoldSession.RequestKind.Tick)
        {
            _previews++;
            if (update.Elapsed is { } elapsed)
            {
                _slowestPreview = Math.Max(_slowestPreview, elapsed);
                if (elapsed > PreviewBudgetSeconds && !_previewsPaused)
                {
                    // The caption is a nicety; the final text must not wait behind it.
                    _previewsPaused = true;
                    Log.Write($"live caption paused for this hold: a preview took {elapsed:F1}s");
                }
            }
        }
        if (!_recording || update.Hypothesis is not { } raw) return;
        var rendered = Render.Text(raw, _leadingSpace, structure: false, style: _style);
        if (update.AfterSettle)
        {
            _pendingRebase = true;
            _rebaseAttempts = 0;
        }
        if (_pendingRebase)
        {
            // A settle replaced the front of the text: the commit point is found again by content (accepted
            // at the third try) before anything more is committed (Dictation.swift handleHypothesis).
            _rebaseAttempts++;
            if (_stream.Rebase(rendered, force: _rebaseAttempts >= 3)) _pendingRebase = false;
            if (!_liveTyping)
            {
                var (caption, dim) = Render.CaptionParts(_stream.Committed, rendered);
                _app.Overlay.ShowCaption(caption, dim);
            }
            return;
        }
        if (!_liveTyping)
        {
            _stream.Advance(rendered);
            var (settled, pending) = Render.CaptionParts(_stream.Committed, rendered);
            _app.Overlay.ShowCaption(settled, pending);
            return;
        }
        if (_stream.Advance(rendered) is { } committed) StreamField(committed);
    }

    // MARK: - Context

    async void ReadContext()
    {
        _holdNumber++;
        _context = null;
        int hold = _holdNumber;
        var target = _target!;
        // talkflow's own window (the Try it box) is read directly: UI
        // Automation calls from a process into its own UI are a classic way
        // to deadlock, and are never needed.
        var snapshot = target.IsTalkflow ? _app.OwnFieldSnapshot() : await ScreenContext.CaptureAsync(target);
        if (_holdNumber != hold) return;
        _context = snapshot;
        if (_field.TypedText.Length == 0 && _lastStreamed.Length == 0) _leadingSpace = LeadingSpaceFromContext();
        Learn(snapshot);
    }

    /// <summary>A little after a dictation, reads the field again to learn words the user corrected.</summary>
    void ScheduleVocabularyCheck()
    {
        int hold = _holdNumber;
        // DispatcherTimer's constructor that takes a dispatcher throws on a
        // null callback, so the callback is passed here, not added later.
        DispatcherTimer? timer = null;
        timer = new DispatcherTimer(TimeSpan.FromSeconds(20), DispatcherPriority.Background, async (_, _) =>
        {
            timer!.Stop();
            if (_holdNumber != hold || _recording) return;
            var target = FocusTarget.Current();
            var snapshot = target.IsTalkflow ? _app.OwnFieldSnapshot() : await ScreenContext.CaptureAsync(target);
            Learn(snapshot);
        }, _app.Dispatcher);
        timer.Start();
    }

    void Learn(ScreenContext.Snapshot snapshot)
    {
        if (_lastInsert is not { } last || last.Process != snapshot.ProcessName || snapshot.FieldText is not { } text) return;
        var fixes = Vocabulary.Fixes(last.Text, text, word => SpellCheck.IsKnown(word) ?? true);
        if (fixes.Count == 0) return;
        _app.Settings.LearnedWords = Vocabulary.Remember(_app.Settings.LearnedWords, fixes);
        Log.Write($"learned {fixes.Count} word(s) from a correction");
    }

    // MARK: - Writing

    void Reconcile(string final, string verbatim)
    {
        if (final.StartsWith(_field.TypedText, StringComparison.Ordinal))
        {
            if (final != _field.TypedText) SyncField(final);
            return;
        }
        if (FieldEdit.AppendOnlyTarget(_field.TypedText, verbatim) is { } appended && appended != _field.TypedText) SyncField(appended);
        var (target, note) = Render.CorrectionTarget(_field.TypedText, final, verbatim);
        if (note is not null) Log.Write(note);
        if (target is not null) SyncField(target);
    }

    void StreamField(string desired)
    {
        if (!desired.StartsWith(_lastStreamed, StringComparison.Ordinal))
        {
            Log.Write("refused a live update that was not an append");
            return;
        }
        _lastStreamed = desired;
        SyncField(desired, paste: false); // the shortcut is held: Ctrl+V would arrive as Ctrl+Win+V
    }

    void SyncField(string desired, bool paste = true)
    {
        if (_focusLeft) return;
        var now = FocusTarget.Current();
        if (_target is null || !now.SameAppAs(_target))
        {
            // Stop writing for the rest of the hold: retyping at wherever the
            // caret now is would duplicate the dictation.
            _focusLeft = true;
            Log.Write($"focus left the target app for {now.ProcessName ?? "another app"}, stopped writing for this hold");
            _field.Reset();
            return;
        }
        var (deleting, inserting) = _field.Sync(desired, paste);
        Log.Write($"typed into {now.ProcessName ?? "unknown"} [-{deleting} +{Chars.Count(inserting)}]");
    }

    void StopTimers()
    {
        _preview.Stop();
        _watchdog.Stop();
        _starting.Stop();
    }

    /// <summary>
    /// Takes the pill down and the tray back to idle, unless a newer hold is recording: a release pass
    /// that finds nothing can answer after the user started the next dictation (the first tap of a
    /// double tap always does), and must not take that one's pill away.
    /// </summary>
    void Dismiss()
    {
        if (_recording) return;
        _app.Tray.SetState(TrayState.Idle);
        _app.Overlay.Hide();
    }
}

/// <summary>Everything this hold has typed, character for character; a rewrite can never reach past it.</summary>
sealed class FieldSync
{
    public string TypedText { get; private set; } = "";

    public void Reset() => TypedText = "";

    public (int Deleting, string Inserting) Sync(string desired, bool paste = true)
    {
        if (desired == TypedText) return (0, "");
        var edit = FieldEdit.Edit(TypedText, desired);
        KeyboardWriter.Rewrite(edit.Deleting, edit.Inserting, paste);
        TypedText = desired;
        return edit;
    }
}
