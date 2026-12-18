using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using System.Windows.Threading;
using Talkflow.Core;
using Talkflow.Core.Text;

namespace Talkflow;

/// <summary>
/// First-run setup (OnboardingView.swift, Onboarding.swift): one page at a time
/// (Welcome, Microphone, Speech engine, Try it, Done), the dots in the header
/// showing where you are. The flow's decisions live in <see cref="SetupSteps"/>.
/// The speech model downloads by itself the moment setup sees it missing (the
/// download belongs to <see cref="App.ModelDownload"/>, so closing this window
/// does not stop it). Everything re-checks itself every couple of seconds and
/// whenever the window is activated, so flipping a switch in Windows Settings
/// shows up here without a restart. Nothing here waits on the UI thread: the
/// checks run on the thread pool and only their results are applied here.
/// Live and staged (--snapshots) drawing share one path: <see cref="BuildRoot"/>
/// draws from a <see cref="SetupInputs"/> and a <see cref="StagedTryIt"/>.
/// </summary>
sealed class OnboardingWindow : Window
{
    sealed record Facts(Microphone.State Mic, bool EngineInstalled, bool ModelComplete);

    enum Tone { Idle, Good, Waiting, Warn, Live }

    readonly App _app;
    readonly bool _snapshot;
    /// <summary>The practice box lives as long as the window: the page around it is rebuilt, its text is not.</summary>
    readonly TextBox _tryIt = new();
    readonly DispatcherTimer? _poll, _clock;

    Facts? _facts;
    SetupInputs? _inputs;
    StagedTryIt _try = new(false, false, null, 0, false, "");
    SetupStep? _step;
    bool _checking, _recheck, _closed, _kickedEngine, _animate, _focusTry;
    bool? _prevMicOk, _prevReady;
    string _lastKey = "";

    // Try it, live.
    bool _keyDown, _succeeded;
    string? _baseline;
    DateTime? _releasedAt;
    DateTime _shownAt = DateTime.UtcNow;

    // Done.
    string _draft = "";
    List<string> _setupWords = new();
    bool _startAtSignIn;
    TextBox? _wordBox;
    Button? _addButton;

    public OnboardingWindow(App app) : this(app, snapshot: false)
    {
    }

