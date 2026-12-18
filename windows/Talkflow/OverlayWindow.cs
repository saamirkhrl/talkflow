using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace Talkflow;

/// <summary>
/// The floating pill (Overlay.swift), drawn to the Mac's measurements: a
/// 150 x 40 black bar, bottom centre of the screen, with a pulsing red dot and
/// nine thin bars that move with the microphone level. Above it, the live
/// caption (settled words solid, words whisper may still revise dimmed), and
/// above that, short notices. The dot stays red for as long as the pill is up,
/// recording or finishing; after release the bars give way to a small spinning
/// ring until the text is in. A hint (how to finish a hands-free dictation)
/// sits where a notice does and closes with the pill; an error outlives it.
///
/// One window holds all three, bottom-anchored; the pill keeps its space when
/// hidden so a notice sits where it does on the Mac. It never takes focus and
/// clicks pass through it, so the app you are dictating into keeps the keyboard.
/// </summary>
sealed class OverlayWindow : Window
{
    // Overlay.swift
    const double PillWidth = 150, PillHeight = 40;
    const int BarCount = 9;
    const double DotSize = 10, SidePadding = 16;
    const double BarWidth = 2.5, BarSpacing = 3.5, BarMinHeight = 4, BarMaxHeight = PillHeight * 0.7;
    /// <summary>The pill's bottom edge above the bottom of the screen.</summary>
    const double BottomOffset = 70;
    const double CaptionMaxWidth = 560, CaptionPadding = 14;
    const int CaptionMaxCharacters = 240;
    const double NoticeMaxTextWidth = 480;
    /// <summary>The finishing ring: 14 pt, a 2 pt stroke, one turn every 0.8 s (Overlay.swift applyFinishing).</summary>
    const double SpinnerSize = 14, SpinnerLine = 2, SpinnerTurnSeconds = 0.8;

    readonly Rectangle[] _bars = new Rectangle[BarCount];
    readonly double[] _levels = new double[BarCount];
    readonly Border _pill;
    readonly Ellipse _dot;
    readonly Border _bubble;
    readonly TextBlock _caption;
    readonly Border _notice;
    readonly Ellipse _noticeDot;
    readonly TextBlock _noticeText;
    readonly DispatcherTimer _noticeTimer;
    readonly System.Windows.Shapes.Path _spinner;
    readonly RotateTransform _spin = new();
    bool _holding;
    /// <summary>The bubble says the microphone is still starting.</summary>
    bool _starting;
    /// <summary>The notice on screen is a hint, which goes with the pill; an error or notice outlives it.</summary>
    bool _noticeIsHint;

    static readonly Brush Panel = Frozen(Color.FromArgb(0xE0, 0, 0, 0)); // black, 0.88
    static readonly Brush White = Brushes.White;
    static readonly Brush Dim = Frozen(Color.FromArgb(0x8C, 0xFF, 0xFF, 0xFF)); // white, 0.55
    static readonly Brush Red = Frozen(Color.FromRgb(0xFF, 0x3B, 0x30)); // systemRed
    static readonly Brush RedBorder = Frozen(Color.FromArgb(0x99, 0xFF, 0x3B, 0x30)); // systemRed, 0.6
    static readonly Brush HintDot = Frozen(Color.FromArgb(0xB3, 0xFF, 0xFF, 0xFF)); // white, 0.7
    static readonly Brush HintBorder = Frozen(Color.FromArgb(0x26, 0xFF, 0xFF, 0xFF)); // white, 0.15
    static readonly FontFamily Font = new("Segoe UI Variable Text, Segoe UI");

    static Brush Frozen(Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }

    static Effect Shadow() => new DropShadowEffect { BlurRadius = 14, ShadowDepth = 2, Direction = 270, Opacity = 0.35, Color = Colors.Black };

