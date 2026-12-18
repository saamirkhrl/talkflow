using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Talkflow.Core;

namespace Talkflow;

/// <summary>
/// The look shared by talkflow's windows, after the Mac app window
/// (AppStyle.swift): paper and ink, serif numerals, hairlines. Light or dark:
/// follows the Windows app mode until the user picks one (ApplyLook). Every
/// brush is a property that <see cref="ApplyLook"/> refills, so call sites
/// read it at build time and a window rebuilds its content on LookChanged.
/// </summary>
static class Ui
{
    // MARK: - Palette (AppStyle.swift:26-44)

    public static bool Dark { get; private set; }

    public static Color WindowColor { get; private set; }
    public static Color InkColor { get; private set; }
    public static Color BrandColor { get; private set; }
    public static Color CoralColor { get; private set; }
    /// <summary>Alias of <see cref="WindowColor"/> for older call sites.</summary>
    public static Color PaperColor => WindowColor;

    /// <summary>Window and page background.</summary>
    public static SolidColorBrush Window { get; private set; } = null!;
    public static SolidColorBrush Paper => Window;
    public static SolidColorBrush Sidebar { get; private set; } = null!;
    /// <summary>The card background (the spec's "Card" brush; the name is taken by the <see cref="Card"/> builder).</summary>
    public static SolidColorBrush CardBrush { get; private set; } = null!;
    public static SolidColorBrush Field { get; private set; } = null!;
    public static SolidColorBrush Ink { get; private set; } = null!;
    public static SolidColorBrush Muted { get; private set; } = null!;
    public static SolidColorBrush Graphite => Muted;
    /// <summary>Errors and warnings.</summary>
    public static SolidColorBrush Warn { get; private set; } = null!;
    public static SolidColorBrush Bad => Warn;
    public static SolidColorBrush Brand { get; private set; } = null!;
    public static SolidColorBrush Coral { get; private set; } = null!;
    public static SolidColorBrush CardStroke { get; private set; } = null!;
    public static SolidColorBrush Line { get; private set; } = null!;
    public static SolidColorBrush Hairline { get; private set; } = null!;
    public static SolidColorBrush Edge { get; private set; } = null!;
    public static SolidColorBrush Record { get; private set; } = null!;
    /// <summary>Kept for old callers only.</summary>
    public static SolidColorBrush Good { get; private set; } = null!;

    public static readonly FontFamily Sans = new("Segoe UI Variable Text, Segoe UI");
    public static readonly FontFamily Serif = new("Georgia");
    public static readonly FontFamily Icons = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    // MARK: - Metrics (AppStyle.swift:73-88, Windows adjusted)

    public const double SidebarWidth = 220, PageTop = 36, PageSide = 44, PageBottom = 44,
        CardRadius = 12, RowH = 18, RowV = 16, ControlHeight = 30;
    public const double WindowWidth = 1040, WindowHeight = 680, WindowMinWidth = 900, WindowMinHeight = 600;

    /// <summary>--snapshots only: no animations anywhere.</summary>
    public static bool Snapshotting { get; set; }

    /// <summary>The look changed (ApplyLook); every open window rebuilds its content.</summary>
    public static event Action? LookChanged;

    static Ui() => Load(SystemDark());

    static SolidColorBrush Fz(Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }

