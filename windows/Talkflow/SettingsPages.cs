using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using Talkflow.Core;
using Talkflow.Core.Text;

namespace Talkflow;

/// <summary>Settings (SettingsPage.swift): five pages under a segmented control. Changes take effect from the next hold.</summary>
sealed partial class DashboardWindow
{
    /// <summary>What is typed into an API key field survives a rebuild of the page.</summary>
    readonly Dictionary<ApiKeys.Provider, string> _keyDrafts = new();
    readonly HashSet<ApiKeys.Provider> _checkingKeys = new();
    bool _focusKeyField;

    static string GroupTitle(SettingsGroup group) => group switch
    {
        SettingsGroup.General => "General",
        SettingsGroup.Dictation => "Dictation",
        SettingsGroup.Models => "Models",
        SettingsGroup.ApiKeys => "API keys",
        _ => "About",
    };

    /// <summary>Rebuilds the page after the event that is running has finished (a toggle must not be torn down in its own handler).</summary>
    void RebuildLater() => Dispatcher.BeginInvoke(RebuildPage);

    FrameworkElement BuildSettings(bool scrolls)
    {
        var groups = (SettingsGroup[])Enum.GetValues(typeof(SettingsGroup));
        UIElement body = Group switch
        {
            SettingsGroup.Dictation => DictationGroup(),
            SettingsGroup.Models => ModelsGroup(),
            SettingsGroup.ApiKeys => ApiKeysGroup(),
            SettingsGroup.About => AboutGroup(),
            _ => GeneralGroup(),
        };
        var content = VStack(26,
            PageTitle("Settings"),
            Ui.Segmented(groups, GroupTitle, Group, g => Go(AppSection.Settings, g)),
            body);
        return Ui.Page(content, 760, scrolls);
    }

    // MARK: - General (SettingsPage.swift:409-474)

    UIElement GeneralGroup()
    {
        var settings = _app.Settings;
        var style = settings.WritingStyle;
        string detail = style.Detail();
        var note = Ui.Note($"{style.Title()}: {(detail.Length > 0 ? char.ToLowerInvariant(detail[0]) + detail[1..] : detail)}");
        var styles = Ui.Segmented(WritingStyles.All, s => s.Title(), style, s =>
        {
            settings.WritingStyle = s;
            _app.Tray?.Refresh();
            RebuildLater();
        });
        var styleRow = Ui.SettingRow("Writing style", note, styles);
        styleRow.ToolTip = note.Text;

        return Ui.CardRows(
            ShortcutRow(),
            Ui.ToggleRow("Double-tap for hands-free",
                $"Tap {_app.ShortcutName} twice to keep dictating without holding it. Press it again to finish, or Esc to cancel.",
                settings.DoubleTapHandsFree, on => settings.DoubleTapHandsFree = on),
            styleRow,
            Ui.ToggleRow("Start with Windows", "Opens talkflow when you sign in to Windows.", StartupEntry.IsEnabled, StartupEntry.Set));
    }

    UIElement ShortcutRow()
    {
        if (RecordingShortcut)
            return Ui.SettingRow("Shortcut", Ui.Note("Hold the new keys, then let go."), Ui.SecondaryButton("Cancel", () =>
            {
                _app.CancelHotkeyRecording();
                RecordingShortcut = false;
                RebuildPage();
            }));

        var current = _app.Hotkey?.Spec ?? _app.Prefs.Hotkey;
        var choices = HotkeySpec.Presets.Select(p => (p.Name, p.Spec)).ToList();
        int index = choices.FindIndex(c => c.Spec.Equals(current));
        if (index < 0)
        {
            choices.Add((current.Describe(), current));
            index = choices.Count - 1;
        }
        var menu = Ui.MenuButton(choices.Select(c => c.Name).ToList(), index, i =>
        {
            _app.SetHotkey(choices[i].Spec);
            RebuildLater();
        });
        menu.ToolTip = $"Hold {_app.ShortcutName}, speak, let go.";
        var record = Ui.SecondaryButton("Record...", () =>
        {
            RecordingShortcut = true;
            RebuildPage();
            _app.RecordHotkey(spec =>
            {
                RecordingShortcut = false;
                if (spec is not null) _app.SetHotkey(spec);
                RebuildPage();
            });
        });
        record.ToolTip = "Hold any keys (Ctrl, Alt, Shift or Win) to use them instead.";
        record.Margin = new Thickness(10, 0, 0, 0);
        var controls = new StackPanel { Orientation = Orientation.Horizontal, Children = { menu, record } };
        return Ui.SettingRow("Shortcut", null, controls);
    }