    /// <summary>snapshot: no timers, events, polling or focus; the caller stages inputs and renders <see cref="BuildRoot"/>.</summary>
    internal OnboardingWindow(App app, bool snapshot)
    {
        _app = app;
        _snapshot = snapshot;
        Title = "talkflow setup";
        Ui.Style(this, 560, 580);
        SizeToContent = SizeToContent.WidthAndHeight;
        _startAtSignIn = snapshot ? !app.HasRunBefore : StartupEntry.IsEnabled || FirstRun;

        _tryIt.AcceptsReturn = true;
        _tryIt.TextWrapping = TextWrapping.Wrap;
        _tryIt.BorderThickness = new Thickness(0);
        _tryIt.Background = Brushes.Transparent;
        _tryIt.Padding = new Thickness(9, 7, 9, 7);
        _tryIt.FontSize = 14;
        _tryIt.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        AutomationProperties.SetName(_tryIt, "Try it");

        if (snapshot) return;

        _tryIt.TextChanged += (_, _) => OnTryText();
        _poll = new DispatcherTimer(TimeSpan.FromSeconds(2), DispatcherPriority.Background, (_, _) => _ = RefreshAsync(), Dispatcher);
        _poll.Start();
        _clock = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background, (_, _) =>
        {
            if (Step == SetupStep.TryIt) Redraw();
        }, Dispatcher);
        _clock.Start();
        _app.EngineChanged += Apply;
        _app.ModelDownload.Changed += OnDownloadChanged;
        Ui.LookChanged += OnLookChanged;
        if (_app.Hotkey is { } hotkey)
        {
            hotkey.Pressed += OnPressed;
            hotkey.Released += OnReleased;
        }
        Activated += (_, _) =>
        {
            _ = RefreshAsync();
            if (Step == SetupStep.TryIt && !_tryIt.IsKeyboardFocused) FocusTryIt();
        };
        Closed += (_, _) =>
        {
            _closed = true;
            _poll.Stop();
            _clock.Stop();
            _app.EngineChanged -= Apply;
            _app.ModelDownload.Changed -= OnDownloadChanged;
            Ui.LookChanged -= OnLookChanged;
            if (_app.Hotkey is { } hk)
            {
                hk.Pressed -= OnPressed;
                hk.Released -= OnReleased;
            }
        };
        Redraw();
        _ = RefreshAsync();
    }

    /// <summary>The "try it" box: dictating into talkflow's own window is allowed only here.</summary>
    public bool TryItFocused => IsActive && _tryIt.IsKeyboardFocused;

    /// <summary>The Try it box's text around the caret, read directly (never through UI Automation).</summary>
    public (string Before, string Field) TryItText
    {
        get
        {
            var text = _tryIt.Text;
            int caret = Math.Clamp(_tryIt.CaretIndex, 0, text.Length);
            return (text[..caret], text);
        }
    }

    /// <summary>The page shown. Before the first facts arrive it reads Welcome.</summary>
    internal SetupStep Step
    {
        get => _step ?? SetupStep.Welcome;
        set
        {
            if (_step == value) return;
            _step = value;
            _animate = !_snapshot && !Ui.Snapshotting;
            if (value == SetupStep.TryIt)
            {
                _shownAt = DateTime.UtcNow;
                _keyDown = false;
                _succeeded = false;
                _baseline = null;
                _releasedAt = null;
                _focusTry = true;
            }
        }
    }

    /// <summary>Snapshot seam: the facts and the Try it and Done state to draw.</summary>
    internal void Stage(SetupInputs inputs, StagedTryIt? tryIt = null, string wordDraft = "", IReadOnlyList<string>? setupWords = null)
    {
        _inputs = inputs;
        _try = tryIt ?? new StagedTryIt(false, false, null, 0, false, "");
        _tryIt.Text = _try.Practice;
        _draft = wordDraft;
        _setupWords = setupWords?.ToList() ?? new List<string>();
    }

    // MARK: - Facts and live state

    bool FirstRun => _app.IsSnapshot ? !_app.HasRunBefore : !_app.SetupDone;

    static bool MicOk(SetupInputs? inputs) => inputs?.Mic == Microphone.State.Allowed;

    static bool EngineReady(SetupInputs? inputs) => inputs?.Speech == SpeechPhase.Ready;

    SetupInputs? CurrentInputs()
    {
        if (_facts is not { } facts) return null;
        var download = _app.ModelDownload;
        var speech = SetupFlow.Speech(facts.EngineInstalled, facts.ModelComplete || _app.EngineReady, download.Downloading, download.Error is not null,
            _app.EngineReady, _app.EngineStarting, _app.EngineError is not null);
        var meter = download.Meter;
        return new SetupInputs(facts.Mic, speech, meter.Written, meter.Total, meter.BytesPerSecond, download.Error, _app.EngineError,
            _app.Hotkey?.IsInstalled == true);
    }

    StagedTryIt CurrentTry()
    {
        var now = DateTime.UtcNow;
        return new StagedTryIt(_keyDown, _baseline is not null, _releasedAt is { } released ? (now - released).TotalSeconds : null,
            (now - _shownAt).TotalSeconds, _succeeded, _tryIt.Text);
    }

    TryItPhase PhaseOf(SetupInputs inputs, StagedTryIt t) =>
        SetupSteps.Phase(inputs.ShortcutInstalled, t.KeyDown, t.Succeeded, t.Pressed, t.SinceRelease, t.SinceShown);

    // MARK: - Checking

    /// <summary>Reads the microphone setting and the files off the UI thread, then applies what it found.</summary>
    async Task RefreshAsync()
    {
        if (_closed) return;
        if (_checking)
        {
            _recheck = true;
            return;
        }
        _checking = true;
        try
        {
            do
            {
                _recheck = false;
                var facts = await Task.Run(() => new Facts(Microphone.Check(), SpeechEngine.EngineInstalled, SpeechEngine.Small.ModelIsComplete));
                if (_closed) return;
                _facts = facts;
                // The moment setup opens with the model missing, it starts downloading. A failure waits for Try again.
                if (facts.EngineInstalled && !facts.ModelComplete && !_app.EngineReady) _app.ModelDownload.StartIfNeeded();
                Apply();
            } while (_recheck);
        }
        catch (Exception e)
        {
            Log.Write($"setup check failed: {e.Message}");
        }
        finally
        {
            _checking = false;
        }
    }

    void OnDownloadChanged()
    {
        // While bytes arrive, only redraw; when it ends, look at the disk again.
        if (_app.ModelDownload.Downloading) Apply();
        else _ = RefreshAsync();
    }

    void OnLookChanged() => Dispatcher.BeginInvoke(() =>
    {
        if (_closed) return;
        Background = Ui.Window;
        Foreground = Ui.Ink;
        Redraw(force: true);
        Ui.ApplyTitleBar(this);
    });

    void OnPressed()
    {
        if (Step != SetupStep.TryIt) return;
        _keyDown = true;
        _baseline = _tryIt.Text;
        _releasedAt = null;
        Redraw();
    }

    void OnReleased()
    {
        if (Step != SetupStep.TryIt) return;
        _keyDown = false;
        _releasedAt = DateTime.UtcNow;
        Redraw();
    }

    void OnTryText()
    {
        if (_closed || Step != SetupStep.TryIt) return;
        if (!_succeeded && SetupSteps.Arrived(_baseline, _tryIt.Text))
        {
            _succeeded = true;
            Log.Write("setup: the first words arrived in the Try it box");
        }
        Redraw();
    }

    /// <summary>Takes in what is known now: first step, auto-advance, the engine kick, then draws. Safe from any event on the UI thread.</summary>
    void Apply()
    {
        if (_closed) return;
        if (CurrentInputs() is { } inputs)
        {
            bool micOk = MicOk(inputs), ready = EngineReady(inputs);
            if (_step is null) Step = SetupSteps.Initial(FirstRun, micOk, ready);
            else
            {
                if (_prevMicOk == false && micOk && Step == SetupStep.Microphone) Advance(SetupStep.Microphone);
                if (_prevReady == false && ready && Step == SetupStep.Engine) Advance(SetupStep.Engine);
            }
            _prevMicOk = micOk;
            _prevReady = ready;

            // A server that was never asked to start (not failed, not starting): start it, once, after this pass.
            if (inputs.Speech == SpeechPhase.Starting && !_app.EngineStarting && _app.EngineError is null)
            {
                if (!_kickedEngine)
                {
                    _kickedEngine = true;
                    Dispatcher.BeginInvoke(() => _ = _app.StartEngine());
                }
            }
            else _kickedEngine = false;
        }
        Redraw();
    }

    /// <summary>After a short pause, moves on from a step that has just finished, if the person is still on it.</summary>
    void Advance(SetupStep from)
    {
        var timer = new DispatcherTimer(DispatcherPriority.Normal, Dispatcher) { Interval = TimeSpan.FromSeconds(SetupSteps.AdvanceDelaySeconds) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            if (_closed || _step != from || CurrentInputs() is not { } inputs) return;
            Step = SetupSteps.NextNeeded(from, MicOk(inputs), EngineReady(inputs));
            Redraw();
        };
        timer.Start();
    }

    void GoNext()
    {
        Step = SetupSteps.NextNeeded(Step, MicOk(_inputs), EngineReady(_inputs));
        Redraw();
    }

    void GoBack(SetupStep previous)
    {
        Step = previous;
        Redraw();
    }

    // MARK: - Drawing (live)

    /// <summary>Rebuilds the window's content when something shown has changed.</summary>
    void Redraw(bool force = false)
    {
        if (_closed || _snapshot) return;
        _inputs = CurrentInputs();
        _try = CurrentTry();
        string key = string.Join("|", Step, _step is null, _inputs, _inputs is null ? "" : PhaseOf(_inputs, _try), _try.Practice.Length == 0,
            _try.Succeeded, string.Join(",", _setupWords), Ui.Dark, FirstRun);
        if (!force && key == _lastKey) return;
        _lastKey = key;

        bool tryFocus = _tryIt.IsKeyboardFocused, wordFocus = _wordBox?.IsKeyboardFocused == true;
        int tryCaret = _tryIt.CaretIndex, wordCaret = _wordBox?.CaretIndex ?? 0;
        Content = BuildRoot();
        if (Step == SetupStep.TryIt && (tryFocus || _focusTry))
        {
            _focusTry = false;
            Dispatcher.BeginInvoke(DispatcherPriority.Input, () =>
            {
                if (_closed || !IsVisible || Step != SetupStep.TryIt) return;
                _tryIt.Focus();
                Keyboard.Focus(_tryIt);
                _tryIt.CaretIndex = Math.Min(tryCaret, _tryIt.Text.Length);
            });
        }
        else if (wordFocus && _wordBox is { } box)
        {
            Dispatcher.BeginInvoke(DispatcherPriority.Input, () =>
            {
                if (_closed || !IsVisible || _wordBox != box) return;
                box.Focus();
                box.CaretIndex = Math.Min(wordCaret, box.Text.Length);
            });
        }
    }

    void FocusTryIt()
    {
        _focusTry = true;
        _lastKey = "";
        Redraw();
    }

    // MARK: - The tree

    /// <summary>A new 560 x 580 tree for the current step and inputs, Background Window, not attached to any window.</summary>
    internal FrameworkElement BuildRoot()
    {
        var inputs = _inputs;
        bool micOk = MicOk(inputs), ready = EngineReady(inputs);
        var step = Step;

        // The practice box moves into the new page; take it out of the old one first.
        if (_tryIt.Parent is Panel old) old.Children.Remove(_tryIt);
        _tryIt.Foreground = Ui.Ink;
        _tryIt.CaretBrush = Ui.Ink;
        _wordBox = null;
        _addButton = null;

        var root = new Grid { Width = 560, Height = 580, Background = Ui.Window };
        var dock = new DockPanel { LastChildFill = true };
        root.Children.Add(dock);

        bool haveContent = _step is not null || inputs is not null || FirstRun;
        var header = BuildHeader(step, micOk);
        DockPanel.SetDock(header, Dock.Top);
        dock.Children.Add(header);

        if (haveContent)
        {
            var footer = BuildFooter(step, inputs, micOk, ready);
            DockPanel.SetDock(footer, Dock.Bottom);
            dock.Children.Add(footer);
        }

        var content = new Border { Margin = new Thickness(40, 28, 40, 12), VerticalAlignment = VerticalAlignment.Top };
        if (haveContent) content.Child = BuildPage(step, inputs);
        dock.Children.Add(content);
        if (_animate && haveContent && SystemParameters.ClientAreaAnimation && !Ui.Snapshotting)
        {
            var slide = new TranslateTransform(10, 0);
            content.RenderTransform = slide;
            var time = TimeSpan.FromMilliseconds(200);
            content.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, time));
            slide.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(10, 0, time));
        }
        _animate = false;
        return root;
    }

    FrameworkElement BuildHeader(SetupStep step, bool micOk)
    {
        var grid = new Grid { Margin = new Thickness(40, 34, 40, 0) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var brand = new StackPanel { Orientation = Orientation.Horizontal };
        brand.Children.Add(Ui.AppLogo(26));
        var name = Ui.Numeral("talkflow", 24);
        name.Margin = new Thickness(10, 0, 0, 0);
        name.VerticalAlignment = VerticalAlignment.Center;
        brand.Children.Add(name);
        grid.Children.Add(brand);

        if (FirstRun)
        {
            var dots = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            foreach (var dot in SetupSteps.Dots)
            {
                var mark = SetupSteps.Mark(dot, step, micOk);
                dots.Children.Add(new Border
                {
                    Height = 6,
                    Width = mark == DotMark.Current ? 18 : 6,
                    CornerRadius = new CornerRadius(3),
                    Margin = new Thickness(dots.Children.Count == 0 ? 0 : 6, 0, 0, 0),
                    Background = mark switch { DotMark.Current => Ui.Ink, DotMark.Done => Ui.Ink_(0.45), _ => Ui.Ink_(0.15) },
                });
            }
            Grid.SetColumn(dots, 1);
            grid.Children.Add(dots);
        }
        return grid;
    }

    // MARK: - Pieces

    static FrameworkElement Page(string heading, string text, UIElement? body)
    {
        var stack = new StackPanel();
        var title = Ui.Numeral(heading, 34);
        title.TextWrapping = TextWrapping.Wrap;
        stack.Children.Add(title);
        var lead = Ui.Text(text, 14, Ui.Muted);
        lead.LineHeight = 20;
        lead.Margin = new Thickness(0, 12, 0, 0);
        stack.Children.Add(lead);
        if (body is not null)
        {
            if (body is FrameworkElement fe) fe.Margin = new Thickness(0, 22, 0, 0);
            stack.Children.Add(body);
        }
        return stack;
    }

    static FrameworkElement RowHead(FrameworkElement icon, string name, string? subtitle, UIElement? control)
    {
        var grid = new Grid { Margin = new Thickness(18, 16, 18, 16) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        icon.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(8), Background = Ui.Ink_(0.07), Child = icon });
        var text = new StackPanel { Margin = new Thickness(14, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Ui.Text(name, 14, Ui.Ink, FontWeights.Medium));
        if (subtitle is not null)
        {
            var sub = Ui.Text(subtitle, 12, Ui.Muted);
            sub.Margin = new Thickness(0, 2, 0, 0);
            text.Children.Add(sub);
        }
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);
        if (control is not null)
        {
            if (control is FrameworkElement fe) fe.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(control, 2);
            grid.Children.Add(control);
        }
        return grid;
    }

    static FrameworkElement RowDetail(params UIElement[] children)
    {
        var stack = new StackPanel { Margin = new Thickness(18, 14, 18, 14) };
        foreach (var child in children)
        {
            if (child is FrameworkElement fe && stack.Children.Count > 0) fe.Margin = new Thickness(0, 10, 0, 0);
            stack.Children.Add(child);
        }
        return stack;
    }

    static Border SetupCard(FrameworkElement head, FrameworkElement? detail)
    {
        var stack = new StackPanel();
        stack.Children.Add(head);
        if (detail is not null)
        {
            stack.Children.Add(Ui.RowDivider());
            stack.Children.Add(detail);
        }
        return Ui.Card(stack);
    }

    static FrameworkElement StatusLine(Tone tone, string text)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        FrameworkElement? mark = tone switch
        {
            Tone.Good => Ui.Glyph("\uEC61", 14, Ui.Ink),
            Tone.Waiting => Ui.Spinner(14),
            Tone.Warn => Ui.Glyph("\uE7BA", 14, Ui.Warn),
            Tone.Live => Pulse(9),
            _ => null,
        };
        if (mark is not null)
        {
            var box = new Grid { Width = 16, Height = 16, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Top };
            mark.HorizontalAlignment = HorizontalAlignment.Center;
            mark.VerticalAlignment = VerticalAlignment.Center;
            box.Children.Add(mark);
            row.Children.Add(box);
        }
        var label = Ui.Text(text, 14, tone == Tone.Warn ? Ui.Warn : Ui.Ink);
        label.VerticalAlignment = VerticalAlignment.Top;
        row.Children.Add(label);
        return row;
    }

    static FrameworkElement DoneLabel(string text)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(Ui.Glyph("\uEC61", 14, Ui.Ink));
        var label = Ui.Text(text, 14, Ui.Ink, FontWeights.Medium);
        label.Margin = new Thickness(6, 0, 0, 0);
        row.Children.Add(label);
        return row;
    }

    static TextBlock Small(string text, bool warn = false) => Ui.Text(text, 12, warn ? Ui.Warn : Ui.Muted);

    /// <summary>The listening dot: Record red, pulsing 1 to 0.55 unless animations are off or this is a still.</summary>
    static Ellipse Pulse(double size)
    {
        var dot = new Ellipse { Width = size, Height = size, Fill = Ui.Record };
        if (SystemParameters.ClientAreaAnimation && !Ui.Snapshotting)
            dot.BeginAnimation(OpacityProperty, new DoubleAnimation(1, 0.55, TimeSpan.FromSeconds(0.6))
            {
                AutoReverse = true,
                RepeatBehavior = RepeatBehavior.Forever,
            });
        return dot;
    }

    static string Capitalized(string s) => s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..];

    // MARK: - Pages

    FrameworkElement BuildPage(SetupStep step, SetupInputs? inputs)
    {
        string shortcut = _app.ShortcutName;
        if (inputs is null) return Page($"Hold {shortcut}, talk, let go.", "Your words appear wherever you type.", null);
        switch (step)
        {
            case SetupStep.Welcome:
                return Page($"Hold {shortcut}, talk, let go.", "Your words appear wherever you type.", null);
            case SetupStep.Microphone:
                return Page("Let talkflow hear you.", "Your voice becomes text on this PC.", MicrophoneCard(inputs));
            case SetupStep.Engine:
                return Page("Getting the speech engine ready.", "It runs on this PC, so your voice stays here.", EngineCard(inputs));
            case SetupStep.TryIt:
            {
                var phase = PhaseOf(inputs, _try);
                bool success = phase == TryItPhase.Success;
                var body = new StackPanel();
                body.Children.Add(PracticeField(phase == TryItPhase.Listening));
                var status = TryItStatus(phase, shortcut);
                status.Margin = new Thickness(0, 12, 0, 0);
                body.Children.Add(status);
                return Page(success ? "That works." : "Try it.",
                    success ? $"Hold {shortcut} in any app to dictate." : $"Hold {shortcut}, say something, then let go.", body);
            }
            default:
                return Page("You're all set.", $"Hold {shortcut} in any app to dictate.", WordsSection());
        }
    }

    FrameworkElement MicrophoneCard(SetupInputs inputs)
    {
        var icon = Ui.Glyph("\uE720", 15, Ui.Ink);
        var mic = inputs.Mic;
        if (mic == Microphone.State.Allowed)
            return SetupCard(RowHead(icon, "Microphone", null, DoneLabel("Allowed")), null);
        if (mic == Microphone.State.NoDevice)
            return SetupCard(RowHead(icon, "Microphone", null, Ui.PrimaryButton("Open sound settings", Microphone.OpenSoundSettings)),
                RowDetail(StatusLine(Tone.Warn, "No microphone found."), Small(Microphone.Hint(mic))));
        return SetupCard(RowHead(icon, "Microphone", null, Ui.PrimaryButton("Open Settings", Microphone.OpenSettings)),
            RowDetail(StatusLine(Tone.Warn, "Windows is blocking the microphone."), Small(Microphone.Hint(mic))));
    }

    FrameworkElement EngineCard(SetupInputs inputs)
    {
        UIElement? control = null;
        FrameworkElement? detail = null;
        switch (inputs.Speech)
        {
            case SpeechPhase.EngineMissing:
                detail = RowDetail(StatusLine(Tone.Warn, "Some files are missing. Reinstall talkflow."));
                break;
            case SpeechPhase.Preparing:
                control = Ui.Spinner(15);
                detail = RowDetail(Small("Checking..."));
                break;
            case SpeechPhase.Downloading:
            {
                control = Ui.Spinner(15);
                double fraction = inputs.Total is > 0 ? (double)inputs.Written / inputs.Total.Value : 0;
                string left = inputs.BytesPerSecond is { } bps && bps > 0
                    ? Capitalized(DownloadText.TimeLeft(Math.Max(0, ((inputs.Total ?? inputs.Written) - inputs.Written) / bps)))
                    : "Working out the time left";
                var line = new Grid();
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                line.Children.Add(Small(DownloadText.Sizes(inputs.Written, inputs.Total)));
                var time = Small(left);
                Grid.SetColumn(time, 1);
                line.Children.Add(time);
                detail = RowDetail(Ui.Bar(fraction, 5), line);
                break;
            }
            case SpeechPhase.DownloadFailed:
                control = Ui.PrimaryButton("Try again", () =>
                {
                    _app.ModelDownload.Retry();
                    Redraw();
                });
                detail = RowDetail(StatusLine(Tone.Warn, "Setup did not finish"), Small(inputs.DownloadError ?? "", warn: true),
                    Small("Check your internet connection, then press Try again."));
                break;
            case SpeechPhase.Starting:
                control = Ui.Spinner(15);
                detail = RowDetail(Small("Starting the speech engine..."));
                break;
            case SpeechPhase.EngineFailed:
                control = Ui.PrimaryButton("Try again", () =>
                {
                    _ = _app.StartEngine();
                    Redraw();
                });
                detail = RowDetail(StatusLine(Tone.Warn, "Setup did not finish"),
                    Small(inputs.EngineError ?? "The speech engine did not start.", warn: true),
                    Small($"Details are in {Log.FilePath}."));
                break;
            case SpeechPhase.Ready:
                control = DoneLabel("Ready");
                break;
        }
        return SetupCard(RowHead(Ui.Bars(15, Ui.Ink), "Speech engine", "One-time download, about 488 MB", control), detail);
    }

    FrameworkElement PracticeField(bool listening)
    {
        var grid = new Grid { Height = 96 };
        grid.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(12),
            Background = Ui.Field,
            BorderBrush = listening ? Ui.Ink : Ui.Line,
            BorderThickness = new Thickness(listening ? 1.5 : 1),
        });
        _tryIt.Margin = new Thickness(2);
        grid.Children.Add(_tryIt);
        if (_tryIt.Text.Length == 0)
        {
            var hint = Ui.Text(listening ? "Speak now..." : "Your words appear here", 14, Ui.Muted);
            hint.Opacity = 0.7;
            hint.Margin = new Thickness(13, 9, 13, 0);
            hint.VerticalAlignment = VerticalAlignment.Top;
            hint.IsHitTestVisible = false;
            grid.Children.Add(hint);
        }
        if (listening)
        {
            var badge = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(12, 10, 12, 0),
                IsHitTestVisible = false,
            };
            var dot = Pulse(7);
            dot.VerticalAlignment = VerticalAlignment.Center;
            badge.Children.Add(dot);
            var label = Ui.Text("Listening", 11, Ui.Muted);
            label.Margin = new Thickness(6, 0, 0, 0);
            badge.Children.Add(label);
            grid.Children.Add(badge);
        }
        return grid;
    }

    static FrameworkElement TryItStatus(TryItPhase phase, string shortcut) => phase switch
    {
        TryItPhase.NoShortcut => StatusLine(Tone.Warn, "talkflow could not listen for its shortcut. Restart talkflow."),
        TryItPhase.Listening => StatusLine(Tone.Live, "Let go when you are done."),
        TryItPhase.Writing => StatusLine(Tone.Waiting, "Writing it down..."),
        TryItPhase.Success => StatusLine(Tone.Good, "It works."),
        TryItPhase.NothingArrived => StatusLine(Tone.Idle, $"Nothing arrived. Hold {shortcut} for the whole sentence."),
        TryItPhase.Hint => StatusLine(Tone.Idle, $"Nothing yet? Keep {shortcut} held while you speak."),
        _ => StatusLine(Tone.Idle, "Ready when you are."),
    };

    FrameworkElement WordsSection()
    {
        var stack = new StackPanel();
        stack.Children.Add(Ui.Text("Words talkflow should know (optional)", 14, Ui.Ink, FontWeights.Medium));

        var row = new Grid { Margin = new Thickness(0, 8, 0, 0) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var (host, box) = Ui.InputField("Siobhan, Kubernetes", 36);
        AutomationProperties.SetName(box, "Words talkflow should know");
        box.Text = _draft;
        var add = Ui.PrimaryButton("Add", AddWords, 36);
        add.Margin = new Thickness(10, 0, 0, 0);
        add.IsEnabled = WordList.CanAdd(_draft);
        box.TextChanged += (_, _) =>
        {
            _draft = box.Text;
            add.IsEnabled = WordList.CanAdd(_draft);
        };
        box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            e.Handled = true;
            AddWords();
        };
        row.Children.Add(host);
        Grid.SetColumn(add, 1);
        row.Children.Add(add);
        stack.Children.Add(row);
        _wordBox = box;
        _addButton = add;

        var help = Small("Your name, people you work with, brands, jargon. Separate them with commas. You can add more in Dictionary anytime.");
        help.Margin = new Thickness(0, 8, 0, 0);
        stack.Children.Add(help);
        if (_setupWords.Count > 0)
        {
            var added = StatusLine(Tone.Good, "Added to Dictionary: " + string.Join(", ", _setupWords));
            added.Margin = new Thickness(0, 12, 0, 0);
            stack.Children.Add(added);
        }
        return stack;
    }

    /// <summary>Saves the words in the field to the Dictionary (as typed there) and lists them under the field.</summary>
    void AddWords()
    {
        var entries = WordList.Entries(_draft);
        if (entries.Count == 0) return;
        var state = new WordList.State(_app.Settings.LearnedWords, _app.Settings.DictionaryAddedWords);
        var next = WordList.AddingAll(entries, state);
        _app.Settings.LearnedWords = next.Words.ToList();
        _app.Settings.DictionaryAddedWords = next.Added.ToList();
        _setupWords = WordList.ListedInSetup(_setupWords, entries);
        _draft = "";
        if (_wordBox is not null) _wordBox.Text = "";
        Redraw();
    }

    // MARK: - Footer

    FrameworkElement BuildFooter(SetupStep step, SetupInputs? inputs, bool micOk, bool ready)
    {
        var grid = new Grid { Height = 36, Margin = new Thickness(40, 16, 40, 16) };
        for (int i = 0; i < 4; i++)
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = i == 1 ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });

        void Place(UIElement element, int column)
        {
            if (element is FrameworkElement fe) fe.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(element, column);
            grid.Children.Add(element);
        }

        if (step is SetupStep.Microphone or SetupStep.Engine
            && SetupSteps.PreviousShown(step, micOk, ready, FirstRun) is { } previous)
        {
            Place(Ui.LinkButton("Back", () => GoBack(previous)), 0);
        }

        if (step == SetupStep.Microphone && inputs is not null && EngineProgress(inputs) is { } progress) Place(progress, 2);

        UIElement? button = step switch
        {
            SetupStep.Welcome => Ui.PrimaryButton("Get started", GoNext),
            SetupStep.Microphone or SetupStep.Engine when SetupSteps.CanContinue(step, micOk, ready) => Ui.PrimaryButton("Continue", GoNext),
            SetupStep.TryIt => Ui.PrimaryButton("Continue", GoNext),
            SetupStep.Done => Ui.PrimaryButton("Done", Finish),
            _ => null,
        };
        if (button is FrameworkElement b) b.Margin = new Thickness(16, 0, 0, 0);
        if (button is not null) Place(button, 3);
        if (step == SetupStep.Done) Place(Ui.SecondaryButton("Star on GitHub", _app.OpenRepo), 2);

        if (step == SetupStep.Done)
        {
            var left = new StackPanel { Orientation = Orientation.Horizontal };
            var toggle = Ui.Toggle(_startAtSignIn, on => _startAtSignIn = on);
            AutomationProperties.SetName(toggle, "Open talkflow when I sign in");
            left.Children.Add(toggle);
            var label = Ui.Text("Open talkflow when I sign in", 13, Ui.Ink);
            label.Margin = new Thickness(10, 0, 0, 0);
            label.VerticalAlignment = VerticalAlignment.Center;
            left.Children.Add(label);
            Place(left, 0);
        }

        var footer = new StackPanel();
        footer.Children.Add(new Border { Height = 1, Background = Ui.Hairline });
        footer.Children.Add(grid);
        return footer;
    }

    /// <summary>The speech engine's progress beside Continue on the Microphone step.</summary>
    static FrameworkElement? EngineProgress(SetupInputs inputs)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        FrameworkElement? mark = null;
        string text;
        switch (inputs.Speech)
        {
            case SpeechPhase.Downloading when DownloadText.Percent(inputs.Written, inputs.Total) is { } percent:
                mark = new Border { Width = 48, VerticalAlignment = VerticalAlignment.Center, Child = Ui.Bar(inputs.Total is > 0 ? (double)inputs.Written / inputs.Total.Value : 0, 3) };
                text = $"Speech engine {percent}%";
                break;
            case SpeechPhase.Downloading or SpeechPhase.Preparing or SpeechPhase.Starting:
                mark = Ui.Spinner(11);
                text = "Speech engine";
                break;
            case SpeechPhase.Ready:
                mark = Ui.Glyph("\uEC61", 11, Ui.Ink);
                text = "Speech engine ready";
                break;
            default:
                return null;
        }
        mark.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(mark);
        var label = Ui.Text(text, 11, Ui.Muted, wrap: false);
        label.Margin = new Thickness(mark is TextBlock ? 5 : 8, 0, 0, 0);
        label.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(label);
        return row;
    }

    void Finish()
    {
        AddWords();
        StartupEntry.Set(_startAtSignIn);
        if (!_snapshot) _app.Prefs.SetupCompleted = true;
        Close();
    }
}