    static Color Hex(int rgb) => Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);

    static void Load(bool dark)
    {
        Dark = dark;
        WindowColor = Hex(dark ? 0x1F1E22 : 0xF5F5F3);
        InkColor = Hex(dark ? 0xF5F5F3 : 0x1F1E22);
        BrandColor = Hex(dark ? 0x5B8CFF : 0x0A41BF);
        CoralColor = Hex(dark ? 0xFF7A69 : 0xF65D4B);
        Window = Fz(WindowColor);
        Sidebar = Fz(Hex(dark ? 0x19181C : 0xEEEEEB));
        CardBrush = Fz(Hex(dark ? 0x2A292F : 0xFFFFFF));
        Field = Fz(Hex(dark ? 0x19181C : 0xFFFFFF));
        Ink = Fz(InkColor);
        Muted = Fz(Hex(dark ? 0xA9A8AF : 0x6B6A6F));
        Warn = Fz(Hex(dark ? 0xE8955A : 0xB4541A));
        Brand = Fz(BrandColor);
        Coral = Fz(CoralColor);
        CardStroke = dark ? Fz(Color.FromArgb(0, 0xF5, 0xF5, 0xF3)) : Fz(Hex(0xE2E1DE));
        Line = Ink_(0.12);
        Hairline = Ink_(0.08);
        Edge = Ink_(0.10);
        Record = Fz(Hex(dark ? 0xFF6B61 : 0xD92D20));
        Good = Fz(Hex(0x2F9E5B));
    }

    /// <summary>
    /// Pins light or dark, or follows Windows when null, then tells every window
    /// (LookChanged) to rebuild with the new brushes.
    /// </summary>
    public static void ApplyLook(WindowLook? look)
    {
        bool dark = look switch { WindowLook.Dark => true, WindowLook.Light => false, _ => SystemDark() };
        Load(dark);
        if (Application.Current is { } app) app.Resources[typeof(ScrollBar)] = ThinScrollBar();
        LookChanged?.Invoke();
    }

    /// <summary>Whether Windows is set to dark app mode.</summary>
    public static bool SystemDark()
    {
        try
        {
            using var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return key?.GetValue("AppsUseLightTheme") is int light && light == 0;
        }
        catch (Exception)
        {
            return false;
        }
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    /// <summary>Draws the window's title bar dark or light to match the look.</summary>
    public static void ApplyTitleBar(Window window)
    {
        var hwnd = new System.Windows.Interop.WindowInteropHelper(window).Handle;
        if (hwnd == IntPtr.Zero) return;
        int on = Dark ? 1 : 0;
        if (DwmSetWindowAttribute(hwnd, 20, ref on, sizeof(int)) != 0) DwmSetWindowAttribute(hwnd, 19, ref on, sizeof(int));
    }

    public static SolidColorBrush Ink_(double opacity) =>
        Fz(Color.FromArgb((byte)Math.Round(opacity * 255), InkColor.R, InkColor.G, InkColor.B));

    public static SolidColorBrush Tint(Color color, double opacity) =>
        Fz(Color.FromArgb((byte)Math.Round(opacity * 255), color.R, color.G, color.B));

    /// <summary>
    /// A thin scroll bar for every window: a 6 px rounded thumb, no arrows,
    /// no track, faint until the pointer is on it. Registered once as the
    /// app's ScrollBar style (App.Main).
    /// </summary>
    public static Style ThinScrollBar()
    {
        string ink = $"{InkColor.R:X2}{InkColor.G:X2}{InkColor.B:X2}";
        string Thumb(string margin) => $@"
            <Thumb>
              <Thumb.Template>
                <ControlTemplate TargetType=""Thumb"">
                  <Border x:Name=""b"" CornerRadius=""3"" Background=""#33{ink}"" Margin=""{margin}""/>
                  <ControlTemplate.Triggers>
                    <Trigger Property=""IsMouseOver"" Value=""True""><Setter TargetName=""b"" Property=""Background"" Value=""#66{ink}""/></Trigger>
                    <Trigger Property=""IsDragging"" Value=""True""><Setter TargetName=""b"" Property=""Background"" Value=""#80{ink}""/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Thumb.Template>
            </Thumb>";
        string xaml = $@"
<Style TargetType=""ScrollBar"" xmlns=""http://schemas.microsoft.com/winfx/2006/xaml/presentation"" xmlns:x=""http://schemas.microsoft.com/winfx/2006/xaml"">
  <Setter Property=""Background"" Value=""Transparent""/>
  <Setter Property=""Width"" Value=""8""/>
  <Setter Property=""MinWidth"" Value=""8""/>
  <Setter Property=""Template"">
    <Setter.Value>
      <ControlTemplate TargetType=""ScrollBar"">
        <Track x:Name=""PART_Track"" IsDirectionReversed=""True"">
          <Track.Thumb>{Thumb("1,2,1,2")}</Track.Thumb>
        </Track>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
  <Style.Triggers>
    <Trigger Property=""Orientation"" Value=""Horizontal"">
      <Setter Property=""Width"" Value=""Auto""/>
      <Setter Property=""MinWidth"" Value=""0""/>
      <Setter Property=""Height"" Value=""8""/>
      <Setter Property=""MinHeight"" Value=""8""/>
      <Setter Property=""Template"">
        <Setter.Value>
          <ControlTemplate TargetType=""ScrollBar"">
            <Track x:Name=""PART_Track"">
              <Track.Thumb>{Thumb("2,1,2,1")}</Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Trigger>
  </Style.Triggers>
</Style>";
        return (Style)System.Windows.Markup.XamlReader.Parse(xaml);
    }
    // MARK: - Window

    public static void Style(Window window, double width, double height)
    {
        window.Width = width;
        window.Height = height;
        window.Background = Window;
        window.Foreground = Ink;
        window.FontFamily = Sans;
        window.FontSize = 14;
        window.WindowStartupLocation = WindowStartupLocation.CenterScreen;
        window.ResizeMode = ResizeMode.CanMinimize;
        if (AppIcon is { } icon) window.Icon = icon;
        window.UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(window, TextFormattingMode.Display);
        window.SourceInitialized += (_, _) => ApplyTitleBar(window);
    }

    static BitmapImage? _appIcon;
    /// <summary>The app icon, loaded on first use; null when it cannot be loaded.</summary>
    public static BitmapImage? AppIcon => _appIcon ??= TryLoadIcon();

    static BitmapImage? TryLoadIcon()
    {
        try
        {
            var image = new BitmapImage();
            image.BeginInit();
            image.UriSource = new Uri("pack://application:,,,/talkflow;component/Assets/talkflow-256.png");
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch (Exception)
        {
            return null;
        }
    }

    /// <summary>A centered page of at most <paramref name="maxWidth"/> content width (AppStyle.swift:90-120).</summary>
    public static FrameworkElement Page(UIElement content, double maxWidth, bool scrolls)
    {
        // Stretch + MaxWidth: WPF centres the box when the slot is wider, so spare width splits evenly.
        var box = new Border
        {
            Child = content,
            MaxWidth = maxWidth + 2 * PageSide,
            Padding = new Thickness(PageSide, PageTop, PageSide, PageBottom),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Top,
        };
        if (!scrolls) return box;
        return new ScrollViewer
        {
            Content = box,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Focusable = false,
        };
    }

    // MARK: - Text

    public static TextBlock Text(string text, double size = 14, Brush? color = null, FontWeight? weight = null, bool wrap = true) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = color ?? Ink,
        FontWeight = weight ?? FontWeights.Normal,
        TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
    };

    public static TextBlock Title(string text) => Text(text, 14, Ink, FontWeights.Medium);

    public static TextBlock Detail(string text) => Text(text, 12, Muted);

    /// <summary>A 12 pt note under a row title; Warn colored when <paramref name="warn"/>.</summary>
    public static TextBlock Note(string text, bool warn = false) => Text(text, 12, warn ? Warn : Muted);

    public static TextBlock Numeral(string text, double size) => new()
    {
        Text = text,
        FontSize = size,
        FontFamily = Serif,
        Foreground = Ink,
    };

    public static TextBlock Glyph(string glyph, double size, Brush color) => new()
    {
        Text = glyph,
        FontFamily = Icons,
        FontSize = size,
        Foreground = color,
        TextWrapping = TextWrapping.NoWrap,
    };

    // MARK: - Marks

    /// <summary>The app icon drawn in code (AppStyle.swift:526-541).</summary>
    public static FrameworkElement AppLogo(double size = 26)
    {
        double k = size / 1024;
        var canvas = new Canvas { Width = size, Height = size };
        canvas.Children.Add(new Rectangle { Width = size, Height = size, RadiusX = 230 * k, RadiusY = 230 * k, Fill = Ink });
        foreach (var (x, y, h) in new[] { (159.0, 348.0, 328.0), (312, 231, 562), (466, 77, 870), (620, 231, 562), (773, 348, 328) })
        {
            var bar = new Rectangle { Width = 92 * k, Height = h * k, RadiusX = 46 * k, RadiusY = 46 * k, Fill = Window };
            Canvas.SetLeft(bar, x * k);
            Canvas.SetTop(bar, y * k);
            canvas.Children.Add(bar);
        }
        return canvas;
    }

    /// <summary>The 5-bar waveform mark (the speech engine row's icon).</summary>
    public static FrameworkElement Bars(double size, Brush color)
    {
        var canvas = new Canvas { Width = size, Height = size };
        double barWidth = size * 0.12, spacing = size * 0.09;
        double[] heights = { 0.4, 0.65, 1.0, 0.65, 0.4 };
        double total = heights.Length * barWidth + (heights.Length - 1) * spacing;
        double left = (size - total) / 2;
        for (int i = 0; i < heights.Length; i++)
        {
            double h = heights[i] * size;
            var bar = new Rectangle { Width = barWidth, Height = h, RadiusX = barWidth / 2, RadiusY = barWidth / 2, Fill = color };
            Canvas.SetLeft(bar, left + i * (barWidth + spacing));
            Canvas.SetTop(bar, (size - h) / 2);
            canvas.Children.Add(bar);
        }
        return canvas;
    }

    /// <summary>An open arc that turns (OnboardingView.swift:21-35); still when animations are off or snapshotting.</summary>
    public static FrameworkElement Spinner(double size = 14)
    {
        double r = (size - 1.6) / 2, c = size / 2, a = 0.72 * 2 * Math.PI;
        var fig = new PathFigure { StartPoint = new Point(c, c - r) };
        fig.Segments.Add(new ArcSegment(new Point(c + r * Math.Sin(a), c - r * Math.Cos(a)), new Size(r, r), 0, true, SweepDirection.Clockwise, true));
        var path = new Path
        {
            Data = new PathGeometry(new[] { fig }),
            Stroke = Ink_(0.7),
            StrokeThickness = 1.6,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            Width = size,
            Height = size,
        };
        var spin = new RotateTransform(0, c, c);
        path.RenderTransform = spin;
        if (SystemParameters.ClientAreaAnimation && !Snapshotting)
            spin.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1)) { RepeatBehavior = RepeatBehavior.Forever });
        return path;
    }

    // MARK: - Buttons

    sealed class Skin
    {
        public bool Primary;
        public bool Pressed;
    }

    static readonly ConditionalWeakTable<Button, Skin> Skins = new();

    static void Bind(FrameworkElementFactory factory, DependencyProperty property, string source) =>
        factory.SetBinding(property, new System.Windows.Data.Binding(source) { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });

    /// <summary>A flat button: border and fill from the button's own brushes, nothing else.</summary>
    public static ControlTemplate FlatTemplate(double radius)
    {
        var template = new ControlTemplate(typeof(Button));
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(radius));
        border.SetValue(Border.SnapsToDevicePixelsProperty, true);
        Bind(border, Border.BackgroundProperty, "Background");
        Bind(border, Border.BorderBrushProperty, "BorderBrush");
        Bind(border, Border.BorderThicknessProperty, "BorderThickness");
        Bind(border, Border.PaddingProperty, "Padding");
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);
        template.VisualTree = border;
        return template;
    }

    static void Reskin(Button button)
    {
        var skin = Skins.GetOrCreateValue(button);
        if (skin.Primary)
        {
            button.FontWeight = FontWeights.Medium;
            if (button.IsEnabled)
            {
                button.Background = skin.Pressed ? Ink_(0.75) : Ink;
                button.BorderBrush = Brushes.Transparent;
                button.Foreground = Window;
            }
            else
            {
                button.Background = Brushes.Transparent;
                button.BorderBrush = Line;
                button.Foreground = Muted;
            }
        }
        else
        {
            button.FontWeight = FontWeights.Normal;
            button.Background = skin.Pressed && button.IsEnabled ? Ink_(0.06) : Brushes.Transparent;
            button.BorderBrush = button.IsEnabled ? Ink_(0.22) : Line;
            button.Foreground = button.IsEnabled ? Ink : Muted;
        }
    }

    static Button Skinned(Button button, bool primary)
    {
        var skin = Skins.GetOrCreateValue(button);
        skin.Primary = primary;
        button.IsEnabledChanged += (_, _) => Reskin(button);
        button.PreviewMouseLeftButtonDown += (_, _) => { skin.Pressed = true; Reskin(button); };
        button.PreviewMouseLeftButtonUp += (_, _) => { skin.Pressed = false; Reskin(button); };
        button.MouseLeave += (_, _) => { if (skin.Pressed) { skin.Pressed = false; Reskin(button); } };
        Reskin(button);
        return button;
    }

    /// <summary>The one main action: filled ink (AppStyle.swift:170-188).</summary>
    public static Button PrimaryButton(object content, Action onClick, double height = ControlHeight)
    {
        var button = new Button
        {
            Content = content,
            MinHeight = height,
            Padding = new Thickness(16, 0, 16, 0),
            FontSize = 14,
            Cursor = Cursors.Hand,
            BorderThickness = new Thickness(1),
            Template = FlatTemplate(8),
        };
        button.Click += (_, _) => onClick();
        return Skinned(button, true);
    }

    /// <summary>An outline button (AppStyle.swift:191-205). Content may be a panel (glyph and text).</summary>
    public static Button SecondaryButton(object content, Action onClick)
    {
        var button = new Button
        {
            Content = content,
            MinHeight = ControlHeight,
            Padding = new Thickness(16, 0, 16, 0),
            FontSize = 14,
            Cursor = Cursors.Hand,
            BorderThickness = new Thickness(1),
            Template = FlatTemplate(8),
        };
        button.Click += (_, _) => onClick();
        return Skinned(button, false);
    }

    /// <summary>Underlined 12 pt text that acts like a button (AppStyle.swift:208-218).</summary>
    public static Button LinkButton(string label, Action onClick)
    {
        var text = Text(label, 12, Ink, wrap: false);
        text.TextDecorations = TextDecorations.Underline;
        var button = new Button
        {
            Content = text,
            Padding = new Thickness(0),
            Background = Brushes.Transparent,
            BorderThickness = new Thickness(0),
            Cursor = Cursors.Hand,
            Template = FlatTemplate(0),
        };
        button.Click += (_, _) => onClick();
        button.PreviewMouseLeftButtonDown += (_, _) => button.Opacity = 0.55;
        button.PreviewMouseLeftButtonUp += (_, _) => button.Opacity = 1;
        button.MouseLeave += (_, _) => button.Opacity = 1;
        return button;
    }

    /// <summary>A 32 x 32 glyph button (Dictionary's remove).</summary>
    public static Button IconButton(string glyph, string tooltip, Action onClick)
    {
        var button = new Button
        {
            Content = Glyph(glyph, 12, Muted),
            Width = 32,
            Height = 32,
            Padding = new Thickness(0),
            Background = Brushes.Transparent,
            BorderThickness = new Thickness(0),
            Cursor = Cursors.Hand,
            Template = FlatTemplate(7),
            ToolTip = tooltip,
        };
        System.Windows.Automation.AutomationProperties.SetName(button, tooltip);
        button.Click += (_, _) => onClick();
        button.MouseEnter += (_, _) => button.Background = Ink_(0.06);
        button.MouseLeave += (_, _) => button.Background = Brushes.Transparent;
        return button;
    }

    /// <summary>The old name of the button builder: a primary or a secondary button.</summary>
    public static Button Button(string label, Action onClick, bool primary = false)
    {
        var button = primary ? PrimaryButton(label, onClick) : SecondaryButton(label, onClick);
        button.Padding = new Thickness(14, 0, 14, 0);
        return button;
    }

    /// <summary>Filled ink (the one main action) or an outline.</summary>
    public static void SetPrimary(Button button, bool primary)
    {
        Skins.GetOrCreateValue(button).Primary = primary;
        Reskin(button);
    }

    // MARK: - Controls

    /// <summary>A thin rounded progress bar: a hairline track with an ink fill.</summary>
    public static ProgressBar Progress()
    {
        var template = new ControlTemplate(typeof(ProgressBar));
        var root = new FrameworkElementFactory(typeof(Grid));
        var track = new FrameworkElementFactory(typeof(Border), "PART_Track");
        track.SetValue(Border.CornerRadiusProperty, new CornerRadius(2));
        track.SetValue(Border.BackgroundProperty, Line);
        var fill = new FrameworkElementFactory(typeof(Border), "PART_Indicator");
        fill.SetValue(Border.CornerRadiusProperty, new CornerRadius(2));
        fill.SetValue(Border.BackgroundProperty, Ink);
        fill.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Left);
        root.AppendChild(track);
        root.AppendChild(fill);
        template.VisualTree = root;
        return new ProgressBar { Height = 4, Minimum = 0, Maximum = 1, Template = template, IsTabStop = false };
    }

    /// <summary>The setup bar: Ink 10% track, Ink 70% fill.</summary>
    public static FrameworkElement Bar(double fraction, double height) => Fraction(fraction, height, Ink_(0.70));

    /// <summary>An 8 high meter: Ink 10% track, Ink fill.</summary>
    public static FrameworkElement Meter(double fraction) => Fraction(fraction, 8, Ink);

    static FrameworkElement Fraction(double fraction, double height, Brush fill)
    {
        fraction = double.IsNaN(fraction) ? 0 : Math.Clamp(fraction, 0, 1);
        var grid = new Grid { Height = height };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(fraction, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1 - fraction, GridUnitType.Star) });
        grid.Children.Add(new Border { Background = Ink_(0.10), CornerRadius = new CornerRadius(height / 2), HorizontalAlignment = HorizontalAlignment.Stretch, SnapsToDevicePixels = true });
        Grid.SetColumnSpan(grid.Children[0], 2);
        var bar = new Border { Background = fill, CornerRadius = new CornerRadius(height / 2) };
        grid.Children.Add(bar);
        return grid;
    }

    /// <summary>A 46 x 28 capsule switch (AppStyle.swift:420-445).</summary>
    public static CheckBox Toggle(bool isOn, Action<bool> changed)
    {
        var box = new CheckBox
        {
            IsChecked = isOn,
            VerticalAlignment = VerticalAlignment.Center,
            Cursor = Cursors.Hand,
            Template = ToggleTemplate(),
            Focusable = true,
        };
        box.Checked += (_, _) => changed(true);
        box.Unchecked += (_, _) => changed(false);
        return box;
    }

    /// <summary>The old name of <see cref="Toggle"/>.</summary>
    public static CheckBox Switch(bool isOn, Action<bool> changed) => Toggle(isOn, changed);

    static ControlTemplate ToggleTemplate()
    {
        var template = new ControlTemplate(typeof(CheckBox));
        var root = new FrameworkElementFactory(typeof(Grid), "root");
        root.SetValue(FrameworkElement.WidthProperty, 46.0);
        root.SetValue(FrameworkElement.HeightProperty, 28.0);
        root.SetValue(Border.BackgroundProperty, Brushes.Transparent);
        var track = new FrameworkElementFactory(typeof(Border), "track");
        track.SetValue(Border.CornerRadiusProperty, new CornerRadius(14));
        track.SetValue(Border.BackgroundProperty, Brushes.Transparent);
        track.SetValue(Border.BorderBrushProperty, Ink_(0.40));
        track.SetValue(Border.BorderThicknessProperty, new Thickness(1));
        var knob = new FrameworkElementFactory(typeof(Border), "knob");
        knob.SetValue(FrameworkElement.WidthProperty, 22.0);
        knob.SetValue(FrameworkElement.HeightProperty, 22.0);
        knob.SetValue(Border.CornerRadiusProperty, new CornerRadius(11));
        knob.SetValue(Border.BackgroundProperty, Muted);
        knob.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Left);
        knob.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        knob.SetValue(FrameworkElement.MarginProperty, new Thickness(3));
        root.AppendChild(track);
        root.AppendChild(knob);
        template.VisualTree = root;
        var on = new Trigger { Property = ToggleButton.IsCheckedProperty, Value = true };
        on.Setters.Add(new Setter(Border.BackgroundProperty, Ink, "track"));
        on.Setters.Add(new Setter(Border.BorderBrushProperty, Ink, "track"));
        on.Setters.Add(new Setter(Border.BackgroundProperty, Window, "knob"));
        on.Setters.Add(new Setter(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Right, "knob"));
        template.Triggers.Add(on);
        var disabled = new Trigger { Property = UIElement.IsEnabledProperty, Value = false };
        disabled.Setters.Add(new Setter(UIElement.OpacityProperty, 0.4, "root"));
        template.Triggers.Add(disabled);
        return template;
    }

    /// <summary>Capsule of options, one selected (AppStyle.swift:449-483).</summary>
    public static FrameworkElement Segmented<T>(IReadOnlyList<T> options, Func<T, string> title, T selected, Action<T> onSelect)
    {
        var strip = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var option in options)
        {
            bool on = EqualityComparer<T>.Default.Equals(option, selected);
            var choice = option;
            var button = new Button
            {
                Content = title(option),
                MinHeight = 28,
                Padding = new Thickness(14, 0, 14, 0),
                FontSize = 14,
                FontWeight = on ? FontWeights.Medium : FontWeights.Normal,
                Background = on ? Ink : Brushes.Transparent,
                Foreground = on ? Window : Ink,
                BorderThickness = new Thickness(0),
                Cursor = Cursors.Hand,
                Template = FlatTemplate(7),
            };
            button.Click += (_, _) => onSelect(choice);
            strip.Children.Add(button);
        }
        return new Border
        {
            Child = strip,
            CornerRadius = new CornerRadius(9),
            Background = Window,
            BorderBrush = CardStroke,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(3),
            HorizontalAlignment = HorizontalAlignment.Left,
        };
    }

    static Path Chevron() => new()
    {
        Data = Geometry.Parse("M 0,0 L 4,3.5 L 8,0"),
        Stroke = Ink,
        StrokeThickness = 1.25,
        StrokeStartLineCap = PenLineCap.Round,
        StrokeEndLineCap = PenLineCap.Round,
        StrokeLineJoin = PenLineJoin.Round,
        Width = 8,
        Height = 4,
        Stretch = Stretch.None,
        VerticalAlignment = VerticalAlignment.Center,
        Margin = new Thickness(4, 0, 0, 0),
    };

    static ContextMenu OptionsMenu(Button anchor, IReadOnlyList<string> options, Func<int> current, Action<int> choose, double fontSize)
    {
        var menu = new ContextMenu { Background = CardBrush, Foreground = Ink, BorderBrush = Line };
        for (int i = 0; i < options.Count; i++)
        {
            var index = i;
            var item = new MenuItem { Header = options[i], FontSize = fontSize, Foreground = Ink };
            item.Click += (_, _) => choose(index);
            menu.Items.Add(item);
        }
        anchor.Click += (_, _) =>
        {
            int selected = current();
            for (int i = 0; i < menu.Items.Count; i++) ((MenuItem)menu.Items[i]).IsChecked = i == selected;
            menu.PlacementTarget = anchor;
            menu.Placement = PlacementMode.Bottom;
            menu.IsOpen = true;
        };
        return menu;
    }

    /// <summary>A secondary button with a chevron that opens a list of choices.</summary>
    public static Button MenuButton(IReadOnlyList<string> options, int selectedIndex, Action<int> onSelected)
    {
        int selected = selectedIndex;
        var label = Text(selected >= 0 && selected < options.Count ? options[selected] : "", 14, Ink, wrap: false);
        var content = new StackPanel { Orientation = Orientation.Horizontal, Children = { label, Chevron() } };
        var button = SecondaryButton(content, () => { });
        OptionsMenu(button, options, () => selected, index =>
        {
            selected = index;
            label.Text = options[index];
            onSelected(index);
        }, 13);
        return button;
    }

    /// <summary>The old capsule menu: label, chevron, hairline border.</summary>
    public static Button CapsuleMenu(IReadOnlyList<string> options, string current, Action<string> onSelected)
    {
        int selected = -1;
        for (int i = 0; i < options.Count; i++) if (options[i] == current) selected = i;
        var label = Text(current, 12, Ink, FontWeights.Medium, wrap: false);
        var content = new StackPanel { Orientation = Orientation.Horizontal, Children = { label, Chevron() } };
        var button = SecondaryButton(content, () => { });
        button.FontSize = 12;
        OptionsMenu(button, options, () => selected, index =>
        {
            selected = index;
            label.Text = options[index];
            onSelected(options[index]);
        }, 12);
        return button;
    }

    // MARK: - Cards and rows

    public static Border Card(UIElement child, Thickness? padding = null) => new()
    {
        Background = CardBrush,
        BorderBrush = CardStroke,
        BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(CardRadius),
        Padding = padding ?? new Thickness(0),
        Child = child,
    };

    public static Border RowDivider() => new() { Height = 1, Background = Hairline, SnapsToDevicePixels = true };

    /// <summary>One card, its non-null rows divided by hairlines.</summary>
    public static Border CardRows(params UIElement?[] rows)
    {
        var stack = new StackPanel();
        foreach (var row in rows)
        {
            if (row is null) continue;
            if (stack.Children.Count > 0) stack.Children.Add(RowDivider());
            stack.Children.Add(row);
        }
        return Card(stack);
    }

    /// <summary>Title and lines on the left, a control on the right (SettingsPage.swift:384-395).</summary>
    public static FrameworkElement SettingRow(string title, UIElement? lines, UIElement? control, bool medium = true)
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(Text(title, 14, Ink, medium ? FontWeights.Medium : FontWeights.Normal));
        if (lines is FrameworkElement line)
        {
            line.Margin = new Thickness(0, 2, 0, 0);
            left.Children.Add(line);
        }
        else if (lines is not null)
        {
            left.Children.Add(lines);
        }
        grid.Children.Add(left);
        if (control is not null)
        {
            if (control is FrameworkElement fe)
            {
                fe.VerticalAlignment = VerticalAlignment.Center;
                fe.Margin = new Thickness(16, 0, 0, 0);
            }
            Grid.SetColumn(control, 1);
            grid.Children.Add(control);
        }
        return new Border { Child = grid, Padding = new Thickness(RowH, RowV, RowH, RowV) };
    }

    /// <summary>A Settings row with a switch and a help line.</summary>
    public static FrameworkElement ToggleRow(string title, string help, bool isOn, Action<bool> changed, bool enabled = true)
    {
        var toggle = Toggle(isOn, changed);
        toggle.IsEnabled = enabled;
        var row = SettingRow(title, Note(help), toggle);
        row.ToolTip = help;
        return row;
    }

    /// <summary>Title and detail on the left, a control on the right: one Settings row.</summary>
    public static FrameworkElement Row(string title, string detail, UIElement control, out TextBlock detailText)
    {
        var grid = new Grid { Margin = new Thickness(0, 0, 0, 18) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel { Margin = new Thickness(0, 0, 16, 0) };
        left.Children.Add(Title(title));
        detailText = Detail(detail);
        detailText.Margin = new Thickness(0, 4, 0, 0);
        // A row whose title says it all has no detail line, not an empty one.
        if (detail.Length == 0) detailText.Visibility = Visibility.Collapsed;
        left.Children.Add(detailText);
        grid.Children.Add(left);
        Grid.SetColumn(control, 1);
        grid.Children.Add(control);
        return grid;
    }

    public static FrameworkElement Row(string title, string detail, UIElement control) => Row(title, detail, control, out _);

    // MARK: - Fields

    public static TextBox TextField() => new()
    {
        Background = Field,
        Foreground = Ink,
        BorderBrush = Line,
        Padding = new Thickness(6, 4, 6, 4),
        FontSize = 12,
        CaretBrush = Ink,
    };

    public static PasswordBox SecretField() => new()
    {
        Background = Field,
        Foreground = Ink,
        BorderBrush = Line,
        Padding = new Thickness(6, 4, 6, 4),
        FontSize = 12,
        CaretBrush = Ink,
    };

    static Border FieldHost(Control box, TextBlock placeholder, double height)
    {
        var grid = new Grid();
        grid.Children.Add(box);
        grid.Children.Add(placeholder);
        return new Border
        {
            Child = grid,
            CornerRadius = new CornerRadius(8),
            Background = Field,
            BorderBrush = Ink_(0.28),
            BorderThickness = new Thickness(1),
            Height = height,
        };
    }

    static TextBlock Placeholder(string text, double size, Thickness margin) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = Muted,
        Opacity = 0.7,
        Margin = margin,
        VerticalAlignment = VerticalAlignment.Center,
        IsHitTestVisible = false,
    };

    /// <summary>A rounded text field with a placeholder that shows while it is empty.</summary>
    public static (Border Host, TextBox Box) InputField(string placeholder, double height = 36, double fontSize = 14)
    {
        var box = new TextBox
        {
            BorderThickness = new Thickness(0),
            Background = Brushes.Transparent,
            Foreground = Ink,
            CaretBrush = Ink,
            Padding = new Thickness(12, 0, 12, 0),
            VerticalContentAlignment = VerticalAlignment.Center,
            FontSize = fontSize,
        };
        var hint = Placeholder(placeholder, fontSize, new Thickness(14, 0, 14, 0));
        box.TextChanged += (_, _) => hint.Visibility = box.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        return (FieldHost(box, hint, height), box);
    }

    /// <summary>The same for a secret (an API key).</summary>
    public static (Border Host, PasswordBox Box) SecretInput(string placeholder)
    {
        var box = new PasswordBox
        {
            BorderThickness = new Thickness(0),
            Background = Brushes.Transparent,
            Foreground = Ink,
            CaretBrush = Ink,
            Padding = new Thickness(8, 0, 8, 0),
            VerticalContentAlignment = VerticalAlignment.Center,
            FontSize = 12,
        };
        var hint = Placeholder(placeholder, 12, new Thickness(10, 0, 10, 0));
        box.PasswordChanged += (_, _) => hint.Visibility = box.Password.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        return (FieldHost(box, hint, 30), box);
    }
}
