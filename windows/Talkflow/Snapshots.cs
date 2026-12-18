using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Talkflow.Core;

namespace Talkflow;

/// <summary>
/// <c>talkflow.exe --snapshots &lt;folder&gt;</c>: draws every app page, Settings page and setup step, in light and
/// dark, plus the dictation pill states, to PNG files at 2x, and the tray menu to text, from made-up data.
/// Runs before the single-instance check, so it works while talkflow runs. It needs no microphone, engine,
/// network, keys or registry writes, and it works in a sandbox data folder so the real settings, stats and
/// words are never read or written. Exit 0 when every file was written, 1 when any failed, 2 on a bad argument
/// or sandbox problem. The result is listed in index.txt (also in %TEMP%\talkflow-snapshots.txt and, when a
/// console is attached, on stdout).
/// </summary>
internal static class Snapshots
{
    [DllImport("kernel32.dll")]
    static extern bool AttachConsole(int processId);

    // Sample data (WindowPreview.swift SampleData): same numbers, 45,000 words, a 51-day streak, 1,240 words today.
    static readonly string[] Words = { "talkflow", "Siobhan", "Kharel", "whisper.cpp", "Vercel", "Supabase" };
    static readonly string[] Added = { "Kharel", "whisper.cpp", "Supabase" };

    const string EmptyStats = "{\"totalWords\":0,\"totalSessions\":0,\"totalSpeakingSeconds\":0,\"dailyWordCounts\":{}}";

    static readonly Updates.Release Release = new("0.5.0", "https://example.invalid/talkflow-windows-x64-setup.exe", "talkflow-windows-x64-setup.exe", null, null, null);

    const string AnthropicKey = "sk-ant-api03-snapshot-0000-7Q2x";
    const string OpenAIKey = "sk-proj-snapshot-0000-9f3K";

    const long Download = 488_000_000;

    static string StatsJson(DateTime today)
    {
        int[] levels = { 0, 180, 420, 760, 1240 };
        int seed = 7;
        var daily = new SortedDictionary<string, long>(StringComparer.Ordinal);
        for (int offset = 0; offset < 400; offset++)
        {
            var day = today.Date.AddDays(-offset);
            seed = (seed * 73 + 11) % 101;
            int level = seed % 5;
            if ((day.DayOfWeek == DayOfWeek.Sunday || day.DayOfWeek == DayOfWeek.Saturday) && level > 1) level = 1;
            if (offset < 51 && level == 0) level = 1;
            daily[StatsStore.DayKey(day)] = levels[level];
        }
        daily[StatsStore.DayKey(today.Date)] = 1240;
        daily[StatsStore.DayKey(today.Date.AddDays(-51))] = 0;
        var data = new StatsStore.Data
        {
            TotalWords = 45_000,
            TotalSessions = 1_800,
            TotalSpeakingSeconds = 19_014.0,
            DailyWordCounts = new Dictionary<string, long>(daily),
        };
        return JsonSerializer.Serialize(data);
    }

    // MARK: - Output

    sealed class Index
    {
        readonly StringBuilder _text = new();
        public int Failed { get; private set; }
        public int Written { get; private set; }

        public void Ok(string file)
        {
            Written++;
            _text.AppendLine($"ok {file}");
        }

        public void Skipped(string file, string reason) => _text.AppendLine($"skipped {file}: {reason}");

        public void Fail(string file, Exception e)
        {
            Failed++;
            _text.AppendLine($"FAILED {file}: {Describe(e)}");
        }

        public void Note(string line) => _text.AppendLine(line);

        public override string ToString() => _text.ToString();
    }