    public OverlayWindow()
    {
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = false;
        Focusable = false;
        ResizeMode = ResizeMode.NoResize;
        SizeToContent = SizeToContent.WidthAndHeight;
        Title = "talkflow";

        // The pill: dot on the left, a tight cluster of bars centred in the rest.
        var canvas = new Canvas { Width = PillWidth, Height = PillHeight };
        var dot = _dot = new Ellipse { Width = DotSize, Height = DotSize, Fill = Red };
        Canvas.SetLeft(dot, SidePadding);
        Canvas.SetTop(dot, (PillHeight - DotSize) / 2);
        canvas.Children.Add(dot);
        dot.BeginAnimation(OpacityProperty, new DoubleAnimation(1, 0.35, TimeSpan.FromSeconds(0.6))
        {
            AutoReverse = true,
            RepeatBehavior = RepeatBehavior.Forever,
        });
        double regionStart = SidePadding + DotSize + 14, regionEnd = PillWidth - SidePadding;
        double cluster = BarCount * BarWidth + (BarCount - 1) * BarSpacing;
        double clusterStart = regionStart + (regionEnd - regionStart - cluster) / 2;
        for (int i = 0; i < BarCount; i++)
        {
            _bars[i] = new Rectangle { Width = BarWidth, Height = BarMinHeight, RadiusX = BarWidth / 2, RadiusY = BarWidth / 2, Fill = White };
            Canvas.SetLeft(_bars[i], clusterStart + i * (BarWidth + BarSpacing));
            Canvas.SetTop(_bars[i], (PillHeight - BarMinHeight) / 2);
            canvas.Children.Add(_bars[i]);
        }
        // Three quarters of a circle, centred in the pill; the gap is what shows it turning.
        double radius = (SpinnerSize - SpinnerLine) / 2, c = SpinnerSize / 2;
        var arc = new PathFigure { StartPoint = new Point(c + radius, c), IsClosed = false };
        arc.Segments.Add(new ArcSegment(new Point(c, c - radius), new Size(radius, radius), 0, isLargeArc: true, SweepDirection.Clockwise, isStroked: true));
        _spinner = new System.Windows.Shapes.Path
        {
            Data = new PathGeometry(new[] { arc }),
            Width = SpinnerSize,
            Height = SpinnerSize,
            Stroke = White,
            StrokeThickness = SpinnerLine,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            RenderTransformOrigin = new Point(0.5, 0.5),
            RenderTransform = _spin,
            Visibility = Visibility.Collapsed,
        };
        Canvas.SetLeft(_spinner, (PillWidth - SpinnerSize) / 2);
        Canvas.SetTop(_spinner, (PillHeight - SpinnerSize) / 2);
        canvas.Children.Add(_spinner);
        _pill = new Border
        {
            Background = Panel,
            CornerRadius = new CornerRadius(PillHeight / 2),
            Width = PillWidth,
            Height = PillHeight,
            Child = canvas,
            HorizontalAlignment = HorizontalAlignment.Center,
            Effect = Shadow(),
            Visibility = Visibility.Hidden,
        };

        _caption = new TextBlock
        {
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = CaptionMaxWidth - 2 * CaptionPadding,
            FontSize = 15,
            FontWeight = FontWeights.Medium,
            FontFamily = Font,
            Foreground = White,
        };
        _bubble = new Border
        {
            Background = Panel,
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(CaptionPadding, CaptionPadding - 4, CaptionPadding, CaptionPadding - 2),
            Margin = new Thickness(0, 0, 0, 10),
            Child = _caption,
            HorizontalAlignment = HorizontalAlignment.Center,
            Effect = Shadow(),
            Visibility = Visibility.Collapsed,
        };

        _noticeDot = new Ellipse { Width = 8, Height = 8, Fill = Red, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
        _noticeText = new TextBlock
        {
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = NoticeMaxTextWidth,
            FontSize = 13,
            FontWeight = FontWeights.Medium,
            FontFamily = Font,
            Foreground = White,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var noticeRow = new StackPanel { Orientation = Orientation.Horizontal };
        noticeRow.Children.Add(_noticeDot);
        noticeRow.Children.Add(_noticeText);
        _notice = new Border
        {
            Background = Panel,
            CornerRadius = new CornerRadius(12),
            BorderThickness = new Thickness(1),
            BorderBrush = RedBorder,
            MinHeight = 32,
            Padding = new Thickness(14, 7, 14, 7),
            Margin = new Thickness(0, 0, 0, 10),
            Child = noticeRow,
            HorizontalAlignment = HorizontalAlignment.Center,
            Effect = Shadow(),
            Visibility = Visibility.Collapsed,
        };

        // Room around the panels for their shadows.
        var stack = new StackPanel { Margin = new Thickness(16, 16, 16, 8) };
        stack.Children.Add(_notice);
        stack.Children.Add(_bubble);
        stack.Children.Add(_pill);
        Content = stack;

        _noticeTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        _noticeTimer.Tick += (_, _) =>
        {
            _noticeTimer.Stop();
            _notice.Visibility = Visibility.Collapsed;
            _noticeIsHint = false;
            if (!_holding) base.Hide();
        };

        SourceInitialized += (_, _) =>
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            int style = Native.GetWindowLong(hwnd, Native.GWL_EXSTYLE);
            Native.SetWindowLong(hwnd, Native.GWL_EXSTYLE, style | Native.WS_EX_NOACTIVATE | Native.WS_EX_TOOLWINDOW | Native.WS_EX_TRANSPARENT);
        };
        SizeChanged += (_, _) => Place();
    }

    /// <summary>Bottom centre of the screen the user is working on, the pill BottomOffset above its bottom edge.</summary>
    void Place()
    {
        var screen = System.Windows.Forms.Screen.FromHandle(Native.GetForegroundWindow());
        double scale = 1;
        var source = PresentationSource.FromVisual(this);
        if (source?.CompositionTarget is { } target) scale = target.TransformToDevice.M11;
        var bounds = screen.Bounds;
        // Clear of a taskbar taller than the Mac's dock gap, too.
        double bottom = Math.Min(bounds.Bottom / scale - BottomOffset, screen.WorkingArea.Bottom / scale - 16);
        Left = bounds.Left / scale + (bounds.Width / scale - ActualWidth) / 2;
        Top = bottom - ActualHeight + 8; // the stack's bottom margin
    }

    /// <summary>
    /// Shows the window once, invisible and off screen, then hides it. The
    /// first show of a WPF window builds its render target, which held the UI
    /// thread for about two seconds on a Windows on Arm machine; done at
    /// launch, the first hold's pill appears at once.
    /// </summary>
    public void Prewarm()
    {
        if (IsVisible) return;
        var opacity = Opacity;
        Opacity = 0;
        Left = -32000;
        Top = -32000;
        base.Show();
        base.Hide();
        Opacity = opacity;
    }

    /// <summary>A new dictation: the pill with its bars, and never the last one's words or spinner.</summary>
    public new void Show()
    {
        _starting = false;
        _dot.Fill = Red;
        _bubble.Visibility = Visibility.Collapsed;
        ClearFinishing();
        Array.Clear(_levels);
        RenderBars();
        PutUp();
    }

    void PutUp()
    {
        _holding = true;
        _pill.Visibility = Visibility.Visible;
        if (!IsVisible) base.Show();
        Place();
    }

    public new void Hide()
    {
        _holding = false;
        _starting = false;
        _pill.Visibility = Visibility.Hidden;
        _bubble.Visibility = Visibility.Collapsed;
        // A hands-free hint is about this pill and goes with it; an error stays.
        CloseHint();
        ClearFinishing();
        Array.Clear(_levels);
        RenderBars();
        if (_notice.Visibility != Visibility.Visible) base.Hide();
    }

    /// <summary>
    /// After release, while the last pass and the punctuation step run: the level bars give way to a small
    /// spinning ring, so the pill does not look frozen (a pulse instead when Windows animations are off).
    /// Never brings a hidden pill back. The next Show or Hide ends it.
    /// </summary>
    public void ShowFinishing()
    {
        if (!_holding) return;
        foreach (var bar in _bars) bar.Visibility = Visibility.Hidden;
        _spinner.Visibility = Visibility.Visible;
        if (SystemParameters.ClientAreaAnimation)
        {
            _spinner.BeginAnimation(OpacityProperty, null);
            _spinner.Opacity = 1;
            _spin.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, 360, TimeSpan.FromSeconds(SpinnerTurnSeconds)) { RepeatBehavior = RepeatBehavior.Forever });
        }
        else
        {
            // Animations off: no turning, only a gentle fade in and out.
            _spinner.BeginAnimation(OpacityProperty, new DoubleAnimation(1, 0.4, TimeSpan.FromSeconds(0.8)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
        }
    }

    /// <summary>Back to the level bars.</summary>
    void ClearFinishing()
    {
        if (_spinner.Visibility != Visibility.Visible) return;
        _spin.BeginAnimation(RotateTransform.AngleProperty, null);
        _spinner.BeginAnimation(OpacityProperty, null);
        _spinner.Visibility = Visibility.Collapsed;
        foreach (var bar in _bars) bar.Visibility = Visibility.Visible;
    }

    public void PushLevel(float level)
    {
        if (!_holding) return;
        Array.Copy(_levels, 1, _levels, 0, BarCount - 1);
        _levels[BarCount - 1] = level;
        RenderBars();
    }

    void RenderBars()
    {
        for (int i = 0; i < BarCount; i++)
        {
            double h = BarMinHeight + Math.Clamp(_levels[i], 0, 1) * (BarMaxHeight - BarMinHeight);
            _bars[i].Height = h;
            Canvas.SetTop(_bars[i], (PillHeight - h) / 2);
        }
    }

    /// <summary>
    /// The microphone has not delivered anything yet (some take 0.7 s to open):
    /// the dot goes grey and a line above says to wait. Words spoken now would
    /// be lost, and until this appears the pill looks exactly like one that is listening.
    /// </summary>
    public void ShowStarting()
    {
        if (!_holding) return;
        _starting = true;
        _dot.Fill = Dim;
        _caption.Inlines.Clear();
        _caption.Inlines.Add(new Run("Starting microphone...") { Foreground = White });
        _bubble.Visibility = Visibility.Visible;
    }

    /// <summary>The first audio arrived: the dot is red again and the line is gone, so speak.</summary>
    public void MicrophoneReady()
    {
        if (!_starting) return;
        _starting = false;
        _dot.Fill = Red;
        _bubble.Visibility = Visibility.Collapsed;
    }

    /// <summary>What has been heard so far; only the end of a long dictation, as on the Mac.</summary>
    public void ShowCaption(string settled, string pending)
    {
        string full = settled + pending;
        if (full.Trim().Length == 0) return;
        // Captions come only while a dictation records, so a pill that is not up was lost (taken down by an
        // older hold's late finish): it is put back, rather than a caption floating on its own.
        if (!_holding)
        {
            Log.Write("pill: put back for the caption");
            PutUp();
        }
        if (_starting) MicrophoneReady();
        int cut = Math.Max(0, full.Length - CaptionMaxCharacters);
        if (cut > 0)
        {
            int space = full.IndexOf(' ', cut);
            if (space >= 0) cut = space + 1;
        }
        string settledShown = settled[Math.Min(cut, settled.Length)..];
        string pendingShown = pending[Math.Clamp(cut - settled.Length, 0, pending.Length)..];
        _caption.Inlines.Clear();
        if (cut > 0) _caption.Inlines.Add(new Run("... ") { Foreground = Dim });
        _caption.Inlines.Add(new Run(settledShown.Replace('\n', ' ')) { Foreground = White });
        _caption.Inlines.Add(new Run(pendingShown.Replace('\n', ' ')) { Foreground = Dim });
        _bubble.Visibility = Visibility.Visible;
    }

    public void ShowError(string message) => ShowMessage(message, error: true);

    public void ShowNotice(string message) => ShowMessage(message, error: false);

    /// <summary>
    /// A neutral line above the pill, such as how to finish a hands-free dictation. Same place and look as a
    /// notice, but it closes with the pill (Hide, HideHint), and is not put up when the pill is not.
    /// </summary>
    public void ShowHint(string message)
    {
        if (!_holding) return;
        ShowMessage(message, error: false);
        _noticeIsHint = true;
    }

    /// <summary>Closes the notice now if it is a hint (hands-free ended); an error stays for its few seconds.</summary>
    public void HideHint()
    {
        CloseHint();
        if (!_holding && _notice.Visibility != Visibility.Visible) base.Hide();
    }

    void CloseHint()
    {
        if (!_noticeIsHint) return;
        _noticeIsHint = false;
        _noticeTimer.Stop();
        _notice.Visibility = Visibility.Collapsed;
    }

    /// <summary>A short message above the pill. It outlives Hide: the pill goes the moment the text is in, and the message must still be readable.</summary>
    void ShowMessage(string message, bool error)
    {
        Log.Write($"pill: {message}");
        SetNotice(message, error);
        if (!IsVisible) base.Show();
        Place();
        _noticeTimer.Stop();
        _noticeTimer.Start();
    }

    /// <summary>The notice's words and look: red dot and border for an error, white 0.7 dot and 0.15 border otherwise (Overlay.swift showNotice).</summary>
    void SetNotice(string message, bool error)
    {
        _noticeIsHint = false;
        _noticeText.Text = message;
        _noticeDot.Fill = error ? Red : HintDot;
        _notice.BorderBrush = error ? RedBorder : HintBorder;
        _notice.Visibility = Visibility.Visible;
    }

    // MARK: - Snapshots

    /// <summary>
    /// The pill, its caption and its notice as they look in one state, for still images (a launch video).
    /// Built from the same parts as the live pill, frozen: no timers, no animation, never on screen, nothing
    /// logged. Call on an STA thread; render the result with RenderTargetBitmap (at 192 dpi for 2x) onto a
    /// transparent background. The element includes the margin the live window keeps for the shadows.
    /// </summary>
    public static FrameworkElement RenderSnapshot(PillSnapshot state)
    {
        var window = new OverlayWindow();
        window.Freeze(state);
        var content = (FrameworkElement)window.Content;
        window.Content = null; // the window is never shown; its parts now belong to the caller
        content.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        content.Arrange(new Rect(content.DesiredSize));
        content.UpdateLayout();
        return content;
    }

    /// <summary>Fixed bar levels for the snapshots, oldest first, as the pill draws them.</summary>
    static readonly double[] LowLevels = { 0.04, 0.08, 0.06, 0.1, 0.05, 0.09, 0.06, 0.08, 0.05 };
    static readonly double[] MidLevels = { 0.2, 0.35, 0.5, 0.4, 0.55, 0.3, 0.45, 0.25, 0.35 };
    static readonly double[] HighLevels = { 0.55, 0.8, 0.65, 0.95, 0.7, 0.85, 0.6, 0.9, 0.75 };

    void Freeze(PillSnapshot state)
    {
        _dot.BeginAnimation(OpacityProperty, null);
        _dot.Opacity = 1;
        _holding = true;
        _pill.Visibility = Visibility.Visible;
        var levels = state switch
        {
            PillSnapshot.ListeningLow => LowLevels,
            PillSnapshot.ListeningHigh => HighLevels,
            PillSnapshot.StartingMic => new double[BarCount],
            _ => MidLevels,
        };
        Array.Copy(levels, _levels, BarCount);
        RenderBars();
        switch (state)
        {
            case PillSnapshot.Finishing:
                foreach (var bar in _bars) bar.Visibility = Visibility.Hidden;
                _spinner.Visibility = Visibility.Visible; // still, at its starting angle
                break;
            case PillSnapshot.Caption:
                ShowCaption("Let's grab lunch at noon ", "tomorrow.");
                break;
            case PillSnapshot.StartingMic:
                ShowStarting();
                break;
            case PillSnapshot.Hint:
                SetNotice("Didn't catch that", error: false);
                break;
            case PillSnapshot.HandsFreeHint:
                SetNotice($"Hands-free. Press {HotkeySpec.Default.Describe()} to finish, Esc to cancel.", error: false);
                break;
            case PillSnapshot.Error:
                // As after a hold: the pill has gone (its space kept), the error stays to be read.
                SetNotice("No sound came from the microphone. Check Settings > System > Sound > Input.", error: true);
                _pill.Visibility = Visibility.Hidden;
                break;
        }
    }
}

/// <summary>A state of the pill for <see cref="OverlayWindow.RenderSnapshot"/>.</summary>
public enum PillSnapshot
{
    /// <summary>A neutral notice ("Didn't catch that") above a listening pill.</summary>
    Hint,
    ListeningLow,
    ListeningMid,
    ListeningHigh,
    /// <summary>After release: the spinning ring in place of the bars.</summary>
    Finishing,
    /// <summary>The live caption, settled words solid and the last ones dimmed.</summary>
    Caption,
    /// <summary>"Hands-free. Press Ctrl + Win to finish, Esc to cancel."</summary>
    HandsFreeHint,
    /// <summary>The grey dot and "Starting microphone...".</summary>
    StartingMic,
    /// <summary>A red microphone error, the pill already gone.</summary>
    Error,
}
