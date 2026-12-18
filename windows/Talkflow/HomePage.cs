using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using Talkflow.Core;

namespace Talkflow;

/// <summary>Home (HomePage.swift): the totals, today against a usual day, the last 30 days and the year.</summary>
sealed partial class DashboardWindow
{
    const double BarChartHeight = 120;

    FrameworkElement BuildHome(bool scrolls)
    {
        var stats = _app.Stats.Take();
        var days = _app.Stats.ChartDays();
        var today = DateTime.Now.Date;
        var content = VStack(28,
            UpdateBanner(),
            HomeHeader(),
            Totals(stats, today),
            TodayAndRecent(stats, days, today),
            YearCard(days, today));
        return Ui.Page(content, 880, scrolls);
    }

    static string Number(long value) => value.ToString("N0", CultureInfo.CurrentCulture);

    // MARK: - Update banner (HomePage.swift:77-114)

    UIElement? UpdateBanner()
    {
        var updater = _app.Updater;
        if (updater.State is not (Updater.Phase.Available or Updater.Phase.Downloading or Updater.Phase.Installing)) return null;
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        string text = updater.State == Updater.Phase.Available && updater.Available is { } offered
            ? $"talkflow {offered.Version} is available"
            : "Updating talkflow";
        var left = Ui.Text(text, 14, Ui.Ink, FontWeights.Medium);
        left.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(left);
        FrameworkElement? right = updater.State switch
        {
            Updater.Phase.Available when updater.Available is { } release => UpdateButton(release),
            Updater.Phase.Downloading => Ui.Text("Downloading update...", 13, Ui.Muted, wrap: false),
            Updater.Phase.Installing => Ui.Text("Installing...", 13, Ui.Muted, wrap: false),
            _ => null,
        };
        if (right is not null)
        {
            right.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(right, 1);
            grid.Children.Add(right);
        }
        return Ui.Card(grid, new Thickness(18, 14, 18, 14));
    }

    // MARK: - Header (HomePage.swift:118-160)

    UIElement HomeHeader()
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(PageTitle("Home"));