    // MARK: - Dictation

    UIElement DictationGroup() => Ui.CardRows(
        Ui.ToggleRow("Type while speaking", "Type words as you speak instead of when you let go.",
            _app.Settings.TypeWhileSpeaking, on => _app.Settings.TypeWhileSpeaking = on));

    // MARK: - Models (SettingsPage.swift:478-520)

    UIElement ModelsGroup()
    {
        var settings = _app.Settings;
        bool openAi = ApiKeys.Has(ApiKeys.Provider.OpenAI);
        bool anthropic = ApiKeys.Has(ApiKeys.Provider.Anthropic);
        string claude = SettingsStore.ClaudeModels.First(m => m.Id == settings.ClaudeModel).Title;
        var inUse = new (string Role, string Model)[]
        {
            ("Live caption", _app.LivePreviews ? "Whisper small.en, on this PC" : "Off, this PC is too slow for it"),
            ("Final text", settings.UseOpenAITranscription && openAi
                ? $"OpenAI {CloudTranscriber.Model}, your key"
                : _app.FinalPassUsable && settings.AccurateFinalPass ? "Whisper large-v3-turbo, on this PC" : "Whisper small.en, on this PC"),
            ("Punctuation", settings.UseClaudePunctuation && anthropic ? $"{claude}, your key" : "Built-in rules only"),
        };
        var rows = new StackPanel();
        for (int i = 0; i < inUse.Length; i++)
        {
            var row = new Grid();
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(90) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var role = Ui.Text(inUse[i].Role, 12, Ui.Muted);
            var model = Ui.Text(inUse[i].Model, 12, Ui.Ink, FontWeights.Medium);
            model.Margin = new Thickness(8, 0, 0, 0);
            Grid.SetColumn(model, 1);
            row.Children.Add(role);
            row.Children.Add(model);
            row.Margin = new Thickness(0, i == 0 ? 0 : 6, 0, 0);
            rows.Children.Add(row);
        }
        var inUseCard = Ui.Card(rows, new Thickness(18, 16, 18, 16));

        UIElement? claudeModel = null;
        if (settings.UseClaudePunctuation && anthropic)
        {
            var titles = SettingsStore.ClaudeModels.Select(m => m.Title).ToList();
            int selected = Array.FindIndex(SettingsStore.ClaudeModels, m => m.Id == settings.ClaudeModel);
            claudeModel = Ui.SettingRow("Claude model", null,
                Ui.MenuButton(titles, selected, i => settings.ClaudeModel = SettingsStore.ClaudeModels[i].Id));
        }
        var choices = Ui.CardRows(
            Ui.ToggleRow("Accurate final pass", _app.FinalPassStatus, settings.AccurateFinalPass, on =>
            {
                settings.AccurateFinalPass = on;
                if (on) _app.StartFinalPass();
                RebuildLater();
            }),
            Ui.ToggleRow("Use my OpenAI key for transcription",
                openAi ? "Audio for the final text goes to OpenAI. Billed to your account." : "Add an OpenAI key in API keys to turn this on.",
                settings.UseOpenAITranscription, on => { settings.UseOpenAITranscription = on; RebuildLater(); }, enabled: openAi),
            Ui.ToggleRow("Use my Anthropic key for punctuation",
                anthropic ? "Claude fixes the punctuation, never your words. Billed to your account." : "Add an Anthropic key in API keys to turn this on.",
                settings.UseClaudePunctuation, on => { settings.UseClaudePunctuation = on; RebuildLater(); }, enabled: anthropic),
            claudeModel);
        return VStack(16, inUseCard, choices);
    }

    // MARK: - API keys (SettingsPage.swift:521-593)