    /// <summary>Writes the text to the temp file and, when a console is attached, to stdout (as App.RunCommand does).</summary>
    static void Publish(string text)
    {
        try
        {
            File.WriteAllText(Path.Combine(Path.GetTempPath(), "talkflow-snapshots.txt"), text, new UTF8Encoding(false));
        }
        catch (Exception)
        {
            // The index in the folder is the main copy.
        }
        try
        {
            if (AttachConsole(-1))
            {
                var stdout = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true };
                stdout.Write(text);
            }
        }
        catch (Exception)
        {
            // No console: nothing to print to.
        }
    }

    static int Bail(int code, string message)
    {
        Publish(message + Environment.NewLine);
        return code;
    }

    // MARK: - Run

    /// <summary>The exception and every inner one, on one line, with the first frame of the innermost.</summary>
    static string Describe(Exception e)
    {
        var parts = new List<string>();
        for (var x = e; x is not null; x = x.InnerException)
            parts.Add($"{x.GetType().Name}: {x.Message.Replace('\r', ' ').Replace('\n', ' ')}");
        var inner = e;
        while (inner.InnerException is not null) inner = inner.InnerException;
        var frame = inner.StackTrace?.Split('\n').FirstOrDefault()?.Trim();
        return string.Join(" -> ", parts) + (frame is { Length: > 0 } ? $" ({frame})" : "");
    }

    public static int Run(string[] args)
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            try { File.WriteAllText(Path.Combine(Path.GetTempPath(), "talkflow-snapshots-crash.txt"), e.ExceptionObject.ToString()); }
            catch (Exception) { }
        };
        int at = Array.IndexOf(args, "--snapshots");
        if (at < 0 || at + 1 >= args.Length || args[at + 1].StartsWith("--", StringComparison.Ordinal))
            return Bail(2, "usage: talkflow.exe --snapshots <folder>");
        string folder;
        try
        {
            folder = Path.GetFullPath(args[at + 1]);
            Directory.CreateDirectory(folder);
        }
        catch (Exception e)
        {
            return Bail(2, $"cannot use the folder: {e.Message}");
        }

        // First of all, before anything touches Paths or Log: the data folder becomes a scratch one.
        var sandbox = Path.Combine(Path.GetTempPath(), "talkflow-snapshot-data");
        try
        {
            if (Directory.Exists(sandbox)) Directory.Delete(sandbox, true);
            Directory.CreateDirectory(sandbox);
        }
        catch (Exception e)
        {
            return Bail(2, $"cannot prepare the sandbox: {e.Message}");
        }
        Environment.SetEnvironmentVariable("TALKFLOW_DATA_DIR", sandbox);
        if (!string.Equals(Path.GetFullPath(Paths.DataDir), Path.GetFullPath(sandbox), StringComparison.OrdinalIgnoreCase))
            return Bail(2, "data folder is not the sandbox");

        var index = new Index();
        try
        {
            RunShots(folder, index);
        }
        catch (Exception e)
        {
            index.Fail("snapshots", e);
        }
        finally
        {
            try
            {
                Directory.Delete(sandbox, true);
            }
            catch (Exception)
            {
                // A leftover scratch folder is harmless; it is wiped on the next run.
            }
        }

        var text = index.ToString();
        try
        {
            File.WriteAllText(Path.Combine(folder, "index.txt"), text, new UTF8Encoding(false));
        }
        catch (Exception e)
        {
            text += $"FAILED index.txt: {e.GetType().Name}: {e.Message}{Environment.NewLine}";
            Publish(text);
            return 1;
        }
        Publish(text);
        return index.Failed == 0 ? 0 : 1;
    }

    static void RunShots(string folder, Index index)
    {
        File.WriteAllText(Paths.StatsFile, StatsJson(DateTime.Now));
        ApiKeys.UseMemoryStore();
        // The App first: Ui's static setup loads its icon through a pack:// URI, which works only once an
        // Application exists.
        var app = new App { ShutdownMode = ShutdownMode.OnExplicitShutdown }; // app.Run() is never called
        Ui.Snapshotting = true;
        app.StartForSnapshots(hasRunBefore: false);
        app.Settings.LearnedWords = Words.ToList();
        app.Settings.DictionaryAddedWords = Added.ToList();
        var ctx = new Shots(app, folder, index);

        foreach (var look in new[] { WindowLook.Light, WindowLook.Dark })
        {
            Ui.ApplyLook(look);
            ctx.Look = look == WindowLook.Dark ? "dark" : "light";
            ctx.AppWindowShots();
            ctx.SetupShots();
        }
        ctx.PillShots();
        ctx.TrayFiles();
    }

    // MARK: - The shots

    sealed class Shots
    {
        readonly App _app;
        readonly string _folder;
        readonly Index _index;
        public string Look = "light";

        public Shots(App app, string folder, Index index)
        {
            _app = app;
            _folder = folder;
            _index = index;
        }

        /// <summary>Runs one shot; a failure is recorded and the run goes on. <paramref name="restore"/> always runs.</summary>
        void Shot(string file, Action draw, Action? restore = null)
        {
            try
            {
                draw();
                _index.Ok(file);
            }
            catch (Exception e)
            {
                _index.Fail(file, e);
            }
            finally
            {
                try
                {
                    restore?.Invoke();
                }
                catch (Exception e)
                {
                    _index.Fail(file + " (restoring the state)", e);
                }
            }
        }

        // MARK: App window

        void Win(string name, AppSection section, SettingsGroup group, Action<DashboardWindow>? stage = null, Action? before = null,
            Action? after = null, double width = Ui.WindowWidth, double? height = null, bool scrolls = false)
        {
            var file = $"{name}-{Look}@2x.png";
            Shot(file, () =>
            {
                before?.Invoke();
                var window = new DashboardWindow(_app, snapshot: true) { Section = section, Group = group };
                stage?.Invoke(window);
                SavePng(window.BuildShell(scrolls), width, height, Path.Combine(_folder, file));
            }, after);
        }

        static Updater.Phase Idle => Updater.Phase.Idle;

        void Updating(string name, Updater.Phase phase, Updates.Release? release = null, string? error = null) =>
            Win(name, AppSection.Settings, SettingsGroup.About,
                before: () => _app.Updater.Stage(phase, release, error), after: () => _app.Updater.Stage(Idle));

        void Stats(string json)
        {
            File.WriteAllText(Paths.StatsFile, json);
            _app.Stats.Reload();
        }

        public void AppWindowShots()
        {
            int today = ActivityGrid.CalendarDays(_app.Stats.ChartDays(), DateTime.Now, DayOfWeek.Sunday).Count - 1;
            void Keys(bool on)
            {
                if (on)
                {
                    ApiKeys.Save(ApiKeys.Provider.OpenAI, OpenAIKey);
                    ApiKeys.Save(ApiKeys.Provider.Anthropic, AnthropicKey);
                }
                else
                {
                    ApiKeys.Remove(ApiKeys.Provider.OpenAI);
                    ApiKeys.Remove(ApiKeys.Provider.Anthropic);
                }
                _app.Settings.UseOpenAITranscription = on;
                _app.Settings.UseClaudePunctuation = on;
            }

            Win("home", AppSection.Home, SettingsGroup.General, w => w.HoveredDay = today);
            Win("home-min", AppSection.Home, SettingsGroup.General, width: 900, height: 600, scrolls: true);
            Win("home-new", AppSection.Home, SettingsGroup.General, before: () => Stats(EmptyStats), after: () => Stats(StatsJson(DateTime.Now)));
            Win("home-bar-hover", AppSection.Home, SettingsGroup.General, w => w.HoveredBar = 20);
            Win("home-update", AppSection.Home, SettingsGroup.General,
                before: () => _app.Updater.Stage(Updater.Phase.Available, Release), after: () => _app.Updater.Stage(Idle));
            Win("home-setup", AppSection.Home, SettingsGroup.General,
                before: () => _app.SetupNeededOverride = true, after: () => _app.SetupNeededOverride = null);

            Win("dictionary", AppSection.Dictionary, SettingsGroup.General);
            Win("dictionary-empty", AppSection.Dictionary, SettingsGroup.General,
                before: () =>
                {
                    _app.Settings.LearnedWords = new List<string>();
                    _app.Settings.DictionaryAddedWords = new List<string>();
                },
                after: () =>
                {
                    _app.Settings.LearnedWords = Words.ToList();
                    _app.Settings.DictionaryAddedWords = Added.ToList();
                });

            Win("settings-general", AppSection.Settings, SettingsGroup.General);
            Win("settings-general-recording", AppSection.Settings, SettingsGroup.General, w => w.RecordingShortcut = true);
            Win("settings-dictation", AppSection.Settings, SettingsGroup.Dictation);
            Win("settings-models", AppSection.Settings, SettingsGroup.Models);
            Win("settings-models-keys", AppSection.Settings, SettingsGroup.Models, before: () => Keys(true), after: () => Keys(false));
            Win("settings-apikeys", AppSection.Settings, SettingsGroup.ApiKeys);
            Win("settings-apikeys-editing", AppSection.Settings, SettingsGroup.ApiKeys,
                w =>
                {
                    w.EditingKey = ApiKeys.Provider.OpenAI;
                    w.KeyStatus[ApiKeys.Provider.OpenAI] = (true, "That key was not accepted.");
                },
                before: () =>
                {
                    ApiKeys.Save(ApiKeys.Provider.Anthropic, AnthropicKey);
                    _app.Settings.UseClaudePunctuation = true;
                },
                after: () =>
                {
                    ApiKeys.Remove(ApiKeys.Provider.Anthropic);
                    _app.Settings.UseClaudePunctuation = false;
                });

            Updating("settings-about", Updater.Phase.Idle);
            Updating("settings-about-checking", Updater.Phase.Checking);
            Updating("settings-about-uptodate", Updater.Phase.UpToDate);
            Updating("settings-about-available", Updater.Phase.Available, Release);
            Updating("settings-about-downloading", Updater.Phase.Downloading);
            Updating("settings-about-installing", Updater.Phase.Installing);
            Updating("settings-about-failed", Updater.Phase.Failed, error: "Could not reach GitHub");
        }

        // MARK: Setup

        static SetupInputs Inputs(Microphone.State mic = Microphone.State.Allowed, SpeechPhase speech = SpeechPhase.Ready, long written = 0,
            double? bytesPerSecond = null, string? downloadError = null, string? engineError = null, bool shortcut = true) =>
            new(mic, speech, written, Download, bytesPerSecond, downloadError, engineError, shortcut);

        void Setup(string name, SetupStep step, SetupInputs inputs, StagedTryIt? tryIt = null, string draft = "",
            IReadOnlyList<string>? words = null, bool hasRunBefore = false)
        {
            var file = $"{name}-{Look}@2x.png";
            Shot(file, () =>
            {
                _app.HasRunBefore = hasRunBefore;
                var window = new OnboardingWindow(_app, snapshot: true) { Step = step };
                window.Stage(inputs, tryIt, draft, words);
                SavePng(window.BuildRoot(), 560, 580, Path.Combine(_folder, file));
            }, () => _app.HasRunBefore = false);
        }

        public void SetupShots()
        {
            var waiting = new StagedTryIt(false, false, null, 0, false, "");
            Setup("setup-welcome", SetupStep.Welcome, Inputs(speech: SpeechPhase.Downloading, written: 29_280_000));
            Setup("setup-microphone", SetupStep.Microphone,
                Inputs(Microphone.State.BlockedForUser, SpeechPhase.Downloading, 58_560_000, 2_000_000));
            Setup("setup-microphone-nodevice", SetupStep.Microphone,
                Inputs(Microphone.State.NoDevice, SpeechPhase.Downloading, 151_280_000, 2_000_000));
            Setup("setup-microphone-allowed", SetupStep.Microphone, Inputs());
            Setup("setup-engine-preparing", SetupStep.Engine, Inputs(speech: SpeechPhase.Preparing));
            Setup("setup-engine-downloading", SetupStep.Engine, Inputs(speech: SpeechPhase.Downloading, written: 312_320_000, bytesPerSecond: 1_400_000));
            Setup("setup-engine-download-failed", SetupStep.Engine,
                Inputs(speech: SpeechPhase.DownloadFailed, downloadError: "Could not reach the download server. Check your internet connection."));
            Setup("setup-engine-starting", SetupStep.Engine, Inputs(speech: SpeechPhase.Starting));
            Setup("setup-engine-failed", SetupStep.Engine,
                Inputs(speech: SpeechPhase.EngineFailed, engineError: "The speech engine did not start."));
            Setup("setup-engine-missing", SetupStep.Engine, Inputs(speech: SpeechPhase.EngineMissing));
            Setup("setup-engine-ready", SetupStep.Engine, Inputs());
            Setup("setup-try-it", SetupStep.TryIt, Inputs(), waiting);
            Setup("setup-try-it-listening", SetupStep.TryIt, Inputs(), new StagedTryIt(true, true, null, 0, false, ""));
            Setup("setup-try-it-writing", SetupStep.TryIt, Inputs(), new StagedTryIt(false, true, 1, 5, false, ""));
            Setup("setup-try-it-success", SetupStep.TryIt, Inputs(),
                new StagedTryIt(false, true, 1, 5, true, "Hello from talkflow, this is my first dictation."));
            Setup("setup-try-it-hint", SetupStep.TryIt, Inputs(), new StagedTryIt(false, false, null, 40, false, ""));
            Setup("setup-try-it-nothing-arrived", SetupStep.TryIt, Inputs(), new StagedTryIt(false, true, 12, 30, false, ""));
            Setup("setup-try-it-no-shortcut", SetupStep.TryIt, Inputs(shortcut: false), waiting);
            Setup("setup-done", SetupStep.Done, Inputs());
            Setup("setup-done-words", SetupStep.Done, Inputs(), draft: "Figma", words: new[] { "Siobhan", "Kubernetes" });
            Setup("setup-returning", SetupStep.TryIt, Inputs(), waiting, hasRunBefore: true);
        }

        // MARK: Pill and tray

        public void PillShots()
        {
            var states = new (string Name, PillSnapshot? State)[]
            {
                ("pill-hint", PillSnapshot.Hint),
                ("pill-listening-low", PillSnapshot.ListeningLow),
                ("pill-listening-mid", PillSnapshot.ListeningMid),
                ("pill-listening-high", PillSnapshot.ListeningHigh),
                ("pill-starting", PillSnapshot.StartingMic),
                ("pill-caption", PillSnapshot.Caption),
                ("pill-finishing", PillSnapshot.Finishing),
                ("pill-handsfree", PillSnapshot.HandsFreeHint),
                ("pill-notice", null),
                ("pill-error", PillSnapshot.Error),
            };
            foreach (var (name, state) in states)
            {
                var file = $"{name}@2x.png";
                if (state is not { } pill)
                {
                    _index.Skipped(file, "no such pill state");
                    continue;
                }
                Shot(file, () =>
                {
                    // Transparent around the pill; a host without margin so the shadow room is kept.
                    var host = new System.Windows.Controls.Grid();
                    host.Children.Add(OverlayWindow.RenderSnapshot(pill));
                    SavePng(host, 0, null, Path.Combine(_folder, file));
                });
            }
        }

        public void TrayFiles()
        {
            void Menu(string baseName, Action? before, Action? after)
            {
                var name = baseName + ".txt";
                Shot(name, () =>
                {
                    before?.Invoke();
                    var tray = new TrayIcon(_app, showIcon: false);
                    try
                    {
                        File.WriteAllText(Path.Combine(_folder, name), tray.Describe(), new UTF8Encoding(false));
                    }
                    finally
                    {
                        tray.Dispose();
                    }
                }, after);
            }

            Menu("tray-menu", () => _app.SetupNeededOverride = false, () => _app.SetupNeededOverride = null);
            Menu("tray-menu-update",
                () =>
                {
                    _app.Updater.Stage(Updater.Phase.Available, Release);
                    _app.SetupNeededOverride = true;
                },
                () =>
                {
                    _app.Updater.Stage(Idle);
                    _app.SetupNeededOverride = null;
                });
        }
    }

    // MARK: - Rendering

    /// <summary>
    /// Lays <paramref name="root"/> out at <paramref name="width"/> (0 = its natural width) by <paramref name="height"/>
    /// (null = natural) and writes it as a PNG at 2x: 192 dpi, pixel size twice the size in DIPs, no background
    /// added (a window tree brings its own, a pill stays transparent).
    /// </summary>
    static void SavePng(FrameworkElement root, double width, double? height, string path)
    {
        void Layout()
        {
            root.Measure(new Size(width > 0 ? width : double.PositiveInfinity, height ?? double.PositiveInfinity));
            double w = width > 0 ? width : Math.Ceiling(root.DesiredSize.Width);
            double h = height ?? Math.Ceiling(root.DesiredSize.Height);
            root.Arrange(new Rect(0, 0, w, h));
            root.UpdateLayout();
            // Lets SizeChanged handlers (the charts) rebuild, then lays out again.
            Dispatcher.CurrentDispatcher.Invoke(DispatcherPriority.Background, new Action(() => { }));
        }

        if (width > 0)
        {
            // A window tree: the text and rendering settings Ui.Style gives a live window (a pill keeps its own).
            TextElement.SetFontFamily(root, Ui.Sans);
            TextElement.SetFontSize(root, 14);
            TextElement.SetForeground(root, Ui.Ink);
            root.UseLayoutRounding = true;
            TextOptions.SetTextFormattingMode(root, TextFormattingMode.Display);
        }

        Layout();
        Layout();
        double pw = root.ActualWidth, ph = root.ActualHeight;
        var bmp = new RenderTargetBitmap((int)Math.Ceiling(pw * 2), (int)Math.Ceiling(ph * 2), 192, 192, PixelFormats.Pbgra32);
        bmp.Render(root);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(bmp));
        using var file = File.Create(path);
        png.Save(file);
    }
}