        bool needed = _app.SetupNeeded;
        var dot = new Ellipse { Width = 8, Height = 8, Fill = needed ? Ui.Warn : Ui.Brand, VerticalAlignment = VerticalAlignment.Center };
        var label = Ui.Text(
            needed ? "Setup isn't finished. Finish setup..." : $"Ready. Hold {_app.ShortcutName} anywhere to dictate.",
            13, Ui.Muted, wrap: false);
        label.Margin = new Thickness(8, 0, 0, 0);
        var pill = new Border
        {
            CornerRadius = new CornerRadius(999),
            BorderBrush = Ui.Ink_(0.14),
            BorderThickness = new Thickness(1),
            Background = Brushes.Transparent,
            Padding = new Thickness(14, 6, 14, 6),
            VerticalAlignment = VerticalAlignment.Center,
            Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { dot, label } },
        };
        if (needed)
        {
            pill.Cursor = System.Windows.Input.Cursors.Hand;
            pill.ToolTip = "Opens setup.";
            pill.MouseLeftButtonUp += (_, _) => _app.ShowOnboarding();
        }
        Grid.SetColumn(pill, 1);
        grid.Children.Add(pill);
        return grid;
    }

    // MARK: - Totals (HomePage.swift:164-257)

    UIElement Totals(StatsStore.Snapshot stats, DateTime today) => VStack(18, Hero(stats, today), Tiles(stats));

    UIElement Hero(StatsStore.Snapshot stats, DateTime today)
    {
        var text = new StackPanel();
        text.Children.Add(Ui.Text("Total words dictated", 13, Ui.Muted));
        text.Children.Add(Ui.Numeral(Number(stats.TotalWords), 68));
        if (HomeInsights.Milestone(stats.TotalWords, HomeInsights.DayNumber(today)) is { } milestone)
        {
            var line = Ui.Text(milestone, 14, Ui.Brand, FontWeights.Medium);
            line.Margin = new Thickness(0, 2, 0, 0);
            text.Children.Add(line);
        }

        // The glow sits behind the number and never changes the layout.
        var glowHost = new Canvas { Width = 0, Height = 0, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left, IsHitTestVisible = false };
        var glow = new Ellipse
        {
            Width = 420,
            Height = 220,
            Fill = new RadialGradientBrush(
                Color.FromArgb((byte)Math.Round((Ui.Dark ? 0.22 : 0.14) * 255), Ui.BrandColor.R, Ui.BrandColor.G, Ui.BrandColor.B),
                Colors.Transparent),
            Effect = new BlurEffect { Radius = 30 },
        };
        Canvas.SetLeft(glow, 0);
        Canvas.SetTop(glow, -110 - 10);
        glowHost.Children.Add(glow);
        var hero = new Grid { ClipToBounds = false };
        hero.Children.Add(glowHost);
        hero.Children.Add(text);
        return hero;
    }

    static Path Flame(Brush fill) => new()
    {
        Data = Geometry.Parse("M7,0 C7,3 11,4.5 11,8.5 C11,11.5 9.2,13.5 7,13.5 C4.8,13.5 3,11.5 3,8.5 C3,6.6 4.2,5.4 5,4.8 C5,6.3 5.8,7.2 6.6,7.4 C6.2,5.2 6.4,2.2 7,0 Z"),
        Fill = fill,
        Stretch = Stretch.Uniform,
        Width = 14,
        Height = 14,
    };

    UIElement Tiles(StatsStore.Snapshot stats)
    {
        var grid = new Grid();
        var tiles = new (string Label, string? Glyph, Color Tint, List<(string Value, string Unit)> Parts)[]
        {
            ("Today", "\uE8BD", Ui.BrandColor, new() { (Number(stats.TodayWords), "words") }),
            ("Speed", "\uEC4A", Ui.BrandColor, new() { (stats.AverageWpm.ToString(CultureInfo.CurrentCulture), "wpm") }),
            ("Streak", null, Ui.CoralColor, new() { (stats.DayStreak.ToString(CultureInfo.CurrentCulture), HomeInsights.StreakUnit(stats.DayStreak)) }),
            ("Time saved", "\uE823", Ui.BrandColor, StatsStore.TimeSavedParts(stats.EstimatedMinutesSaved)),
        };
        for (int i = 0; i < tiles.Length; i++)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var (label, glyph, tint, parts) = tiles[i];
            var tintBrush = new SolidColorBrush(tint);
            tintBrush.Freeze();

            var icon = new Grid { Width = 26, Height = 26 };
            icon.Children.Add(new Ellipse { Fill = Ui.Tint(tint, 0.16) });
            FrameworkElement mark = glyph is null ? Flame(tintBrush) : Ui.Glyph(glyph, 13, tintBrush);
            mark.HorizontalAlignment = HorizontalAlignment.Center;
            mark.VerticalAlignment = VerticalAlignment.Center;
            icon.Children.Add(mark);
            var caption = Ui.Text(label, 12, Ui.Muted, wrap: false);
            caption.Margin = new Thickness(8, 0, 0, 0);
            caption.VerticalAlignment = VerticalAlignment.Center;
            var head = new StackPanel { Orientation = Orientation.Horizontal, Children = { icon, caption } };

            var value = new TextBlock { TextWrapping = TextWrapping.NoWrap };
            ApplyParts(value, parts, double.PositiveInfinity);
            var tile = Ui.Card(VStack(6, head, value), new Thickness(18, 16, 18, 16));
            tile.Margin = new Thickness(i == 0 ? 0 : 12, 0, 0, 0);
            // Too narrow for every part: the first one only.
            tile.SizeChanged += (_, _) => ApplyParts(value, parts, tile.ActualWidth - 36);
            Grid.SetColumn(tile, i);
            grid.Children.Add(tile);
        }
        return grid;
    }

    static void ApplyParts(TextBlock block, List<(string Value, string Unit)> parts, double available)
    {
        void Fill(int count)
        {
            block.Inlines.Clear();
            for (int i = 0; i < count; i++)
            {
                if (i > 0) block.Inlines.Add(new Run("  ") { FontSize = 12 });
                block.Inlines.Add(new Run(parts[i].Value) { FontFamily = Ui.Serif, FontSize = 26, Foreground = Ui.Ink });
                if (parts[i].Unit.Length > 0) block.Inlines.Add(new Run(" " + parts[i].Unit) { FontSize = 12, Foreground = Ui.Muted });
            }
        }
        Fill(parts.Count);
        if (parts.Count < 2 || double.IsInfinity(available)) return;
        block.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        if (block.DesiredSize.Width > available) Fill(1);
    }

    // MARK: - Today and the last 30 days (HomePage.swift:261-391)

    UIElement TodayAndRecent(StatsStore.Snapshot stats, List<(DateTime Date, long Words)> days, DateTime today)
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2, GridUnitType.Star) });
        var todayCard = TodayCard(stats, days, today);
        var recent = RecentCard(days, today);
        Grid.SetColumn(recent, 2);
        grid.Children.Add(todayCard);
        grid.Children.Add(recent);
        return grid;
    }

    static FrameworkElement TodayCard(StatsStore.Snapshot stats, List<(DateTime Date, long Words)> days, DateTime today)
    {
        long? usual = HomeInsights.Usual(days, today);
        double? ratio = HomeInsights.TodayRatio(stats.TodayWords, usual);
        var body = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
        if (ratio is { } r && usual is { } usualWords)
        {
            var ring = new Grid { Width = 96, Height = 96, HorizontalAlignment = HorizontalAlignment.Center };
            ring.Children.Add(new Ellipse { Stroke = Ui.Ink_(0.08), StrokeThickness = 10 });
            if (r >= 1)
            {
                ring.Children.Add(new Ellipse { Stroke = Ui.Coral, StrokeThickness = 10 });
            }
            else if (r > 0)
            {
                ring.Children.Add(new Path
                {
                    Data = RingArc(96, 10, r),
                    Stroke = Ui.Brand,
                    StrokeThickness = 10,
                    StrokeStartLineCap = PenLineCap.Round,
                    StrokeEndLineCap = PenLineCap.Round,
                    Width = 96,
                    Height = 96,
                });
            }
            var percent = Ui.Numeral($"{HomeInsights.Percent(r)}%", 26);
            percent.HorizontalAlignment = HorizontalAlignment.Center;
            percent.VerticalAlignment = VerticalAlignment.Center;
            ring.Children.Add(percent);
            var line = Ui.Text(HomeInsights.UsualDayLine(usualWords), 12, Ui.Muted);
            line.TextAlignment = TextAlignment.Center;
            line.HorizontalAlignment = HorizontalAlignment.Center;
            line.Margin = new Thickness(0, 10, 0, 0);
            body.Children.Add(ring);
            body.Children.Add(line);
        }
        else
        {
            var number = Ui.Numeral(Number(stats.TodayWords), 26);
            number.HorizontalAlignment = HorizontalAlignment.Center;
            var note = Ui.Text(HomeInsights.NoUsualYet, 12, Ui.Muted);
            note.TextAlignment = TextAlignment.Center;
            note.HorizontalAlignment = HorizontalAlignment.Center;
            note.Margin = new Thickness(0, 10, 0, 0);
            body.Children.Add(number);
            body.Children.Add(note);
        }
        var card = Ui.Card(VStack(14, Ui.Title("Today"), body), new Thickness(20, 18, 20, 18));
        card.VerticalAlignment = VerticalAlignment.Stretch;
        return card;
    }

    static Geometry RingArc(double size, double thickness, double fraction)
    {
        double r = (size - thickness) / 2, c = size / 2, a = fraction * 2 * Math.PI;
        var fig = new PathFigure { StartPoint = new Point(c, c - r) };
        fig.Segments.Add(new ArcSegment(new Point(c + r * Math.Sin(a), c - r * Math.Cos(a)), new Size(r, r), 0, fraction > 0.5, SweepDirection.Clockwise, true));
        return new PathGeometry(new[] { fig });
    }

    FrameworkElement RecentCard(List<(DateTime Date, long Words)> days, DateTime today)
    {
        var recent = days.TakeLast(30).ToList();
        var canvas = new Canvas { Height = BarChartHeight, HorizontalAlignment = HorizontalAlignment.Stretch };
        canvas.SizeChanged += (_, e) => { if (e.WidthChanged) DrawBars(canvas, e.NewSize.Width, recent, today); };

        var labels = new Grid();
        labels.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        labels.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        labels.Children.Add(Ui.Text(recent.Count > 0 ? recent[0].Date.ToString("MMM d", CultureInfo.CurrentCulture) : "", 11, Ui.Muted, wrap: false));
        var end = Ui.Text("Today", 11, Ui.Muted, wrap: false);
        Grid.SetColumn(end, 1);
        labels.Children.Add(end);
        labels.Margin = new Thickness(0, 6, 0, 0);

        var card = Ui.Card(VStack(14, Ui.Title("Last 30 days"), VStack(0, canvas, labels)), new Thickness(20, 18, 20, 18));
        card.VerticalAlignment = VerticalAlignment.Stretch;
        return card;
    }

    /// <summary>A bar with only its top corners rounded.</summary>
    static Geometry TopRounded(double width, double height, double radius)
    {
        var geometry = new StreamGeometry();
        using (var context = geometry.Open())
        {
            context.BeginFigure(new Point(0, height), true, true);
            context.LineTo(new Point(0, radius), true, false);
            context.QuadraticBezierTo(new Point(0, 0), new Point(radius, 0), true, false);
            context.LineTo(new Point(width - radius, 0), true, false);
            context.QuadraticBezierTo(new Point(width, 0), new Point(width, radius), true, false);
            context.LineTo(new Point(width, height), true, false);
        }
        geometry.Freeze();
        return geometry;
    }

    /// <summary>The hover tooltip: ink pill with the day's words, over the chart.</summary>
    static Border Tip(string text, Canvas canvas, double width, double centerX, double targetTop)
    {
        var tip = new Border
        {
            CornerRadius = new CornerRadius(6),
            Background = Ui.Ink,
            Padding = new Thickness(8, 4, 8, 4),
            IsHitTestVisible = false,
            Child = Ui.Text(text, 11, Ui.Window, FontWeights.Medium, wrap: false),
        };
        tip.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var size = tip.DesiredSize;
        Canvas.SetLeft(tip, Math.Clamp(centerX - size.Width / 2, 0, Math.Max(0, width - size.Width)));
        Canvas.SetTop(tip, Math.Max(0, targetTop - 14 - size.Height / 2));
        canvas.Children.Add(tip);
        return tip;
    }

    void DrawBars(Canvas canvas, double width, List<(DateTime Date, long Words)> recent, DateTime today)
    {
        canvas.Children.Clear();
        if (width <= 0 || recent.Count == 0) return;
        int count = Math.Max(recent.Count, 1);
        double barWidth = width / (count + (count - 1) * 0.3), pitch = barWidth * 1.3;
        long peak = Math.Max(recent.Max(d => d.Words), 1);
        var bars = new List<Path>();
        var tops = new List<double>();
        for (int i = 0; i < recent.Count; i++)
        {
            long words = recent[i].Words;
            double height = HomeInsights.BarHeight(words, peak, BarChartHeight);
            var fill = words == 0 ? Ui.Ink_(0.08) : i == recent.Count - 1 ? Ui.Coral : Ui.Brand;
            var bar = new Path
            {
                Data = TopRounded(barWidth, height, Math.Min(3, Math.Min(barWidth / 2, height))),
                Fill = fill,
                Width = barWidth,
                Height = height,
            };
            Canvas.SetLeft(bar, i * pitch);
            Canvas.SetTop(bar, BarChartHeight - height);
            canvas.Children.Add(bar);
            bars.Add(bar);
            tops.Add(BarChartHeight - height);
        }
        Border? tip = null;
        void Apply()
        {
            for (int i = 0; i < bars.Count; i++) bars[i].Opacity = HoveredBar is null || HoveredBar == i ? 1 : 0.55;
            if (tip is not null) canvas.Children.Remove(tip);
            tip = null;
            if (HoveredBar is { } hovered && hovered >= 0 && hovered < recent.Count)
                tip = Tip(HomeInsights.WordsLine(recent[hovered].Date, recent[hovered].Words, today), canvas, width,
                    hovered * pitch + barWidth / 2, tops[hovered]);
        }
        for (int i = 0; i < recent.Count; i++)
        {
            var index = i;
            var hit = new Rectangle { Width = i == recent.Count - 1 ? barWidth : pitch, Height = BarChartHeight, Fill = Brushes.Transparent };
            Canvas.SetLeft(hit, i * pitch);
            Canvas.SetTop(hit, 0);
            hit.MouseEnter += (_, _) => { HoveredBar = index; Apply(); };
            hit.MouseLeave += (_, _) => { if (HoveredBar == index) { HoveredBar = null; Apply(); } };
            canvas.Children.Add(hit);
        }
        Apply();
    }

    // MARK: - This year (HomePage.swift:395-513)

    static Brush LevelFill(int level) =>
        level == 0 ? Ui.Ink_(0.08) : Ui.Tint(Ui.BrandColor, ActivityGrid.LevelOpacity[level - 1]);

    FrameworkElement YearCard(List<(DateTime Date, long Words)> days, DateTime today)
    {
        var canvas = new Canvas { HorizontalAlignment = HorizontalAlignment.Left };
        var host = new Grid { Children = { canvas } };
        host.SizeChanged += (_, e) => { if (e.WidthChanged) DrawYear(canvas, e.NewSize.Width, days, today); };

        var legend = new StackPanel { Orientation = Orientation.Horizontal };
        void Add(UIElement element, double left = 0)
        {
            if (element is FrameworkElement fe)
            {
                fe.Margin = new Thickness(left, 0, 0, 0);
                fe.VerticalAlignment = VerticalAlignment.Center;
            }
            legend.Children.Add(element);
        }
        Add(Ui.Text("Less", 11, Ui.Muted, wrap: false));
        for (int level = 0; level <= 4; level++)
            Add(new Rectangle { Width = 12, Height = 12, RadiusX = 3, RadiusY = 3, Fill = LevelFill(level) }, 6);
        Add(Ui.Text("More", 11, Ui.Muted, wrap: false), 6);

        return Ui.Card(VStack(14, Ui.Title("This year"), host, legend), new Thickness(20, 18, 20, 18));
    }

    void DrawYear(Canvas canvas, double width, List<(DateTime Date, long Words)> days, DateTime today)
    {
        canvas.Children.Clear();
        if (width <= 0) return;
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        var months = ActivityGrid.Months(today);
        var (perRow, cell) = ActivityGrid.BlocksPerRow(width);
        double pitch = cell * (1 + ActivityGrid.GapRatio), radius = cell * ActivityGrid.RadiusRatio;
        var calendar = ActivityGrid.CalendarDays(days, today, first);
        canvas.Width = width;
        canvas.Height = ActivityGrid.Height(width);
        for (int block = 0; block < months.Count; block++)
        {
            double ox = (block % perRow) * (ActivityGrid.BlockWidth(cell) + ActivityGrid.BlockGap);
            double oy = (block / perRow) * (ActivityGrid.BlockHeight(cell) + ActivityGrid.BlockGap);
            var label = Ui.Text(HomeInsights.MonthLabel(months[block], withYear: block == 0 || months[block].Month == 1), 12, Ui.Muted, wrap: false);
            Canvas.SetLeft(label, ox);
            Canvas.SetTop(label, oy);
            canvas.Children.Add(label);
        }
        var cells = new List<Rectangle>();
        var xs = new List<double>();
        var ys = new List<double>();
        foreach (var d in calendar)
        {
            double x = (d.Block % perRow) * (ActivityGrid.BlockWidth(cell) + ActivityGrid.BlockGap) + (d.Slot % 7) * pitch;
            double y = (d.Block / perRow) * (ActivityGrid.BlockHeight(cell) + ActivityGrid.BlockGap) + ActivityGrid.MonthLabelHeight + (d.Slot / 7) * pitch;
            var rect = new Rectangle { Width = cell, Height = cell, RadiusX = radius, RadiusY = radius, Fill = LevelFill(d.Level) };
            if (d.Date == today)
            {
                rect.Stroke = Ui.Coral;
                rect.StrokeThickness = 2;
            }
            Canvas.SetLeft(rect, x);
            Canvas.SetTop(rect, y);
            canvas.Children.Add(rect);
            cells.Add(rect);
            xs.Add(x);
            ys.Add(y);
        }
        Border? tip = null;
        void Apply()
        {
            for (int i = 0; i < cells.Count; i++) cells[i].Opacity = HoveredDay is null || HoveredDay == i ? 1 : 0.55;
            if (tip is not null) canvas.Children.Remove(tip);
            tip = null;
            if (HoveredDay is { } hovered && hovered >= 0 && hovered < calendar.Count)
                tip = Tip(HomeInsights.WordsLine(calendar[hovered].Date, calendar[hovered].Words, today), canvas, width,
                    xs[hovered] + cell / 2, ys[hovered]);
        }
        for (int i = 0; i < calendar.Count; i++)
        {
            var index = i;
            var hit = new Rectangle { Width = pitch, Height = pitch, Fill = Brushes.Transparent };
            Canvas.SetLeft(hit, xs[i]);
            Canvas.SetTop(hit, ys[i]);
            hit.MouseEnter += (_, _) => { HoveredDay = index; Apply(); };
            hit.MouseLeave += (_, _) => { if (HoveredDay == index) { HoveredDay = null; Apply(); } };
            canvas.Children.Add(hit);
        }
        Apply();
    }
}
