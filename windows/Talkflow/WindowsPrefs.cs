using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using Talkflow.Core;

namespace Talkflow;

/// <summary>
/// Choices that only exist on Windows, in windows.json next to settings.json:
/// the hold-to-dictate shortcut, which update was last announced, whether this install has been counted
/// (InstallCounter), and whether the accurate final pass has been moved to its opt-in default (FinalPassDefault).
/// Kept out of settings.json so that file stays exactly the Mac's schema and never carries the counted flag to
/// another PC, and kept in the data folder so it survives a reinstall.
/// </summary>
sealed class WindowsPrefs : IInstallFlag, IFinalPassDefaultFlag
{
    sealed class Data
    {
        /// <summary>Key groups that must all be held; a group is satisfied by any of its virtual-key codes.</summary>
        [JsonPropertyName("hotkey")] public List<List<int>>? Hotkey { get; set; }
        /// <summary>The newest version the user has been told about, so each update is announced once.</summary>
        [JsonPropertyName("notifiedVersion")] public string? NotifiedVersion { get; set; }
        /// <summary>Set once the install counter got a 2xx answer (docs/telemetry.md).</summary>
        [JsonPropertyName("installCounted")] public bool InstallCounted { get; set; }
        /// <summary>Set once FinalPassDefault has turned the accurate final pass off for this install.</summary>
        [JsonPropertyName("finalPassOptInApplied")] public bool FinalPassOptInApplied { get; set; }
        /// <summary>Setup's Done button was pressed (null until the first launch decides it).</summary>
        [JsonPropertyName("setupCompleted")] public bool? SetupCompleted { get; set; }
        /// <summary>The GitHub star notification was shown (StarPrompt); it is shown once ever.</summary>
        [JsonPropertyName("starPromptAsked")] public bool StarPromptAsked { get; set; }
    }

    Data _data = new();

    public WindowsPrefs()
    {
        try
        {
            if (File.Exists(Paths.WindowsPrefsFile))
                _data = JsonSerializer.Deserialize<Data>(File.ReadAllText(Paths.WindowsPrefsFile)) ?? new Data();
        }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException)
        {
            _data = new Data();
        }
    }

    public HotkeySpec Hotkey
    {
        get => _data.Hotkey is { Count: > 0 } groups && groups.All(g => g.Count > 0)
            ? new HotkeySpec(groups.Select(g => g.ToArray()).ToArray())
            : HotkeySpec.Default;
        set
        {
            _data.Hotkey = value.Groups.Select(g => g.ToList()).ToList();
            Save();
        }
    }

    public string? NotifiedVersion
    {
        get => _data.NotifiedVersion;
        set
        {
            _data.NotifiedVersion = value;
            Save();
        }
    }

    public bool InstallCounted
    {
        get => _data.InstallCounted;
        set
        {
            _data.InstallCounted = value;
            Save();
        }
    }

    public bool FinalPassOptInApplied
    {
        get => _data.FinalPassOptInApplied;
        set
        {
            _data.FinalPassOptInApplied = value;
            Save();
        }
    }

    public bool? SetupCompleted
    {
        get => _data.SetupCompleted;
        set
        {
            _data.SetupCompleted = value;
            Save();
        }
    }

    public bool StarPromptAsked
    {
        get => _data.StarPromptAsked;
        set
        {
            _data.StarPromptAsked = value;
            Save();
        }
    }

    void Save()
    {
        try
        {
            Directory.CreateDirectory(Paths.DataDir);
            File.WriteAllText(Paths.WindowsPrefsFile, JsonSerializer.Serialize(_data, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Log.Write($"could not save windows.json: {e.Message}");
        }
    }
}