    UIElement ApiKeysGroup() => Ui.CardRows(KeyCard(ApiKeys.Provider.Anthropic), KeyCard(ApiKeys.Provider.OpenAI));

    UIElement KeyCard(ApiKeys.Provider provider)
    {
        string name = ApiKeys.Name(provider);
        bool saved = ApiKeys.Has(provider);
        bool editing = EditingKey == provider;
        bool checking = _checkingKeys.Contains(provider);
        string? key = ApiKeys.Get(provider);
        string? suffix = key is { Length: >= 12 } ? key[^4..] : null;

        var state = saved
            ? Ui.Text(suffix is not null ? $"Key saved, ending in {suffix}" : "Key saved", 12, Ui.Ink)
            : Ui.Text("No key", 12, Ui.Muted);
        var left = VStack(2,
            Ui.Text(name, 14, Ui.Ink, FontWeights.Medium),
            state,
            Ui.Note(provider == ApiKeys.Provider.OpenAI ? "Used for transcription." : "Used for punctuation."));

        var head = new Grid();
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.Children.Add(left);
        if (!editing)
        {
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            if (saved)
            {
                buttons.Children.Add(Ui.SecondaryButton("Replace", () => BeginKeyEdit(provider)));
                var remove = Ui.SecondaryButton("Remove", () => RemoveKey(provider));
                remove.Margin = new Thickness(8, 0, 0, 0);
                buttons.Children.Add(remove);
            }
            else
            {
                buttons.Children.Add(Ui.SecondaryButton("Add key", () => BeginKeyEdit(provider)));
            }
            Grid.SetColumn(buttons, 1);
            head.Children.Add(buttons);
        }

        UIElement? editRow = null;
        if (editing)
        {
            var (host, box) = Ui.SecretInput(provider == ApiKeys.Provider.OpenAI ? "sk-..." : "sk-ant-...");
            host.ToolTip = "Stored only on this PC. Removed if you uninstall talkflow.";
            System.Windows.Automation.AutomationProperties.SetName(box, $"{name} API key");
            box.Password = _keyDrafts.GetValueOrDefault(provider) ?? "";
            box.IsEnabled = !checking;
            var save = Ui.SecondaryButton(checking ? "Checking..." : "Save", () => SaveKey(provider));
            save.IsEnabled = !checking && box.Password.Length > 0;
            var cancel = Ui.SecondaryButton("Cancel", () =>
            {
                EditingKey = null;
                _keyDrafts.Remove(provider);
                RebuildPage();
            });
            cancel.IsEnabled = !checking;
            box.PasswordChanged += (_, _) =>
            {
                _keyDrafts[provider] = box.Password;
                save.IsEnabled = !_checkingKeys.Contains(provider) && box.Password.Length > 0;
            };
            box.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Enter) return;
                SaveKey(provider);
                e.Handled = true;
            };
            if (_focusKeyField && !_snapshot)
            {
                _focusKeyField = false;
                box.Loaded += (_, _) => box.Focus();
            }
            var row = new Grid();
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(host);
            save.Margin = new Thickness(8, 0, 0, 0);
            cancel.Margin = new Thickness(8, 0, 0, 0);
            Grid.SetColumn(save, 1);
            Grid.SetColumn(cancel, 2);
            row.Children.Add(save);
            row.Children.Add(cancel);
            editRow = row;
        }

        UIElement? status = KeyStatus.TryGetValue(provider, out var result)
            ? Ui.Text(result.Text, 11, result.Error ? Ui.Warn : Ui.Muted)
            : null;
        return new Border { Child = VStack(10, head, editRow, status), Padding = new Thickness(18, 16, 18, 16) };
    }

    void BeginKeyEdit(ApiKeys.Provider provider)
    {
        EditingKey = provider;
        KeyStatus.Remove(provider);
        _focusKeyField = true;
        RebuildPage();
    }

    void RemoveKey(ApiKeys.Provider provider)
    {
        ApiKeys.Remove(provider);
        KeyStatus[provider] = (false, "Key removed.");
        EditingKey = null;
        _keyDrafts.Remove(provider);
        if (provider == ApiKeys.Provider.OpenAI) _app.Settings.UseOpenAITranscription = false;
        else _app.Settings.UseClaudePunctuation = false;
        RebuildPage();
    }

    async void SaveKey(ApiKeys.Provider provider)
    {
        var key = (_keyDrafts.GetValueOrDefault(provider) ?? "").Trim();
        if (key.Length == 0 || !_checkingKeys.Add(provider)) return;
        KeyStatus.Remove(provider);
        RebuildPage();
        string? error;
        try
        {
            error = provider == ApiKeys.Provider.OpenAI ? await CloudTranscriber.Validate(key) : await ClaudePolish.Validate(key);
        }
        catch (Exception e)
        {
            error = e.Message;
        }
        _checkingKeys.Remove(provider);
        if (error is not null)
        {
            KeyStatus[provider] = (true, error);
        }
        else if (!ApiKeys.Save(provider, key))
        {
            KeyStatus[provider] = (true, "Could not save the key");
        }
        else
        {
            KeyStatus[provider] = (false, "Saved.");
            EditingKey = null;
            _keyDrafts.Remove(provider);
            if (provider == ApiKeys.Provider.OpenAI) _app.Settings.UseOpenAITranscription = true;
            else _app.Settings.UseClaudePunctuation = true;
        }
        RebuildPage();
    }

    // MARK: - About (SettingsPage.swift:649-724)

    UIElement AboutGroup()
    {
        var openFolder = Ui.SecondaryButton("Show in Explorer", () =>
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{Paths.DataDir}\"") { UseShellExecute = true }));
        openFolder.ToolTip = "Stats, settings and learned words. Kept if you uninstall.";
        var uninstall = Ui.SecondaryButton("Uninstall...", ConfirmUninstall);
        uninstall.ToolTip = "Removes talkflow, its speech models, keys and logs. Your data stays.";
        return Ui.CardRows(
            UpdatesRow(),
            Ui.SettingRow("Your data", null, openFolder),
            Ui.SettingRow("Report a problem",
                Ui.Note("Saves a zip to your Desktop. Never includes what you said."),
                Ui.SecondaryButton("Save diagnostics", _app.ReportProblem)),
            Ui.SettingRow("Uninstall talkflow",
                Ui.Note("Removes the app, speech models and API keys. Your data folder is kept."),
                uninstall));
    }

    UIElement UpdatesRow()
    {
        var updater = _app.Updater;
        string version = Updater.IsDevelopmentBuild ? Updater.DisplayVersion : $"Version {Updater.CurrentVersion}";
        UIElement line;
        UIElement? control = null;
        switch (updater.State)
        {
            case Updater.Phase.Checking:
                line = Ui.Note($"{version}. Checking...");
                var checkingButton = Ui.SecondaryButton("Checking...", () => { });
                checkingButton.IsEnabled = false;
                control = checkingButton;
                break;
            case Updater.Phase.UpToDate:
                line = Ui.Note(updater.UpToDateText != "Up to date" ? $"{version}. {updater.UpToDateText}." : $"{version}. You're up to date.");
                control = Ui.SecondaryButton("Check for updates", () => _ = updater.Check());
                break;
            case Updater.Phase.Available when updater.Available is { } release:
                line = Ui.Note($"{version}. {release.Version} is available.");
                control = UpdateButton(release);
                break;
            case Updater.Phase.Downloading:
                line = Ui.Note("Downloading update...");
                break;
            case Updater.Phase.Installing:
                line = Ui.Note("Installing...");
                break;
            case Updater.Phase.Failed:
                var failed = new TextBlock { FontSize = 12, TextWrapping = TextWrapping.Wrap };
                failed.Inlines.Add(new Run($"{version}. ") { Foreground = Ui.Muted });
                failed.Inlines.Add(new Run(updater.Error ?? "") { Foreground = Ui.Warn });
                line = failed;
                control = Ui.SecondaryButton("Retry", () => _ = updater.Check());
                break;
            default:
                line = Ui.Note($"{version}.");
                control = Ui.SecondaryButton("Check for updates", () => _ = updater.Check());
                break;
        }
        return Ui.SettingRow("Updates", line, control);
    }
}
