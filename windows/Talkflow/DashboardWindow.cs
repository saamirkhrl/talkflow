using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Talkflow.Core;

namespace Talkflow;

/// <summary>The app window's sidebar sections, in sidebar order.</summary>
enum AppSection { Home, Dictionary, Settings }

/// <summary>Settings' pages, in the order of its segmented control.</summary>
enum SettingsGroup { General, Dictation, Models, ApiKeys, About }

/// <summary>
/// The app window (AppShell.swift): a sidebar with Home, Dictionary and
/// Settings, and the page for the one chosen. Built in code; pages are
/// rebuilt whole on navigation, and the whole window on a light/dark change.
/// The pages live in HomePage.cs, DictionaryPage.cs and SettingsPages.cs.
/// </summary>
sealed partial class DashboardWindow : Window
{
    readonly App _app;
    readonly bool _snapshot;
    Border? _pageHost, _footerHost, _navHost;
    bool _scrolls = true;
    AppSection _shownSection;
    SettingsGroup _shownGroup;

    public AppSection Section { get; set; } = AppSection.Home;
    public SettingsGroup Group { get; set; } = SettingsGroup.General;

    /// <summary>Index into <c>Stats.ChartDays()</c>'s calendar (Mac model.dashboard.hovered); drawn as hovered.</summary>
    internal int? HoveredDay;
    /// <summary>0..29 in the last 30 days.</summary>
    internal int? HoveredBar;
    /// <summary>Draws the "recording a shortcut" state.</summary>
    internal bool RecordingShortcut;
    internal ApiKeys.Provider? EditingKey;
    internal readonly Dictionary<ApiKeys.Provider, (bool Error, string Text)> KeyStatus = new();

    public DashboardWindow(App app) : this(app, snapshot: false)
    {
        Content = BuildShell(scrolls: true);
    }

    /// <summary>snapshot: no event subscriptions, never shown; the caller builds the content with <see cref="BuildShell"/>.</summary>
    internal DashboardWindow(App app, bool snapshot)
    {
        _app = app;
        _snapshot = snapshot;
        Section = app.LastSection;
        Group = app.LastGroup;
        Title = "talkflow";
        Ui.Style(this, Ui.WindowWidth, Ui.WindowHeight);
        ResizeMode = ResizeMode.CanResize;
        MinWidth = Ui.WindowMinWidth;
        MinHeight = Ui.WindowMinHeight;
        if (snapshot) return;

        _app.Updater.Changed += OnChanged;
        _app.EngineChanged += OnChanged;
        Ui.LookChanged += OnLookChanged;
        Activated += OnActivated;
        PreviewKeyDown += OnPreviewKeyDown;
        Closed += (_, _) =>
        {
            _app.Updater.Changed -= OnChanged;
            _app.EngineChanged -= OnChanged;
            Ui.LookChanged -= OnLookChanged;
            _app.CancelHotkeyRecording();
        };
    }

    // MARK: - Events

    void OnChanged() => Dispatcher.BeginInvoke(() =>
    {
        // A text field with the keyboard keeps its text: only the sidebar footer follows.
        if (FocusManager.GetFocusedElement(this) is TextBox or PasswordBox) RebuildFooter();
        else RebuildShell(_scrolls);
    });

    /// <summary>Rebuilds the sidebar and the page after a state change (the engine, the updater, setup); the scroll position stays.</summary>
    internal void Refresh() => OnChanged();

    void RebuildShell(bool scrolls)
    {
        double offset = PageOffset();
        Content = BuildShell(scrolls);
        RestoreOffset(offset);
    }

    double PageOffset() => _pageHost?.Child is ScrollViewer viewer ? viewer.VerticalOffset : 0;

