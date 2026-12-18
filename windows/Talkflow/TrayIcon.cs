using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Windows.Forms;
using Talkflow.Core;
using Talkflow.Core.Text;

namespace Talkflow;

enum TrayState { Idle, Recording, Processing }

/// <summary>
/// The notification-area icon and its menu (StatusBar.swift): left click opens
/// the app window, right click shows the menu. talkflow has no taskbar window.
/// </summary>
sealed class TrayIcon : IDisposable
{
    readonly App _app;
    readonly NotifyIcon _icon;
    readonly Icon _idle, _recording, _processing;
    readonly ContextMenuStrip _menu;
    readonly ToolStripMenuItem _dictation, _copyLast, _update, _setup;
    readonly ToolStripMenuItem[] _styles;
    /// <summary>The last window that had the keyboard other than talkflow's and the taskbar's; "Start dictation" hands it back.</summary>
    IntPtr _lastOther;
    IntPtr _hook;
    readonly Native.WinEventDelegate? _onForeground;
    enum Balloon { Other, Update, Star }
    /// <summary>What the last balloon was: clicking an update one opens Settings > About, a star one the GitHub repo.</summary>
    Balloon _balloon;

    public TrayIcon(App app) : this(app, showIcon: true)
    {
    }

    /// <summary>showIcon false: nothing is put in the notification area (--snapshots).</summary>
    internal TrayIcon(App app, bool showIcon)
    {
        _app = app;
        using (var stream = typeof(TrayIcon).Assembly.GetManifestResourceStream("talkflow.ico")!)
            _idle = new Icon(stream, SystemInformation.SmallIconSize);
        _recording = WithDot(_idle, Color.FromArgb(0xE5, 0x48, 0x4D));
        _processing = WithDot(_idle, Color.FromArgb(0xF5, 0xA5, 0x24));

        _menu = new ContextMenuStrip { ShowItemToolTips = true };
        _menu.Items.Add("Open talkflow", null, (_, _) => _app.ShowWindow());
        _menu.Items.Add(new ToolStripSeparator());
        _dictation = new ToolStripMenuItem("Start dictation", null, (_, _) => ToggleDictation());
        _menu.Items.Add(_dictation);
        _copyLast = new ToolStripMenuItem("Copy last dictation", null, (_, _) => CopyLast()) { Available = false };
        _menu.Items.Add(_copyLast);
        _menu.Items.Add(new ToolStripSeparator());

        var style = new ToolStripMenuItem("Writing style");
        _styles = new ToolStripMenuItem[WritingStyles.All.Length];
        for (int i = 0; i < WritingStyles.All.Length; i++)
        {
            var value = WritingStyles.All[i];
            _styles[i] = new ToolStripMenuItem(value.Title(), null, (_, _) => { _app.Settings.WritingStyle = value; Refresh(); });
            style.DropDownItems.Add(_styles[i]);
        }
        _menu.Items.Add(style);
        _menu.Items.Add("Settings...", null, (_, _) => _app.ShowWindow(AppSection.Settings));
        _menu.Items.Add(new ToolStripSeparator());
        _update = new ToolStripMenuItem("Update", null, (_, _) => _app.ShowWindow(AppSection.Settings, SettingsGroup.About)) { Available = false };
        _menu.Items.Add(_update);
        _setup = new ToolStripMenuItem("Finish setup...", null, (_, _) => _app.ShowOnboarding()) { Available = false };
        _menu.Items.Add(_setup);
        _menu.Items.Add("Report a problem...", null, (_, _) => _app.ReportProblem());
        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("Quit talkflow", null, (_, _) => _app.Quit());
        _menu.Opening += (_, _) =>
        {
            _app.RefreshSetupNeeded();
            Refresh();
        };

        _icon = new NotifyIcon { Icon = _idle, Text = "talkflow", ContextMenuStrip = _menu, Visible = showIcon };
        _icon.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) _app.ShowWindow(); };
        _icon.BalloonTipClicked += (_, _) =>
        {
            switch (_balloon)
            {
                case Balloon.Update: _app.ShowWindow(AppSection.Settings, SettingsGroup.About); break;
                case Balloon.Star: _app.OpenRepo(); break;
                default: _app.ShowWindow(); break;
            }
        };
        if (showIcon)
        {
            _onForeground = (_, _, hwnd, _, _, _, _) => Track(hwnd);
            _hook = Native.SetWinEventHook(Native.EVENT_SYSTEM_FOREGROUND, Native.EVENT_SYSTEM_FOREGROUND, IntPtr.Zero, _onForeground, 0, 0, Native.WINEVENT_OUTOFCONTEXT);
            Track(Native.GetForegroundWindow());
        }
        Refresh();
    }

    static readonly string[] IgnoredClasses =
        { "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland" };

    /// <summary>Keeps <see cref="_lastOther"/> to the last foreground window that is neither talkflow's nor the taskbar's.</summary>
    void Track(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return;
        Native.GetWindowThreadProcessId(hwnd, out uint pid);
        if (pid == (uint)Environment.ProcessId) return;
        var name = new System.Text.StringBuilder(256);
        Native.GetClassName(hwnd, name, name.Capacity);
        if (Array.IndexOf(IgnoredClasses, name.ToString()) >= 0) return;
        _lastOther = hwnd;
    }

    /// <summary>
    /// Start dictation: the text goes to whichever window has the keyboard, and
    /// the menu took it, so the last other window gets it back first, after the menu has closed.
    /// Finish dictation needs no change of window.
    /// </summary>
    void ToggleDictation()
    {
        if (_app.HandsFreeActive)
        {
            _app.ToggleHandsFree();
            return;
        }
        if (_lastOther != IntPtr.Zero && Native.IsWindow(_lastOther)) Native.SetForegroundWindow(_lastOther);
        var timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(150) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            // The shortcut may have started dictation in the meantime; toggling then would end it.
            if (!_app.HandsFreeActive) _app.ToggleHandsFree();
        };
        timer.Start();
    }

    /// <summary>Brings the items up to date with the app's state (the menu is rebuilt live, also when it opens).</summary>
    public void Refresh()
    {
        string shortcut = _app.ShortcutName;
        bool active = _app.HandsFreeActive;
        _dictation.Text = active ? "Finish dictation" : "Start dictation";
        _dictation.ToolTipText = active
            ? $"Types what you said, like pressing {shortcut} again."
            : _app.Settings.DoubleTapHandsFree
                ? $"Dictates hands-free until you press {shortcut}. Double-tap {shortcut} does the same."
                : $"Dictates hands-free until you press {shortcut}.";
        _copyLast.Available = _app.LastDictation is not null;
        var current = _app.Settings.WritingStyle;
        for (int i = 0; i < _styles.Length; i++) _styles[i].Checked = WritingStyles.All[i] == current;
        if (_app.Updater.Available is { } release)
        {
            _update.Text = $"Update to {release.Version}...";
            _update.Available = true;
        }
        else
        {
            _update.Available = false;
        }
        _setup.Available = _app.SetupNeeded;
    }

    /// <summary>
    /// The menu as shown, one line per item: "-" for a separator, two spaces before a submenu item,
    /// "[x] " before a checked one; hidden items left out, no leading, trailing or double separators.
    /// </summary>
    internal string Describe()
    {
        Refresh();
        var lines = new List<string>();
        foreach (ToolStripItem item in _menu.Items)
        {
            if (!item.Available) continue;
            if (item is ToolStripSeparator)
            {
                if (lines.Count > 0 && lines[^1] != "-") lines.Add("-");
                continue;
            }
            lines.Add(item.Text ?? "");
            if (item is ToolStripMenuItem parent)
                foreach (ToolStripItem child in parent.DropDownItems)
                    lines.Add("  " + (child is ToolStripMenuItem { Checked: true } ? "[x] " : "") + child.Text);
        }
        while (lines.Count > 0 && lines[^1] == "-") lines.RemoveAt(lines.Count - 1);
        return string.Join("\n", lines);
    }

    public void SetState(TrayState state)
    {
        _icon.Icon = state switch { TrayState.Recording => _recording, TrayState.Processing => _processing, _ => _idle };
        _icon.Text = state switch { TrayState.Recording => "talkflow: listening", TrayState.Processing => "talkflow: writing", _ => "talkflow" };
    }

    /// <summary>A Windows notification.</summary>
    public void Notify(string title, string text)
    {
        _balloon = Balloon.Other;
        _icon.ShowBalloonTip(8000, title, text, ToolTipIcon.Info);
    }

    /// <summary>The one-time GitHub star notification (StarPrompt); clicking it opens the repo.</summary>
    public void NotifyStar()
    {
        _balloon = Balloon.Star;
        _icon.ShowBalloonTip(8000, StarPrompt.Title, StarPrompt.Text, ToolTipIcon.None);
    }

    /// <summary>"Copy last dictation": puts the last dictation on the clipboard as plain text.</summary>
    void CopyLast()
    {
        if (_app.LastDictation is not { } text) return;
        for (int attempt = 0; attempt < 5; attempt++)
        {
            try
            {
                System.Windows.Clipboard.SetText(text);
                return;
            }
            catch (System.Runtime.InteropServices.COMException)
            {
                System.Threading.Thread.Sleep(40);
            }
        }
        Log.Write("copy last dictation: the clipboard stayed busy");
    }

    /// <summary>The notification for a new version, shown once per version; clicking it opens Settings > About.</summary>
    public void NotifyUpdate(string version)
    {
        _balloon = Balloon.Update;
        _icon.ShowBalloonTip(8000, $"talkflow {version} is available", "Open talkflow to update. Nothing installs until you click Update.", ToolTipIcon.Info);
    }

    static Icon WithDot(Icon source, Color color)
    {
        using var bitmap = source.ToBitmap();
        using (var g = Graphics.FromImage(bitmap))
        {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            int d = Math.Max(6, bitmap.Width / 2);
            using var brush = new SolidBrush(color);
            using var pen = new Pen(Color.White, Math.Max(1, bitmap.Width / 16f));
            var rect = new Rectangle(bitmap.Width - d - 1, bitmap.Height - d - 1, d, d);
            g.FillEllipse(brush, rect);
            g.DrawEllipse(pen, rect);
        }
        return Icon.FromHandle(bitmap.GetHicon());
    }

    public void Dispose()
    {
        if (_hook != IntPtr.Zero) Native.UnhookWinEvent(_hook);
        _hook = IntPtr.Zero;
        _icon.Visible = false;
        _icon.Dispose();
    }
}