    void RestoreOffset(double offset)
    {
        if (offset <= 0 || _pageHost?.Child is not ScrollViewer viewer) return;
        Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, () => viewer.ScrollToVerticalOffset(offset));
    }

    void OnLookChanged() => Dispatcher.BeginInvoke(() =>
    {
        Background = Ui.Window;
        Foreground = Ui.Ink;
        RebuildShell(true);
        Ui.ApplyTitleBar(this);
    });

    void OnActivated(object? sender, EventArgs e)
    {
        _app.RefreshSetupNeeded();
        // Only Home shows numbers that may have changed; the other pages are left as they are.
        if (Section != AppSection.Home) return;
        _app.Stats.Reload();
        RebuildPage();
    }

    void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (Keyboard.Modifiers != ModifierKeys.Control) return;
        AppSection? target = e.Key switch
        {
            Key.D1 or Key.NumPad1 => AppSection.Home,
            Key.D2 or Key.NumPad2 => AppSection.Dictionary,
            Key.D3 or Key.NumPad3 or Key.OemComma => AppSection.Settings,
            _ => null,
        };
        if (target is not { } section) return;
        Go(section);
        e.Handled = true;
    }

    // MARK: - Navigation

    /// <summary>Shows a section (and a Settings page); the page column is rebuilt.</summary>
    public void Go(AppSection section, SettingsGroup? group = null)
    {
        bool moved = section != Section || group is { } g && g != Group;
        if (moved && RecordingShortcut)
        {
            _app.CancelHotkeyRecording();
            RecordingShortcut = false;
        }
        Section = section;
        if (group is { } chosen) Group = chosen;
        _app.LastSection = Section;
        _app.LastGroup = Group;
        _app.Stats.Reload();
        RebuildNav();
        RebuildPage();
    }

    void RebuildPage()
    {
        if (_pageHost is null) return;
        bool same = Section == _shownSection && Group == _shownGroup;
        double offset = same ? PageOffset() : 0;
        _shownSection = Section;
        _shownGroup = Group;
        _pageHost.Child = BuildPage(_scrolls);
        RestoreOffset(offset);
    }

    void RebuildNav()
    {
        if (_navHost is not null) _navHost.Child = BuildNav();
    }

    void RebuildFooter()
    {
        if (_footerHost is not null) _footerHost.Child = BuildFooter();
    }

    FrameworkElement BuildPage(bool scrolls) => Section switch
    {
        AppSection.Dictionary => BuildDictionary(scrolls),
        AppSection.Settings => BuildSettings(scrolls),
        _ => BuildHome(scrolls),
    };

    // MARK: - Shell (AppShell.swift)

    /// <summary>A new tree for the window's content, not attached to anything.</summary>
    internal FrameworkElement BuildShell(bool scrolls)
    {
        _scrolls = scrolls;
        _shownSection = Section;
        _shownGroup = Group;
        _pageHost = new Border { Child = BuildPage(scrolls) };
        _navHost = new Border { Child = BuildNav(), Margin = new Thickness(0, 22, 0, 0) };
        _footerHost = new Border { Child = BuildFooter(), Margin = new Thickness(8, 0, 8, 0) };

        var brand = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(8, 0, 8, 0) };
        brand.Children.Add(Ui.AppLogo(26));
        var name = Ui.Numeral("talkflow", 24);
        name.Margin = new Thickness(10, 0, 0, 0);
        name.VerticalAlignment = VerticalAlignment.Center;
        brand.Children.Add(name);

        var dock = new DockPanel();
        DockPanel.SetDock(brand, Dock.Top);
        dock.Children.Add(brand);
        DockPanel.SetDock(_navHost, Dock.Top);
        dock.Children.Add(_navHost);
        DockPanel.SetDock(_footerHost, Dock.Bottom);
        dock.Children.Add(_footerHost);
        var sidebar = new Border { Background = Ui.Sidebar, Padding = new Thickness(14, 22, 14, 18), Child = dock };

        var grid = new Grid { Background = Ui.Window };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Ui.SidebarWidth) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.Children.Add(sidebar);
        var edge = new Border { Background = Ui.Edge };
        Grid.SetColumn(edge, 1);
        grid.Children.Add(edge);
        Grid.SetColumn(_pageHost, 2);
        grid.Children.Add(_pageHost);
        return grid;
    }

    FrameworkElement BuildNav()
    {
        var nav = new StackPanel();
        foreach (var (section, glyph, title, shortcut) in new[]
        {
            (AppSection.Home, "\uE80F", "Home", "Ctrl+1"),
            (AppSection.Dictionary, "\uE82D", "Dictionary", "Ctrl+2"),
            (AppSection.Settings, "\uE713", "Settings", "Ctrl+3"),
        })
            nav.Children.Add(NavItem(section, glyph, title, shortcut));
        return nav;
    }

    FrameworkElement NavItem(AppSection section, string glyph, string title, string shortcut)
    {
        bool selected = Section == section;
        var foreground = selected ? Ui.Window : Ui.Ink;
        var icon = Ui.Glyph(glyph, 15, foreground);
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        icon.VerticalAlignment = VerticalAlignment.Center;
        var box = new Grid { Width = 18, Height = 18, Children = { icon } };
        var label = Ui.Text(title, 14, foreground, selected ? FontWeights.Medium : FontWeights.Normal, wrap: false);
        label.Margin = new Thickness(10, 0, 0, 0);
        label.VerticalAlignment = VerticalAlignment.Center;
        var button = new Button
        {
            Content = new StackPanel { Orientation = Orientation.Horizontal, Children = { box, label } },
            MinHeight = 44,
            Padding = new Thickness(12, 0, 12, 0),
            Background = selected ? Ui.Ink : Brushes.Transparent,
            Foreground = foreground,
            BorderThickness = new Thickness(0),
            Cursor = Cursors.Hand,
            Template = NavTemplate(),
            ToolTip = $"{title} ({shortcut})",
            Margin = new Thickness(0, 0, 0, 4),
        };
        if (!selected)
        {
            button.MouseEnter += (_, _) => button.Background = Ui.Ink_(0.06);
            button.MouseLeave += (_, _) => button.Background = Brushes.Transparent;
        }
        button.Click += (_, _) => Go(section);
        return button;
    }

    static ControlTemplate NavTemplate()
    {
        var template = new ControlTemplate(typeof(Button));
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(8));
        border.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        border.SetBinding(Border.PaddingProperty, new System.Windows.Data.Binding("Padding") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Left);
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);
        template.VisualTree = border;
        return template;
    }

    // MARK: - Sidebar footer (AppShell.swift:186-237)

    FrameworkElement BuildFooter()
    {
        var footer = new StackPanel();
        var updater = _app.Updater;

        var mode = new StackPanel { Orientation = Orientation.Horizontal };
        mode.Children.Add(Ui.Glyph(Ui.Dark ? "\uE706" : "\uE708", 14, Ui.Ink));
        var modeText = Ui.Text(Ui.Dark ? "Light mode" : "Dark mode", 14, Ui.Ink, wrap: false);
        modeText.Margin = new Thickness(6, 0, 0, 0);
        mode.Children.Add(modeText);
        var look = Ui.SecondaryButton(mode, () =>
        {
            _app.Settings.WindowLook = Ui.Dark ? WindowLook.Light : WindowLook.Dark;
            Ui.ApplyLook(_app.Settings.WindowLook);
        });
        look.ToolTip = Ui.Dark ? "Show talkflow in light mode" : "Show talkflow in dark mode";
        look.Margin = new Thickness(0, 0, 0, 6);
        footer.Children.Add(look);

        string? status = updater.State switch
        {
            Updater.Phase.UpToDate => "Up to date.",
            Updater.Phase.Available => "An update is available.",
            Updater.Phase.Downloading => "Downloading update...",
            Updater.Phase.Installing => "Installing...",
            Updater.Phase.Failed => updater.Error,
            _ => null,
        };
        FrameworkElement? button = updater.State switch
        {
            Updater.Phase.Idle or Updater.Phase.UpToDate => Ui.SecondaryButton("Check for updates", () => _ = updater.Check()),
            Updater.Phase.Checking => Disabled(Ui.SecondaryButton("Checking...", () => { })),
            Updater.Phase.Available when updater.Available is { } release => UpdateButton(release),
            Updater.Phase.Failed => Ui.SecondaryButton("Retry", () => _ = updater.Check()),
            _ => null,
        };
        var items = new List<UIElement>();
        if (status is not null)
            items.Add(Ui.Text(status, 12, updater.State == Updater.Phase.Failed ? Ui.Warn : Ui.Muted));
        if (button is not null) items.Add(button);
        for (int i = 0; i < items.Count; i++)
        {
            if (items[i] is FrameworkElement fe) fe.Margin = new Thickness(0, 8, 0, 0);
            footer.Children.Add(items[i]);
        }
        return footer;
    }

    static Button Disabled(Button button)
    {
        button.IsEnabled = false;
        return button;
    }

    /// <summary>The one Update button: sidebar, Home banner and Settings > About (AppStyle.swift:504-521).</summary>
    Button UpdateButton(Updates.Release release)
    {
        var button = Ui.PrimaryButton($"Update to {release.Version}", _app.InstallUpdate);
        button.ToolTip = $"Downloads {release.Version}, installs it and restarts talkflow. Your settings and stats stay.";
        return button;
    }

    // MARK: - Small layout helpers shared by the pages

    /// <summary>Children one under another, <paramref name="gap"/> apart.</summary>
    static StackPanel VStack(double gap, params UIElement?[] children)
    {
        var stack = new StackPanel();
        foreach (var child in children)
        {
            if (child is null) continue;
            if (stack.Children.Count > 0 && child is FrameworkElement fe)
                fe.Margin = new Thickness(fe.Margin.Left, fe.Margin.Top + gap, fe.Margin.Right, fe.Margin.Bottom);
            stack.Children.Add(child);
        }
        return stack;
    }

    /// <summary>A page's large serif title.</summary>
    static TextBlock PageTitle(string text) => Ui.Numeral(text, 34);

    void ConfirmUninstall()
    {
        var message =
            "This removes talkflow, its speech engine and models, saved API keys, logs and the startup entry, then quits.\n\n" +
            $"Your stats and settings stay in {Paths.DataDir}, so installing talkflow again picks up where you left off. " +
            "Delete that folder for a completely fresh start.";
        if (MessageBox.Show(this, message, "Uninstall talkflow?", MessageBoxButton.OKCancel, MessageBoxImage.Warning, MessageBoxResult.Cancel) != MessageBoxResult.OK)
            return;
        _app.Uninstall();
    }
}
